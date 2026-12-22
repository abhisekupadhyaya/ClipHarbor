import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipThumbnail: View {
    let library: Library
    let clip: Clip
    let size: Int
    var fill = false
    @State private var image: NSImage?
    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.size
            ZStack {
                if let image {
                    Image(nsImage: image).resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                        .frame(width: bounds.width, height: bounds.height)
                } else if clip.kind == .color, let color = parseHex(clip.searchableText) {
                    Color(nsColor: color)
                } else {
                    ClipBadge(info: ClipPresentation(clip), side: min(48, bounds.width, bounds.height))
                }
            }
            .frame(width: bounds.width, height: bounds.height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .task(id: clip.id) {
            image = nil
            if clip.kind.isVisual {
                let thumbnail = await library.thumbnail(for: clip, size: size)
                if !Task.isCancelled { image = thumbnail }
            }
        }
        .accessibilityHidden(true)
    }
}

func parseHex(_ text: String) -> NSColor? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard value.hasPrefix("#") else { return nil }
    value.removeFirst()
    if value.count == 3 { value = value.map { "\($0)\($0)" }.joined() }
    guard value.count == 6, let number = UInt32(value, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((number >> 16) & 255) / 255, green: CGFloat((number >> 8) & 255) / 255,
                   blue: CGFloat(number & 255) / 255, alpha: 1)
}

@MainActor
func dragProvider(_ clip: Clip, library: Library) -> NSItemProvider {
    guard let payload = library.payload(for: clip) else { return NSItemProvider() }
    if let file = payload.fileURLs.first, FileManager.default.fileExists(atPath: file.path) {
        return NSItemProvider(contentsOf: file) ?? NSItemProvider(object: file as NSURL)
    }
    let provider = NSItemProvider()
    let parts = payload.items.first ?? []
    for part in parts where part.type != NSPasteboard.PasteboardType.fileURL.rawValue {
        let identifier = part.type
        let data = part.data
        provider.registerDataRepresentation(forTypeIdentifier: identifier, visibility: .all) { callback in
            callback(data, nil)
            return nil
        }
    }
    return provider
}

struct ClipRow: View {
    let library: Library
    let clip: Clip
    @Environment(\.harbor) private var palette

