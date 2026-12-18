import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

enum ClipKind: String, Codable, CaseIterable, Identifiable {
    case text = "Text", rich = "Rich Text", link = "Link", code = "Code", color = "Color"
    case image = "Image", screenshot = "Screenshot", file = "File", design = "Design"
    case audio = "Audio", video = "Video", combined = "Combined"

    var id: Self { self }
    var icon: String {
        switch self {
        case .text, .rich: return "text.alignleft"
        case .link: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .color: return "eyedropper"
        case .image: return "photo"
        case .screenshot: return "camera.viewfinder"
        case .file: return "doc"
        case .design: return "scribble.variable"
        case .audio: return "music.note"
        case .video: return "film"
        case .combined: return "square.stack"
        }
    }

    var isVisual: Bool { self == .image || self == .screenshot || self == .design }
}

struct ClipCollection: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var modified = Date()
}

struct ClipReminder: Codable, Equatable {
    enum Mode: String, Codable { case date, sourceApp }
    var mode: Mode
    var date: Date?
}

struct Clip: Codable, Identifiable, Equatable {
    var id = UUID()
    var fingerprint: String
    var kind: ClipKind
    var title: String
    var searchableText: String
    var ocr = ""
    var created = Date()
    var lastCopied = Date()
    var modified = Date()
    var sourceName: String?
    var sourceBundle: String?
    var pinned = false
    var collections: Set<UUID> = []
    var shortcut: String?
    var reminder: ClipReminder?
    var size: Int
}

struct Representation: Codable, Equatable {
    var type: String
    var data: Data
}

struct ClipPayload: Codable, Equatable {
    var items: [[Representation]]

