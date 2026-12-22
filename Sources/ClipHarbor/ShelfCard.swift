import AppKit
import SwiftUI

struct ShelfCard: View {
    let library: Library
    let clip: Clip
    let selected: Bool
    let copied: Bool
    @Environment(\.harbor) private var palette

    var body: some View {
        let info = ClipPresentation(clip)
        let color = clip.kind == .color ? parseHex(clip.searchableText) : nil
        let fullBleed = clip.kind.isVisual || color != nil
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let ink = palette.dark ? Color.white : .black
        let caption = fullBleed ? Color.white.opacity(0.84) : palette.secondary
        VStack(alignment: .leading, spacing: 9) {
            if fullBleed {
                Spacer(minLength: 0)
                if info.title != "Copied image" {
                    Text(color == nil ? info.title : clip.searchableText)
                        .font(.system(size: color == nil ? 13.5 : 15, weight: .semibold,
                                      design: color == nil ? .default : .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                }
            } else {
                content(info)
            }
            HStack(spacing: 6) {
                if copied {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(fullBleed ? .white : palette.accent)
                } else {
                    ShelfSourceIcon(clip: clip)
                    TimelineView(.everyMinute) { context in
                        let age = context.date.timeIntervalSince(clip.lastCopied)
                        Text(age < 60 ? "Just now" : clip.lastCopied.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                    }
                }
                Spacer(minLength: 0)
                if clip.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 11)).accessibilityLabel("Pinned")
                }
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(caption)
            .lineLimit(1)
            .frame(height: 18)
        }
        .font(.system(size: 14, weight: .medium))
        .multilineTextAlignment(.leading)
        .foregroundStyle(fullBleed ? Color.white : ink.opacity(0.94))
        .padding(.horizontal, 13).padding(.top, 13).padding(.bottom, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background {
            if let color {
                Color(nsColor: color)
            } else if clip.kind.isVisual {
                ClipThumbnail(library: library, clip: clip, size: 480, fill: true)
            } else {
                wash(info)
            }
            if fullBleed {
                LinearGradient(stops: [.init(color: .clear, location: 0.36),
                                       .init(color: .black.opacity(0.57), location: 0.79),
                                       .init(color: .black.opacity(0.84), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .background(palette.dark ? palette.well : palette.surface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(selected ? palette.accent : ink.opacity(0.1), lineWidth: selected ? 2 : 0.75))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityHint("\(info.label) · \(library.preferences.shelfClick) on click")
        .help("\(info.label) · \(clip.sourceName ?? "Clip Harbor")\n\(clip.title)\n\(library.preferences.shelfClick) on click · Drag to another app")
    }

    private func wash(_ info: ClipPresentation) -> some View {
        let tint = info.gradient[0]
        let strength = clip.kind == .text && !info.isPath ? 0.035 : 0.13
        return LinearGradient(colors: [tint.opacity(strength), tint.opacity(strength * 0.1)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder
    private func content(_ info: ClipPresentation) -> some View {
        if info.isPath || [.link, .file, .audio, .video].contains(clip.kind) {
            Image(systemName: info.icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(palette.dark ? info.gradient[0] : info.gradient[1])
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title).lineLimit(2).truncationMode(.middle)
                if !info.subtitle.isEmpty {
                    Text(info.subtitle).font(.system(size: 12)).foregroundStyle(palette.secondary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
        } else {
            let excerpt = String(clip.searchableText.prefix(350)).trimmingCharacters(in: .whitespacesAndNewlines)
            let code = clip.kind == .code
            let single = !excerpt.contains(where: \.isWhitespace)
            Text(excerpt.isEmpty ? info.title : excerpt)
                .font(.system(size: code ? 12.5 : 14, weight: code ? .regular : .medium,
                              design: code ? .monospaced : .default))
                .lineSpacing(1.5)
                .lineLimit(code ? 5 : 4)
                .minimumScaleFactor(single ? 0.88 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: code ? .topLeading : .bottomLeading)
        }
    }
}

private struct ShelfSourceIcon: View {
    let clip: Clip
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    private var icon: NSImage? {
        guard let bundle = clip.sourceBundle else { return nil }
        if let cached = Self.icons.object(forKey: bundle as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        Self.icons.setObject(image, forKey: bundle as NSString)
        return image
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: clip.kind == .screenshot ? "camera.viewfinder" : "paperclip")
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(clip.sourceName ?? "Clip Harbor")
    }
}
