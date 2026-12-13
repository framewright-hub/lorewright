import XCTest
@testable import LorewrightCore

final class WorkbenchTests: XCTestCase {
    func testReferenceWindowShowsEverything() {
        XCTAssertEqual(Workbench.panels(window: 1440), .init(sectionBar: true, binder: true, inspector: true))
    }

    func testSectionBarHidesFirst() {
        // At the smallest window the app allows the text keeps both of its panels; only the section bar is gone.
        XCTAssertEqual(Workbench.panels(window: 1100), .init(sectionBar: false, binder: true, inspector: true))
        // Whatever the width: while the section bar shows, nothing else is hidden, and the list outlives the inspector.
        for w in stride(from: 400.0, through: 2000, by: 10) {
            let p = Workbench.panels(window: w)
            if p.sectionBar { XCTAssertTrue(p.binder && p.inspector, "width \(w)") }
            if p.inspector { XCTAssertTrue(p.binder, "width \(w)") }
        }
    }

    func testInspectorStaysHiddenWhenTurnedOff() {
        XCTAssertFalse(Workbench.panels(window: 1440, wantsInspector: false).inspector)
        XCTAssertTrue(Workbench.manuscript(content: 700, wantsInspector: true).binder)
        XCTAssertFalse(Workbench.manuscript(content: 700, wantsInspector: true).inspector)
        XCTAssertFalse(Workbench.manuscript(content: 500, wantsInspector: true).binder)
    }

    func testNearestRow() {
        XCTAssertNil(Workbench.nearest(days: [], to: 5))
        XCTAssertEqual(Workbench.nearest(days: [1, 12, 14, 15], to: 12), 1)
        XCTAssertEqual(Workbench.nearest(days: [1, 12, 14, 15], to: 13), 1)      // a tie goes to the earlier row
        XCTAssertEqual(Workbench.nearest(days: [1, 12, 14, 15], to: 900), 3)
        XCTAssertEqual(Workbench.nearest(days: [1, 12, 14, 15], to: -40), 0)
        // two rows on the same day: the preferred one wins, but only when it is on that day
        XCTAssertEqual(Workbench.nearest(days: [12, 3, 12], to: 12, prefer: 2), 2)
        XCTAssertEqual(Workbench.nearest(days: [12, 3, 12], to: 12, prefer: 1), 0)
        XCTAssertEqual(Workbench.nearest(days: [40, 3, 12], to: 11), 2)          // book order is not sorted by day
    }

    func testChartWindow() {
        XCTAssertEqual(Workbench.window(around: 100, before: 30, after: 90, in: 0...1000), 70...190)
        XCTAssertEqual(Workbench.window(around: 5, before: 30, after: 90, in: 0...1000), 0...120)
        XCTAssertEqual(Workbench.window(around: 990, before: 30, after: 90, in: 0...1000), 880...1000)
        XCTAssertEqual(Workbench.window(around: 50, before: 30, after: 90, in: 0...100), 0...100)
    }
}