    var bytes: Int { items.flatMap { $0 }.reduce(0) { $0 + $1.data.count } }
    var fingerprint: String {
        var hash = SHA256()
        // Include boundaries so item groupings and alternative representations stay distinct.
        func append(_ data: Data) {
            var length = UInt64(data.count).bigEndian
            hash.update(data: withUnsafeBytes(of: &length) { Data($0) })
            hash.update(data: data)
        }
        for item in items {
            var count = UInt64(item.count).bigEndian
            hash.update(data: withUnsafeBytes(of: &count) { Data($0) })
            for representation in item.sorted(by: { $0.type < $1.type }) {
                append(Data(representation.type.utf8))
                append(representation.data)
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func plainText(in item: [Representation]) -> String? {
        for type in [NSPasteboard.PasteboardType.string, .URL, .fileURL] {
            if let data = item.first(where: { $0.type == type.rawValue })?.data,
               let text = String(data: data, encoding: .utf8) { return text }
        }
        if let data = item.first(where: { $0.type == NSPasteboard.PasteboardType.rtf.rawValue })?.data,
           let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            return rich.string
        }
        return nil
    }

    var texts: [String] { items.compactMap(plainText(in:)) }
    var fileURLs: [URL] {
        items.flatMap { $0 }.filter { $0.type == NSPasteboard.PasteboardType.fileURL.rawValue }
            .compactMap { String(data: $0.data, encoding: .utf8) }.compactMap(URL.init(string:))
            .filter { $0.isFileURL }
    }

    var imageData: Data? {
        let types = [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier,
                     UTType.gif.identifier, UTType.heic.identifier]
        return items.lazy.flatMap { $0 }.first { types.contains($0.type) }?.data
    }

    var kind: ClipKind {
        let types = Set(items.flatMap { $0 }.map(\.type))
        if !fileURLs.isEmpty {
            let fileTypes = fileURLs.compactMap { UTType(filenameExtension: $0.pathExtension) }
            if fileTypes.count == fileURLs.count, fileTypes.allSatisfy({ $0.conforms(to: .audio) }) { return .audio }
            if fileTypes.count == fileURLs.count, fileTypes.allSatisfy({ $0.conforms(to: .movie) }) { return .video }
            return .file
        }
        if types.contains(UTType.svg.identifier) { return .design }
        if imageData != nil { return .image }
        if types.contains(NSPasteboard.PasteboardType.color.rawValue) { return .color }
        let text = texts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.range(of: #"(?i)^#[0-9a-f]{3,8}$"#, options: .regularExpression) != nil { return .color }
        if types.contains(NSPasteboard.PasteboardType.URL.rawValue)
            || (URL(string: text).map { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil } ?? false) {
            return .link
        }
        if text.hasPrefix("```") || text.hasPrefix("#!/") || text.hasPrefix("import ")
            || (text.hasPrefix("{") && text.hasSuffix("}") && text.contains(":")) { return .code }
        if types.contains(NSPasteboard.PasteboardType.rtf.rawValue) || types.contains(NSPasteboard.PasteboardType.html.rawValue) { return .rich }
        return .text
    }

    static func read(_ board: NSPasteboard, limit: Int) -> ClipPayload? {
        guard let boardItems = board.pasteboardItems, !boardItems.isEmpty else { return nil }
        let excludedTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                             "org.nspasteboard.AutoGeneratedType", "com.apple.is-remote-clipboard",
                             "com.agilebits.onepassword"]
        guard !boardItems.contains(where: { item in item.types.contains { excludedTypes.contains($0.rawValue) } }) else { return nil }
        let supported: Set<String> = [
            NSPasteboard.PasteboardType.string.rawValue, NSPasteboard.PasteboardType.rtf.rawValue,
            NSPasteboard.PasteboardType.rtfd.rawValue, NSPasteboard.PasteboardType.html.rawValue,
            NSPasteboard.PasteboardType.URL.rawValue, NSPasteboard.PasteboardType.fileURL.rawValue,
            NSPasteboard.PasteboardType.color.rawValue, UTType.svg.identifier, UTType.pdf.identifier,
            UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier, UTType.gif.identifier,
            UTType.heic.identifier
        ]
        var consumed = 0
        var items: [[Representation]] = []
        for item in boardItems {
            var values: [Representation] = []
            for type in item.types where supported.contains(type.rawValue) {
                let stringTypes: [NSPasteboard.PasteboardType] = [.string, .URL, .fileURL]
                let data = stringTypes.contains(type) ? item.string(forType: type).map { Data($0.utf8) } : item.data(forType: type)
                guard let data else { continue }
                guard data.count <= limit - consumed else { return nil }
                consumed += data.count
                values.append(Representation(type: type.rawValue, data: data))
            }
            if !values.isEmpty { items.append(values) }
        }
        return items.isEmpty ? nil : ClipPayload(items: items)
    }

    func pasteboardItems(plain: Bool) -> [NSPasteboardItem] {
        if plain {
            guard !texts.isEmpty else { return [] }
            let item = NSPasteboardItem()
            item.setString(texts.joined(separator: "\n"), forType: .string)
            return [item]
        }
        return items.map { parts in
            let item = NSPasteboardItem()
            for part in parts {
                let type = NSPasteboard.PasteboardType(part.type)
                if [.string, .URL, .fileURL].contains(type), let string = String(data: part.data, encoding: .utf8) {
                    item.setString(string, forType: type)
                } else {
                    item.setData(part.data, forType: type)
                }
            }
            return item
        }
    }

    static func text(_ text: String) -> Self {
        Self(items: [[Representation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
    }
}

struct Preferences: Codable {
    var configured = false
    var automatic = true
    var paused = false
    var ignoredApps: Set<String> = []
    var skippedKinds: Set<ClipKind> = []
    var maxMegabytes = 50
    var retentionDays = 30
    var preserveSaved = true
    var detectSensitive = true
    var shelfEnabled = true
    var shelfOnHover = false
    var shelfPosition = 0.5
    var shelfClick = "Preview"
    var screenshots = false
    var screenshotFolder: String?
    var shortcutExpansion = false
    var cloudSync = false
    var hotkeys = Hotkey.defaults
}

struct Hotkey: Codable, Equatable {
    var code: UInt32
    var modifiers: UInt32
    var label: String

    static let defaults: [String: Hotkey] = {
        var keys: [String: Hotkey] = [
            "quick": .init(code: 9, modifiers: 4352, label: "⌃⌘V"),
            "capture": .init(code: 8, modifiers: 6656, label: "⌃⌥⇧C"),
            "shelf": .init(code: 1, modifiers: 4352, label: "⌃⌘S")
        ]
        let codes: [UInt32] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (index, code) in codes.enumerated() {
            // Match the labeled digit; 1 is newest, 0 is the tenth.
            keys["recent\(index)"] = .init(code: code, modifiers: 4352, label: "⌃⌘\(index)")
        }
        return keys
    }()
}

enum PrivacyRules {
    private static let patterns = [
        #"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----"#,
        #"(?im)^\s*(?:export\s+)?[A-Z0-9_]*(?:PASSWORD|SECRET|TOKEN|API_KEY)\s*[:=]\s*\S+"#,
        #"(?i)\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[A-Z0-9]{16}|sk_(?:live|test)_[A-Za-z0-9]{12,})\b"#,
        #"\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func containsSensitive(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if patterns.contains(where: { $0.firstMatch(in: text, range: range) != nil }) { return true }
        let matches = text.ranges(of: #"(?<![0-9])(?:[0-9][ -]?){12,18}[0-9](?![0-9])"#, options: .regularExpression)
        return matches.contains { range in
            let digits = text[range].compactMap(\.wholeNumberValue)
            guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
            let checksum = digits.reversed().enumerated().reduce(0) { sum, pair in
                let value = pair.offset.isMultiple(of: 2) ? pair.element : pair.element * 2
                return sum + (value > 9 ? value - 9 : value)
            }
            return checksum.isMultiple(of: 10)
        }
    }
}

private extension String {
    func ranges(of pattern: String, options: CompareOptions) -> [Range<Index>] {
        guard let expression = try? NSRegularExpression(pattern: pattern), options.contains(.regularExpression) else { return [] }
        return expression.matches(in: self, range: NSRange(startIndex..<endIndex, in: self)).compactMap { Range($0.range, in: self) }
    }
}
