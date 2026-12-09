import Foundation

/// What a Guardian report covers: the whole manuscript, one book, or one chapter of a book.
public struct ReportScope: Hashable, Sendable {
    public var book: Int?
    public var chapter: Int?
    public init(book: Int? = nil, chapter: Int? = nil) { self.book = book; self.chapter = chapter }
    public static let all = ReportScope()

    public func contains(_ s: Scene) -> Bool {
        (book == nil || s.book == book) && (chapter == nil || s.chapter == chapter)
    }

    public func title(bookTitles: [Int: String]) -> String {
        guard let book else { return "Whole manuscript" }
        let b = bookTitles[book].map { "Book \(book): \($0)" } ?? "Book \(book)"
        return chapter.map { "\(b), chapter \($0)" } ?? b
    }

    /// Every scope the manuscript has, in reading order: all, then each book followed by its chapters.
    public static func scopes(of scenes: [Scene]) -> [ReportScope] {
        var out: [ReportScope] = [.all]
        for b in Set(scenes.map(\.book)).sorted() {
            out.append(ReportScope(book: b))
            for c in Set(scenes.filter { $0.book == b }.map(\.chapter)).sorted() { out.append(ReportScope(book: b, chapter: c)) }
        }
        return out
    }
}

/// A Guardian report for a scope (M7, stage 3): what was checked, what was found, what the author marked on purpose.
public struct GuardianReport: Sendable {
    public let scope: ReportScope
    public let scenes: [Scene]
    public let open: [Issue]
    public let onPurpose: [Issue]
    public let canonFacts: Int
    public let words: Int

    public init(world: World, scenes all: [Scene], issues: [Issue], scope: ReportScope) {
        self.scope = scope
        let sc = all.filter(scope.contains).sorted { ($0.book, $0.chapter, $0.order ?? Int.max, $0.id) < ($1.book, $1.chapter, $1.order ?? Int.max, $1.id) }
        scenes = sc
        let ids = Set(sc.map(\.id))
        // findings about world data (no scene) belong to the whole manuscript only
        let inScope = issues.filter { i in i.scene.map(ids.contains) ?? (scope.book == nil) }
        let order = Dictionary(uniqueKeysWithValues: sc.enumerated().map { ($1.id, $0) })
        let sorted = inScope.sorted { (order[$0.scene ?? ""] ?? -1, $0.rule) < (order[$1.scene ?? ""] ?? -1, $1.rule) }
        open = sorted.filter { !$0.onPurpose }
        onPurpose = sorted.filter(\.onPurpose)
        canonFacts = world.facts.filter(\.isCanon).count
        words = sc.reduce(0) { $0 + $1.wordCount }
    }

    /// Findings per rule, most frequent first.
    public var byRule: [(rule: String, title: String, count: Int)] {
        Dictionary(grouping: open, by: \.rule).map { ($0.key, $0.value[0].ruleTitle, $0.value.count) }
            .sorted { ($1.count, $0.title) < ($0.count, $1.title) }
    }

    /// Findings per chapter, in reading order.
    public var byChapter: [(book: Int, chapter: Int, scenes: Int, count: Int)] {
        let keys = scenes.map { [$0.book, $0.chapter] }.reduce(into: [[Int]]()) { if !$0.contains($1) { $0.append($1) } }
        return keys.map { k in
            let ids = Set(scenes.filter { $0.book == k[0] && $0.chapter == k[1] }.map(\.id))
            return (k[0], k[1], ids.count, open.filter { $0.scene.map(ids.contains) ?? false }.count)
        }
    }

    public static let rulesRun = ["Not alive on this date", "In two places at once", "Travel too fast", "Age does not match",
                                  "Family relation does not match", "Fact has changed", "Event before its cause"]

    public func markdown(worldName: String, bookTitles: [Int: String], date: Date = Date()) -> String {
        var o: [String] = []
        let title = scope.title(bookTitles: bookTitles)
        o.append("# Guardian report: \(worldName)")
        o.append("")
        o.append("**Scope:** \(title)  ")
        o.append("**Checked:** \(scenes.count) scene\(scenes.count == 1 ? "" : "s"), \(words) words, against \(canonFacts) canon facts and the world calendar  ")
        let ai = (open + onPurpose).contains { $0.rule == "ai" }
        o.append("**Made:** \(date.formatted(date: .long, time: .shortened)) in Lorewright, on this Mac, by rules\(ai ? ", with AI findings the author kept (marked “AI”)" : " only (no AI)")")
        o.append("")
        o.append("**\(open.count) to look at, \(onPurpose.count) marked on purpose.**")
        o.append("")
        if !byRule.isEmpty {
            o.append("## By rule"); o.append("")
            o.append("| Rule | Findings |"); o.append("|---|---:|")
            for r in byRule { o.append("| \(r.title) | \(r.count) |") }
            o.append("")
        }
        if byChapter.count > 1 {
            o.append("## By chapter"); o.append("")
            o.append("| Chapter | Scenes | Findings |"); o.append("|---|---:|---:|")
            for c in byChapter { o.append("| \(bookTitles[c.book].map { "\($0), " } ?? "Book \(c.book), ")ch. \(c.chapter) | \(c.scenes) | \(c.count) |") }
            o.append("")
        }
        func list(_ items: [Issue], heading: String) {
            guard !items.isEmpty else { return }
            o.append("## \(heading)"); o.append("")
            for (n, i) in items.enumerated() {
                let sc = scenes.first { $0.id == i.scene }
                let place = sc.map { "\(bookTitles[$0.book] ?? "Book \($0.book)"), ch. \($0.chapter), “\($0.title)”\($0.date.map { ", \($0)" } ?? "")" } ?? "World data"
                o.append("\(n + 1). **\(i.ruleTitle)** · \(place)  ")
                o.append("   \(i.message)")
                if let q = i.quote, i.rule != "ai" { o.append("   Text: “\(q)”") }
                o.append("")
            }
        }
        list(open, heading: "To look at")
        list(onPurpose, heading: "Marked on purpose")
        if open.isEmpty { o.append("Nothing in this scope contradicts the canon."); o.append("") }
        o.append("---")
        o.append("Rules run: \(Self.rulesRun.joined(separator: ", ")). Only canon facts raise a finding; Draft and To Decide never do. A rule judges what the text and the Codex say, so a contradiction the Codex does not record is not caught.")
        return o.joined(separator: "\n") + "\n"
    }
}
