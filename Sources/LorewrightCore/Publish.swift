import Foundation

// Stage 4: the world published for other people and other programs. One spoiler-aware view of the world
// feeds the series bible (PDF and EPUB through the workshop), a static HTML wiki, a JSON export for game
// engines, and the read-only tools of the MCP server.

/// What a reader of the export may see: the world up to a date, canon only or with drafts.
public struct PublishOptions: Sendable {
    /// World day up to which facts, events and deaths are shown; nil shows everything.
    public var asOf: Int?
    public var includeDrafts: Bool
    public var sections: Set<PublishSection>
    public init(asOf: Int? = nil, includeDrafts: Bool = false, sections: Set<PublishSection> = Set(PublishSection.allCases)) {
        self.asOf = asOf; self.includeDrafts = includeDrafts; self.sections = sections
    }
}

public enum PublishSection: String, CaseIterable, Sendable, Identifiable {
    case people, places, groups, things, timeline, relations
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .people: return "People"
        case .places: return "Places"
        case .groups: return "Houses and Groups"
        case .things: return "Things and Ideas"
        case .timeline: return "Timeline"
        case .relations: return "Relations Between Houses"
        }
    }
    func holds(_ kind: String) -> Bool {
        switch self {
        case .people: return kind == "person"
        case .places: return kind == "place"
        case .groups: return kind == "family" || kind == "group"
        case .things: return !["person", "place", "family", "group"].contains(kind)
        default: return false
        }
    }
}

/// The world as one reader sees it on one date.
public struct WorldView {
    public let world: World
    public let scenes: [Scene]
    public let options: PublishOptions
    let cal: WorldCalendar

    public init(world: World, scenes: [Scene], options: PublishOptions = PublishOptions()) {
        self.world = world; self.scenes = scenes; self.options = options; self.cal = world.calendar
    }

    func visible(_ status: String) -> Bool { status == "canon" || (options.includeDrafts && status != "rejected") }
    func before(_ text: String?) -> Bool {
        guard let a = options.asOf else { return true }
        guard let d = cal.day(text) else { return true }
        return d <= a
    }

