import XCTest
@testable import ClipHarbor

final class ShelfTests: XCTestCase {
    private func clip(_ kind: ClipKind, pinned: Bool = false, collections: Set<UUID> = []) -> Clip {
        Clip(fingerprint: "", kind: kind, title: "Sample", searchableText: "Sample",
             pinned: pinned, collections: collections, size: 6)
    }

    func testCountsReflectSearchBeforeFiltering() {
        let folder = ClipCollection(name: "Work")
        let text = clip(.rich, collections: [folder.id])
        let link = clip(.link, pinned: true, collections: [folder.id])
        let code = clip(.code)
        let matches = [text, link, code, clip(.screenshot), clip(.design), clip(.video)]
        let results = ShelfResults(matches: matches, filter: .text, collections: [folder])
        XCTAssertEqual(results.clips, [text, code])
        XCTAssertEqual(results.counts[.text], 2)
        XCTAssertEqual(results.counts[.links], 1)
        XCTAssertEqual(results.counts[.images], 2)
        XCTAssertEqual(results.counts[.files], 1)
        XCTAssertEqual(results.counts[.collection(folder.id)], 2)
        XCTAssertEqual(results.counts[.pinned], 1)
        XCTAssertEqual(results.counts[.all], 6)
        XCTAssertFalse(results.filters.contains(.colors))
    }

    func testCollectionKeepsPinsFirstAndExcludesUnrelatedPins() {
        let folder = ClipCollection(name: "Travel")
        let recent = clip(.link, collections: [folder.id])
        let saved = clip(.image, pinned: true, collections: [folder.id])
        let results = ShelfResults(matches: [recent, clip(.file, pinned: true), saved],
                                   filter: .collection(folder.id), collections: [folder])
        XCTAssertEqual(results.clips, [saved, recent])
    }

    func testSelectedFilterCanHaveNoMatches() {
        let results = ShelfResults(matches: [clip(.text)], filter: .colors, collections: [])
        XCTAssertTrue(results.filters.contains(.colors))
        XCTAssertTrue(results.clips.isEmpty)
    }

    func testShelfIncludesOlderClips() {
        let history = (0..<45).map { _ in clip(.text) }
        let results = ShelfResults(matches: history, filter: .all, collections: [])
        XCTAssertEqual(results.clips, history)
    }

    func testShelfMeetsMenuBarAcrossScreenSizesAndPositions() {
        for (width, columns) in [(380, 2), (650, 3), (1440, 4), (1728, 4)] {
            let screen = CGRect(x: -width, y: 100, width: width, height: 800)
            for position in [0.0, 0.5, 1.0] {
                let frame = ShelfLayout.frame(in: screen, count: 10, position: position)
                XCTAssertTrue(screen.contains(frame))
                XCTAssertEqual(screen.maxY, frame.maxY)
                XCTAssertEqual(ShelfLayout.columns(in: frame.width - 2 * ShelfLayout.inset), columns)
            }
        }
    }
}
