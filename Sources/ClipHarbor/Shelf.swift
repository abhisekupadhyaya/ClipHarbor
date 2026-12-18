import AppKit
import SwiftUI

enum ShelfLayout {
    static let inset: CGFloat = 14
    static let spacing: CGFloat = 10
    static let cardHeight: CGFloat = 114
    static let headerHeight: CGFloat = 52

    static func frame(in screen: CGRect, count: Int, position: Double) -> CGRect {
        let available = screen.insetBy(dx: 10, dy: 0)
        let columns = CGFloat(min(4, max(2, count)))
        let width = min(available.width, 2 * inset + columns * 180 + (columns - 1) * spacing)
        let height = headerHeight + cardHeight + inset
        let x = available.minX + CGFloat(min(1, max(0, position))) * (available.width - width)
        return CGRect(x: x.rounded(), y: available.maxY - height - 10, width: width, height: height)
    }

    static func columns(in width: CGFloat, count: Int) -> Int {
        min(max(1, count), max(1, Int((width + spacing) / 160)))
    }
}

@MainActor
final class ShelfSession: ObservableObject {
    @Published var selected: UUID?
    @Published var previewing = false
    @Published var firstVisible: UUID?
    @Published var hovered: UUID?

    func reset() {
        selected = nil
        previewing = false
        firstVisible = nil
        hovered = nil
    }

    func clips(in library: Library) -> [Clip] {
        let pinned = Array(library.clips.lazy.filter(\.pinned).prefix(30))
        return pinned + Array(library.clips.lazy.filter { !$0.pinned }.prefix(30 - pinned.count))
    }

    func current(in library: Library) -> Clip? {
        if !previewing, let clip = library.clip(hovered) { return clip }
        if let selected { return library.clip(selected) }
        if let clip = library.clip(firstVisible) { return clip }
        return clips(in: library).first
    }

    func move(_ direction: Int, in library: Library) {
        let clips = clips(in: library)
        guard !clips.isEmpty else { return }
        let anchor = previewing ? selected : hovered ?? selected ?? firstVisible
        hovered = nil
        let index = clips.firstIndex { $0.id == anchor } ?? 0
        selected = clips[min(max(0, index + direction), clips.count - 1)].id
    }

    func togglePreview(in library: Library) {
        guard let clip = current(in: library) else { return }
        selected = clip.id
        hovered = nil
        previewing.toggle()
    }
}