    /// Entries the reader may see: canon (or drafts too), and not born or founded after the date.
    public var entries: [Record] {
        world.entities.filter { visible($0.status) && before($0["born"] ?? $0["founded"]) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func facts(_ id: String) -> [Record] {
        world.allFacts(for: id).filter { visible($0.status) && before($0["from"]) }
            .sorted { (cal.day($0["from"]) ?? Int.min) < (cal.day($1["from"]) ?? Int.min) }
    }

    public var events: [Record] {
        world.events.filter { visible($0.status) && before($0["date"]) }
            .sorted { (cal.day($0["date"]) ?? Int.min) < (cal.day($1["date"]) ?? Int.min) }
    }

    public var relations: [Record] {
        (world.raw["relations"]?.array ?? []).compactMap { $0.object.map(Record.init) }
            .filter { visible($0.status) && before($0["from"]) }
    }

    /// Scenes the reader has reached, in reading order.
    public var readScenes: [Scene] {
        scenes.filter { $0["status"] != "draft" || options.includeDrafts }
            .filter { options.asOf == nil || (cal.day($0.date) ?? Int.min) <= options.asOf! }
            .sorted { ($0.book, $0.chapter, $0.order ?? Int.max, $0.id) < ($1.book, $1.chapter, $1.order ?? Int.max, $1.id) }
    }

    /// Where each entry first appears and how often it is named, from the scenes the reader has reached.
    public func appearances() -> [String: (first: Scene, count: Int)] {
        let idx = MentionIndex(entities: world.entities, language: world.language)
        var out: [String: (first: Scene, count: Int)] = [:]
        for sc in readScenes {
            var ids = idx.scan(sc.proseBody as NSString).map(\.entity)
            ids += sc.present
            for id in Set(ids) {
                let n = ids.filter { $0 == id }.count
                if let o = out[id] { out[id] = (o.first, o.count + n) } else { out[id] = (sc, n) }
            }
        }
        return out
    }

    public func bookTitle(_ n: Int) -> String {
        for b in world.raw["books"]?.array ?? [] {
            if let o = b.object, Int(o["number"]?.number ?? 0) == n, let t = o["title"]?.string { return "Book \(n): \(t)" }
        }
        return "Book \(n)"
    }

    /// Dates of a life or a founding, without what the reader may not know yet.
    public func lifeLine(_ e: Record) -> String {
        var parts: [String] = []
        if let b = e["born"] { parts.append("born \(b)") }
        if let f = e["founded"] { parts.append("founded \(f)") }
        if let d = e["died"], before(d) { parts.append("died \(d)") }
        if let x = e["ended"] ?? e["closed"], before(x) { parts.append("ended \(x)") }
        if let a = options.asOf, let b = cal.day(e["born"]), e["died"].flatMap(cal.day).map({ $0 > a }) ?? true {
            parts.append("\(cal.years(from: b, to: a)) on \(cal.format(a))")
        }
        return parts.joined(separator: ", ")
    }

    public func name(_ id: String?) -> String? { world.entity(id).map(\.name) }
    /// A fact value, with an entry id (a place, a person) shown as its name.
    public func value(_ f: Record) -> String { let v = f["value"] ?? ""; return name(v) ?? v }

    public func span(_ from: String?, _ until: String?) -> String {
        let u = until.flatMap { before($0) ? $0 : nil }
        switch (from, u) {
        case let (f?, u?): return "\(f) to \(u)"
        case let (f?, nil): return "from \(f)"
        case let (nil, u?): return "until \(u)"
        default: return "always"
        }
    }

    /// The value of every attribute on a day, canon first.
    public func state(_ id: String, on day: Int) -> [(attribute: String, value: String)] {
        var seen: [String: String] = [:]
        for f in world.facts(for: id, on: day).filter({ visible($0.status) }).sorted(by: { $0.isCanon && !$1.isCanon }) {
            if let a = f["attribute"], seen[a] == nil { seen[a] = value(f) }
        }
        return seen.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    public var scopeLine: String {
        (options.asOf.map { "As the reader knows it on \(cal.format($0, era: true))" } ?? "Everything in the Codex")
            + (options.includeDrafts ? ", drafts included." : ", canon only.")
    }
}

// MARK: - Series bible

public enum SeriesBible {
    /// The bible as a Book: one chapter per section, each entry a heading with its facts as a list, so the
    /// workshop's PDF and EPUB writers lay it out like the manuscript.
    public static func book(_ v: WorldView, author: String) -> Book {
        let seen = v.appearances()
        var chapters: [Book.Chapter] = []
        chapters.append(Book.Chapter(part: nil, title: "About This Bible", scenes: [about(v)]))
        for s in PublishSection.allCases where v.options.sections.contains(s) {
            var text = ""
            switch s {
            case .timeline:
                for e in v.events {
                    text += "- **\(e["date"] ?? "undated")** \(e.name)\(e["note"].map { ". " + $0 } ?? "")\n"
                }
            case .relations:
                for r in v.relations {
                    text += "- **\(v.name(r["a"]) ?? r["a"] ?? "") and \(v.name(r["b"]) ?? r["b"] ?? "")**: \(r["kind"] ?? "relation"), \(v.span(r["from"], r["until"]))\(r["note"].map { ". " + $0 } ?? "")\n"
                }
            default:
                for e in v.entries where s.holds(e["kind"] ?? "") {
                    text += entryMarkdown(e, v, seen: seen[e.id]) + "\n"
                }
            }
            if !text.isEmpty { chapters.append(Book.Chapter(part: nil, title: s.title, scenes: [text])) }
        }
        return Book(title: v.world.name, subtitle: "Series Bible", author: author, language: v.world.language,
                    identifier: "urn:uuid:" + Workshop.stableUUID("\(v.world.name)|bible|\(v.options.asOf.map(String.init) ?? "all")"),
                    chapters: chapters)
    }

    static func about(_ v: WorldView) -> String {
        let n = v.entries.count, ev = v.events.count
        return """
        \(v.scopeLine) \(n) entries, \(ev) events, \(v.readScenes.count) scenes read for first appearances.

        Facts carry the date they start and, where it is already known, the date they end. The source line says where the canon comes from.
        """
    }

    static func entryMarkdown(_ e: Record, _ v: WorldView, seen: (first: Scene, count: Int)?) -> String {
        var o = "## \(e.name)\n"
        var line = [e["kind"].map { $0.capitalized }]
        line.append(v.name(e["family"]))
        line.append(v.lifeLine(e).isEmpty ? nil : v.lifeLine(e))
        if !e.isCanon { line.append("draft") }
        o += "*" + line.compactMap { $0 }.joined(separator: " · ") + "*\n"
        let aka = e.list("aliases")
        if !aka.isEmpty { o += "Also: \(aka.joined(separator: ", ")).\n" }
        let parents = e.list("parents").compactMap { v.name($0) }
        if !parents.isEmpty { o += "Child of \(parents.joined(separator: " and ")).\n" }
        if let s = e["seat"], let n = v.name(s) { o += "Seat: \(n).\n" }
        if let note = e["note"] { o += note + "\n" }
        for f in v.facts(e.id) {
            o += "- **\(f["attribute"] ?? "")**: \(v.value(f)) (\(v.span(f["from"], f["until"]))\(f["source"].map { "; " + $0 } ?? ""))\n"
        }
        if let s = seen {
            o += "First appears in \(v.bookTitle(s.first.book)), chapter \(s.first.chapter), “\(s.first.title)”; named \(s.count) time\(s.count == 1 ? "" : "s").\n"
        }
        return o
    }
}

// MARK: - Static wiki

public enum StaticWiki {
    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// A folder of plain HTML pages that open from disk or any web host: index, one page per entry, timeline.
    /// No script, no web font, nothing loaded from elsewhere.
    public static func files(_ v: WorldView) -> [(path: String, data: Data)] {
        let seen = v.appearances()
        let ids = Set(v.entries.map(\.id))
        func link(_ id: String?, _ prefix: String) -> String? {
            guard let id, let n = v.name(id) else { return nil }
            return ids.contains(id) ? "<a href=\"\(prefix)\(id).html\">\(esc(n))</a>" : esc(n)
        }
        func page(_ title: String, _ body: String, root: String) -> Data {
            Data("""
            <!doctype html>
            <html lang="\(v.world.language)"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(esc(title))</title><link rel="stylesheet" href="\(root)style.css"></head>
            <body><header><a href="\(root)index.html">\(esc(v.world.name))</a> <span>\(esc(v.scopeLine))</span></header>
            <main>\(body)</main>
            <footer>Made with Lorewright. A static copy: it does not change when the world does.</footer></body></html>
            """.utf8)
        }
        var out: [(String, Data)] = [("style.css", Data(css.utf8))]
        var index = "<h1>\(esc(v.world.name))</h1>"
        for s in PublishSection.allCases where v.options.sections.contains(s) {
            switch s {
            case .timeline:
                index += "<h2><a href=\"timeline.html\">Timeline</a></h2><p>\(v.events.count) events.</p>"
                var t = "<h1>Timeline</h1><ol class=\"timeline\">"
                for e in v.events {
                    t += "<li><b>\(esc(e["date"] ?? "undated"))</b> \(esc(e.name))\(e["note"].map { "<br><span>\(esc($0))</span>" } ?? "")</li>"
                }
                out.append(("timeline.html", page("Timeline", t + "</ol>", root: "")))
            case .relations:
                guard !v.relations.isEmpty else { continue }
                index += "<h2>\(s.title)</h2><ul>"
                for r in v.relations {
                    index += "<li>\(link(r["a"], "e/") ?? "") and \(link(r["b"], "e/") ?? ""): \(esc(r["kind"] ?? "")), \(esc(v.span(r["from"], r["until"])))</li>"
                }
                index += "</ul>"
            default:
                let list = v.entries.filter { s.holds($0["kind"] ?? "") }
                guard !list.isEmpty else { continue }
                index += "<h2>\(s.title)</h2><ul class=\"cols\">" + list.map { "<li>\(link($0.id, "e/")!)</li>" }.joined() + "</ul>"
            }
        }
        out.insert(("index.html", page(v.world.name, index, root: "")), at: 1)
        for e in v.entries {
            var b = "<h1>\(esc(e.name))</h1><p class=\"meta\">"
            b += [e["kind"].map { esc($0.capitalized) }, link(e["family"], ""), v.lifeLine(e).isEmpty ? nil : esc(v.lifeLine(e))].compactMap { $0 }.joined(separator: " · ")
            b += "</p>"
            let aka = e.list("aliases")
            if !aka.isEmpty { b += "<p>Also: \(esc(aka.joined(separator: ", ")))</p>" }
            let parents = e.list("parents").compactMap { link($0, "") }
            if !parents.isEmpty { b += "<p>Child of \(parents.joined(separator: " and "))</p>" }
            if let note = e["note"] { b += "<p>\(esc(note))</p>" }
            let facts = v.facts(e.id)
            if !facts.isEmpty {
                b += "<table><tr><th>Fact</th><th>Value</th><th>When</th><th>Source</th></tr>"
                for f in facts {
                    b += "<tr><td>\(esc(f["attribute"] ?? ""))</td><td>\(esc(v.value(f)))</td><td>\(esc(v.span(f["from"], f["until"])))</td><td>\(esc(f["source"] ?? ""))</td></tr>"
                }
                b += "</table>"
            }
            let members = v.entries.filter { $0["family"] == e.id }
            if !members.isEmpty { b += "<h2>Members</h2><ul class=\"cols\">" + members.map { "<li>\(link($0.id, "")!)</li>" }.joined() + "</ul>" }
            if let s = seen[e.id] {
                b += "<p class=\"meta\">First appears in \(esc(v.bookTitle(s.first.book))), chapter \(s.first.chapter), “\(esc(s.first.title))”. Named \(s.count) time\(s.count == 1 ? "" : "s").</p>"
            }
            out.append(("e/\(e.id).html", page(e.name, b, root: "../")))
        }
        return out
    }

    static let css = """
    :root{--paper:#F6F2E8;--ink:#1F2A2E;--dim:#5B6B70;--accent:#0E5560;--line:#D9D1BF}
    @media (prefers-color-scheme:dark){:root{--paper:#152024;--ink:#ECE6D8;--dim:#A9B8BB;--accent:#7FC4C9;--line:#2C3B40}}
    body{margin:0;background:var(--paper);color:var(--ink);font:17px/1.55 Georgia,"Iowan Old Style",serif}
    header,footer{padding:14px 28px;border-bottom:1px solid var(--line);font:14px -apple-system,system-ui,sans-serif;color:var(--dim)}
    footer{border-top:1px solid var(--line);border-bottom:0;margin-top:40px}
    header a{font-weight:600;color:var(--ink);margin-right:12px;text-decoration:none}
    main{max-width:760px;margin:0 auto;padding:12px 28px}
    a{color:var(--accent)} h1{font-size:34px;margin:18px 0 6px} h2{font-size:21px;margin-top:28px}
    .meta{color:var(--dim);font-style:italic} .cols{columns:2 220px;padding-left:18px}
    table{border-collapse:collapse;width:100%;font-size:15px} td,th{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}
    th{color:var(--dim);font-weight:600} .timeline li{margin-bottom:8px} .timeline span{color:var(--dim)}
    """
}

// MARK: - Game engine JSON

public enum GameExport {
    /// The world as plain data for a game engine or a script: days as integers (day 0 is 1st of the first month,
    /// year 0), every fact as a state with a start and end day, coordinates in map pixels of the canonical map.
    public static func json(_ v: WorldView) throws -> Data {
        let cal = v.cal
        func date(_ s: String?) -> Any {
            guard let s else { return NSNull() }
            return ["text": s, "day": cal.day(s).map { $0 as Any } ?? NSNull()]
        }
        var entities: [[String: Any]] = []
        for e in v.entries {
            var o: [String: Any] = ["id": e.id, "name": e.name, "kind": e["kind"] ?? "", "status": e.status, "aliases": e.list("aliases")]
            for k in ["born", "died", "founded", "ended", "closed"] where e[k] != nil && v.before(e[k]) { o[k] = date(e[k]) }
            for k in ["family", "seat", "sex", "note"] { if let x = e[k] { o[k] = x } }
            if !e.list("parents").isEmpty { o["parents"] = e.list("parents") }
            if let c = e.raw["coords"]?.array, c.count == 2, let x = c[0].number, let y = c[1].number { o["coords"] = [x, y] }
            o["states"] = v.facts(e.id).map { f -> [String: Any] in
                ["attribute": f["attribute"] ?? "", "value": f["value"] ?? "", "from": date(f["from"]),
                 "until": v.before(f["until"]) ? date(f["until"]) : NSNull(), "canon": f.isCanon, "source": f["source"] ?? ""]
            }
            entities.append(o)
        }
        let root: [String: Any] = [
            "format": "lorewright-game/1",
            "world": v.world.name,
            "scope": v.scopeLine,
            "asOfDay": v.options.asOf.map { $0 as Any } ?? NSNull(),
            "calendar": ["era": cal.era, "months": cal.months, "monthLengths": cal.monthLengths, "weekdays": cal.weekdays, "daysPerYear": cal.daysPerYear],
            "travelMilesPerDay": v.world.travelSpeed,
            "entities": entities,
            "events": v.events.map { ["id": $0.id, "name": $0.name, "date": date($0["date"]), "note": $0["note"] ?? ""] as [String: Any] },
            "relations": v.relations.map { ["a": $0["a"] ?? "", "b": $0["b"] ?? "", "kind": $0["kind"] ?? "", "from": date($0["from"]),
                                            "until": v.before($0["until"]) ? date($0["until"]) : NSNull()] as [String: Any] },
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
