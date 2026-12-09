import XCTest
@testable import KramaIsland

final class QuickNotesTests: XCTestCase {
    func testDisplayTitlePrefersExplicitTitle() {
        let note = QuickNote(
            id: UUID(),
            title: "  Meeting notes  ",
            body: "First body line\nSecond body line",
            createdAt: .now,
            modifiedAt: .now
        )

        XCTAssertEqual(note.displayTitle, "Meeting notes")
    }

    func testDisplayTitleFallsBackToFirstBodyLine() {
        let note = QuickNote(
            id: UUID(),
            title: " \n ",
            body: "First body line\nSecond body line",
            createdAt: .now,
            modifiedAt: .now
        )

        XCTAssertEqual(note.displayTitle, "First body line")
    }
}
