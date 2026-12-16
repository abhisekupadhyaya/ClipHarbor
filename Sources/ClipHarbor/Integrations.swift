import CloudKit
import Foundation
import Security
import UniformTypeIdentifiers

private struct CloudEnvelope: Codable {
    let record: DiskRecord
    let payload: ClipPayload?
}

@MainActor
final class CloudService {
    static var containerIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "ClipHarborCloudContainer") as? String,
              value.hasPrefix("iCloud.") else { return nil }
        return value
    }

    let library: Library
    private var task: Task<Void, Never>?
    private var generation = 0

    init(library: Library) { self.library = library }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        if library.cloudStatus != "Off" { library.cloudStatus = "Off" }
    }

    func run() {
        guard library.preferences.cloudSync, task == nil else { return }
        guard let identifier = Self.containerIdentifier else {
            library.cloudStatus = "This build has no iCloud container."
            return
        }
        let version = generation
        library.cloudStatus = "Syncing…"
        task = Task {
            defer { if version == generation { task = nil } }
            do {
                let container = CKContainer(identifier: identifier)
                guard try await container.accountStatus() == .available else {
                    throw CloudFailure.unavailable
                }
                try await self.sync(container.privateCloudDatabase, version: version)
                if version == generation { library.cloudStatus = "Last synced \(Date().formatted(date: .omitted, time: .shortened))" }
            } catch {
                guard version == generation, !Task.isCancelled else { return }
                library.cloudStatus = "Sync will retry. \(error.localizedDescription)"
            }
        }
    }

    private func sync(_ database: CKDatabase, version: Int) async throws {
        let query = CKQuery(recordType: "ClipHarborItem", predicate: NSPredicate(value: true))
        var page: (matchResults: [(CKRecord.ID, Result<CKRecord, Error>)], queryCursor: CKQueryOperation.Cursor?)
        do {
            page = try await database.records(matching: query, desiredKeys: ["stamp", "deleted"], resultsLimit: 200)
        } catch let error as CKError where error.code == .unknownItem {
            // A fresh development container may not have a record type until the first save.
            for record in Array(library.records.values) {
                try check(version)
                try await push(record, cloud: nil, database: database, version: version)
            }
            return
        }
        var remote: [UUID: CKRecord] = [:]
        while true {
            try check(version)
            for (id, result) in page.matchResults {
                guard let uuid = UUID(uuidString: id.recordName) else { continue }
                remote[uuid] = try result.get()
            }
            guard let cursor = page.queryCursor else { break }
            page = try await database.records(continuingMatchFrom: cursor, desiredKeys: ["stamp", "deleted"], resultsLimit: 200)
        }
        let ids = Set(library.records.keys).union(remote.keys)
        for id in ids {
            try check(version)
            let local = library.records[id]
            let remoteSummary = remote[id]
            let remoteStamp = remoteSummary?["stamp"] as? Date
            // A remote tombstone wins even when an older Mac edited the same clip while offline.
            if let remoteSummary, let remoteStamp, remoteSummary["deleted"] as? Int == 1 {
                if let local, !local.isDeleted {
                    let tombstone = DiskRecord(deleting: id, after: max(local.modified, remoteStamp))
                    try check(version)
                    try library.applyRemote(tombstone, payload: nil)
                }
                continue
            }
            if let local, local.isDeleted, remoteSummary != nil {
                let tombstone = DiskRecord(deleting: id, after: max(local.modified, remoteStamp ?? .distantPast))
                try await push(tombstone, cloud: remoteSummary, database: database, version: version)
                continue
            }
            if let remoteSummary, let remoteStamp, local.map({ $0.modified < remoteStamp }) ?? true {
                let full = try await database.record(for: remoteSummary.recordID)
                try check(version)
                guard let asset = full["content"] as? CKAsset, let url = asset.fileURL else { throw CloudFailure.invalid }
                let envelope = try PropertyListDecoder().decode(CloudEnvelope.self, from: Data(contentsOf: url))
                guard envelope.record.id == id else { throw CloudFailure.invalid }
                try library.applyRemote(envelope.record, payload: envelope.payload)
            } else if let local, remoteStamp.map({ local.modified > $0 }) ?? true {
                try await push(local, cloud: remoteSummary, database: database, version: version)
            }
        }
    }

    private func push(_ record: DiskRecord, cloud: CKRecord?, database: CKDatabase, version: Int) async throws {
        try check(version)
        let payload: ClipPayload?
        if let clip = record.clip {
            guard let loaded = library.payload(for: clip) else { throw CloudFailure.invalid }
            payload = loaded
        } else {
            payload = nil
        }
        let entry = cloud ?? CKRecord(recordType: "ClipHarborItem", recordID: CKRecord.ID(recordName: record.id.uuidString))
        entry["stamp"] = record.modified as NSDate
        entry["deleted"] = NSNumber(value: record.isDeleted ? 1 : 0)
        // Stage outside the history directory so temporary CloudKit assets never appear as clips.
        guard let root = library.disk?.root else { throw CloudFailure.invalid }
        let file = root.appendingPathComponent("Cloud-\(UUID().uuidString).asset")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if !record.isDeleted {
            try encoder.encode(CloudEnvelope(record: record, payload: payload)).write(to: file, options: .atomic)
            entry["content"] = CKAsset(fileURL: file)
        } else {
            entry["content"] = nil
        }
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await database.save(entry)
    }

    private func check(_ version: Int) throws {
        try Task.checkCancellation()
        guard version == generation, library.preferences.cloudSync else { throw CancellationError() }
    }
}

