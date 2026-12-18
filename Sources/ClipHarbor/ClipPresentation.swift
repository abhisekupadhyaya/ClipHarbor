import SwiftUI

/// Derive short labels from the stored text, keeping the original pasteboard payload intact.
struct ClipPresentation {
    let kind: ClipKind
    let title: String
    let subtitle: String
    let isPath: Bool

    init(_ clip: Clip) {
        kind = clip.kind
        let sample = String(clip.searchableText.prefix(4097))
        let text = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (kind == .text || kind == .rich) && (text.hasPrefix("/") || text.hasPrefix("~/"))
            && text.count < 4097 && !text.contains(where: \.isNewline)
        isPath = path
        if path, text != "/" {
            let name = (text as NSString).lastPathComponent
            title = name.isEmpty ? clip.title : name
            subtitle = (text as NSString).deletingLastPathComponent
        } else if kind == .link, let url = URL(string: text), let host = url.host {
            title = host
            subtitle = url.path(percentEncoded: false) + (url.query.map { "?" + $0 } ?? "")
        } else {
            title = clip.title
            subtitle = ""
        }
    }

    var label: String { isPath ? "Path" : kind.rawValue }
    var icon: String { isPath ? "folder.fill" : kind.icon }

    var gradient: [Color] {
        if isPath { return [Color(hex: 0x60cfff), Color(hex: 0x1673e9)] }
        switch kind {
        case .text: return [Color(hex: 0x4fafff), Color(hex: 0x2852eb)]
        case .link: return [Color(hex: 0x35d7c0), Color(hex: 0x008a96)]
        case .code, .rich: return [Color(hex: 0xba92ff), Color(hex: 0x7041e9)]
        case .color, .design: return [Color(hex: 0xff8da1), Color(hex: 0xd82f76)]
        case .image, .screenshot: return [Color(hex: 0x72d9b6), Color(hex: 0x129275)]
        case .file, .combined: return [Color(hex: 0xffbf64), Color(hex: 0xf26a2f)]
        case .audio, .video: return [Color(hex: 0xf9898e), Color(hex: 0xe5364a)]
        }
    }
}

struct ClipAge: View {
    let date: Date

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let age = max(0, Int(-date.timeIntervalSinceNow))
            if age < 60 {
                Text("Now")
            } else if age < 3600 {
                Text("\(age / 60)m")
            } else if age < 86400 {
                Text("\(age / 3600)h")
            } else {
                Text("\(age / 86400)d")
            }
        }
        .monospacedDigit().fixedSize()
        .accessibilityLabel(Text(date, style: .relative))
        .help(date.formatted(date: .abbreviated, time: .shortened))
    }
}

struct ClipBadge: View {
    let info: ClipPresentation
    let side: CGFloat

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: side * 0.29, style: .continuous)
        Image(systemName: info.icon)
            .font(.system(size: side * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(LinearGradient(colors: info.gradient, startPoint: .topLeading, endPoint: .bottomTrailing), in: tile)
            .overlay(tile.strokeBorder(.white.opacity(0.2), lineWidth: 0.75))
            .accessibilityHidden(true)
    }
}
