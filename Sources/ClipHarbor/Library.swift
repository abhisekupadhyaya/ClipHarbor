import AppKit
import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UserNotifications
import Vision

struct DiskRecord: Codable, Equatable, Identifiable {
    var id: UUID
    var modified: Date
    var clip: Clip?
    var collection: ClipCollection?
    var isDeleted: Bool { clip == nil && collection == nil }

    init(clip: Clip) {
        id = clip.id
        modified = clip.modified
        self.clip = clip
    }

    init(collection: ClipCollection) {
        id = collection.id
        modified = collection.modified
        self.collection = collection
    }

    init(deleting id: UUID, after date: Date) {
        self.id = id
        modified = max(Date(), date.addingTimeInterval(0.001))
    }
}

struct DiskLibrary {
    let root: URL
    let recordsURL: URL
    let payloadsURL: URL

    init(root: URL) throws {
        self.root = root
        recordsURL = root.appendingPathComponent("Records", isDirectory: true)
        payloadsURL = root.appendingPathComponent("Payloads", isDirectory: true)
        for url in [root, recordsURL, payloadsURL] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        // Clipboard content is intentionally local. Keep Time Machine from backing up this directory.
        var rootURL = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? rootURL.setResourceValues(values)
    }

    func all() throws -> ([UUID: DiskRecord], Int) {
        let urls = try FileManager.default.contentsOfDirectory(at: recordsURL, includingPropertiesForKeys: nil)
        var records: [UUID: DiskRecord] = [:]
        var failures = 0
        for url in urls where url.pathExtension == "json" {
            do {
                let record = try JSONDecoder().decode(DiskRecord.self, from: Data(contentsOf: url))
                guard url.deletingPathExtension().lastPathComponent == record.id.uuidString else {
                    failures += 1
                    continue
                }
                records[record.id] = record
            } catch { failures += 1 }
        }
        if failures == 0 {
            let payloads = try FileManager.default.contentsOfDirectory(at: payloadsURL, includingPropertiesForKeys: nil)
            for url in payloads where url.pathExtension == "plist" {
                if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), records[id]?.clip == nil {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        return (records, failures)
    }

    func payloadURL(_ id: UUID) -> URL {
        payloadsURL.appendingPathComponent(id.uuidString).appendingPathExtension("plist")
    }

    func payload(_ id: UUID) throws -> ClipPayload {
        try PropertyListDecoder().decode(ClipPayload.self, from: Data(contentsOf: payloadURL(id), options: .mappedIfSafe))
    }

    func put(_ record: DiskRecord, payload: ClipPayload? = nil) throws {
        let file = payloadURL(record.id)
        if let payload {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(payload).write(to: file, options: .atomic)
        }
        let encoder = JSONEncoder()
        try encoder.encode(record).write(to: recordsURL.appendingPathComponent(record.id.uuidString).appendingPathExtension("json"),
                                         options: .atomic)
        if record.isDeleted, FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

enum ImageAnalysis {
    static func ocr(_ data: Data) async -> String {
        await Task.detached(priority: .utility) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            guard (try? VNImageRequestHandler(data: data).perform([request])) != nil else { return "" }
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary) else { return nil }
        return image
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var clips: [Clip] = []
    @Published private(set) var collections: [ClipCollection] = []
    @Published var preferences: Preferences {
        didSet {
            if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "preferences") }
            let previous = oldValue
            if previous.paused != preferences.paused || previous.automatic != preferences.automatic
                || previous.screenshots != preferences.screenshots || previous.screenshotFolder != preferences.screenshotFolder
                || previous.configured != preferences.configured {
                captureGeneration += 1
            }
        }
    }
    @Published var notice = ""
    @Published var cloudStatus = "Off"
    private(set) var records: [UUID: DiskRecord] = [:]
    private var searchIndex: [UUID: String] = [:]
    let disk: DiskLibrary?
    let defaults: UserDefaults
    private var captureGeneration = 0
    private var pendingFingerprints: Set<String> = []
    private let thumbnails = NSCache<NSString, NSImage>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "preferences"),
           let saved = try? JSONDecoder().decode(Preferences.self, from: data) {
            preferences = saved
        } else {
            preferences = Preferences()
        }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipHarbor", isDirectory: true)
        disk = try? DiskLibrary(root: directory)
        if let disk, let (loaded, failures) = try? disk.all() {
            records = loaded
            for record in loaded.values { updateIndex(record) }
            rebuild()
            if failures > 0 { notice = "Some history records could not be read." }
        } else {
            notice = "Clip Harbor could not open its local library."
        }
        thumbnails.countLimit = 96
    }

