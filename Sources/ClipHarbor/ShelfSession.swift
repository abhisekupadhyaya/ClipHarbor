import Combine
import Foundation

enum ShelfFilter: Hashable {
    case pinned, all, text, links, images, colors, files, collection(UUID)

    static let categories: [ShelfFilter] = [.text, .links, .images, .colors, .files]

    init(kind: ClipKind) {
        switch kind {
        case .text, .rich, .code, .combined: self = .text
        case .link: self = .links
        case .image, .screenshot, .design: self = .images
        case .color: self = .colors
        case .file, .audio, .video: self = .files
        }
    }

    func title(in collections: [ClipCollection]) -> String {
        switch self {
        case .pinned: return "Pinned"
        case .all: return "All"
        case .text: return "Text"
        case .links: return "Links"
        case .images: return "Images"
        case .colors: return "Colors"
        case .files: return "Files"
        case .collection(let id): return collections.first { $0.id == id }?.name ?? "Collection"
        }
    }
}

struct ShelfResults {
    var clips: [Clip] = []
    var counts: [ShelfFilter: Int] = [:]
    var filters: [ShelfFilter] = [.pinned, .all]

    init(matches: [Clip], filter: ShelfFilter, collections: [ClipCollection]) {
        var unpinned: [Clip] = []
        counts[.all] = matches.count
        for clip in matches {
            let category = ShelfFilter(kind: clip.kind)
            counts[category, default: 0] += 1
            if clip.pinned { counts[.pinned, default: 0] += 1 }
            for id in clip.collections { counts[.collection(id), default: 0] += 1 }

            if case let .collection(id) = filter {
                guard clip.collections.contains(id) else { continue }
            } else if filter != .all && filter != category && !(filter == .pinned && clip.pinned) {
                continue
            }
            if clip.pinned { clips.append(clip) } else { unpinned.append(clip) }
        }
        clips += unpinned
        filters += ShelfFilter.categories.filter { counts[$0] != nil || filter == $0 }
        filters += collections.map { .collection($0.id) }
    }
}

@MainActor
final class ShelfSession: ObservableObject {
    private let library: Library
    private var subscription: AnyCancellable?
    private var cached: ShelfResults?

    @Published var selected: UUID?
    @Published var previewing = false
    @Published var firstVisible: UUID?
    @Published var hovered: UUID?
    @Published var searching = false
    @Published var query = "" { didSet { if query != oldValue { resetResults() } } }
    @Published var filter: ShelfFilter = .all { didSet { if filter != oldValue { resetResults() } } }

    init(library: Library) {
        self.library = library
        // Hovering or moving the selection should never re-run a history search.
        subscription = library.$clips.combineLatest(library.$collections).sink { [weak self] _, _ in
            self?.cached = nil
        }
    }

    var results: ShelfResults {
        if let cached { return cached }
        let matches = query.isEmpty ? library.clips : library.results(query: query, kind: nil, source: nil,
                                                                      collection: nil, pinned: false)
        let value = ShelfResults(matches: matches, filter: filter, collections: library.collections)
        cached = value
        return value
    }

    private func resetResults() {
        cached = nil
        selected = nil
        previewing = false
        firstVisible = nil
        hovered = nil
    }

    func clearSearch() {
        searching = false
        query = ""
    }

    func reset() {
        clearSearch()
        filter = .all
        resetResults()
    }

    var current: Clip? {
        if previewing { return library.clip(selected) }
        let clips = results.clips
        guard let id = hovered ?? selected ?? firstVisible else { return clips.first }
        return clips.first { $0.id == id } ?? clips.first
    }

    func selectFirst() {
        searching = false
        hovered = nil
        selected = results.clips.first?.id
    }

    func move(_ direction: Int) {
        let clips = results.clips
        guard !clips.isEmpty else { return }
        let anchor = previewing ? selected : hovered ?? selected ?? firstVisible
        hovered = nil
        let index = clips.firstIndex { $0.id == anchor } ?? 0
        selected = clips[min(max(0, index + direction), clips.count - 1)].id
    }

    func togglePreview() {
        guard let clip = current else { return }
        searching = false
        selected = clip.id
        hovered = nil
        previewing.toggle()
    }
}