    var body: some View {
        let info = ClipPresentation(clip)
        HStack(spacing: 11) {
            ClipThumbnail(library: library, clip: clip, size: 128, fill: true).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .truncationMode(info.isPath || clip.kind == .file ? .middle : .tail)
                Text(clip.sourceName.map { "\(info.label) · \($0)" } ?? info.label)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if clip.pinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(palette.accent).accessibilityLabel("Pinned")
            }
            ClipAge(date: clip.lastCopied).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct QuickView: View {
    let app: AppCoordinator
    @ObservedObject var library: Library
    @ObservedObject var session: QuickSession
    @FocusState private var searchFocused: Bool
    @Environment(\.harbor) private var palette
    @State private var hovered: UUID?

    var body: some View {
        let results = app.quickResults
        let active = results.first { $0.id == session.selected } ?? results.first
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(palette.accent)
                ZStack(alignment: .leading) {
                    if session.query.isEmpty {
                        Text("Search clipboard").foregroundStyle(palette.secondary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    TextField("", text: $session.query)
                        .textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("Search clipboard")
                }
                .font(.system(size: 19, weight: .medium))
                if !session.query.isEmpty {
                    HarborIconButton(symbol: "xmark.circle.fill", title: "Clear search") {
                        session.query = ""
                        searchFocused = true
                    }
                }
                HarborIconButton(symbol: "books.vertical", title: "Open Library") { app.openLibrary() }
            }
            .padding(.leading, 20).padding(.trailing, 14).frame(height: 60)
            palette.line.frame(height: 1)
            Group {
                if session.preview, let clip = active {
                    ScrollView { ClipPreview(library: library, clip: clip).padding(18) }.id(clip.id)
                } else if results.isEmpty {
                    ContentUnavailableView(session.query.isEmpty ? "No clips yet" : "No matching clips",
                                           systemImage: "tray",
                                           description: Text(session.query.isEmpty ? "Your saved clips will appear here." : "Try a different search."))
                } else {
                    ScrollViewReader { scroll in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(results) { clip in
                                    Button { app.pasteFromQuick(clip) } label: {
                                        ClipRow(library: library, clip: clip)
                                            .padding(.horizontal, 12).frame(height: 53)
                                            .background(active?.id == clip.id ? palette.selection :
                                                (hovered == clip.id ? palette.well : .clear),
                                                in: RoundedRectangle(cornerRadius: 11))
                                    }
                                    .buttonStyle(.plain)
                                    .id(clip.id)
                                    .onHover { inside in
                                        if inside { hovered = clip.id }
                                        else if hovered == clip.id { hovered = nil }
                                    }
                                    .contextMenu {
                                        Button("Copy") { app.copyFromQuick(clip) }
                                        Button("Copy as Plain Text") { app.copyFromQuick(clip, plain: true) }
                                        Button("Open in Library") { app.openLibrary(selecting: clip.id) }
                                    }
                                }
                            }.padding(8)
                        }
                        .onChange(of: active?.id, initial: true) { _, id in if let id { scroll.scrollTo(id) } }
                        .onChange(of: session.query) { _, _ in if let id = results.first?.id { scroll.scrollTo(id, anchor: .top) } }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            palette.line.frame(height: 1)
            HStack(spacing: 14) {
                key("↑ ↓", "Navigate")
                key("↵", "Paste")
                key("⌘↵", "Copy")
                key("⇧↵", "Plain text")
                Spacer()
                Button {
                    session.selected = active?.id
                    session.preview.toggle()
                    searchFocused = true
                } label: { key("⌘P", session.preview ? "Results" : "Preview") }
                .buttonStyle(.plain).disabled(active == nil)
            }
            .padding(.horizontal, 16).frame(height: 45)
        }
        .modifier(HarborPanel())
        .onAppear { searchFocused = true }
        .onChange(of: results.map(\.id)) { _, ids in
            if let selected = session.selected, !ids.contains(selected) {
                session.preview = false
                session.selected = nil
            }
        }
    }

    private func key(_ shortcut: String, _ action: String) -> some View {
        HStack(spacing: 5) {
            Text(shortcut).fontWeight(.medium).padding(.horizontal, 5).frame(height: 20)
                .background(palette.well, in: RoundedRectangle(cornerRadius: 5))
            Text(action).foregroundStyle(palette.secondary)
        }.font(.system(size: 11.5)).fixedSize()
    }
}

struct ClipPreview: View {
    @Environment(\.harbor) private var palette
    @ObservedObject var library: Library
    let clip: Clip

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if clip.kind.isVisual || clip.kind == .color {
                ClipThumbnail(library: library, clip: clip, size: 1200)
                    .frame(maxWidth: .infinity).frame(height: 210)
            }
            if !clip.searchableText.isEmpty {
                Text(clip.searchableText).font(clip.kind == .code ? .system(.body, design: .monospaced) : .body)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading)
                    .lineSpacing(4).padding(16)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.line))
            } else if !clip.kind.isVisual && clip.kind != .color {
                Label(clip.title, systemImage: clip.kind.icon).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !clip.ocr.isEmpty {
                Text("Recognized Text").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(clip.ocr).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private enum LibraryFilter: Hashable {
    case history, pinned, collection(UUID)
}

struct LibraryView: View {
    @Environment(\.harbor) private var palette
    @State private var hoveredFilter: LibraryFilter?
    @ObservedObject var app: AppCoordinator
    @ObservedObject var library: Library
    @State private var filter: LibraryFilter? = .history
    @State private var selection: Set<UUID> = []
    @State private var query = ""
    @State private var kind: ClipKind?
    @State private var source: String?
    @State private var collectionDialog = false
    @State private var collectionText = ""
    @State private var editingCollection: UUID?
    @State private var deleteCollection: ClipCollection?
    @State private var shortcutClip: Clip?
    @State private var shortcutText = ""
    @State private var reminderClip: Clip?
    @State private var reminderDate = Date().addingTimeInterval(3600)
    @State private var note = false
    @State private var textCapture = false
    @State private var draft = ""
    @State private var dropboxClip: Clip?
    @State private var dropboxBusy = false

    private var collectionID: UUID? {
        if case let .collection(id) = filter { return id }
        return nil
    }

    private var displayed: [Clip] {
        library.results(query: query, kind: kind, source: source, collection: collectionID, pinned: filter == .pinned)
    }
    private var selectedClips: [Clip] { displayed.filter { selection.contains($0.id) } }

    var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 186, idealWidth: 202, maxWidth: 245)
            history.frame(minWidth: 318, idealWidth: 405)
            detail.frame(minWidth: 290, idealWidth: 445, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.canvas)
        .onAppear {
            if selection.isEmpty, app.requestedClip == nil, let first = displayed.first { selection = [first.id] }
        }
        .onReceive(app.$requestedClip) { id in
            if let id {
                filter = .history
                query = ""
                kind = nil
                source = nil
                selection = [id]
            }
        }
        .onChange(of: app.libraryAction, initial: true) { _, action in
            guard let action else { return }
            app.libraryAction = nil
            switch action {
            case .note: draft = ""; note = true
            case .captureText: textCapture = true
            case .newCollection: newCollection()
            }
        }
        .onChange(of: displayed.map(\.id)) { _, ids in selection.formIntersection(ids) }
        .alert(editingCollection == nil ? "New Collection" : "Rename Collection", isPresented: $collectionDialog) {
            TextField("Collection name", text: $collectionText)
            Button("Save") { library.saveCollection(collectionText, editing: editingCollection) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete Collection?", isPresented: present($deleteCollection)) {
            Button("Delete", role: .destructive) {
                if let collection = deleteCollection {
                    library.delete([collection.id])
                    if filter == .collection(collection.id) { filter = .history }
                }
            }
            Button("Cancel", role: .cancel) { deleteCollection = nil }
        } message: { Text("Its clips stay in your history.") }
        .alert("Snippet Shortcut", isPresented: present($shortcutClip)) {
            TextField(";welcome", text: $shortcutText)
            Button("Save") { if let clip = shortcutClip { library.setShortcut(shortcutText, for: clip) } }
            Button("Cancel", role: .cancel) { shortcutClip = nil }
        } message: { Text("Type the shortcut followed by Tab. Leave the field empty to remove it.") }
        .alert("Upload to Dropbox?", isPresented: present($dropboxClip)) {
            Button("Upload and Copy Link") {
                if let clip = dropboxClip { upload(clip) }
                dropboxClip = nil
            }
            Button("Cancel", role: .cancel) { dropboxClip = nil }
        } message: { Text("The selected file is uploaded to Dropbox and a view link is copied to your clipboard.") }
        .sheet(item: $reminderClip) { clip in
            VStack(alignment: .leading, spacing: 16) {
                Text("Clip Reminder").font(.title2.bold())
                Text(clip.title).lineLimit(2)
                DatePicker("Remind me on", selection: $reminderDate, in: Date()...)
                HStack {
                    Button("In 1 Hour") { saveReminder(.init(mode: .date, date: .now.addingTimeInterval(3600)), clip: clip) }
                    if clip.sourceBundle != nil {
                        Button("When I Open the Source App") { saveReminder(.init(mode: .sourceApp, date: nil), clip: clip) }
                    }
                }
                HStack {
                    if clip.reminder != nil { Button("Remove Reminder", role: .destructive) { saveReminder(nil, clip: clip) } }
                    Spacer()
                    Button("Cancel", role: .cancel) { reminderClip = nil }
                    Button("Save") { saveReminder(.init(mode: .date, date: reminderDate), clip: clip) }.keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 460).background(palette.canvas)
        }
        .sheet(isPresented: $note) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Quick Note").font(.title2.bold())
                TextEditor(text: $draft).font(.body).frame(minHeight: 150).scrollContentBackground(.hidden)
                    .padding(10).background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.line))
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { note = false }
                    Button("Save Clip") { library.saveText(draft); note = false }
                        .keyboardShortcut(.defaultAction).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(22).frame(width: 480).background(palette.canvas)
        }
        .fileImporter(isPresented: $textCapture, allowedContentTypes: [.image]) { result in
            Task {
                do {
                    let url = try result.get()
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= library.captureByteLimit else {
                        library.notice = "The selected image exceeds your size limit."
                        return
                    }
                    let text = await ImageAnalysis.ocr(try Data(contentsOf: url))
                    guard !text.isEmpty else { library.notice = "No text was recognized."; return }
                    draft = text
                    note = true
                } catch { library.notice = "The selected image could not be opened." }
            }
        }
    }