private enum CloudFailure: LocalizedError {
    case unavailable, invalid
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Sign in to iCloud on this Mac."
        case .invalid: return "A clip record could not be read."
        }
    }
}

enum DropboxService {
    private static let account = "scoped-access-token"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ClipHarbor.Dropbox",
         kSecAttrAccount as String: account]
    }

    static func token() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func storeToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        let data = Data(token.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var entry = query
        entry[kSecValueData as String] = data
        return SecItemAdd(entry as CFDictionary, nil) == errSecSuccess
    }

    static func removeToken() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    static func share(_ payload: ClipPayload) async throws -> URL {
        guard let token = token() else { throw Failure.credentials }
        guard payload.fileURLs.count <= 1 else { throw Failure.selection }
        let file = payload.fileURLs.first
        let data: Data?
        let name: String
        if let file {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let bytes = values.fileSize, bytes < 150_000_000 else {
                throw Failure.selection
            }
            data = nil
            name = file.lastPathComponent
        } else if let part = payload.items.first?.first(where: {
            [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier, UTType.svg.identifier,
             UTType.heic.identifier, UTType.gif.identifier].contains($0.type)
        }), part.data.count < 150_000_000 {
            data = part.data
            name = "clip." + (UTType(part.type)?.preferredFilenameExtension ?? "image")
        } else { throw Failure.selection }

        let safeName = name.replacingOccurrences(of: #"[^a-zA-Z0-9._-]"#, with: "-", options: .regularExpression)
        let path = "/" + UUID().uuidString.lowercased() + "-" + String(safeName.suffix(120))
        var upload = request("https://content.dropboxapi.com/2/files/upload", token: token)
        upload.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let args = try JSONSerialization.data(withJSONObject: ["path": path, "mode": "add", "autorename": false])
        upload.setValue(String(decoding: args, as: UTF8.self), forHTTPHeaderField: "Dropbox-API-Arg")
        if let file {
            let (_, response) = try await URLSession.shared.upload(for: upload, fromFile: file)
            try verify(response, sharing: false)
        } else if let data {
            let (_, response) = try await URLSession.shared.upload(for: upload, from: data)
            try verify(response, sharing: false)
        }
        var share = request("https://api.dropboxapi.com/2/sharing/create_shared_link_with_settings", token: token)
        share.setValue("application/json", forHTTPHeaderField: "Content-Type")
        share.httpBody = try JSONSerialization.data(withJSONObject: ["path": path])
        let (body, response) = try await URLSession.shared.data(for: share)
        try verify(response, sharing: true)
        let result = try JSONDecoder().decode(ShareResponse.self, from: body)
        guard result.url.scheme == "https" else { throw Failure.link }
        return result.url
    }

    private static func request(_ path: String, token: String) -> URLRequest {
        var request = URLRequest(url: URL(string: path)!, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func verify(_ response: URLResponse, sharing: Bool) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            if (response as? HTTPURLResponse)?.statusCode == 401 { throw Failure.credentials }
            throw sharing ? Failure.link : Failure.upload
        }
    }

    private struct ShareResponse: Decodable { let url: URL }

    private enum Failure: LocalizedError {
        case credentials, selection, upload, link
        var errorDescription: String? {
            switch self {
            case .credentials: return "Add a valid Dropbox access token in Settings."
            case .selection: return "Dropbox sharing supports one image or regular file under 150 MB."
            case .upload: return "Dropbox could not upload the file."
            case .link: return "The file was uploaded, but Dropbox could not create a sharing link."
            }
        }
    }
}
