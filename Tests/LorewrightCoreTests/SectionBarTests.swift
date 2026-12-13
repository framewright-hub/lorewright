import XCTest
@testable import LorewrightCore

final class SectionBarTests: XCTestCase {
    func testEverySectionHasOneRow() {
        // 16 rows in four groups and Settings below them: the 17 sections of the app, each once
        XCTAssertEqual(SectionBar.order.count, 17)
        XCTAssertEqual(Set(SectionBar.order).count, 17)
        XCTAssertEqual(SectionBar.groups.map(\.title), ["Write", "World setup", "World", "Check"])
        XCTAssertEqual(SectionBar.order.first, "Dashboard")
        XCTAssertEqual(SectionBar.order.last, "Settings")
    }

    func testArrowsWalkTheRowsInOrder() {
        let all = SectionBar.order
        var at: String? = all.first
        var walked: [String] = []
        while let a = at { walked.append(a); let n = SectionBar.step(from: a, by: 1, visible: all); at = n == a ? nil : n }
        XCTAssertEqual(walked, all)
        XCTAssertEqual(SectionBar.step(from: "Manuscript", by: -1, visible: all), "Tasks")
        XCTAssertEqual(SectionBar.step(from: "Search", by: 1, visible: all), "Time & Calendar")     // across a group heading
        XCTAssertEqual(SectionBar.step(from: "Import Inbox", by: 1, visible: all), "Settings")     // from the groups to the row below them
    }

    func testArrowsStopAtTheEnds() {
        let all = SectionBar.order
        XCTAssertEqual(SectionBar.step(from: "Dashboard", by: -1, visible: all), "Dashboard")
        XCTAssertEqual(SectionBar.step(from: "Settings", by: 1, visible: all), "Settings")
        XCTAssertEqual(SectionBar.step(from: "Codex", by: -100, visible: all), "Dashboard")        // Home
        XCTAssertEqual(SectionBar.step(from: "Codex", by: 100, visible: all), "Settings")          // End
    }

    func testArrowsSkipHiddenSections() {
        // a new world: no Search, Atlas, Families, Factions, Guardian or Import Inbox yet
        let hidden: Set<String> = ["Search", "Atlas", "Families", "Factions", "Guardian", "Import Inbox"]
        let rows = SectionBar.visible { !hidden.contains($0) }
        XCTAssertEqual(rows.count, 11)
        XCTAssertEqual(SectionBar.step(from: "Manuscript", by: 1, visible: rows), "Time & Calendar")
        XCTAssertEqual(SectionBar.step(from: "Timeline", by: 1, visible: rows), "Settings")
        XCTAssertEqual(SectionBar.step(from: "Settings", by: -1, visible: rows), "Timeline")
        for r in rows { for d in [-1, 1] { XCTAssertTrue(rows.contains(SectionBar.step(from: r, by: d, visible: rows)!)) } }
    }

    func testNoSelection() {
        let rows = ["Dashboard", "Tasks", "Settings"]
        XCTAssertEqual(SectionBar.step(from: nil, by: 1, visible: rows), "Dashboard")
        XCTAssertEqual(SectionBar.step(from: nil, by: -1, visible: rows), "Settings")
        XCTAssertEqual(SectionBar.step(from: "Atlas", by: 1, visible: rows), "Dashboard")           // the selected row is not on screen
        XCTAssertNil(SectionBar.step(from: "Dashboard", by: 1, visible: []))
    }
}