    private var sectionTitle: String {
        if filter == .pinned { return "Pinned" }
        if let collectionID, let collection = library.collections.first(where: { $0.id == collectionID }) {
            return collection.name
        }
        return "History"
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                HarborMark().frame(width: 31, height: 31)
                Text("Clip Harbor").font(.system(size: 19, weight: .bold)).tracking(-0.6)
            }.padding(.leading, 7).padding(.top, 21).padding(.bottom, 27)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    navigationRow("History", icon: "clock", destination: .history)
                    navigationRow("Pinned", icon: "pin", destination: .pinned)
                    HStack {
                        Text("Collections").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
                        Spacer()
                        HarborIconButton(symbol: "plus", title: "New Collection", action: newCollection)
                    }.padding(.leading, 10).padding(.top, 15)
                    ForEach(library.collections) { collection in
                        navigationRow(collection.name, icon: "folder", destination: .collection(collection.id))
                            .contextMenu {
                                Button("Rename") {
                                    editingCollection = collection.id
                                    collectionText = collection.name
                                    collectionDialog = true
                                }
                                Button("Delete Collection…", role: .destructive) { deleteCollection = collection }
                            }
                    }
                    if library.collections.isEmpty {
                        Button("New Collection", action: newCollection)
                            .buttonStyle(.plain).foregroundStyle(palette.accent)
                            .padding(.leading, 10).padding(.vertical, 6)
                    }
                }
            }
            let paused = library.preferences.paused
            Button { library.preferences.paused.toggle() } label: {
                HStack(spacing: 9) {
                    Circle().fill(paused ? Color.orange : Color.green).frame(width: 7, height: 7)
                    Text(paused ? "Paused" : (library.preferences.automatic ? "Auto capture" : "Manual capture"))
                        .font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(paused ? "Resume Capture" : "Pause Capture")
            .accessibilityLabel(paused ? "Resume Capture" : "Pause Capture")
            Button { app.openSettings() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(palette.secondary)
                    Text("Settings").font(.system(size: 14))
                    Spacer()
                    Text("⌘,").foregroundStyle(palette.secondary)
                }.padding(.horizontal, 10).frame(height: 39).contentShape(Rectangle())
            }.buttonStyle(.plain).keyboardShortcut(",", modifiers: .command).padding(.top, 7)
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .background(palette.rail)
    }

    private func newCollection() {
        editingCollection = nil
        collectionText = ""
        collectionDialog = true
    }

    private func navigationRow(_ title: String, icon: String, destination: LibraryFilter) -> some View {
        let selected = filter == destination
        return Button { filter = destination } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                    .foregroundStyle(selected ? palette.accent : palette.secondary)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 14, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? palette.accent : Color.primary)
            .frame(height: 36).padding(.horizontal, 10)
            .background(selected ? palette.selection : (hoveredFilter == destination ? palette.well : .clear),
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { hoveredFilter = destination }
            else if hoveredFilter == destination { hoveredFilter = nil }
        }
    }

    private func filterLabel(_ text: String, symbol: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(active ? palette.accent : palette.secondary)
        .padding(.horizontal, 10).frame(height: 27)
        .background(active ? palette.selection : palette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(active ? palette.accent.opacity(0.5) : palette.line))
        .contentShape(Capsule())
    }

    private var history: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(sectionTitle).font(.system(size: 25, weight: .bold)).tracking(-0.75).lineLimit(1)
                Spacer()
                Menu {
                    Button("Quick Note") { draft = ""; note = true }
                    Button("Capture Text from Image…") { textCapture = true }
                    Button("Pick a Color…") { library.pickColor() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                        .frame(width: 29, height: 29).foregroundStyle(.white)
                        .background(Color(hex: 0x0874e8), in: Circle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Create clip").accessibilityLabel("Create clip")
            }.padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 15)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                TextField("Search clipboard", text: $query, prompt: Text("Search clipboard").foregroundColor(palette.secondary))
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 11).frame(height: 35)
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.line))
            .padding(.horizontal, 16)
            HStack(spacing: 8) {
                Menu {
                    Picker("Type", selection: $kind) {
                        Text("All Types").tag(nil as ClipKind?)
                        ForEach(ClipKind.allCases) { type in Text(type.rawValue).tag(Optional(type)) }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    filterLabel(kind?.rawValue ?? "All Types", symbol: "square.grid.2x2", active: kind != nil)
                }
                Menu {
                    Picker("Source app", selection: $source) {
                        Text("All Apps").tag(nil as String?)
                        ForEach(Set(library.clips.compactMap(\.sourceName)).sorted(), id: \.self) { name in
                            Text(name).tag(Optional(name))
                        }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    filterLabel(source ?? "All Apps", symbol: "app.dashed", active: source != nil)
                }
                Spacer(minLength: 0)
                if kind != nil || source != nil {
                    HarborIconButton(symbol: "xmark.circle", title: "Clear filters") { kind = nil; source = nil }
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .padding(.horizontal, 16).padding(.vertical, 10)
            palette.line.frame(height: 1)
            if displayed.isEmpty {
                let filtering = !query.isEmpty || kind != nil || source != nil
                ContentUnavailableView {
                    Label(filtering ? "No matching clips" : "No clips here", systemImage: filtering ? "magnifyingglass" : "tray")
                } actions: {
                    if filtering {
                        Button("Clear Filters") { query = ""; kind = nil; source = nil }
                            .buttonStyle(HarborButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selection) {
                        ForEach(displayed) { clip in
                            ClipRow(library: library, clip: clip)
                                .padding(.vertical, 7)
                                .tag(clip.id)
                                .id(clip.id)
                                .listRowSeparator(.hidden)
                                .onDrag { dragProvider(clip, library: library) }
                                .contextMenu { actions(clip) }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .onChange(of: app.requestedClip) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
                    .onAppear { if let id = app.requestedClip { proxy.scrollTo(id, anchor: .center) } }
                    .onDeleteCommand { library.delete(Set(selectedClips.map(\.id))) }
                }
            }
            palette.line.frame(height: 1)
            HStack {
                Text(displayed.count == 1 ? "1 clip" : "\(displayed.count) clips")
                Spacer()
                if library.preferences.paused { Label("Capture paused", systemImage: "pause.circle") }
            }.font(.caption).foregroundStyle(palette.secondary).padding(.horizontal, 18).frame(height: 35)
        }
        .background(palette.canvas)
    }

    private var detail: some View {
        Group {
            if selectedClips.count > 1 {
                VStack(spacing: 18) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 32)).foregroundStyle(palette.accent)
                    Text("\(selectedClips.count) clips selected").font(.title2.bold())
                    Button("Combine Clips") { library.combine(selectedClips.reversed().map(\.id)) }
                        .buttonStyle(HarborButtonStyle(prominent: true))
                    Menu("Add to Collection") {
                        ForEach(library.collections) { collection in
                            Button(collection.name) { library.move(Set(selectedClips.map(\.id)), into: collection.id, add: true) }
                        }
                    }.disabled(library.collections.isEmpty).fixedSize()
                    Button("Delete Selected Clips", role: .destructive) { library.delete(Set(selectedClips.map(\.id))) }
                }.padding(18)
            } else if let clip = selectedClips.first {
                inspector(clip)
            } else {
                VStack(spacing: 16) {
                    ClipStack()
                    Text(library.clips.isEmpty ? "Your clipboard history" : "Select a clip to preview")
                        .font(.system(size: 21, weight: .bold)).tracking(-0.5)
                    if library.clips.isEmpty {
                        Text(library.preferences.paused ? "Resume capture to start saving clips." :
                            (library.preferences.automatic ? "Copy text, links, or images to see them here." :
                             "Use Capture Clipboard in the menu bar to save your first clip."))
                            .foregroundStyle(palette.secondary).multilineTextAlignment(.center)
                    } else {
                        Button("Quick Paste") { app.toggleQuick() }.buttonStyle(HarborButtonStyle())
                    }
                }.padding(20)
            }
        }
    }

    private func inspector(_ clip: Clip) -> some View {
        let info = ClipPresentation(clip)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                ClipBadge(info: info, side: 28)
                Text(info.label).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                HarborIconButton(symbol: clip.pinned ? "pin.fill" : "pin", title: clip.pinned ? "Unpin" : "Pin") {
                    library.update(clip.id) { $0.pinned.toggle() }
                }
                Menu { actions(clip) } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16)).frame(width: 24, height: 28)
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More").help("More")
                Button { app.copyWithFeedback(clip) } label: {
                    let copied = app.copiedClip == clip.id
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 58)
                }
                    .buttonStyle(HarborButtonStyle(prominent: true))
            }
            .padding(.horizontal, 19).frame(height: 70)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if info.isPath || clip.kind == .link || clip.kind == .combined || clip.kind.isVisual || clip.kind == .file {
                        Text(info.title).font(.system(size: 22, weight: .bold)).tracking(-0.5)
                            .lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                    }
                    ClipPreview(library: library, clip: clip)
                    VStack(alignment: .leading, spacing: 12) {
                        if let name = clip.sourceName { Label(name, systemImage: "app") }
                        Label(clip.lastCopied.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                        if let shortcut = clip.shortcut { Label(shortcut, systemImage: "keyboard") }
                        if let reminder = clip.reminder {
                            Label(reminder.date?.formatted() ?? "When source app opens", systemImage: "bell")
                        }
                    }.font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.id(clip.id)
        }
    }

    @ViewBuilder
    private func actions(_ clip: Clip) -> some View {
        Button("Copy") { copy(clip) }
        Button("Copy as Plain Text") { copy(clip, plain: true) }
        Button(clip.pinned ? "Unpin" : "Pin") { library.update(clip.id) { $0.pinned.toggle() } }
        Menu("Collections") {
            ForEach(library.collections) { collection in
                let isMember = clip.collections.contains(collection.id)
                Button(isMember ? "Remove from \(collection.name)" : "Add to \(collection.name)") {
                    library.move([clip.id], into: collection.id, add: !isMember)
                }
            }
        }.disabled(library.collections.isEmpty)
        Divider()
        Button("Set Snippet Shortcut…") { shortcutText = clip.shortcut ?? ""; shortcutClip = clip }
        Button("Set Reminder…") {
            reminderDate = max(.now, clip.reminder?.date ?? .now.addingTimeInterval(3600))
            reminderClip = clip
        }
        Button("Open in Writing Tools Editor…") { app.showWriting(clip) }
        if clip.kind == .file || clip.kind == .audio || clip.kind == .video || clip.kind.isVisual {
            Button("Share via Dropbox…") {
                if DropboxService.token() == nil { library.notice = "Add a Dropbox access token in Settings first." }
                else { dropboxClip = clip }
            }.disabled(dropboxBusy)
        }
        Divider()
        Button("Delete Clip", role: .destructive) { library.delete([clip.id]) }
    }

    private func copy(_ clip: Clip, plain: Bool = false) {
        if app.clipboard.copy(clip, plain: plain) != nil { library.notice = "Clip copied." }
    }

    private func upload(_ clip: Clip) {
        guard let payload = library.payload(for: clip) else { library.notice = "Could not load the clip."; return }
        dropboxBusy = true
        Task {
            defer { dropboxBusy = false }
            do {
                let link = try await DropboxService.share(payload)
                _ = app.clipboard.copyText(link.absoluteString)
                library.notice = "Dropbox view link copied."
            } catch { library.notice = error.localizedDescription }
        }
    }

    private func saveReminder(_ reminder: ClipReminder?, clip: Clip) {
        library.setReminder(reminder, for: clip)
        reminderClip = nil
    }

    private func present<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

extension Library {
    func pickColor() {
        NSColorSampler().show { color in
            guard let rgb = color?.usingColorSpace(.sRGB) else { return }
            let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
            let value = String(format: "#%02X%02X%02X", components[0], components[1], components[2])
            Task { @MainActor in self.saveText(value) }
        }
    }
}