    private func rebuild() {
        clips = records.values.compactMap(\.clip).sorted { $0.lastCopied > $1.lastCopied }
        collections = records.values.compactMap(\.collection).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func apply(_ record: DiskRecord, payload: ClipPayload? = nil) throws {
        guard let disk else { throw CocoaError(.fileWriteUnknown) }
        try disk.put(record, payload: payload)
        records[record.id] = record
        updateIndex(record)
        if record.isDeleted {
            for size in [128, 320, 480, 1200] { thumbnails.removeObject(forKey: "\(record.id)-\(size)" as NSString) }
        }
    }

    private func updateIndex(_ record: DiskRecord) {
        guard let clip = record.clip else { searchIndex.removeValue(forKey: record.id); return }
        searchIndex[record.id] = "\(clip.title) \(clip.searchableText) \(clip.ocr) \(clip.sourceName ?? "") \(clip.kind.rawValue)"
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private func commit(_ record: DiskRecord, payload: ClipPayload? = nil) {
        do {
            try apply(record, payload: payload)
            rebuild()
        } catch { notice = "Could not save the change to your library." }
    }

    func applyRemote(_ record: DiskRecord, payload: ClipPayload?) throws {
        guard records[record.id].map({ $0.modified < record.modified }) ?? true else { return }
        if let clip = record.clip {
            guard let payload, payload.fingerprint == clip.fingerprint else { throw CocoaError(.fileReadCorruptFile) }
        }
        try apply(record, payload: payload)
        if record.clip?.reminder == nil { cancelNotification(record.id) }
        if let clip = record.clip, let date = clip.reminder?.date, date > .now {
            scheduleDateNotification(for: clip.id, date: date)
        }
        rebuild()
    }

    func payload(for clip: Clip) -> ClipPayload? { try? disk?.payload(clip.id) }

    func thumbnail(for clip: Clip, size: Int) async -> NSImage? {
        let key = "\(clip.id)-\(size)" as NSString
        if let image = thumbnails.object(forKey: key) { return image }
        guard let disk else { return nil }
        let id = clip.id
        let thumbnail = await Task.detached(priority: .userInitiated) {
            guard let data = (try? disk.payload(id))?.imageData else { return nil as CGImage? }
            return ImageAnalysis.thumbnail(data, maxPixels: size)
        }.value
        guard let thumbnail, records[id]?.clip != nil else { return nil }
        let image = NSImage(cgImage: thumbnail, size: .zero)
        thumbnails.setObject(image, forKey: key)
        return image
    }

    func clip(_ id: UUID?) -> Clip? { id.flatMap { records[$0]?.clip } }

    func results(query: String, kind: ClipKind?, source: String?, collection: UUID?, pinned: Bool) -> [Clip] {
        let words = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace)
        return clips.filter { clip in
            if pinned && !clip.pinned { return false }
            if let kind, kind != clip.kind { return false }
            if let source, source != clip.sourceName { return false }
            if let collection, !clip.collections.contains(collection) { return false }
            if words.isEmpty { return true }
            guard let searchable = searchIndex[clip.id] else { return false }
            return words.allSatisfy { searchable.contains($0) }
        }
    }

    var captureByteLimit: Int {
        // A separate ceiling protects the process from unexpectedly large pasteboard promises.
        (preferences.maxMegabytes == 0 ? 512 : min(512, max(1, preferences.maxMegabytes))) * 1_048_576
    }

    func capture(_ payload: ClipPayload, source: NSRunningApplication?, screenshotName: String? = nil,
                 at captureTime: Date = Date()) async {
        guard preferences.configured, !preferences.paused else { return }
        let kind = screenshotName == nil ? payload.kind : .screenshot
        let sourceName = source?.localizedName
        let sourceBundle = source?.bundleIdentifier
        let text = payload.texts.joined(separator: "\n")
        let generation = captureGeneration
        let fingerprint = payload.fingerprint
        guard allowsCapture(kind, sourceBundle: sourceBundle, payload: payload, text: text),
              !pendingFingerprints.contains(fingerprint) else { return }
        if promoteDuplicate(fingerprint, kind: kind, sourceName: sourceName, sourceBundle: sourceBundle, at: captureTime) {
            return
        }
        pendingFingerprints.insert(fingerprint)
        defer { pendingFingerprints.remove(fingerprint) }
        var ocr = ""
        if let data = payload.imageData { ocr = await ImageAnalysis.ocr(data) }
        guard generation == captureGeneration, !preferences.paused,
              allowsCapture(kind, sourceBundle: sourceBundle, payload: payload, text: text),
              !(preferences.detectSensitive && PrivacyRules.containsSensitive(ocr)) else { return }
        if promoteDuplicate(fingerprint, kind: kind, sourceName: sourceName, sourceBundle: sourceBundle, at: captureTime) {
            return
        }
        let name = screenshotName ?? payload.fileURLs.first?.lastPathComponent
            ?? text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(110)) }
            ?? (kind == .image ? "Copied image" : kind.rawValue)
        let now = Date()
        let clip = Clip(fingerprint: fingerprint, kind: kind, title: name,
                        searchableText: String(text.prefix(160_000)), ocr: String(ocr.prefix(160_000)),
                        created: captureTime, lastCopied: captureTime, modified: now, sourceName: sourceName,
                        sourceBundle: sourceBundle, size: payload.bytes)
        commit(DiskRecord(clip: clip), payload: payload)
    }

    private func allowsCapture(_ kind: ClipKind, sourceBundle: String?, payload: ClipPayload, text: String) -> Bool {
        guard !preferences.skippedKinds.contains(kind), payload.bytes <= captureByteLimit,
              sourceBundle.map({ !preferences.ignoredApps.contains($0) }) ?? true else { return false }
        for url in payload.fileURLs {
            let filename = url.lastPathComponent.lowercased()
            if preferences.detectSensitive,
               filename == ".env" || filename.hasPrefix(".env.") || ["pem", "key", "p12", "pfx"].contains(url.pathExtension.lowercased()) {
                return false
            }
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true, (values.fileSize ?? 0) > captureByteLimit { return false }
        }
        return !preferences.detectSensitive || !PrivacyRules.containsSensitive(text)
    }

    private func promoteDuplicate(_ fingerprint: String, kind: ClipKind, sourceName: String?, sourceBundle: String?,
                                  at date: Date) -> Bool {
        guard let existing = clips.first(where: { $0.fingerprint == fingerprint && $0.kind == kind }) else { return false }
        guard existing.lastCopied <= date else { return true }
        update(existing.id) { clip in
            clip.lastCopied = date
            clip.sourceName = sourceName ?? clip.sourceName
            clip.sourceBundle = sourceBundle ?? clip.sourceBundle
        }
        return true
    }

    func update(_ id: UUID, _ edit: (inout Clip) -> Void) {
        guard var clip = records[id]?.clip else { return }
        edit(&clip)
        clip.modified = max(Date(), clip.modified.addingTimeInterval(0.001))
        commit(DiskRecord(clip: clip))
    }

    func saveText(_ text: String, title: String? = nil) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !preferences.detectSensitive || !PrivacyRules.containsSensitive(text) else {
            notice = "This text matches a sensitive-content rule."
            return
        }
        let payload = ClipPayload.text(text)
        guard payload.bytes <= captureByteLimit else { notice = "The clip exceeds your size limit."; return }
        let name = title ?? text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(110)) } ?? "Note"
        let clip = Clip(fingerprint: payload.fingerprint, kind: payload.kind, title: name,
                        searchableText: String(text.prefix(160_000)), size: payload.bytes)
        commit(DiskRecord(clip: clip), payload: payload)
    }

    func combine(_ ids: [UUID]) {
        let selected = ids.compactMap(clip)
        guard selected.count > 1 else { return }
        let parts = selected.compactMap(payload(for:))
        guard parts.count == selected.count else { notice = "A selected clip could not be loaded."; return }
        let payload = ClipPayload(items: parts.flatMap(\.items))
        guard payload.bytes <= captureByteLimit else { notice = "The combined clip exceeds your size limit."; return }
        let combined = Clip(fingerprint: payload.fingerprint, kind: .combined,
                            title: "Combined clip (\(selected.count))",
                            searchableText: String(payload.texts.joined(separator: "\n").prefix(160_000)),
                            ocr: String(selected.map(\.ocr).joined(separator: "\n").prefix(160_000)), size: payload.bytes)
        commit(DiskRecord(clip: combined), payload: payload)
    }

    func delete(_ ids: Set<UUID>) {
        var failed = false
        for id in ids {
            guard let record = records[id], !record.isDeleted else { continue }
            do {
                try apply(DiskRecord(deleting: id, after: record.modified))
                cancelNotification(id)
            } catch { failed = true }
        }
        rebuild()
        if failed { notice = "Some items could not be deleted." }
    }

    func prune() {
        let days = preferences.retentionDays
        guard days > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: .now) else { return }
        let existingCollections = Set(collections.map(\.id))
        let expired = clips.filter { clip in
            let saved = clip.pinned || !clip.collections.isDisjoint(with: existingCollections)
            return clip.lastCopied < cutoff && !(preferences.preserveSaved && saved)
        }
        if !expired.isEmpty { delete(Set(expired.map(\.id))) }
    }

    func saveCollection(_ name: String, editing id: UUID?) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if let id, var collection = records[id]?.collection {
            collection.name = cleaned
            collection.modified = max(Date(), collection.modified.addingTimeInterval(0.001))
            commit(DiskRecord(collection: collection))
        } else {
            commit(DiskRecord(collection: ClipCollection(name: cleaned)))
        }
    }

    func move(_ ids: Set<UUID>, into collection: UUID, add: Bool) {
        var failed = false
        for id in ids {
            guard var clip = records[id]?.clip else { continue }
            if add { clip.collections.insert(collection) } else { clip.collections.remove(collection) }
            clip.modified = max(Date(), clip.modified.addingTimeInterval(0.001))
            do { try apply(DiskRecord(clip: clip)) } catch { failed = true }
        }
        rebuild()
        if failed { notice = "Some collection changes could not be saved." }
    }

    func setShortcut(_ raw: String, for clip: Clip) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            guard cleaned.range(of: #"^;[a-zA-Z0-9_-]{1,30}$"#, options: .regularExpression) != nil else {
                notice = "Use a semicolon followed by 1–30 letters, digits, underscores, or hyphens."
                return
            }
            guard !clips.contains(where: { $0.id != clip.id && $0.shortcut == cleaned }) else {
                notice = "That shortcut is already in use."
                return
            }
            guard payload(for: clip)?.texts.isEmpty == false else { notice = "This clip has no text to expand."; return }
        }
        update(clip.id) { $0.shortcut = cleaned.isEmpty ? nil : cleaned }
    }

    private func cancelNotification(_ id: UUID) {
        let center = UNUserNotificationCenter.current()
        defaults.removeObject(forKey: scheduledReminderKey(id))
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    private func scheduledReminderKey(_ id: UUID) -> String { "scheduledReminder.\(id)" }

    private func notificationContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Clip reminder"
        content.body = "Open Clip Harbor to view your saved clip."
        content.sound = .default
        return content
    }

    private func scheduleDateNotification(for id: UUID, date: Date) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            Task { @MainActor in
                guard self.records[id]?.clip?.reminder?.date == date, date > .now else { return }
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
                let request = UNNotificationRequest(identifier: id.uuidString, content: self.notificationContent(), trigger: trigger)
                center.add(request) { error in
                    guard error == nil else { return }
                    Task { @MainActor in
                        if self.records[id]?.clip?.reminder?.date == date {
                            self.defaults.set(date, forKey: self.scheduledReminderKey(id))
                        }
                    }
                }
            }
        }
    }

    func setReminder(_ reminder: ClipReminder?, for clip: Clip) {
        update(clip.id) { $0.reminder = reminder }
        guard records[clip.id]?.clip?.reminder == reminder else { return }
        cancelNotification(clip.id)
        if reminder != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                Task { @MainActor in
                    if granted, let date = reminder?.date {
                        self.scheduleDateNotification(for: clip.id, date: date)
                    } else if !granted {
                        self.notice = "Notifications are disabled. Reminders appear inside Clip Harbor."
                    }
                }
            }
        }
    }

    func fireReminders(for source: String? = nil, dates: Bool = false) {
        let ready = clips.filter { clip in
            guard let reminder = clip.reminder else { return false }
            switch reminder.mode {
            case .date: return dates && (reminder.date ?? .distantFuture) <= .now
            case .sourceApp: return source != nil && clip.sourceBundle == source
            }
        }
        for clip in ready {
            update(clip.id) { $0.reminder = nil }
            guard records[clip.id]?.clip?.reminder == nil else { continue }
            notice = "A saved clip is due. Open its reminder in the menu bar."
            defaults.set(clip.id.uuidString, forKey: "lastReminder")
            let key = scheduledReminderKey(clip.id)
            let scheduled = defaults.object(forKey: key) as? Date
            if scheduled == nil || scheduled != clip.reminder?.date {
                let request = UNNotificationRequest(identifier: clip.id.uuidString, content: notificationContent(), trigger: nil)
                UNUserNotificationCenter.current().add(request) { _ in }
            }
            defaults.removeObject(forKey: key)
        }
    }
}
