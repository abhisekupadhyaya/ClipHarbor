import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let accent = Color(red: 0.18, green: 0.50, blue: 0.45)

struct ClipThumbnail: View {
    @ObservedObject var library: Library
    let clip: Clip
    let size: Int
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.13))
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else if clip.kind == .color, let color = parseHex(clip.searchableText) {
                RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: color))
            } else {
                Image(systemName: clip.kind.icon).foregroundStyle(accent).font(.system(size: size == 128 ? 17 : 28))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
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

private func parseHex(_ text: String) -> NSColor? {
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
    @ObservedObject var library: Library
    let clip: Clip
    var showTime = true

    var body: some View {
        HStack(spacing: 10) {
            ClipThumbnail(library: library, clip: clip, size: 128).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(clip.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(clip.sourceName.map { "\(clip.kind.rawValue) · \($0)" } ?? clip.kind.rawValue)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            if clip.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(accent).accessibilityLabel("Pinned") }
            if showTime {
                Text(clip.lastCopied, style: .relative).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct QuickView: View {
    let app: AppCoordinator
    @ObservedObject var library: Library
    @ObservedObject var session: QuickSession
    @FocusState private var searchFocused: Bool

    var body: some View {
        let results = app.quickResults
        let selection = results.isEmpty ? nil : min(session.selected, results.count - 1)
        let active = selection.map { results[$0] }
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(accent)
                TextField("Search clipboard", text: $session.query)
                    .textFieldStyle(.plain).font(.system(size: 20, weight: .medium)).focused($searchFocused)
                Button { app.openLibrary() } label: { Image(systemName: "rectangle.split.2x1") }
                    .buttonStyle(.borderless).help("Open Library").accessibilityLabel("Open Library")
            }
            .padding(16)
            Divider()
            if session.preview, let clip = active {
                ScrollView { ClipPreview(library: library, clip: clip).padding(14) }
            } else if results.isEmpty {
                ContentUnavailableView(session.query.isEmpty ? "No clips yet" : "No matching clips",
                                       systemImage: "tray",
                                       description: Text(session.query.isEmpty ? "Copied items will appear here." : "Try a different search."))
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, clip in
                                Button {
                                    session.selected = index
                                    app.pasteFromQuick(clip)
                                } label: {
                                    ClipRow(library: library, clip: clip)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(index == selection
                                                    ? accent.opacity(0.23) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .id(index)
                                .contextMenu {
                                    Button("Copy") { app.copyFromQuick(clip) }
                                    Button("Copy as Plain Text") { app.copyFromQuick(clip, plain: true) }
                                    Button("Open in Library") { app.openLibrary(selecting: clip.id) }
                                }
                            }
                        }.padding(8)
                    }
                    .onChange(of: session.selected) { _, value in scroll.scrollTo(value) }
                    .onChange(of: session.query) { _, _ in scroll.scrollTo(0, anchor: .top) }
                }
            }
            Divider()
            HStack(spacing: 13) {
                Text("↑ ↓ Navigate")
                Text("↵ Paste")
                Text("⌘↵ Copy")
                Text("⇧↵ Plain text")
                Spacer()
                Button(session.preview ? "Show Results" : "Preview  ⌘P") {
                    session.preview.toggle()
                    searchFocused = true
                }.buttonStyle(.borderless).disabled(active == nil)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 11)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
        .onAppear { searchFocused = true }
    }
}

struct ShelfView: View {
    let app: AppCoordinator
    @ObservedObject var library: Library
    @State private var preview: UUID?
    @FocusState private var focusedClip: UUID?

    private var ordered: [Clip] {
        Array((library.clips.filter(\.pinned) + library.clips.filter { !$0.pinned }).prefix(30))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Top Shelf", systemImage: "rectangle.topthird.inset.filled").font(.headline)
                Spacer()
                if preview != nil {
                    Button("Back") { preview = nil }
                }
                Button("Library") { app.openLibrary(selecting: preview) }
                Button { app.closeShelf() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Close Shelf")
            }
            .buttonStyle(.borderless)
            if let clip = library.clip(preview) {
                HStack(spacing: 12) {
                    ClipThumbnail(library: library, clip: clip, size: 320).frame(width: 146, height: 140)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(clip.title).font(.headline).lineLimit(2)
                        Text(clip.ocr.isEmpty ? clip.searchableText : clip.ocr)
                            .foregroundStyle(.secondary).lineLimit(3)
                        HStack {
                            Button("Copy") { app.useFromShelf(clip, paste: false) }
                            Button("Paste") { app.useFromShelf(clip, paste: true) }
                        }
                    }
                    Spacer()
                }.onDrag { dragProvider(clip, library: library) }
            } else if ordered.isEmpty {
                ContentUnavailableView("No clips yet", systemImage: "tray",
                    description: Text("Copy something to add it to the shelf."))
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(ordered) { clip in
                                Button {
                                    focusedClip = clip.id
                                    switch library.preferences.shelfClick {
                                    case "Paste": app.useFromShelf(clip, paste: true)
                                    case "Copy": app.useFromShelf(clip, paste: false)
                                    default: preview = clip.id
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        ClipThumbnail(library: library, clip: clip, size: 320)
                                            .frame(width: 126, height: 87)
                                        Text(clip.title).font(.callout.weight(.medium)).lineLimit(1)
                                        Text(clip.kind.rawValue).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .padding(8).frame(width: 142, alignment: .leading)
                                    .background(focusedClip == clip.id ? accent.opacity(0.18) : Color.primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .focusable()
                                .focused($focusedClip, equals: clip.id)
                                .id(clip.id)
                                .onDrag { dragProvider(clip, library: library) }
                                .contextMenu {
                                    Button("Preview") { preview = clip.id }
                                    Button("Paste") { app.useFromShelf(clip, paste: true) }
                                    Button("Copy") { app.useFromShelf(clip, paste: false) }
                                }
                            }
                        }
                    }
                    .onChange(of: focusedClip) { _, id in if let id { proxy.scrollTo(id) } }
                    .onKeyPress(.leftArrow) { moveFocus(-1); return .handled }
                    .onKeyPress(.rightArrow) { moveFocus(1); return .handled }
                    .onKeyPress(.space) {
                        if let id = focusedClip ?? ordered.first?.id { preview = id; return .handled }
                        return .ignored
                    }
                }
                Text("Drag a clip into an app · Space to preview").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }

    private func moveFocus(_ direction: Int) {
        let clips = ordered
        guard !clips.isEmpty else { return }
        let current = clips.firstIndex(where: { $0.id == focusedClip }) ?? (direction > 0 ? -1 : clips.count)
        focusedClip = clips[min(max(0, current + direction), clips.count - 1)].id
    }
}

struct ClipPreview: View {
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
                    .padding(10).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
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
            sidebar.frame(minWidth: 175, idealWidth: 190, maxWidth: 235)
            history.frame(minWidth: 310, idealWidth: 410)
            detail.frame(minWidth: 270, idealWidth: 410)
        }
        .tint(accent)
        .onReceive(app.$requestedClip) { id in
            if let id {
                filter = .history
                query = ""
                kind = nil
                source = nil
                selection = [id]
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
            }.padding(24).frame(width: 460)
        }
        .sheet(isPresented: $note) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Quick Note").font(.title2.bold())
                TextEditor(text: $draft).font(.body).frame(minHeight: 150).border(.quaternary)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { note = false }
                    Button("Save Clip") { library.saveText(draft); note = false }
                        .keyboardShortcut(.defaultAction).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(22).frame(width: 480)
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

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "square.on.square").foregroundStyle(accent)
                Text("Clip Harbor").font(.headline)
            }.padding(.horizontal, 15).padding(.vertical, 17)
            List(selection: $filter) {
                Label("History", systemImage: "clock").tag(LibraryFilter.history)
                Label("Pinned", systemImage: "pin").tag(LibraryFilter.pinned)
                Section("Collections") {
                    ForEach(library.collections) { collection in
                        Label(collection.name, systemImage: "folder").tag(LibraryFilter.collection(collection.id))
                            .contextMenu {
                                Button("Rename") {
                                    editingCollection = collection.id
                                    collectionText = collection.name
                                    collectionDialog = true
                                }
                                Button("Delete Collection…", role: .destructive) { deleteCollection = collection }
                            }
                    }
                }
            }.listStyle(.sidebar)
            HStack {
                Button {
                    editingCollection = nil
                    collectionText = ""
                    collectionDialog = true
                } label: {
                    Label("New Collection", systemImage: "plus")
                }.buttonStyle(.borderless)
                Spacer()
                Button { app.openSettings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).help("Settings").accessibilityLabel("Settings")
            }.padding(13)
        }.background(.thinMaterial)
    }

    private var history: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search clipboard", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
                Menu {
                    Button("Quick Note") { draft = ""; note = true }
                    Button("Capture Text from Image…") { textCapture = true }
                    Button("Pick a Color…") { pickColor() }
                } label: { Image(systemName: "plus") }
                    .fixedSize().accessibilityLabel("Create clip")
            }
            .padding(12)
            HStack(spacing: 8) {
                Picker("Type", selection: $kind) {
                    Text("All Types").tag(nil as ClipKind?)
                    ForEach(ClipKind.allCases) { type in Text(type.rawValue).tag(Optional(type)) }
                }.labelsHidden()
                Picker("Source app", selection: $source) {
                    Text("All Apps").tag(nil as String?)
                    ForEach(Set(library.clips.compactMap(\.sourceName)).sorted(), id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }.labelsHidden()
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).padding(.bottom, 11)
            Divider()
            if displayed.isEmpty {
                ContentUnavailableView(query.isEmpty && kind == nil && source == nil ? "No clips here" : "No matching clips",
                                       systemImage: "tray")
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selection) {
                        ForEach(displayed) { clip in
                            ClipRow(library: library, clip: clip)
                                .padding(.vertical, 3)
                                .tag(clip.id)
                                .id(clip.id)
                                .onDrag { dragProvider(clip, library: library) }
                                .contextMenu { actions(clip) }
                        }
                    }
                    .listStyle(.inset)
                    .onChange(of: app.requestedClip) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
                    .onAppear { if let id = app.requestedClip { proxy.scrollTo(id, anchor: .center) } }
                    .onDeleteCommand { library.delete(Set(selectedClips.map(\.id))) }
                }
            }
            Divider()
            HStack {
                Text("\(displayed.count) clips")
                Spacer()
                if library.preferences.paused { Label("Capture paused", systemImage: "pause.circle") }
            }.font(.caption).foregroundStyle(.secondary).padding(10)
        }
    }

    private var detail: some View {
        Group {
            if selectedClips.count > 1 {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(selectedClips.count) clips selected").font(.title2.bold())
                    Button("Combine Clips") { library.combine(selectedClips.reversed().map(\.id)) }
                    Menu("Add to Collection") {
                        ForEach(library.collections) { collection in
                            Button(collection.name) { library.move(Set(selectedClips.map(\.id)), into: collection.id, add: true) }
                        }
                    }.disabled(library.collections.isEmpty)
                    Button("Delete Selected Clips", role: .destructive) { library.delete(Set(selectedClips.map(\.id))) }
                    Spacer()
                }.padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
            } else if let clip = selectedClips.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        Text(clip.title).font(.title2.bold()).lineLimit(3).textSelection(.enabled)
                        Text(clip.lastCopied.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Copy") { copy(clip) }.buttonStyle(.borderedProminent)
                            Button(clip.pinned ? "Unpin" : "Pin") { library.update(clip.id) { $0.pinned.toggle() } }
                            Menu("More") { actions(clip) }
                        }
                        ClipPreview(library: library, clip: clip)
                        if let shortcut = clip.shortcut { Label(shortcut, systemImage: "keyboard").font(.callout) }
                        if let reminder = clip.reminder {
                            Label(reminder.date?.formatted() ?? "When source app opens", systemImage: "bell")
                                .font(.callout)
                        }
                    }.padding(19).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView("Select a Clip", systemImage: "rectangle.on.rectangle")
            }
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

    private func pickColor() {
        NSColorSampler().show { color in
            guard let rgb = color?.usingColorSpace(.sRGB) else { return }
            let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
            let value = String(format: "#%02X%02X%02X", components[0], components[1], components[2])
            Task { @MainActor in library.saveText(value) }
        }
    }

    private func present<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
