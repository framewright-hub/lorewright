import Foundation

/// Layout rules of the Workshop frame (0.22): which panels a window of a given width shows, and which row of a dated
/// list belongs to a world date. Pure functions, so the rules are tested without a window.
public enum Workbench {
    /// Width of the section bar.
    public static let sectionBarWidth = 232.0
    /// Below this window width the section bar hides by itself. It is the first panel to go.
    public static let sectionBarMinWindow = 1280.0
    /// Below this width of the Manuscript area the inspector hides, and below `binderMinContent` the scene list.
    public static let inspectorMinContent = 860.0
    public static let binderMinContent = 600.0
    /// Below this width of the Timeline area the details of the selection hide.
    public static let detailsMinContent = 760.0

    public struct Panels: Equatable, Sendable {
        public var sectionBar: Bool
        public var binder: Bool
        public var inspector: Bool
    }

    public static func hidesSectionBar(window: Double) -> Bool { window < sectionBarMinWindow }

    /// The scene list and the inspector of Manuscript for a content area of this width.
    public static func manuscript(content: Double, wantsInspector: Bool) -> (binder: Bool, inspector: Bool) {
        (content >= binderMinContent, wantsInspector && content >= inspectorMinContent)
    }

    /// What a window shows when nothing was toggled by hand: the section bar goes first, then the inspector, then the scene list.
    public static func panels(window: Double, wantsInspector: Bool = true) -> Panels {
        let bar = !hidesSectionBar(window: window)
        let m = manuscript(content: window - (bar ? sectionBarWidth : 0), wantsInspector: wantsInspector)
        return Panels(sectionBar: bar, binder: m.binder, inspector: m.inspector)
    }

    /// The row of a dated list that stands for a day: an exact match at `prefer` when there is one, else the first
    /// row with the smallest distance to the day. Works for any order of the list.
    public static func nearest(days: [Int], to day: Int, prefer: Int? = nil) -> Int? {
        if let p = prefer, days.indices.contains(p), days[p] == day { return p }
        var best: Int?
        for (i, d) in days.enumerated() where best == nil || abs(d - day) < abs(days[best!] - day) { best = i }
        return best
    }

    /// The days a chart shows around a day: `before` days back and `after` days on, kept inside `bounds` when it is wide enough.
    public static func window(around day: Int, before: Int, after: Int, in bounds: ClosedRange<Int>) -> ClosedRange<Int> {
        let span = max(1, before + after)
        if bounds.upperBound - bounds.lowerBound <= span { return bounds }
        var lo = day - before
        lo = min(max(lo, bounds.lowerBound), bounds.upperBound - span)
        return lo...(lo + span)
    }
}

/// The section bar: its groups, the order of its rows, and where the arrow keys go. The bar draws its rows from
/// this list and the keyboard walks the same list, so the two cannot disagree. Names are the sections' titles.
public enum SectionBar {
    public struct Group: Equatable, Sendable {
        public let title: String
        public let sections: [String]
    }

    public static let groups: [Group] = [
        Group(title: "Write", sections: ["Dashboard", "Tasks", "Manuscript", "Search"]),
        Group(title: "World setup", sections: ["Time & Calendar", "Geography", "History", "Cartographer", "Globe"]),
        Group(title: "World", sections: ["Codex", "Timeline", "Atlas", "Families", "Factions"]),
        Group(title: "Check", sections: ["Guardian", "Import Inbox"]),
    ]
    /// Below the groups, always shown.
    public static let footer = ["Settings"]

    /// Every row from top to bottom.
    public static var order: [String] { groups.flatMap(\.sections) + footer }

    /// The rows on screen, top to bottom, for a rule that says which sections show.
    public static func visible(_ shows: (String) -> Bool) -> [String] { order.filter(shows) }

    /// The row an arrow key moves to, as in a system list: one step among the rows on screen, stopping at the
    /// ends. With no row selected (or a selected row that is not on screen) Down takes the first and Up the last.
    public static func step(from current: String?, by delta: Int, visible: [String]) -> String? {
        guard !visible.isEmpty else { return nil }
        guard let current, let i = visible.firstIndex(of: current) else { return delta >= 0 ? visible.first : visible.last }
        return visible[min(max(i + delta, 0), visible.count - 1)]
    }
}