struct ShelfView: View {
    @ObservedObject var app: AppCoordinator
    @ObservedObject var library: Library
    @ObservedObject var session: ShelfSession
    @Environment(\.harbor) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        let clips = session.clips(in: library)
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * ShelfLayout.inset
            let columns = ShelfLayout.columns(in: width, count: clips.count)
            VStack(spacing: 0) {
                header(clips, columns: columns, compact: width < 380)
                    .frame(height: ShelfLayout.headerHeight)
                Group {
                    if session.previewing, let clip = library.clip(session.selected) {
                        preview(clip)
                    } else if clips.isEmpty {
                        emptyShelf
                    } else {
                        strip(clips, width: width, columns: columns)
                    }
                }
                .frame(width: width, height: ShelfLayout.cardHeight)
            }
            .padding(.horizontal, ShelfLayout.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .modifier(HarborPanel())
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared || reduceMotion ? 1 : 0.97, anchor: .top)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { appeared = true }
        }
        .onChange(of: clips.map(\.id)) { _, ids in
            if let selected = session.selected, library.clip(selected) == nil {
                session.reset()
            } else if !session.previewing, let selected = session.selected, !ids.contains(selected) {
                session.selected = nil
            }
        }
    }

    private func header(_ clips: [Clip], columns: Int, compact: Bool) -> some View {
        HStack(spacing: 7) {
            if session.previewing {
                HarborIconButton(symbol: "chevron.left", title: "Back to Shelf") { session.previewing = false }
                Text("Preview")
            } else {
                HarborMark().frame(width: 26, height: 26)
                Text("Clip Harbor")
            }
            Spacer(minLength: 0)
            if clips.count > columns && !session.previewing {
                let start = clips.firstIndex { $0.id == session.firstVisible } ?? 0
                HStack(spacing: 0) {
                    HarborIconButton(symbol: "chevron.left", title: "Previous clips") {
                        scroll(to: clips[max(0, start - columns)].id)
                    }.disabled(start == 0)
                    HarborIconButton(symbol: "chevron.right", title: "More clips") {
                        scroll(to: clips[min(clips.count - columns, start + columns)].id)
                    }.disabled(start + columns >= clips.count)
                }
            }
            HarborIconButton(symbol: "magnifyingglass", title: "Search in Quick Paste") { app.toggleQuick() }
            if compact {
                HarborIconButton(symbol: "books.vertical", title: "Open Library", action: openLibrary)
            } else {
                Button(action: openLibrary) { Label("Library", systemImage: "books.vertical") }
                    .buttonStyle(HarborButtonStyle())
            }
            HarborIconButton(symbol: "xmark", title: "Close Shelf (Esc)") { app.closeShelf() }
        }
        .font(.system(size: 16, weight: .bold))
        .lineLimit(1)
    }

    private func openLibrary() {
        app.openLibrary(selecting: session.previewing ? session.selected : nil)
    }

    private func scroll(to id: UUID) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            session.firstVisible = id
        }
        session.selected = id
    }

    private func strip(_ clips: [Clip], width: CGFloat, columns: Int) -> some View {
        let gap = ShelfLayout.spacing
        let cardWidth = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: gap) {
                    ForEach(clips) { clip in
                        Button { app.activateShelfClip(clip) } label: {
                            ShelfCard(library: library, clip: clip,
                                      selected: (session.hovered ?? session.selected) == clip.id,
                                      copied: app.copiedClip == clip.id)
                                .frame(width: cardWidth, height: ShelfLayout.cardHeight)
                        }
                        .buttonStyle(.plain)
                        .id(clip.id)
                        .onHover { inside in
                            if inside { session.hovered = clip.id }
                            else if session.hovered == clip.id { session.hovered = nil }
                        }
                        .onDrag { dragProvider(clip, library: library) }
                        .contextMenu {
                            Button("Preview") { session.selected = clip.id; session.previewing = true }
                            Button("Paste") { app.useFromShelf(clip, paste: true) }
                            Button("Copy") { app.useFromShelf(clip, paste: false) }
                            Divider()
                            Button(clip.pinned ? "Unpin" : "Pin") { library.update(clip.id) { $0.pinned.toggle() } }
                            Button("Open in Library") { app.openLibrary(selecting: clip.id) }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.never)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $session.firstVisible, anchor: .leading)
            .onChange(of: session.firstVisible) { _, id in
                guard let start = clips.firstIndex(where: { $0.id == id }) else { return }
                let visible = clips.dropFirst(start).prefix(columns)
                if let selected = session.selected, !visible.contains(where: { $0.id == selected }) {
                    session.selected = nil
                }
                if let hovered = session.hovered, !visible.contains(where: { $0.id == hovered }) {
                    session.hovered = nil
                }
            }
            .onChange(of: session.selected, initial: true) { _, id in
                if let id {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { proxy.scrollTo(id) }
                }
            }
        }
    }

    private var emptyShelf: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.on.square").font(.title2).foregroundStyle(palette.accent)
            Text("No clips yet").font(.headline)
            Text(library.preferences.paused ? "Capture is paused." :
                 (library.preferences.automatic ? "Copy something to see it here." : "Use Capture Clipboard in the menu bar."))
                .font(.callout).foregroundStyle(palette.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func preview(_ clip: Clip) -> some View {
        let info = ClipPresentation(clip)
        let text = clip.searchableText.isEmpty ? clip.ocr : clip.searchableText
        return HStack(spacing: 12) {
            if clip.kind.isVisual || clip.kind == .color {
                ClipThumbnail(library: library, clip: clip, size: 320)
                    .frame(maxWidth: 150, maxHeight: .infinity)
                    .onDrag { dragProvider(clip, library: library) }
            }
            VStack(alignment: .leading, spacing: 7) {
                Label(info.label, systemImage: info.icon)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.accent)
                    .onDrag { dragProvider(clip, library: library) }
                ScrollView {
                    Text(text.isEmpty ? info.title : text)
                        .font(clip.kind == .code ? .system(.body, design: .monospaced) : .body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.id(clip.id)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 8) {
                Button("Paste") { app.useFromShelf(clip, paste: true) }.buttonStyle(HarborButtonStyle(prominent: true))
                Button(app.copiedClip == clip.id ? "Copied" : "Copy") { app.useFromShelf(clip, paste: false) }
                    .buttonStyle(HarborButtonStyle())
            }
        }
        .padding(12)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.line))
    }
}

private struct ShelfCard: View {
    let library: Library
    let clip: Clip
    let selected: Bool
    let copied: Bool
    @Environment(\.harbor) private var palette

    var body: some View {
        let info = ClipPresentation(clip)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ClipBadge(info: info, side: 21)
                Text(info.label).font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
                if copied {
                    Label("Copied", systemImage: "checkmark").font(.caption).foregroundStyle(palette.accent)
                } else if clip.pinned {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(palette.accent)
                        .accessibilityLabel("Pinned")
                }
            }
            content(info)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Text(clip.sourceName ?? (clip.kind == .screenshot ? "Screenshot" : "Clip Harbor"))
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                ClipAge(date: clip.lastCopied)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(palette.secondary).lineLimit(1)
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .background(selected ? palette.selection : palette.surface, in: shape)
        .overlay(shape.strokeBorder(selected ? palette.accent : palette.line, lineWidth: selected ? 1.5 : 1))
        .contentShape(shape)
        .help("\(clip.title)\n\(library.preferences.shelfClick) on click · Drag to another app")
    }

    @ViewBuilder
    private func content(_ info: ClipPresentation) -> some View {
        if clip.kind.isVisual {
            ClipThumbnail(library: library, clip: clip, size: 320, fill: true)
        } else if clip.kind == .color, let color = parseHex(clip.searchableText) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: color)).frame(width: 38, height: 35)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.16)))
                Text(clip.searchableText).font(.system(size: 13, weight: .medium, design: .monospaced)).lineLimit(1)
            }
        } else if !info.subtitle.isEmpty || info.isPath || clip.kind == .link {
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if !info.subtitle.isEmpty {
                    Text(info.subtitle).font(.system(size: 11)).foregroundStyle(palette.secondary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
        } else {
            let excerpt = String(clip.searchableText.prefix(250)).trimmingCharacters(in: .whitespacesAndNewlines)
            let styled = clip.kind == .code
            Text(excerpt.isEmpty || clip.kind == .file || clip.kind == .audio || clip.kind == .video ? info.title : excerpt)
                .font(.system(size: styled ? 12 : 13, weight: .medium, design: styled ? .monospaced : .default))
                .lineLimit(3).multilineTextAlignment(.leading)
        }
    }
}
