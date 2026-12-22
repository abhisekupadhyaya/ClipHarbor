import AppKit
import SwiftUI

enum ShelfLayout {
    static let inset: CGFloat = 18
    static let spacing: CGFloat = 12
    static let cardHeight: CGFloat = 140
    static let height: CGFloat = 16 + 32 + 14 + 34 + 38 + cardHeight + inset

    static func frame(in screen: CGRect, count: Int, position: Double) -> CGRect {
        let available = screen.insetBy(dx: 10, dy: 0)
        let columns = CGFloat(min(4, max(2, count)))
        let width = min(available.width, 2 * inset + columns * 187 + (columns - 1) * spacing)
        let x = available.minX + CGFloat(min(1, max(0, position))) * (available.width - width)
        return CGRect(x: x.rounded(), y: available.maxY - height, width: width, height: height)
    }

    static func columns(in width: CGFloat) -> Int {
        min(4, max(1, Int((width + spacing) / 166)))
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
        let results = session.results
        let clips = results.clips
        let panel = UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24)
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * ShelfLayout.inset
            let columns = ShelfLayout.columns(in: width)
            VStack(spacing: 0) {
                header(compact: width < 435).frame(height: 32).padding(.top, 16)
                if session.previewing, let clip = library.clip(session.selected) {
                    preview(clip).frame(height: 34 + 38 + ShelfLayout.cardHeight).padding(.top, 14)
                } else {
                    filters(results).frame(height: 34).padding(.top, 14)
                    if clips.isEmpty {
                        emptyShelf.frame(height: 38 + ShelfLayout.cardHeight)
                    } else {
                        position(clips, columns: columns).frame(height: 38)
                        strip(clips, width: width, columns: columns)
                            .frame(width: width, height: ShelfLayout.cardHeight)
                            .id(StripID(filter: session.filter, query: session.query))
                    }
                }
            }
            .frame(width: width)
            .padding(.horizontal, ShelfLayout.inset)
        }
        .background(palette.canvas)
        .clipShape(panel)
        .overlay(panel.strokeBorder(.primary.opacity(0.12), lineWidth: 0.75))
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared || reduceMotion ? 0 : -8)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { appeared = true }
        }
        .onChange(of: results.filters) { _, filters in
            if !filters.contains(session.filter) { session.filter = .all }
        }
        .onChange(of: clips.map(\.id)) { _, ids in
            if let selected = session.selected, !ids.contains(selected),
               !session.previewing || library.clip(selected) == nil {
                session.selected = nil
                session.previewing = false
            }
            if let hovered = session.hovered, !ids.contains(hovered) { session.hovered = nil }
        }
    }

    private struct StripID: Hashable {
        let filter: ShelfFilter
        let query: String
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: 8) {
            if session.previewing {
                action("chevron.left", "Back to Shelf") { session.previewing = false }
                Text("Preview").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
            } else {
                search
                action("square.and.pencil", "Quick Note") { app.openLibrary(action: .note) }
                if !compact {
                    action("text.viewfinder", "Capture Text from Image") { app.openLibrary(action: .captureText) }
                    action("eyedropper", "Pick a Color") {
                        app.closeShelf()
                        library.pickColor()
                    }
                }
            }
            action("arrow.up.right", "Open Library") {
                app.openLibrary(selecting: session.previewing ? session.selected : nil)
            }
            action("xmark", "Close Shelf") { app.closeShelf() }
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            if session.searching {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.accent)
                ShelfSearchField(session: session)
            } else {
                Button(action: app.focusShelfSearch) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                        Text(session.query.isEmpty ? "Search clipboard" : session.query)
                            .foregroundStyle(session.query.isEmpty ? palette.secondary : Color.primary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Search clipboard (⌘F)")
            }
            if !session.query.isEmpty {
                HarborIconButton(symbol: "xmark.circle.fill", title: "Clear search") { session.query = "" }
            }
        }
        .font(.system(size: 16))
        .padding(.leading, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func action(_ icon: String, _ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Group {
                if icon == "text.viewfinder" {
                    Image(systemName: "viewfinder")
                        .overlay(Image(systemName: "text.alignleft").font(.system(size: 7, weight: .bold)))
                } else {
                    Image(systemName: icon)
                }
            }
            .font(.system(size: 14, weight: .medium))
            .frame(width: 32, height: 32)
        }
        .buttonStyle(ShelfControlStyle())
        .help(title)
        .accessibilityLabel(title)
    }

    private func filters(_ results: ShelfResults) -> some View {
        let choices = Array(results.filters.dropFirst(2))
        let categories = choices.filter { ShelfFilter.categories.contains($0) }
        let collections = library.collections.map { ShelfFilter.collection($0.id) }
        return HStack(spacing: 7) {
            pill(.pinned, results)
            pill(.all, results).fixedSize()
            if !choices.isEmpty {
                ViewThatFits(in: .horizontal) {
                    if choices.count <= 10 {
                        HStack(spacing: 7) {
                            ForEach(choices, id: \.self) { pill($0, results) }
                        }.fixedSize()
                    }
                    if !collections.isEmpty {
                        HStack(spacing: 7) {
                            ForEach(categories, id: \.self) { pill($0, results) }
                            filterMenu("Collections", filters: collections, results: results)
                        }.fixedSize()
                    }
                    filterMenu("Filters", filters: choices, results: results)
                }
            }
            action("plus", "New Collection") { app.openLibrary(action: .newCollection) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choose(_ filter: ShelfFilter) {
        session.searching = false
        session.filter = filter
    }

    private func pill(_ filter: ShelfFilter, _ results: ShelfResults) -> some View {
        let active = filter == session.filter
        let title = filter.title(in: library.collections)
        let count = results.counts[filter] ?? 0
        return Button { choose(filter) } label: {
            if filter == .pinned {
                Image(systemName: "pin.fill").frame(width: 34, height: 34)
            } else {
                HStack(spacing: 7) {
                    Text(title).lineLimit(1).frame(maxWidth: 175)
                    if filter != .all {
                        Text("\(count)").font(.system(size: 11, weight: .medium))
                            .monospacedDigit().opacity(0.65)
                    }
                }
                .padding(.horizontal, 14).frame(height: 34)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .buttonStyle(ShelfControlStyle(active: active))
        .accessibilityLabel("\(title), \(count) clips")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help("\(title) · \(count)")
    }

    private func filterMenu(_ title: String, filters: [ShelfFilter], results: ShelfResults) -> some View {
        let active = filters.contains(session.filter)
        return Menu {
            ForEach(filters, id: \.self) { filter in
                let label = "\(filter.title(in: library.collections)) (\(results.counts[filter] ?? 0))"
                Button { choose(filter) } label: {
                    if filter == session.filter { Label(label, systemImage: "checkmark") }
                    else { Text(label) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(active ? session.filter.title(in: library.collections) : title).lineLimit(1).frame(maxWidth: 108)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).frame(height: 34)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ShelfControlStyle(active: active))
        .fixedSize()
    }

    private func position(_ clips: [Clip], columns: Int) -> some View {
        let start = clips.firstIndex { $0.id == session.firstVisible } ?? 0
        let end = min(clips.count, start + columns)
        let dates = clips[start..<end].map(\.lastCopied)
        return HStack(spacing: 0) {
            Text(dateLabel(dates)).lineLimit(1)
            Spacer(minLength: 4)
            if clips.count > columns {
                Text("\(start + 1)–\(end) of \(clips.count)").monospacedDigit().padding(.trailing, 5)
                HarborIconButton(symbol: "chevron.left", title: "Previous clips") {
                    scroll(to: clips[max(0, start - columns)].id)
                }.disabled(start == 0)
                HarborIconButton(symbol: "chevron.right", title: "More clips") {
                    scroll(to: clips[min(clips.count - columns, start + columns)].id)
                }.disabled(end == clips.count)
            }
        }
        .padding(.leading, 3)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(palette.secondary)
    }

    private func dateLabel(_ dates: [Date]) -> String {
        guard let start = dates.min(), let end = dates.max() else { return "" }
        let calendar = Calendar.current
        let short = Date.FormatStyle().month(.abbreviated).day()
        if !calendar.isDate(start, inSameDayAs: end) {
            return "\(start.formatted(short)) – \(end.formatted(short))"
        }
        if calendar.isDateInToday(start) { return "Today, \(start.formatted(short))" }
        if calendar.isDateInYesterday(start) { return "Yesterday, \(start.formatted(short))" }
        return start.formatted(short.weekday(.abbreviated))
    }

    private func scroll(to id: UUID) {
        session.searching = false
        session.hovered = nil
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
                            Button("Preview") {
                                session.searching = false
                                session.selected = clip.id
                                session.previewing = true
                            }
                            Button("Paste") { app.useFromShelf(clip, paste: true) }
                            Button("Copy") { app.useFromShelf(clip, paste: false) }
                            Divider()
                            Button(clip.pinned ? "Unpin" : "Pin") { library.update(clip.id) { $0.pinned.toggle() } }
                            Menu("Collections") {
                                ForEach(library.collections) { collection in
                                    let member = clip.collections.contains(collection.id)
                                    Button(member ? "Remove from \(collection.name)" : "Add to \(collection.name)") {
                                        library.move([clip.id], into: collection.id, add: !member)
                                    }
                                }
                            }.disabled(library.collections.isEmpty)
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
        let filtered = session.filter != .all || !session.query.isEmpty
        return VStack(spacing: 8) {
            Image(systemName: filtered ? "magnifyingglass" : "square.on.square")
                .font(.title2).foregroundStyle(palette.secondary)
            if filtered {
                Text(session.query.isEmpty ? "No clips here yet" : "No matching clips").font(.headline)
                Button("Show All Clips") { session.reset() }.buttonStyle(HarborButtonStyle())
            } else {
                Text("No clips yet").font(.headline)
                Text(library.preferences.paused ? "Capture is paused." :
                     (library.preferences.automatic ? "Copy something to see it here." : "Use Capture Clipboard in the menu bar."))
                    .font(.callout).foregroundStyle(palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func preview(_ clip: Clip) -> some View {
        let info = ClipPresentation(clip)
        let text = clip.searchableText.isEmpty ? clip.ocr : clip.searchableText
        return HStack(spacing: 12) {
            if clip.kind.isVisual || clip.kind == .color {
                ClipThumbnail(library: library, clip: clip, size: 320)
                    .frame(maxWidth: 210, maxHeight: .infinity)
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

// A nonactivating panel needs to assign its field editor without activating the app.
private struct ShelfSearchField: NSViewRepresentable {
    let session: ShelfSession

    final class Field: NSTextField, NSTextFieldDelegate {
        weak var session: ShelfSession?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, self.session?.searching == true else { return }
                window.makeFirstResponder(self)
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            session?.query = stringValue
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.session = session
        field.delegate = field
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 16)
        field.usesSingleLineMode = true
        field.placeholderString = "Search clipboard"
        field.setAccessibilityLabel("Search clipboard")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if field.stringValue != session.query { field.stringValue = session.query }
    }
}

private struct ShelfControlStyle: ButtonStyle {
    @Environment(\.harbor) private var palette
    @State private var hovered = false
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = palette.dark ? Color.white : Color.black
        let fill = palette.dark ? 0.12 : 0.055
        configuration.label
            .foregroundStyle(active ? palette.canvas : ink.opacity(0.86))
            .background(active ? ink : ink.opacity(hovered ? fill + 0.07 : fill), in: Capsule())
            .overlay(Capsule().strokeBorder(ink.opacity(0.08), lineWidth: 1))
            .clipShape(Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.72 : 1)
            .onHover { hovered = $0 }
    }
}
