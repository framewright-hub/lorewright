import Foundation
import PDFKit
import LorewrightCore
import CoreGraphics
import ImageIO

// Checks a world folder and runs the self-tests of the app's features.
//
//   lw-check [--self-test]            self-tests only, on the frozen fixture Fixtures/saltmarch-world
//   lw-check <world folder> [options] the world check, then the self-tests (leave them out with --no-self-test)
//
// The world check works on any world: Guardian against <world>/key.json (rules found, on purpose marked, no trap
// sprung, nothing unexpected), every scene finding anchored in its text, and world integrity (ids, references,
// dates, maps, comments). The self-tests are bound to The Saltmarch Cycle and always read the fixture, found from
// the current folder or from the folder of the lw-check binary upwards.
// Options: --quiet (no list of findings), --verbose, --no-self-test, --self-test, --ai <provider[:model]> [--ai-dump],
//          --report-out <file>, --book-out <folder>, --publish-out <folder> (these three write the given world).
// Exit 0 when everything that ran passed, 1 when something failed, 2 on a usage error.

let argv = Array(CommandLine.arguments.dropFirst())
let valued: Set<String> = ["--ai", "--report-out", "--book-out", "--publish-out"]
let switches: Set<String> = ["--quiet", "--verbose", "--self-test", "--no-self-test", "--ai-dump"]
func usage(_ why: String) -> Never {
    print("lw-check: \(why)\nusage: lw-check [--self-test]\n       lw-check <world folder> [--quiet] [--verbose] [--no-self-test] [--ai <provider[:model]> [--ai-dump]] [--report-out <file>] [--book-out <folder>] [--publish-out <folder>]")
    exit(2)
}
func opt(_ k: String) -> String? { argv.firstIndex(of: k).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil } }
var positional: [String] = []
do {
    var i = 0
    while i < argv.count {
        let a = argv[i]
        if valued.contains(a) { if i + 1 >= argv.count { usage("\(a) needs a value") }; i += 2; continue }
        if a.hasPrefix("--") { if !switches.contains(a) { usage("unknown option \(a)") }; i += 1; continue }
        positional.append(a); i += 1
    }
}
if positional.count > 1 { usage("one world folder at a time, got \(positional.joined(separator: ", "))") }
let target = positional.first
let quiet = argv.contains("--quiet"), verbose = argv.contains("--verbose")
let runSelfTest = target == nil || !argv.contains("--no-self-test")
if target == nil, argv.contains("--no-self-test") { usage("--no-self-test needs a world folder") }
if target == nil, let o = ["--ai", "--report-out", "--book-out", "--publish-out"].first(where: { argv.contains($0) }) { usage("\(o) needs a world folder") }

// The package root: the first of the current folder and the binary's folders upwards that holds the fixture.
let fixtureName = "Fixtures/saltmarch-world"
let root: URL? = {
    var c = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
    if var u = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
        while u.path != "/" { c.append(u); u = u.deletingLastPathComponent() }
    }
    return c.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(fixtureName).appendingPathComponent("world.json").path) }
}()

/// Guardian findings against <world>/key.json; nil when the folder has no key. Match key: rule, scene, entity.
func compareKey(_ url: URL, _ issues: [Issue], list: Bool) -> Bool? {
    let keyURL = url.appendingPathComponent("key.json")
    guard FileManager.default.fileExists(atPath: keyURL.path) else { return nil }
    guard let data = try? Data(contentsOf: keyURL), let key = try? JSONDecoder().decode([String: JSONValue].self, from: data) else {
        print("key.json: UNREADABLE (not a JSON object)"); return false
    }
    func k(_ r: Record) -> String { "\(r["rule"] ?? "")|\(r["scene"] ?? "")|\(r["entity"] ?? "")" }
    func k(_ i: Issue) -> String { "\(i.rule)|\(i.scene ?? "")|\(i.entity)" }
    func recs(_ n: String) -> [Record] { (key[n]?.array ?? []).compactMap { $0.object.map(Record.init) } }
    func where_(_ r: Record) -> String { "[\(r["rule"] ?? "?")] \(r["scene"] ?? "data") \(r["entity"].map { $0.isEmpty ? "(scene date)" : $0 } ?? "?")" }
    let found = Dictionary(issues.map { (k($0), $0) }, uniquingKeysWith: { a, _ in a })
    let expected = recs("rules"), purpose = recs("onPurpose"), traps = recs("traps")
    let miss = expected.filter { found[k($0)] == nil }
    let phit = purpose.filter { found[k($0)]?.onPurpose == true }
    let sprung = traps.filter { found[k($0)] != nil }
    let known = Set(expected.map(k) + purpose.map(k))
    let extra = issues.filter { !known.contains(k($0)) }
    print("Rule errors found: \(expected.count - miss.count)/\(expected.count)  missed: \(miss.isEmpty ? "none" : miss.map(\.id).joined(separator: ", "))")
    print("On purpose found and marked: \(phit.count)/\(purpose.count)")
    print("Traps sprung: \(sprung.count)/\(traps.count) \(sprung.map(\.id).joined(separator: ", "))")
    print("Unexpected reports (false alarms): \(extra.count)")
    if list {
        for r in miss { print("MISSED \(r.id) \(where_(r)): no such finding") }
        for r in purpose where found[k(r)]?.onPurpose != true {
            print("NOT MARKED \(r.id) \(where_(r)): \(found[k(r)] == nil ? "no such finding" : "found, but no onPurpose record in world.json matches it")")
        }
        for r in sprung { print("TRAP SPRUNG \(r.id) \(where_(r)): \(found[k(r)]?.message ?? "")") }
        for x in extra { print("UNEXPECTED [\(x.rule)] \(x.scene ?? "data") \(x.entity.isEmpty ? "(scene date)" : x.entity): \(x.message)") }
    }
    return miss.isEmpty && phit.count == purpose.count && sprung.isEmpty && extra.isEmpty
}

/// Guardian reports per scope: the whole manuscript holds every finding, chapters split them without loss,
/// and every scene finding is anchored in its scene's text (a scene's own date outside the range needs no words).
func reportCheck(_ world: World, _ scenes: [Scene], _ issues: [Issue]) -> (ok: Bool, markdown: String) {
    let scopes = ReportScope.scopes(of: scenes)
    let whole = GuardianReport(world: world, scenes: scenes, issues: issues, scope: .all)
    let chapterSum = scopes.filter { $0.chapter != nil }.map { GuardianReport(world: world, scenes: scenes, issues: issues, scope: $0).open.count }.reduce(0, +)
    let worldData = issues.filter { $0.scene == nil && !$0.onPurpose }.count
    let md = whole.markdown(worldName: world.name, bookTitles: [:])
    let bodies = Dictionary(scenes.map { ($0.id, $0.body) }, uniquingKeysWith: { a, _ in a })
    var loose: [String] = []
    for i in issues {
        guard let sid = i.scene else { continue }
        if let q = i.quote, bodies[sid]?.contains(q) == true { continue }
        if i.rule == "range" && i.entity.isEmpty { continue }
        let name = world.entity(i.entity)?.name ?? i.entity
        loose.append(i.quote.map { "[\(i.rule)] \(sid) \(i.entity): «\($0)» is not in the scene text" }
            ?? "[\(i.rule)] \(sid) \(i.entity): no quote, \(name) is never named in the scene text (or the name breaks across a line)")
    }
    let marked = !issues.contains { $0.onPurpose } || md.contains("Marked on purpose")
    let ok = whole.open.count == issues.filter { !$0.onPurpose }.count && chapterSum + worldData == whole.open.count && marked && loose.isEmpty
    print("Guardian report: \(ok ? "ok" : "WRONG") (\(scopes.count) scopes, \(whole.open.count) open in all, \(chapterSum) across chapters + \(worldData) world data; every scene finding anchored in its text: \(loose.isEmpty ? "yes" : "NO"))")
    for l in loose { print("  NOT ANCHORED " + l) }
    return (ok, md)
}

/// What any world must hold together: ids, references, dates, maps, comments. Every offender is printed.
/// A broken reference that the Guardian already reports for the same entry, event or map (family, geography,
/// history, maps: a planted error in the key) is listed as left to the Guardian and does not fail the check.
func integrity(_ store: ProjectStore, _ world: World, _ scenes: [Scene], _ issues: [Issue]) -> Bool {
    var bad: [String] = [], warn: [String] = [], covered: [String] = []
    let reported = Set(issues.filter { $0.scene == nil }.map(\.entity))
    func flag(_ msg: String, _ owners: [String?]) {
        if owners.contains(where: { $0.map(reported.contains) ?? false }) { covered.append(msg) } else { bad.append(msg) }
    }
    let cal = world.calendar
    func dupes(_ ids: [String]) -> [(String, Int)] { Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.map { ($0.key, $0.value.count) }.sorted { $0.0 < $1.0 } }
    func describe(_ e: Error) -> String {
        func at(_ p: [CodingKey]) -> String { p.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined() }
        switch e as? DecodingError {
        case .keyNotFound(let k, let c)?: return "missing key \(at(c.codingPath + [k]))"
        case .typeMismatch(_, let c)?, .valueNotFound(_, let c)?, .dataCorrupted(let c)?:
            let why = (c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? c.debugDescription
            return c.codingPath.isEmpty ? why : "\(at(c.codingPath)): \(why)"
        default: return "\(e)"
        }
    }
    let ents = Dictionary(world.entities.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let events = Set(world.events.map(\.id))
    let sceneIDs = Set(scenes.map(\.id))
    let borders = Geography.allBorders(world)
    let rawMaps = world.raw["maps"]?.array ?? []
    let maps = world.maps
    func need(_ id: String?, _ what: String, kinds: Set<String> = [], owner: String? = nil) {
        guard let id, !id.isEmpty else { return }
        guard let e = ents[id] else { flag("\(what): \(id) is not an entry", [owner, id]); return }
        if !kinds.isEmpty, !kinds.contains(e.kind) { flag("\(what): \(id) is a \(e.kind), not a \(kinds.sorted().joined(separator: " or "))", [owner, id]) }
    }
    func statusOK(_ r: Record, _ what: String) {
        if let s = r["status"], !["canon", "draft", "decide"].contains(s) { bad.append("\(what): status \"\(s)\" (canon, draft or decide)") }
    }
    // entries
    for e in world.entities where e.id.isEmpty { bad.append("an entry without an id (\(e.name))") }
    for (d, n) in dupes(world.entities.map(\.id)) { bad.append("entry id \(d) is used \(n) times") }
    for e in world.entities {
        let w = "entry \(e.id)"
        if e.id.contains(",") { bad.append("\(w): a comma in the id breaks the present list of scenes") }
        if e.kind.isEmpty { bad.append("\(w): no kind") }
        statusOK(e, w)
        for p in e.list("parents") { need(p, "\(w) parents", kinds: ["person"], owner: e.id) }
        if !e.list("parents").isEmpty, e.kind != "person" { bad.append("\(w): parents on a \(e.kind)") }
        need(e["family"], "\(w) family", owner: e.id); need(e["continent"], "\(w) continent", kinds: ["continent"], owner: e.id)
        need(e["capital"], "\(w) capital", kinds: ["place"], owner: e.id); need(e["seat"], "\(w) seat", owner: e.id)
        if let s = e["sex"], !["M", "F"].contains(s) { warn.append("\(w): sex \"\(s)\" is read only as M or F") }
        if e.raw["coords"] != nil, world.coords(e.id) == nil { bad.append("\(w): coords must be two numbers [x, y]") }
        if (e["note"] ?? "").contains("http://") || (e["note"] ?? "").contains("https://") { bad.append("\(w): a web link in the note (the static wiki must not link out)") }
    }
    let persons = world.entities.filter { $0.kind == "person" }
    for (n, _) in dupes(persons.map(\.name)) {
        bad.append("two or more persons named \(n) (\(persons.filter { $0.name == n }.map(\.id).joined(separator: ", "))): GEDCOM matches people by name")
    }
    // facts, relations, borders, events
    let factIDs = world.facts.map(\.id), relations = world.relations
    for (d, n) in dupes(factIDs) { bad.append("fact id \(d) is used \(n) times") }
    for f in world.facts {
        let w = "fact \(f.id.isEmpty ? "(no id)" : f.id)"
        need(f["entity"], "\(w) entity", owner: f.id); if (f["entity"] ?? "").isEmpty { bad.append("\(w): no entity") }
        if (f["attribute"] ?? "").isEmpty { bad.append("\(w): no attribute") }
        statusOK(f, w)
        if ["location", "ruledBy", "spouse"].contains(f["attribute"] ?? "") { need(f["value"], "\(w) \(f["attribute"]!)", owner: f["entity"]) }
        if let v = f.raw["firm"], v.bool == nil { bad.append("\(w): firm must be true or false, not \(v)") }
    }
    for (d, n) in dupes(relations.map(\.id)) { bad.append("relation id \(d) is used \(n) times") }
    for r in relations {
        let w = "relation \(r.id.isEmpty ? "(no id)" : r.id)"
        need(r["a"], "\(w) a", owner: r["b"]); need(r["b"], "\(w) b", owner: r["a"]); statusOK(r, w)
        if (r["a"] ?? "").isEmpty || (r["b"] ?? "").isEmpty || (r["kind"] ?? "").isEmpty { bad.append("\(w): a, b and kind are needed") }
    }
    for (d, n) in dupes(borders.map(\.id)) { bad.append("border id \(d) is used \(n) times") }
    for b in borders {
        let w = "border \(b.id.isEmpty ? "(no id)" : b.id)"
        need(b["a"], "\(w) a", owner: b["b"]); need(b["b"], "\(w) b", owner: b["a"]); statusOK(b, w)
        if !["land", "river", "mountains", "coast", "sea"].contains(b["kind"] ?? "") { bad.append("\(w): kind \"\(b["kind"] ?? "")\" (land, river, mountains, coast or sea)") }
    }
    let written = Set(factIDs + relations.map(\.id) + borders.map(\.id))
    for (d, n) in dupes(world.events.map(\.id)) { bad.append("event id \(d) is used \(n) times") }
    for e in world.events {
        let w = "event \(e.id.isEmpty ? "(no id)" : e.id)"
        statusOK(e, w)
        need(e["place"], "\(w) place", owner: e.id); need(e["by"], "\(w) by", owner: e.id)
        for s in e.list("subjects") { need(s, "\(w) subjects", owner: e.id) }
        for s in e.list("results") { need(s, "\(w) results", owner: e.id) }
        for c in e.list("causedBy") where !events.contains(c) { bad.append("\(w) causedBy: \(c) is not an event") }
        for m in e.list("made") where !written.contains(m) { bad.append("\(w) made: \(m) is not a fact, relation or border") }
    }
    for p in world.onPurpose {
        let w = "onPurpose \(p["rule"] ?? "?")|\(p["scene"] ?? "")|\(p["entity"] ?? "")"
        if let s = p["scene"], !s.isEmpty, !sceneIDs.contains(s) { bad.append("\(w): scene \(s) does not exist") }
        if let e = p["entity"], !e.isEmpty, ents[e] == nil, !events.contains(e), !maps.contains(where: { $0.id == e }) { bad.append("\(w): \(e) is not an entry, event or map") }
    }
    // dates: every date the app reads must be readable in the world's calendar
    let unread = CalendarChange.plan(world: world, scenes: [], to: WorldCalendar.preset(.real)).filter { $0.new == nil }
    for u in unread { bad.append("\(u.group) \(u.owner) \(u.key): \"\(u.old)\" is not a date in \(cal.name)") }
    // maps: one map that does not decode empties the whole list in the app
    if maps.count != rawMaps.count {
        for (i, m) in rawMaps.enumerated() {
            do { _ = try JSONDecoder().decode(AtlasMap.self, from: JSONEncoder().encode(m)) }
            catch { bad.append("map #\(i + 1) \(m.object?["id"]?.string ?? "(no id)") does not decode, so the app shows no maps at all: \(describe(error))") }
        }
    }
    let mapIDs = Set(maps.map(\.id))
    for (d, n) in dupes(maps.map(\.id)) { bad.append("map id \(d) is used \(n) times") }
    for (p, n) in dupes(maps.compactMap(\.place)) { flag("\(n) maps for the place \(p) (one map per place)", [p] + maps.filter { $0.place == p }.map(\.id)) }
    for m in maps {
        let w = "map \(m.id)"
        need(m.place, "\(w) place", kinds: ["continent", "state", "place"], owner: m.id)
        if let p = m.parent, !mapIDs.contains(p) { flag("\(w) parent: \(p) is not a map", [m.id, p]) }
        if m.parent != nil, (m.rect?.count ?? 0) != 3 { bad.append("\(w): a parent needs rect [x, y, width]") }
        if m.versions.isEmpty { bad.append("\(w): no versions") }
        if !m.versions.isEmpty, !m.versions.contains(where: { $0.version == m.canonical }) { warn.append("\(w): canonical \(m.canonical) is not one of its versions") }
        for v in m.versions {
            switch Atlas.check(v, world: store.url) {
            case .missing: bad.append("\(w) v\(v.version): file \(v.file) is missing")
            case .changed(let sha): bad.append("\(w) v\(v.version): sha256 of \(v.file) is \(sha), not \(v.sha256)")
            case .unchanged: break
            }
            if v.width <= 0 || v.height <= 0 { bad.append("\(w) v\(v.version): width and height must be the image's size") }
            if let p = LandMask.problem(v, world: store.url) { bad.append("\(w) v\(v.version): \(p)") }
            if let f = v.from, cal.day(f) == nil && cal.range(f) == nil { bad.append("\(w) v\(v.version) from: \"\(f)\" is not a date") }
        }
        for l in m.layers ?? [] { for f in l.features {
            if let e = f.entity { need(e, "\(w) layer \(l.id) feature \(f.id) entity", owner: m.id) }
            for (k, d) in [("from", f.from), ("until", f.until)] { if let d, cal.day(d) == nil && cal.range(d) == nil { bad.append("\(w) layer \(l.id) feature \(f.id) \(k): \"\(d)\" is not a date") } }
        } }
    }
    // scenes
    for (d, n) in dupes(scenes.map(\.id)) { bad.append("scene id \(d) is used by \(n) files") }
    var undated: [String] = [], placeless: [String] = []
    for s in scenes {
        let w = "scene \(s.id)"
        if s.fileName != "\(s.id).md" { warn.append("\(w): file \(s.fileName), the convention is <id>.md") }
        if let d = s.date { if cal.day(d) == nil { bad.append("\(w) date: \"\(d)\" is not a day in \(cal.name)") } } else { undated.append(s.id) }
        if let p = s.place { need(p, "\(w) place") } else { placeless.append(s.id) }
        need(s.pov, "\(w) pov", kinds: ["person"])
        for p in s.present { need(p, "\(w) present") }
        if Scene.parse(s.serialized(), fileName: s.fileName).serialized() != s.serialized() { bad.append("\(w): the Markdown does not read back the same (front matter)") }
    }
    if !undated.isEmpty { warn.append("scenes without a date, the Guardian skips them: \(undated.joined(separator: ", "))") }
    if !placeless.isEmpty { warn.append("scenes without a place: \(placeless.joined(separator: ", "))") }
    // comments: one bad record and the app shows none
    var nComments = 0
    let cURL = store.url.appendingPathComponent("comments.json")
    if let d = try? Data(contentsOf: cURL) {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        do {
            let cs = try dec.decode([SceneComment].self, from: d)
            nComments = cs.count
            for (id, n) in dupes(cs.map(\.id)) { bad.append("comment id \(id) is used \(n) times") }
            for c in cs {
                guard let s = scenes.first(where: { $0.id == c.scene }) else { bad.append("comment \(c.id): scene \(c.scene) does not exist"); continue }
                if !s.body.contains(c.quote) { bad.append("comment \(c.id): «\(c.quote)» is not in \(c.scene)") }
            }
        } catch { bad.append("comments.json does not decode, so the app shows no comments: \(describe(error))") }
    }
    // the answer key points at scenes and entries that exist
    if let d = try? Data(contentsOf: store.url.appendingPathComponent("key.json")), let key = try? JSONDecoder().decode([String: JSONValue].self, from: d) {
        for part in ["rules", "onPurpose", "traps", "ai"] {
            for r in (key[part]?.array ?? []).compactMap({ $0.object.map(Record.init) }) {
                let w = "key.json \(part) \(r.id.isEmpty ? "(no id)" : r.id)"
                if let s = r["scene"], !s.isEmpty, !sceneIDs.contains(s) { bad.append("\(w): scene \(s) does not exist") }
                if part != "ai", let e = r["entity"], !e.isEmpty, ents[e] == nil, !events.contains(e), !mapIDs.contains(e), !issues.contains(where: { $0.entity == e }) {
                    bad.append("\(w): \(e) is not an entry, event or map") }
                if part != "ai", (r["rule"] ?? "").isEmpty { bad.append("\(w): no rule") }
            }
        }
    }
    let books = Set((world.raw["books"]?.array ?? []).compactMap { $0.object?["number"]?.number.map(Int.init) })
    if !books.isEmpty { for b in Set(scenes.map(\.book)).subtracting(books).sorted() { warn.append("book \(b) has scenes but no entry in books") } }
    print("World integrity: \(bad.isEmpty ? "ok" : "\(bad.count) PROBLEMS") (\(world.entities.count) entries, \(world.facts.count) facts, \(relations.count) relations, \(borders.count) borders, \(world.events.count) events, \(maps.count) of \(rawMaps.count) maps, \(scenes.count) scenes, \(nComments) comments; \(covered.count) left to the Guardian, \(warn.count) warnings)")
    for b in bad { print("  PROBLEM " + b) }
    for c in covered { print("  left to the Guardian " + c) }
    for w in warn { print("  warning " + w) }
    return bad.isEmpty
}

/// The world check for any folder: Guardian against the key, report anchoring, integrity, and the outputs asked for.
func checkWorld(_ url: URL) -> Bool {
    let store = ProjectStore(url: url)
    guard FileManager.default.fileExists(atPath: store.worldURL.path) else { usage("\(url.path) has no world.json") }
    let world: World, scenes: [Scene]
    do { world = try store.loadWorld() } catch { print("World: CANNOT READ world.json: \(error)"); return false }
    do { scenes = try store.loadScenes() } catch { print("World: CANNOT READ the manuscript: \(error)"); return false }
    let t0 = Date()
    let issues = Guardian.run(world: world, scenes: scenes)
    let ms = Date().timeIntervalSince(t0) * 1000
    let words = scenes.reduce(0) { $0 + $1.wordCount }
    print("World: \(world.entities.count) entries, \(world.facts.count) facts, \(world.events.count) events; manuscript \(scenes.count) scenes, \(words) words.")
    print("Guardian: \(issues.count) issues in \(String(format: "%.1f", ms)) ms.")
    var ok = compareKey(url, issues, list: !quiet) ?? { print("No key.json: findings are listed, not compared."); return true }()
    if !quiet {
        print("")
        for i in issues.sorted(by: { ($0.scene ?? "", $0.rule) < ($1.scene ?? "", $1.rule) }) {
            print("[\(i.rule)] \(i.scene ?? "data"): \(i.message)\(i.onPurpose ? " (marked on purpose)" : "")\(i.quote.map { " «\($0)»" } ?? "")")
        }
        print("")
    }
    let report = reportCheck(world, scenes, issues)
    ok = report.ok && ok
    ok = integrity(store, world, scenes, issues) && ok
    do {
        if let f = opt("--report-out") { try report.markdown.write(toFile: f, atomically: true, encoding: .utf8) }
        if let o = opt("--book-out") {
            let dir = URL(fileURLWithPath: o, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let b = Book.from(world: world, scenes: scenes, book: 1, author: "Lorewright Sample")
            for f in PrintFormat.allCases { let r = try Workshop.pdf(b, format: f, to: dir.appendingPathComponent("book-\(f.rawValue).pdf")); print("  \(f.rawValue): \(r.pages) pages, chapters at \(r.chapterPages)") }
            try Workshop.epub(b).write(to: dir.appendingPathComponent("book.epub"))
        }
        if let o = opt("--publish-out") {
            let out = URL(fileURLWithPath: o, isDirectory: true), all = WorldView(world: world, scenes: scenes)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            for f in StaticWiki.files(all) {
                let u = out.appendingPathComponent("wiki").appendingPathComponent(f.path)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try f.data.write(to: u)
            }
            _ = try Workshop.pdf(SeriesBible.book(all, author: "Test"), format: .trade, to: out.appendingPathComponent("bible.pdf"))
            try GameExport.json(all).write(to: out.appendingPathComponent("world-game.json"))
        }
    } catch { print("Output: FAILED \(error)"); ok = false }
    // Optional: run the AI questions from key.json against a real local model.
    // lw-check <world> --ai ollama:llama3.2:3b   (or apple, or lmstudio:<model>)
    if let a = opt("--ai") {
        let spec = a.split(separator: ":", maxSplits: 1).map(String.init)
        var s = AISettings(); s.enabled = true
        s.provider = AIProvider(rawValue: spec[0]) ?? .ollama
        if spec.count > 1 { s.model = spec[1] }
        let keyData = (try? Data(contentsOf: url.appendingPathComponent("key.json"))) ?? Data()
        let cases = ((try? JSONDecoder().decode(JSONValue.self, from: keyData))?.object?["ai"]?.array ?? []).compactMap(\.object)
        if cases.isEmpty { print("AI: no \"ai\" cases in key.json") }
        for c in cases {
            guard let id = c["id"]?.string, let sid = c["scene"]?.string, let sc = scenes.first(where: { $0.id == sid }) else { continue }
            let checks = AIContext.sentenceChecks(world: world, scene: sc, day: world.calendar.day(sc.date))
            if argv.contains("--ai-dump") { print("--- \(id): \(checks.count) sentences"); continue }
            let start = Date()
            let sem = DispatchSemaphore(value: 0)
            var out = ""
            Task {
                do {
                    let flags = try await AIClient.checkScene(checks, settings: s, confidential: world.raw["confidential"]?.bool ?? false, world: world.name)
                    out = flags.isEmpty ? "(nothing flagged)" : flags.map { "  * \($0.sentence.prefix(100))\n    -> \($0.reason.prefix(220))" }.joined(separator: "\n")
                } catch { out = "ERROR \(error)" }
                sem.signal()
            }
            sem.wait()
            print("=== \(id) \(sid): \(checks.count) sentences, \(String(format: "%.0f", Date().timeIntervalSince(start))) s\nexpected: \(c["why"]?.string ?? "")\n\(out)\n")
        }
    }
    return ok
}

var ok = true
if let t = target { ok = checkWorld(URL(fileURLWithPath: t)) }
if !runSelfTest { print(ok ? "\nlw-check: the world passed (self-tests left out)" : "\nlw-check: FAILED"); exit(ok ? 0 : 1) }

// Self-tests: everything below reads the frozen Saltmarch fixture, never the world given on the command line.
guard let root else {
    print("Self-tests: FAILED, \(fixtureName) not found from \(FileManager.default.currentDirectoryPath) or the folder of lw-check (run from the package root)")
    exit(1)
}
print("\nSelf-tests on \(fixtureName):")
let path = root.appendingPathComponent(fixtureName).path
let store = ProjectStore(url: URL(fileURLWithPath: path))
let world = try store.loadWorld()
let scenes = try store.loadScenes()
let issues = Guardian.run(world: world, scenes: scenes)
if compareKey(store.url, issues, list: true) != true { print("Fixture Guardian: WRONG against its key.json"); ok = false }
ok = reportCheck(world, scenes, issues).ok && ok
ok = integrity(store, world, scenes, issues) && ok

// Backups self-test (MVP E2) on a temporary copy, never on the world itself.
func backupSelftest() -> Bool {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("lw-backup-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: tmp) }
    do {
        try fm.copyItem(at: store.url, to: tmp)
        try? fm.removeItem(at: tmp.appendingPathComponent("backups"))
        let s = ProjectStore(url: tmp)
        let before = try s.loadScenes()
        try s.backup(reason: "test")
        var sc = before[0]; sc.body = "CHANGED"
        try s.save(scene: sc)
        guard let b = s.backups().first else { return false }
        try s.restore(b)
        let after = try s.loadScenes()
        let same = after.map(\.body) == before.map(\.body)
        // Rotation: 60 copies, one every 12 hours, must thin out and keep the newest.
        try? fm.removeItem(at: s.backupsURL)
        let now = Date()
        for i in 0..<60 { try s.backup(reason: "r", now: now.addingTimeInterval(Double(-i) * 43_200), prune: false) }
        s.prune(now: now)
        let left = s.backups()
        let rotated = left.count < 60 && left.count >= 10 && abs(left[0].date.timeIntervalSince(now)) < 1
        // Entry history: two versions, newest first.
        let e = try s.loadWorld().entities[0]
        try s.recordHistory(entry: e, facts: [], now: now.addingTimeInterval(-60))
        var e2 = e; e2.raw["name"] = .string("Renamed")
        try s.recordHistory(entry: e2, facts: [], now: now)
        let h = s.history(of: e.id)
        let hist = h.count == 2 && h[0].entry.name == "Renamed"
        print("Backups: restore \(same ? "ok" : "FAILED"), rotation \(rotated ? "ok" : "FAILED") (60 -> \(left.count)), entry history \(hist ? "ok" : "FAILED")")
        return same && rotated && hist
    } catch { print("Backups: FAILED \(error)"); return false }
}
ok = backupSelftest() && ok

// Import Inbox (MVP C2 to C5) on notes-import.md and on scene b1-c01-s1.
func inboxSelftest() -> Bool {
    let notesURL = store.url.appendingPathComponent("notes-import.md")
    guard let notes = try? String(contentsOf: notesURL, encoding: .utf8) else { return true }
    let found = InboxReader.read(notes, source: "notes-import.md", world: world)
    if verbose { for f in found { print("  [\(f.kind.rawValue)] \(f.name) \(f.attribute ?? "") \(f.value ?? "") \(f.canonValue.map { "(canon \($0))" } ?? "")") } }
    func has(_ k: Finding.Kind, _ test: (Finding) -> Bool) -> Bool { found.contains { $0.kind == k && test($0) } }
    let checks: [(String, Bool)] = [
        ("new person Old Mother Kett", has(.entry) { $0.name.contains("Kett") && $0.entityKind == "person" }),
        ("new place Saltpans of Orle", has(.entry) { $0.name.contains("Saltpans") && $0.entityKind == "place" }),
        ("sworn to Rhess adds a source", has(.source) { $0.canonFact == "f-sworn" }),
        ("conflict: green seal", has(.conflict) { $0.entity == "house-morrow" && $0.attribute == "seal" && $0.value == "green" }),
        ("conflict: one eighth tithe", has(.conflict) { $0.entity == "salt-tithe" && $0.value == "one eighth" }),
        ("alias the Heron already known", has(.known) { $0.entity == "ilvane-morrow" && $0.value == "the Heron" }),
        ("relation: Vael clerk of the Guild", has(.fact) { $0.entity == "orrin-vael" && $0.attribute == "clerkOf" && $0.value == "calder-guild" }),
    ]
    let hit = checks.filter(\.1).count
    let extra = found.count - hit
    print("Import Inbox: \(hit)/\(checks.count) expected from notes-import.md, \(extra) more\(checks.filter { !$0.1 }.map { "; MISSING " + $0.0 }.joined())")

    // C5: with Teodor's eye colour taken out of the Codex, the first scene proposes it, with its source.
    var w2 = world
    w2.facts.removeAll { $0.id == "f-eyes-teodor" }
    let sc = scenes.first { $0.id == "b1-c01-s1" }
    let mine = sc.map { InboxReader.read($0.body, source: "Book 1, ch. 1", world: w2, sceneDate: $0.date, manuscript: true) } ?? []
    let eyes = mine.contains { $0.kind == .fact && $0.entity == "teodor-morrow" && $0.attribute == "eyes" && $0.value == "grey" && $0.source == "Book 1, ch. 1" }
    let noise = mine.filter { $0.kind == .conflict || $0.kind == .source }.count
    print("Own manuscript: Teodor's grey eyes \(eyes ? "proposed with source" : "MISSING"), \(mine.filter { $0.kind == .fact }.count) fact proposals, \(noise) conflicts (the Guardian handles those)")

    // C1: a scanned PDF (no text layer) in the test fixtures is read with OCR.
    var ocrOK = true
    let scan = root.appendingPathComponent("Tests/Fixtures/scanned-notes.pdf")
    if FileManager.default.fileExists(atPath: scan.path) {
        var pages = 0
        let t = InboxReader.pdfText(scan, ocrPages: &pages) ?? ""
        let fromScan = InboxReader.read(t, source: "scanned-notes.pdf", world: world)
        let same = Set(found.filter { $0.kind != .entry }.map(\.key)).subtracting(fromScan.map(\.key))
        ocrOK = pages > 0 && t.contains("Saltpans") && t.contains("Kett") && same.isEmpty
        print("OCR: \(pages) scanned page(s) read, \(t.split(whereSeparator: \.isWhitespace).count) words, \(fromScan.filter { $0.kind == .conflict }.count) conflicts, \(fromScan.count) findings, \(ocrOK ? "same facts as the text file" : "FAILED, missing \(same)")")
    }
    return hit == checks.count && eyes && noise == 0 && ocrOK
}
ok = inboxSelftest() && ok

// Calendars whose month names have spaces ("Month 1") must read back what they write.
let std = WorldCalendar.standard
let calOK = [0, 1, 40, std.daysPerYear * 612 + 75].allSatisfy { std.day(std.format($0)) == $0 } && std.day("Month 3 612") == 612 * std.daysPerYear + 2 * std.daysPerMonth
// B7: months of different length, a week, approximate dates
let greg = WorldCalendar(name: "G", era: "", months: ["January","February","March","April","May","June","July","August","September","October","November","December"],
                         monthLengths: [31,28,31,30,31,30,31,31,30,31,30,31], weekdays: ["Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"])
let saltCal = world.calendar
let b7 = [
    greg.daysPerYear == 365, greg.format(greg.day("1 March 2000")!) == "1 March 2000", greg.day("31 February 2000") == nil,
    greg.format(greg.day("31 December 1999")! + 1) == "1 January 2000",
    (0..<800).allSatisfy { greg.day(greg.format($0 * 7 + 3)) == $0 * 7 + 3 },
    greg.weekday(greg.day("Tuesday, 2 January 0")!) == "Tuesday",
    greg.day("about 540") == greg.day("540"), greg.isApproximate("winter 571"), !greg.isApproximate("14 May 571"),
    greg.range("winter 571")!.contains(greg.day("15 November 571")!), !greg.range("winter 571")!.contains(greg.day("15 May 571")!),
    greg.range("late 612")!.contains(greg.day("1 December 612")!),
    saltCal.day("14 Thaw 612") == 612 * 360 + 13,
    World.empty(name: "x", calendar: greg).calendar == greg,
]
print("Calendar B7: \(b7.filter { $0 }.count)/\(b7.count)")
ok = ok && !b7.contains(false)

// B5: full text (FTS5) and search by meaning, both without the network
do {
    let st = store
    let w = try! st.loadWorld(), scs = try! st.loadScenes()
    let t0 = Date()
    let idx = SearchIndex(docs: SearchIndex.docs(scenes: scs, world: w))
    let built = Date().timeIntervalSince(t0) * 1000
    let reach = idx.words("grey rea")
    let teo = idx.words("Teodor")
    let t1 = Date()
    let mean = idx.meaning("the mountain road is closed by snow")
    let meanMs = Date().timeIntervalSince(t1) * 1000
    let topMean = mean.prefix(5).map { idx.docs[$0.doc] }
    let b5 = [idx.available, !reach.isEmpty, idx.docs[reach[0].doc].text.lowercased().contains("grey rea"),
              teo.count >= 3, SearchIndex.meaningAvailable, !mean.isEmpty]
    print("Search B5: \(b5.filter { $0 }.count)/\(b5.count) (FTS5 \(idx.docs.count) documents in \(Int(built)) ms; \"grey rea\" \(reach.count) hits; meaning \(mean.count) hits in \(Int(meanMs)) ms)")
    if verbose {
        print("  checks:", b5, "teo", teo.count)
        for r in idx.meaning("the mountain road is closed by snow", minScore: -1).prefix(8) { print("  meaning:", String(format: "%.2f", r.score), idx.docs[r.doc].ref, idx.docs[r.doc].text.prefix(80)) }
    }
    ok = ok && !b5.contains(false)
}

// E1: the whole-project export is the world folder; opening the copy gives the same Codex and manuscript.
do {
    let src = store.url
    let dst = FileManager.default.temporaryDirectory.appendingPathComponent("lw-export-\(UUID().uuidString)")
    try! FileManager.default.copyItem(at: src, to: dst)
    defer { try? FileManager.default.trashItem(at: dst, resultingItemURL: nil) }
    let a = ProjectStore(url: src), b = ProjectStore(url: dst)
    let sameWorld = try! a.loadWorld().encoded() == b.loadWorld().encoded()
    let sa = try! a.loadScenes(), sb = try! b.loadScenes()
    let sameScenes = sa.map { $0.serialized() } == sb.map { $0.serialized() }
    // and a Markdown scene written back gives the same file
    let again = sa.allSatisfy { Scene.parse($0.serialized(), fileName: $0.fileName).serialized() == $0.serialized() }
    print("Export E1: world \(sameWorld ? "same" : "DIFFERENT"), \(sb.count) scenes \(sameScenes ? "same" : "DIFFERENT"), Markdown round trip \(again ? "same" : "DIFFERENT")")
    ok = ok && sameWorld && sameScenes && again
}
print("Calendar round trip: \(calOK ? "ok" : "FAILED")")
ok = calOK && ok

// AI gate (MVP D2, D3): every way out that must be closed is closed.
let gate = AIGate.selftest()
print("AI gate: \(gate.filter(\.1).count)/\(gate.count) checks pass\(gate.filter { !$0.1 }.map { "; FAILED " + $0.0 }.joined())")
let req = AIContext.request(world: world, scene: scenes.first { $0.id == "b2-c07-s1" }, question: "Is anything in this scene against the Codex?", purpose: "check", day: world.calendar.day("10 Thaw 612"))
let ctxOK = req.entities.contains("ilvane-morrow") && req.user.contains("age on this date: 24") && !req.user.contains("%% ")
print("AI context: \(req.entities.count) entries, \(req.bytes) bytes, \(ctxOK ? "ok" : "FAILED")")
ok = gate.allSatisfy(\.1) && ctxOK && ok

// Atlas (plan M4): scale arithmetic, and a locked map whose file changes is found.
let atlas = Atlas.selftest()
var lockOK = false
do {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lw-atlas-\(getpid())", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let png = tmp.appendingPathComponent("test-map.png")
    let ctx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.3, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
    let dest = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
    let worldDir = tmp.appendingPathComponent("w", isDirectory: true)
    let m = try Atlas.importImage(png, world: worldDir, into: nil, name: "Test", note: "", newID: "test")
    let v = m.current!
    let before = Atlas.check(v, world: worldDir)
    try Atlas.buildTiles(v, world: worldDir)
    let tiles = Atlas.hasTiles(v)
    let file = worldDir.appendingPathComponent(v.file)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    let h = try FileHandle(forWritingTo: file); h.seekToEndOfFile(); h.write(Data([0])); try h.close()
    if case .changed = Atlas.check(v, world: worldDir), before == .unchanged, tiles, v.width == 600 { lockOK = true }
    try? FileManager.default.removeItem(at: Atlas.tileDir(v.sha256))
} catch { print("Atlas lock test error: \(error)") }
print("Atlas: \(atlas.passed)/\(atlas.total) checks pass, locked map change \(lockOK ? "found" : "NOT FOUND")\(atlas.failures.map { "; FAILED " + $0 }.joined())")
ok = atlas.failures.isEmpty && lockOK && ok

// Families and factions (plan M2, M5): GEDCOM round trip, tree generations, diplomacy on a date.
let ged = GEDCOM.selftest(world: world)
let tree = FamilyTree.layout(world: world, house: "house-morrow")
let gen = Dictionary(uniqueKeysWithValues: tree.map { ($0.id, $0.generation) })
let treeOK = gen["aldric-morrow"] == gen["senna-dask"] && gen["ilvane-morrow"] == (gen["aldric-morrow"] ?? -9) + 1
    && gen["edric-morrow"] == (gen["teodor-morrow"] ?? -9) + 1 && gen["lysa-corwen"] == gen["teodor-morrow"]
let cal = world.calendar
let d600 = cal.day("1 Thaw 600")!, d607 = cal.day("1 Rains 607")!, d609 = cal.day("1 Thaw 609")!
let dipOK = world.diplomacy("house-dask", "house-morrow", on: d600)?["kind"] == "alliance"
    && world.diplomacy("house-morrow", "house-dask", on: d607)?["kind"] == "tension"
    && world.diplomacy("free-council", "calder-guild", on: cal.day("1 Thaw 608")!)?["kind"] == "war"
    && world.diplomacy("free-council", "calder-guild", on: d609)?["kind"] == nil
print("Families: GEDCOM round trip \(ged.ok ? "same" : "DIFFERENT") (\(ged.detail)), tree \(treeOK ? "ok" : "WRONG") (\(tree.count) people), diplomacy on dates \(dipOK ? "ok" : "WRONG")")
ok = ged.ok && treeOK && dipOK && ok

// Writer's workshop: book PDF, EPUB, comments anchored to a quote.
let shop = Workshop.selftest(world: world, scenes: scenes)
print("Workshop: \(shop.ok ? "ok" : "FAILED") (\(shop.detail))\(shop.failures.map { "; FAILED " + $0 }.joined())")
ok = shop.ok && ok

// Mentions on a small corpus: «text|entity» marks what must be found; everything else must not be.
let corpusEN = """
«Ilvane|ilvane-morrow» rode out of «Heron Hall|heron-hall» before dawn. «Teodor|teodor-morrow»’s horse was lame, so «Hesk|hesk» lent him his own.
«The tithe|salt-tithe» was due at midwinter, and it went to «Port Calder|port-calder» by the old salt road.
«Lady Senna|senna-dask» said nothing; «Senna|senna-dask» rarely did. They crossed «the ford|ford-of-ashes» at noon and slept at «Grey Reach|grey-reach».
Nobody in «the Saltmarch|saltmarch» trusts «the Guild|calder-guild». «Orrin Vael|orrin-vael» counted twice; «Vael|orrin-vael» always counted twice.
The grey sky over the march did not lift. «Corin|corin-dask» and «Maelis|maelis-dask» watched «the Tower|dask-tower» burn.
It was a long reach to the far bank. «House Morrow|house-morrow» paid; «the Dasks|house-dask» did not.
«Captain Rhess|captain-rhess» led «the Company|ashen-company» north to «Hallowmere|hallowmere». A hall, a tower, a river: every town has them.
«Brother Amon|brother-amon» blessed «Bren|bren-morrow»’s grave by «the Sall|river-sall». «Free Council of Calder|free-council» met in «Calder|port-calder».
«Lord Harrow|harrow-dask» wrote to «Lord Aldric|aldric-morrow» about «the heron seal|heron-seal».
"""
let corpusPL = """
«Ilvane|ilvane-morrow» wyjechała z «Heron Hall|heron-hall» przed świtem. Koń «Teodora|teodor-morrow» kulał, więc «Hesk|hesk» pożyczył mu swojego.
Dziesięcina trafiła do «Port Calder|port-calder» starą drogą solną. Nikt w «Calderze|port-calder» nie lubił «Vaela|orrin-vael».
«Ilvany|ilvane-morrow» nie było w domu, gdy przyszedł list od «Vaela|orrin-vael». «Senna|senna-dask» milczała; z «Senną|senna-dask» nikt nie wygrywał sporu.
Z «Heskiem|hesk» rozmawiano krótko. «Corinowi|corin-dask» dano konia, a «Maelis|maelis-dask» suknię.
W «Hallowmere|hallowmere» jezioro nigdy nie zamarza. «Teodorowi|teodor-morrow» brakowało cierpliwości «Aldrica|aldric-morrow».
Marzec był szary. Szary dzień, szara woda. O «Brenie|bren-morrow» nie mówiono przy stole.
«Rhess|captain-rhess» prowadziła oddział na północ, do «Grey Reach|grey-reach». Pod «Dask Tower|dask-tower» spotkali «Harrowa|harrow-dask».
Listy od «Orrina Vaela|orrin-vael» przychodziły co tydzień. Porta była zamknięta, a Halla pusta. Kiedy wróciła, była już noc.
"""
func corpus(_ marked: String, language: String) -> (p: Double, r: Double, misses: [String]) {
    var text = "", expected: [(NSRange, String)] = []
    var rest = Substring(marked)
    while let a = rest.firstIndex(of: "«"), let b = rest[a...].firstIndex(of: "»") {
        text += rest[..<a]
        let inner = rest[rest.index(after: a)..<b].split(separator: "|").map(String.init)
        expected.append((NSRange(location: (text as NSString).length, length: (inner[0] as NSString).length), inner[1]))
        text += inner[0]
        rest = rest[rest.index(after: b)...]
    }
    text += rest
    let ns = text as NSString
    let found = MentionIndex(entities: world.entities, language: language).scan(ns).map { ($0.range, $0.entity) }
    let good = found.filter { f in expected.contains { $0.0 == f.0 && $0.1 == f.1 } }.count
    var misses = expected.filter { e in !found.contains { $0.0 == e.0 && $0.1 == e.1 } }.map { "missed “\(ns.substring(with: $0.0))”" }
    misses += found.filter { f in !expected.contains { $0.0 == f.0 && $0.1 == f.1 } }.map { "false “\(ns.substring(with: $0.0))” as \($0.1)" }
    return (found.isEmpty ? 1 : Double(good) / Double(found.count), Double(good) / Double(expected.count), misses)
}
let en = corpus(corpusEN, language: "en"), pl = corpus(corpusPL, language: "pl"), plAsEN = corpus(corpusPL, language: "en")
let langOK = MentionIndex.detectLanguage([corpusPL]) == "pl" && MentionIndex.detectLanguage(scenes.map(\.body)) == "en"
let mentionsOK = en.p >= 0.95 && en.r >= 0.95 && pl.p >= 0.95 && pl.r >= 0.9 && langOK
print(String(format: "Mentions corpus: %@ (English precision %.2f recall %.2f; Polish precision %.2f recall %.2f, without inflection %.2f; language detected %@)",
             mentionsOK ? "ok" : "BELOW THRESHOLD", en.p, en.r, pl.p, pl.r, plAsEN.r, langOK ? "right" : "WRONG") + (en.misses + pl.misses).map { "; " + $0 }.joined())
ok = mentionsOK && ok

// Stage 4: series bible, static wiki, game JSON and the MCP tools, all from one spoiler-aware view.
do {
    var fails: [String] = []
    let all = WorldView(world: world, scenes: scenes)
    let early = WorldView(world: world, scenes: scenes, options: PublishOptions(asOf: world.calendar.day("1 Rains 600")))
    let bibleAll = SeriesBible.book(all, author: "Test")
    let bibleEarly = SeriesBible.book(early, author: "Test")
    let textAll = bibleAll.chapters.flatMap(\.scenes).joined(), textEarly = bibleEarly.chapters.flatMap(\.scenes).joined()
    if !textAll.contains("died 3 Bloom 601") { fails.append("bible misses Bren's death") }
    if textEarly.contains("died 3 Bloom 601") || textEarly.contains("Bren Morrow drowns") { fails.append("bible before 600 shows Bren's death") }
    if textEarly.contains("betrothed") { fails.append("bible before 600 shows the betrothal of 607") }
    if textAll.contains("heron-hall") { fails.append("fact values show ids instead of names") }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lw-publish-\(getpid())")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let pdf = try Workshop.pdf(bibleAll, format: .trade, to: tmp.appendingPathComponent("bible.pdf"))
    let epub = StoredZip.read(Workshop.epub(bibleAll))
    if pdf.pages < 4 || epub.isEmpty { fails.append("bible PDF \(pdf.pages) pages, EPUB \(epub.count) files") }
    let wiki = StaticWiki.files(all)
    let pages = wiki.filter { $0.path.hasPrefix("e/") }.count
    let html = wiki.map { String(decoding: $0.data, as: UTF8.self) }.joined()
    if pages != all.entries.count { fails.append("wiki has \(pages) entry pages for \(all.entries.count) entries") }
    if html.contains("<script") || html.contains("http://") || html.contains("https://") { fails.append("wiki loads something from elsewhere") }
    let links = html.components(separatedBy: "href=\"").dropFirst().map { String($0.prefix { $0 != "\"" }) }
    let paths = Set(wiki.map(\.path))
    let broken = links.filter { l in !paths.contains(l.replacingOccurrences(of: "../", with: "")) && !paths.contains("e/" + l) }
    if !broken.isEmpty { fails.append("wiki broken links: \(Set(broken).prefix(3))") }
    let game = try JSONSerialization.jsonObject(with: GameExport.json(all)) as? [String: Any] ?? [:]
    let ents = game["entities"] as? [[String: Any]] ?? []
    let bren = ents.first { $0["id"] as? String == "bren-morrow" }
    if ents.count != all.entries.count || ((bren?["died"] as? [String: Any])?["day"] as? Int) != world.calendar.day("3 Bloom 601") { fails.append("game JSON entities or days wrong") }
    // MCP tools on this world, then on a confidential copy
    let mcp = WorldMCP(version: "test", worlds: { [store.url] })
    let entry = try mcp.call("get_entry", ["entry": "the Heron", "date": "14 Thaw 612"])
    if !entry.contains("Ilvane Morrow") || !entry.contains("24 on 14 Thaw 612") || !entry.contains("Heron Hall") { fails.append("MCP get_entry: \(entry.prefix(80))") }
    let state = try mcp.call("world_state_at", ["date": "1 Rains 602", "kind": "person"])
    if state.contains("- Bren Morrow") || !state.contains("Dead by then: ") { fails.append("MCP world_state_at lists Bren alive in 602") }
    if !(try mcp.call("search_world", ["query": "grey wax"])).contains("scene b1-c01-s1") { fails.append("MCP search misses the grey wax") }
    for bad in [("run_shell", [String: Any]()), ("get_entry", ["entry": "Ilvane", "date": "32 Nowhere"])] {
        do { _ = try mcp.call(bad.0, bad.1); fails.append("MCP accepted \(bad.0)") } catch let e as WorldMCP.RPCError where e.code == -32602 {} catch { fails.append("MCP \(bad.0): \(error)") }
    }
    let conf = tmp.appendingPathComponent("Secret.lorewright")
    try? FileManager.default.createDirectory(at: conf, withIntermediateDirectories: true)
    var cw = world; cw.raw["confidential"] = .bool(true)
    try cw.encoded().write(to: conf.appendingPathComponent("world.json"))
    do { _ = try WorldMCP(version: "test", worlds: { [conf] }).call("search_world", ["query": "Ilvane"]); fails.append("MCP read a confidential world") } catch {}
    try? FileManager.default.removeItem(at: tmp)
    let pubOK = fails.isEmpty
    print("Publish: \(pubOK ? "ok" : "WRONG") (bible \(bibleAll.chapters.count) sections, \(pdf.pages) PDF pages, spoilers hidden before 600; wiki \(wiki.count) files; game JSON \(ents.count) entries; MCP 5 tools, bad input and confidential refused)" + fails.map { "; " + $0 }.joined())
    ok = pubOK && ok
}

// Print templates: every format lays out the whole manuscript; the Polish standard page holds about 1800 characters.
do {
    let b = Book.from(world: world, scenes: scenes, book: nil, author: "Test")
    var fails: [String] = [], pages: [String] = []
    var plChars = 0.0, plLines = 0, plWidth = 0
    for f in PrintFormat.allCases {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lw-print-\(f.rawValue).pdf")
        let r = try Workshop.pdf(b, format: f, to: u)
        pages.append("\(f.rawValue) \(r.pages)")
        guard let doc = PDFDocument(url: u), doc.pageCount == r.pages else { fails.append("\(f.rawValue) unreadable"); continue }
        let text = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined()
        if text.filter({ !$0.isWhitespace }).count < b.wordCount * 3 { fails.append("\(f.rawValue) lost text") }
        if f == .standardPL {
            // full body pages only: not the title page, not a chapter opening, not a chapter's last page
            let full = (0..<doc.pageCount).filter { i in !r.chapterPages.contains(i + 1) && !r.chapterPages.contains(i + 2) && i > 1 && i < doc.pageCount - 1 }
            let counts = full.compactMap { doc.page(at: $0)?.string?.count }
            plChars = counts.isEmpty ? 0 : Double(counts.reduce(0, +)) / Double(counts.count)
            // the grid of the standard page: 30 lines of at most 60 characters (dialogue makes pages hold fewer than 1800)
            if ProcessInfo.processInfo.environment["LW_PL_DEBUG"] != nil { for i in 0..<doc.pageCount { let t = doc.page(at: i)?.string ?? ""; print("  page", i + 1, t.components(separatedBy: "\n").count, t.prefix(40).replacingOccurrences(of: "\n", with: "|")) } }
            let grids = full.compactMap { doc.page(at: $0)?.string?.components(separatedBy: "\n") }
            plLines = (grids.map(\.count).max() ?? 1) - 1   // without the running head
            plWidth = grids.flatMap { $0 }.map(\.count).max() ?? 0
            if plLines != 30 || plWidth < 55 || plWidth > 61 { fails.append("Polish page grid \(plLines) lines × \(plWidth) characters") }
        }
        try? FileManager.default.removeItem(at: u)
    }
    let printOK = fails.isEmpty
    print("Print templates: \(printOK ? "ok" : "WRONG") (\(pages.joined(separator: ", ")) pages; Polish standard page \(plLines) lines × \(plWidth) characters, \(Int(plChars)) characters on an average full page)" + fails.map { "; " + $0 }.joined())
    ok = printOK && ok
}

// The Atlas in time: layers by world date, dated map versions, places between founding and end, and Azgaar.
do {
    var fails: [String] = []
    let cal = world.calendar
    func d(_ t: String) -> Int { cal.day(t)! }
    let council = MapFeature(id: "a", name: "Free Council", kind: .region, points: [[0, 0], [10, 0], [10, 10], [0, 10]], until: "1 Harvest 608")
    let guild = MapFeature(id: "b", name: "Guild", kind: .region, points: [[0, 0], [10, 0], [10, 10], [0, 10]], from: "1 Harvest 608")
    if !council.visible(on: d("30 Mists 607"), calendar: cal) || council.visible(on: d("1 Harvest 608"), calendar: cal) { fails.append("until") }
    if guild.visible(on: d("30 Mists 607"), calendar: cal) || !guild.visible(on: d("1 Harvest 608"), calendar: cal) { fails.append("from") }
    if let c = council.labelPoint, abs(c.x - 5) > 0.01 || abs(c.y - 5) > 0.01 { fails.append("centroid") }
    var m = AtlasMap(id: "m", name: "M", versions: [], canonical: 1, locked: true, milesPerPixel: 0.5, origin: [0, 100])
    func v(_ n: Int, _ from: String?) -> MapVersion { MapVersion(version: n, file: "f\(n)", sha256: "s\(n)", width: 10, height: 10, bytes: 1, note: "", added: "", from: from) }
    m.versions = [v(1, nil), v(2, "1 Harvest 608"), v(3, "1 Thaw 611")]
    m.layers = [MapLayer(id: "l", name: "Borders", color: "#D9A84E", features: [council, guild])]
    if m.version(on: d("1 Thaw 600"), calendar: cal)?.version != 1 || m.version(on: d("5 Thaw 609"), calendar: cal)?.version != 2
        || m.version(on: d("14 Thaw 612"), calendar: cal)?.version != 3 { fails.append("dated versions") }
    if m.features(on: d("14 Thaw 612"), calendar: cal).map({ $0.feature.name }) != ["Guild"] { fails.append("features on a day") }
    var tower = Record(["id": .string("t"), "name": .string("T"), "kind": .string("place")])
    tower["founded"] = "1 Thaw 590"; tower["destroyed"] = "12 Falling 603"
    if Atlas.exists(tower, on: d("1 Thaw 589"), calendar: cal) || !Atlas.exists(tower, on: d("1 Thaw 600"), calendar: cal)
        || Atlas.exists(tower, on: d("12 Falling 603"), calendar: cal) { fails.append("place founding and end") }
    // the stored layers survive a round trip through world.json
    var w2 = world; var maps = w2.maps
    if !maps.isEmpty { maps[0].layers = m.layers; maps[0].versions[0].from = "1 Thaw 600"; w2.maps = maps
        if w2.maps.first?.layers?.first?.features.count != 2 || w2.maps.first?.versions.first?.from != "1 Thaw 600" { fails.append("round trip") } }
    // Azgaar: the fixture is drawn at half the size of the sample map, in the sample world's own scale
    var azText = "no fixture"
    let az = root.appendingPathComponent("Fixtures/azgaar/saltmarch-azgaar.json")
    if let data = try? Data(contentsOf: az), let a = try? Azgaar.read(data) {
        let sample = world.maps.first
        let fresh = Azgaar.plan(a, image: CGSize(width: 2048, height: 3072), map: nil)
        let onSample = Azgaar.plan(a, image: CGSize(width: 2048, height: 3072), map: sample)
        if a.burgs.count != 5 { fails.append("burgs \(a.burgs.count), the removed one must stay out") }
        if a.states.count != 2 { fails.append("states \(a.states.count), Neutrals must stay out") }
        if abs(fresh.milesPerPixel - 0.12541) > 0.0001 { fails.append("scale \(fresh.milesPerPixel)") }
        if let h = onSample.places.first(where: { $0.burg.name == "Heron Hall" }), abs(h.coords.0) > 0.5 || abs(h.coords.1) > 0.5 { fails.append("Heron Hall at \(h.coords)") }
        if let p = onSample.places.first(where: { $0.burg.name == "Port Calder" }), abs(p.coords.0 - 140) > 0.5 || abs(p.coords.1) > 0.5 { fails.append("Port Calder at \(p.coords)") }
        let f = Azgaar.findings(a, plan: onSample, world: world)
        let entries = f.filter { $0.kind == .entry }.map(\.name).sorted()
        if entries != ["Gullhaven", "Morrow March", "Weir of Tolle"] { // "Calder" is already another name of Port Calder
            fails.append("entries \(entries)") }
        if f.first(where: { $0.name == "Gullhaven" })?.details["coords"] == nil { fails.append("coords in the entry") }
        if f.contains(where: { $0.kind == .entry && ["Heron Hall", "Port Calder", "Saltmarch"].contains($0.name) }) { fails.append("known places proposed again") }
        if onSample.realms?.features.count != 2 || onSample.markers?.features.first?.note?.contains("<") != false { fails.append("layers") }
        if (try? Azgaar.read(Data("{\"entities\": []}".utf8))) != nil { fails.append("not Azgaar accepted") }
        azText = "Azgaar \(a.burgs.count) burgs, \(a.states.count) realms, \(entries.count) new entries, known places stay out"
    } else { fails.append("Azgaar fixture unreadable") }
    let atlasTimeOK = fails.isEmpty
    print("Atlas in time: \(atlasTimeOK ? "ok" : "WRONG") (layers by world date, dated versions, founding and end of places; \(azText))" + fails.map { "; " + $0 }.joined())
    ok = atlasTimeOK && ok
}

// Realm hierarchy: who sits under whom on a world date, from Part of, Vassal of and ruledBy.
do {
    var fails: [String] = []
    let cal = world.calendar
    func d(_ t: String) -> Int { cal.day(t)! }
    func parent(_ id: String, _ day: String, _ w: World = world) -> String? { Realms.links(w, on: d(day)).links[id]?.parent }
    if parent("port-calder", "1 Thaw 600") != "free-council" || parent("port-calder", "14 Thaw 612") != "calder-guild" { fails.append("ruledBy over time") }
    if parent("heron-hall", "14 Thaw 612") != "salt-march" || parent("salt-march", "14 Thaw 612") != "house-morrow" || parent("ashen-company", "1 Thaw 600") != "house-dask" { fails.append("part of, vassal of") }
    let (nodes, problems) = Realms.tree(world, on: d("14 Thaw 612"))
    if let m = nodes.firstIndex(where: { $0.id == "house-morrow" }), let st = nodes.firstIndex(where: { $0.id == "salt-march" }), let h = nodes.firstIndex(where: { $0.id == "heron-hall" }) {
        if !(st > m && h > st && nodes[st].depth == nodes[m].depth + 1 && nodes[h].depth == nodes[st].depth + 1) { fails.append("tree order") }
    } else { fails.append("tree members") }
    if !problems.isEmpty { fails.append("sample has problems: \(problems.map(\.text))") }
    // moving a realm ends its old link on the date and starts a new one; the past stays as it was
    var w2 = world
    Realms.move("grey-reach", under: "calder-guild", from: "1 Thaw 610", in: &w2)
    if parent("grey-reach", "1 Thaw 609", w2) != "salt-march" || parent("grey-reach", "1 Thaw 611", w2) != "calder-guild" { fails.append("move") }
    if Realms.overlords(of: "heron-hall", in: world, on: d("14 Thaw 612")) != ["salt-march", "house-morrow"] { fails.append("overlords") }
    // a circle is reported and cut, not followed for ever
    var w3 = world
    Realms.move("house-morrow", under: "heron-hall", from: "1 Thaw 611", in: &w3)
    let t3 = Realms.tree(w3, on: d("14 Thaw 612"))
    if !t3.problems.contains(where: { $0.kind == .cycle }) || t3.nodes.filter({ $0.id == "house-morrow" }).count != 1 { fails.append("cycle") }
    // two parents from the same day
    var w4 = world
    var rels = w4.relations
    rels.append(Record(["id": .string("x1"), "a": .string("saltmarch"), "b": .string("house-dask"), "kind": .string("partOf"), "status": .string("canon")]))
    w4.relations = rels
    if !Realms.tree(w4, on: d("14 Thaw 612")).problems.contains(where: { $0.kind == .twoParents }) { fails.append("two parents") }
    let realmOK = fails.isEmpty
    print("Realm hierarchy: \(realmOK ? "ok" : "WRONG") (\(nodes.count) in the tree on 14 Thaw 612; ruledBy over time, part of, vassal of, moving, circles and two overlords reported)" + fails.map { "; " + $0 }.joined())
    ok = realmOK && ok
}

// Family from the person card (0.13): father, mother and children set from either side, refusals, bonds on dates.
do {
    var fails: [String] = []
    guard var w = try? ProjectStore(url: URL(fileURLWithPath: path)).loadWorld() else { fatalError("world") }
    let cal = w.calendar
    func expectRefusal(_ what: String, _ f: () throws -> Void) { do { try f(); fails.append("\(what) allowed") } catch {} }
    // Edric (609) is the son of Teodor and Lysa
    if FamilyEdit.parent(.father, of: "edric-morrow", in: w) != "teodor-morrow" || FamilyEdit.parent(.mother, of: "edric-morrow", in: w) != "lysa-corwen" { fails.append("read father/mother") }
    // a new daughter typed into Teodor's card: created as Draft, placed on the tree from the parent's side
    let ada = FamilyEdit.createPerson("Ada Morrow", sex: "F", family: "house-morrow", in: &w)
    try FamilyEdit.addChild(ada, to: "teodor-morrow", in: &w)
    try FamilyEdit.setParent(.mother, of: ada, to: "lysa-corwen", in: &w)
    if Set(w.children(of: "teodor-morrow").map(\.id)) != ["edric-morrow", ada] { fails.append("children \(w.children(of: "teodor-morrow").map(\.id))") }
    if w.entity(ada)?.status != "draft" || FamilyEdit.parent(.mother, of: ada, in: w) != "lysa-corwen" { fails.append("new child") }
    // a parent with no sex gets it from the role; changing the father replaces the old one
    let tam = FamilyEdit.createPerson("Tam", in: &w)
    try FamilyEdit.setParent(.father, of: ada, to: tam, link: .uncertain, in: &w)
    if w.entity(tam)?["sex"] != "M" || FamilyEdit.parent(.father, of: ada, in: w) != tam || w.entity(ada)!.list("parents").contains("teodor-morrow") { fails.append("replace father") }
    if w.parentLink(child: ada, parent: tam) != .uncertain { fails.append("link") }
    // refusals: a cycle, oneself, a woman as father, a second father by birth
    expectRefusal("cycle") { try FamilyEdit.setParent(.father, of: "aldric-morrow", to: "edric-morrow", in: &w) }
    expectRefusal("own parent") { try FamilyEdit.addParent(ada, to: ada, link: .adopted, in: &w) }
    expectRefusal("mother as father") { try FamilyEdit.setParent(.father, of: ada, to: "ilvane-morrow", in: &w) }
    expectRefusal("second father") { try FamilyEdit.addChild("edric-morrow", to: "corin-dask", in: &w) }
    // ...but an adoptive second father is fine
    try FamilyEdit.addChild("edric-morrow", to: "corin-dask", link: .adopted, in: &w)
    if !FamilyEdit.otherParents(of: "edric-morrow", in: w).contains("corin-dask") { fails.append("adoptive parent") }
    // problems: a parent born after the child is reported (and Guardian reports it as "family")
    let late = FamilyEdit.createPerson("Late Father", sex: "M", in: &w)
    if let i = w.entities.firstIndex(where: { $0.id == late }) { w.entities[i]["born"] = "1 Thaw 611"; w.entities[i]["status"] = "canon" }
    FamilyEdit.removeParent("harrow-dask", of: "corin-dask", in: &w); try FamilyEdit.setParent(.father, of: "corin-dask", to: late, link: .birth, in: &w)
    if FamilyEdit.problems(of: "corin-dask", in: w).isEmpty { fails.append("late father not reported") }
    if !Guardian.run(world: w, scenes: []).contains(where: { $0.rule == "family" && $0.entity == "corin-dask" }) { fails.append("guardian family") }
    // marriage and bonds, with dates; secret bonds only when asked
    try FamilyEdit.marry("corin-dask", "maelis-dask", from: "1 Thaw 600", until: nil, in: &w)
    if !w.partners(of: "corin-dask").contains("maelis-dask") { fails.append("marry") }
    try FamilyEdit.addBond(.lover, "harrow-dask", "brother-amon", from: "3 Bloom 607", until: "1 Frost 609", secret: true, in: &w)
    try FamilyEdit.addBond(.sworn, "teodor-morrow", "harrow-dask", from: "1 Thaw 605", until: nil, in: &w)
    let d608 = cal.day("1 Thaw 608")!, d612 = cal.day("1 Thaw 612")!
    if FamilyEdit.bonds(on: d608, involving: "harrow-dask", secret: true, in: w).count != 2 { fails.append("bonds 608") }
    if FamilyEdit.bonds(on: d608, involving: "harrow-dask", secret: false, in: w).count != 1 { fails.append("secret shown") }
    if FamilyEdit.bonds(on: d612, involving: "harrow-dask", secret: true, in: w).count != 1 { fails.append("ended bond shown") }
    if RelationKind.mentor.reverseTitle != "Apprentice of" || !RelationKind.guardian.isBond || RelationKind.rival.isBond { fails.append("kinds") }
    expectRefusal("bond with self") { try FamilyEdit.addBond(.lover, "hesk", "hesk", from: nil, until: nil, in: &w) }
    // a bond that starts after a death is reported
    try FamilyEdit.addBond(.betrothed, "aldric-morrow", "hesk", from: "1 Thaw 605", until: nil, in: &w)
    if !FamilyEdit.problems(of: "aldric-morrow", in: w).contains(where: { $0.contains("died") }) { fails.append("bond after death") }
    let famOK = fails.isEmpty
    print("Family editing: \(famOK ? "ok" : "WRONG") (father and mother from either side, new person as Draft, cycle and second father refused, adoptive parent, late parent reported, bonds on dates, secret bonds hidden)" + fails.map { "; " + $0 }.joined())
    ok = famOK && ok
} catch { print("Family editing: WRONG (\(error))"); ok = false }

// 0.14 World setup: four calendars, leap years, two eras with no year 0, a date range, and dates converted
// when the calendar changes (by day count, or keeping the years).
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    let real = WorldCalendar.preset(.real, era: "AD")
    check(real.day("29 February 2000") != nil && real.day("29 February 1900") == nil && real.day("29 February 2004") != nil, "real leap days")
    check(real.yearLength(2000) == 366 && real.yearLength(1900) == 365 && real.yearLength(2001) == 365, "real year lengths")
    check(real.weekday(real.day("1 January 2000")!) == "Saturday" && real.weekday(real.day("9 December 2026")!) == "Wednesday", "real weekdays")
    check(real.years(from: real.day("29 February 2000")!, to: real.day("28 February 2010")!) == 9 && real.years(from: real.day("1 March 2000")!, to: real.day("1 March 2010")!) == 10, "real ages")
    let lunar = WorldCalendar.preset(.lunar)
    check((0..<19).map { lunar.yearLength($0) }.reduce(0, +) == 19 * 354 + 7 * 30, "lunar 19-year cycle")
    check(lunar.day("1 Leap Moon 2") != nil && lunar.day("1 Leap Moon 1") == nil && lunar.day("30 Twelfth Moon 1") == nil, "lunar leap month")
    check(lunar.moonPhase(lunar.day("15 Third Moon 600")!) == "Full moon" && lunar.moonPhase(lunar.day("1 Third Moon 600")!) == "New moon", "moon phases")
    let nordic = WorldCalendar.preset(.nordic)
    check((0..<28).map { nordic.yearLength($0) }.reduce(0, +) == 28 * 364 + 35 && nordic.daysPerYear == 364, "nordic year and summer eke")
    check(nordic.day("3 Þorri 870") != nil && nordic.format(nordic.day("3 Þorri 870")!) == "3 Þorri 870" && nordic.meanings["Þorri"] != nil, "nordic names")
    var eras = WorldCalendar.preset(.custom, from: saltCal)
    eras.era = WorldCalendar.initials("After the Drowning"); eras.beforeEra = WorldCalendar.initials("Before the Drowning")
    check(eras.era == "AD" && eras.beforeEra == "BD" && WorldCalendar.initials("Age of Kings") == "AK", "era initials")
    check(eras.day("3 Thaw 120 BD") == eras.day("3 Thaw -120") && eras.format(eras.day("3 Thaw 120 BD")!) == "3 Thaw 120 BD", "before era")
    check(eras.format(eras.yearStart(1) - 1).hasSuffix(" 1 BD") && eras.format(eras.yearStart(1)).hasSuffix(" 1"), "no year 0")
    check(eras.day("14 Thaw 612 AD, 14:00") == eras.day("14 Thaw 612"), "era and time of day ignored")
    for c in [real, lunar, nordic, eras] {
        let bad = stride(from: -900_000, through: 900_000, by: 7_919).first { c.day(c.format($0)) != $0 }
        check(bad == nil, "\(c.kind.rawValue) round trip at \(bad ?? 0)")
        check(WorldCalendar.decode(WorldCalendar.encode(c)) == c, "\(c.kind.rawValue) stored and read back")
    }
    // conversion of The Saltmarch Cycle to the real calendar
    let w0 = try store.loadWorld(), s0 = try store.loadScenes()
    let items = CalendarChange.plan(world: w0, scenes: s0, to: real)
    let unread = items.filter { $0.new == nil }
    check(items.count > 40 && unread.isEmpty, "every sample date converts (\(items.count), unread \(unread.map(\.old)))")
    let exact = items.filter { w0.calendar.day($0.old) != nil && w0.calendar.range($0.old)?.count == 1 }
    check(exact.allSatisfy { real.day($0.new!) == w0.calendar.day($0.old) }, "same day after conversion")
    let keep = CalendarChange.plan(world: w0, scenes: s0, to: real, mode: .keepYears)
    check(keep.first { $0.old == "14 Thaw 612" }.map { $0.new!.hasSuffix(" 612") } ?? true, "keep years")
    check(CalendarChange.convert("about 540", from: w0.calendar, to: real) == "about \(real.yearText(real.year(w0.calendar.day("540")!)))", "approximate dates")
    check(CalendarChange.convert("15 Frost", from: w0.calendar, to: real) != nil, "yearly dates")
    var w1 = w0, s1 = s0
    CalendarChange.apply(items, to: real, world: &w1, scenes: &s1)
    check(w1.calendar == real && w1.entities.allSatisfy { e in [e["born"], e["died"]].compactMap { $0 }.allSatisfy { real.day($0) != nil } }, "applied")
    check(s1.compactMap(\.date).allSatisfy { real.day($0) != nil }, "scene dates applied")
    // the same days give the same findings: Guardian before and after the change
    let rulesBefore = Guardian.run(world: w0, scenes: s0).map(\.rule).sorted(), rulesAfter = Guardian.run(world: w1, scenes: s1).map(\.rule).sorted()
    check(rulesBefore == rulesAfter, "Guardian after conversion: \(rulesBefore.count) before, \(rulesAfter.count) after")
    // range: Guardian reports canon dates outside it
    var w2 = w0
    var rc = w2.calendar; rc.firstYear = 600; rc.lastYear = 700
    w2.raw["calendar"] = .object(WorldCalendar.encode(rc))
    let rangeIssues = Guardian.run(world: w2, scenes: s0).filter { $0.rule == "range" }
    check(!rangeIssues.isEmpty && Guardian.run(world: w0, scenes: s0).allSatisfy { $0.rule != "range" }, "range reported")
    let calOK14 = fails.isEmpty
    if !calOK14 { ok = false }
    print("World setup calendar: \(calOK14 ? "ok" : "WRONG") (real, lunar and Norse leap years, two eras without year 0, round trips, \(items.count) sample dates converted by day count, range in Guardian: \(rangeIssues.count))" + fails.map { "; " + $0 }.joined())
} catch { print("World setup calendar: WRONG (\(error))"); ok = false }

// 0.15 Geography: continents, seas and states as entries, symmetric borders, rulers over time, terrain on dates.
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    var w = try store.loadWorld()
    let sc = try store.loadScenes()
    let cal = w.calendar
    func d(_ t: String) -> Int { cal.day(t)! }
    check(Geography.entries("continent", in: w).count == 2 && Geography.entries("sea", in: w).count == 2 && Geography.entries("state", in: w).count == 4, "sample geography")
    check(Geography.borders(of: "salt-march", in: w).count == 3 && Geography.borders(of: "lands-of-dask", in: w).map { Geography.other($0, than: "lands-of-dask") } == ["salt-march"], "borders on both sides")
    check(Geography.ruler(of: "free-city-calder", on: d("1 Thaw 600"), in: w)?["value"] == "free-council" && Geography.ruler(of: "free-city-calder", on: d("14 Thaw 612"), in: w)?["value"] == "calder-guild", "rulers over time")
    check(Set(Geography.contents(of: "salt-march", on: d("14 Thaw 612"), in: w)) == ["heron-hall", "saltmarch", "grey-reach"], "contents of a state")
    check(Geography.on(continent: "westmarch", in: w).filter { $0.kind == "state" }.count == 4, "states on a continent")
    func refused(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }
    check(refused { try Geography.addBorder("salt-march", "salt-march", kind: .land, in: &w) }, "border with itself refused")
    check(refused { try Geography.addBorder("lands-of-dask", "salt-march", kind: .land, in: &w) }, "second open border refused")
    check(refused { try Geography.addBorder("salt-march", "teodor-morrow", kind: .land, in: &w) }, "border with a person refused")
    check(refused { try Geography.addBorder("salt-march", "grey-ocean", kind: .coast, from: "32 Thaw 600", in: &w) }, "bad date refused")
    let nb = try Geography.addBorder("lands-of-dask", "free-city-calder", kind: .mountains, from: "1 Thaw 590", until: "1 Thaw 610", in: &w)
    check(Geography.borders(of: "free-city-calder", on: d("1 Thaw 600"), in: w).contains { $0.id == nb } && !Geography.borders(of: "free-city-calder", on: d("14 Thaw 612"), in: w).contains { $0.id == nb }, "dated border")
    check(CalendarChange.plan(world: w, scenes: sc, to: WorldCalendar.preset(.real)).contains { $0.group == "borders" && $0.owner == nb }, "border dates convert with the calendar")
    // a new ruler from a date ends the old one there
    try Geography.setRuler("lands-of-dask", to: "house-morrow", from: "1 Thaw 611", in: &w)
    check(Geography.ruler(of: "lands-of-dask", on: d("1 Thaw 610"), in: w)?["value"] == "house-dask" && Geography.ruler(of: "lands-of-dask", on: d("14 Thaw 612"), in: w)?["value"] == "house-morrow", "new ruler")
    check(Realms.overlords(of: "dask-tower", in: w, on: d("14 Thaw 612")) == ["lands-of-dask", "house-morrow"], "realm tree follows the ruler")
    // terrain: a dated fact wins from its date
    w.facts.append(Record(["id": .string("f-drained"), "entity": .string("salt-march"), "attribute": .string("terrain"), "value": .string("coast, moors, farmland"), "from": .string("1 Thaw 610"), "status": .string("canon")]))
    check(Geography.terrain(of: "salt-march", on: d("1 Thaw 600"), in: w).contains("wetlands") && Geography.terrain(of: "salt-march", on: d("14 Thaw 612"), in: w) == ["coast", "moors", "farmland"], "terrain on dates")
    // Guardian: a border that outlives a state; the sample has none
    check(!Guardian.run(world: try store.loadWorld(), scenes: sc).contains { $0.rule == "geography" }, "sample has no geography findings")
    if let i = w.entities.firstIndex(where: { $0.id == "free-city-calder" }) { w.entities[i]["ended"] = "1 Thaw 605" }
    let geoIssues = Guardian.run(world: w, scenes: sc).filter { $0.rule == "geography" }
    check(geoIssues.count == 3, "a state that ended still has borders: \(geoIssues.count) findings")
    Geography.removeBorder(nb, in: &w)
    check(Geography.borders(of: "lands-of-dask", in: w).count == 1, "remove border")
    let geoOK = fails.isEmpty
    if !geoOK { ok = false }
    print("Geography: \(geoOK ? "ok" : "WRONG") (continents, seas, states, borders on both sides, refusals, rulers over time, terrain on dates, \(geoIssues.count) findings for a state that ended)" + fails.map { "; " + $0 }.joined())
} catch { print("Geography: WRONG (\(error))"); ok = false }

// 0.16 History: chronicles, filters by kind and object, changes of realm that write relations and can be undone.
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    var w = try store.loadWorld()
    let sc = try store.loadScenes()
    let cal = w.calendar
    func d(_ t: String) -> Int { cal.day(t)! }
    func refused(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }
    // sample: the split of Tolle and the renaming of Calder are in the chronicles of every side
    let tolle = History.chronicle(of: "kingdom-of-tolle", in: w)
    check(tolle.contains { $0.kind == .change && $0.source == "e-split-kingdom-of-tolle" } && !tolle.contains { $0.kind == .ending }, "split in the chronicle, end not twice")
    check(History.chronicle(of: "lands-of-dask", in: w).contains { $0.source == "e-split-kingdom-of-tolle" && $0.detail.hasPrefix("Split from") }, "split seen from a part")
    check(History.chronicle(of: "free-city-calder", in: w).contains { $0.source == "e-renamed-free-city-calder" }, "rename in the chronicle")
    check(History.chronicle(of: "lands-of-dask", in: w).contains { $0.source == "e-fire" }, "event at a place inside the state")
    check(History.chronicle(of: "free-city-calder", in: w).filter { $0.kind == .rule }.count == 3, "rulers in the chronicle")
    // filters: by kind, by type of state, by object
    let fs = History.kindFilters(w)
    check(fs.contains { $0.id == "state" } && fs.contains { $0.id == "rank:Kingdom" } && fs.contains { $0.id == "continent" }, "kind filters")
    if let k = fs.first(where: { $0.id == "rank:Kingdom" }) { check(History.entries(k, in: w).map(\.id) == ["kingdom-of-tolle"], "filter by type") }
    let lin = History.lineage(w)
    check(lin.spans.contains { $0.id == "kingdom-of-tolle" } && lin.links.filter { $0.from == "kingdom-of-tolle" }.count == 2, "lineage with successions")
    let both = History.chronicle(of: ["kingdom-of-tolle", "salt-march"], in: w)
    check(both.filter { $0.source == "e-split-kingdom-of-tolle" }.count == 1, "a shared change once in a combined chronicle")
    // conquest: Lands of Dask under the Salt March from 1 Thaw 611, and back again on undo
    let before = w
    let ev = try History.record(.conquered, subjects: ["lands-of-dask"], by: "salt-march", asVassal: true, date: "1 Thaw 611", in: &w)
    check(Realms.overlords(of: "dask-tower", in: w, on: d("14 Thaw 612")).starts(with: ["lands-of-dask", "salt-march"]), "conquest in the realm tree")
    check(Realms.overlords(of: "dask-tower", in: w, on: d("1 Thaw 610")) == ["lands-of-dask", "house-dask"], "the past stays")
    History.undo(ev, in: &w)
    check(w.relations.count == before.relations.count && w.events.count == before.events.count, "undo of a conquest")
    // merger: two realms end, one begins, successions written
    let m = try History.record(.merged, subjects: ["salt-march", "lands-of-dask"], results: ["free-city-calder"], date: "1 Thaw 612", in: &w)
    check(w.entity("salt-march")?["ended"] == "1 Thaw 612" && w.entity("lands-of-dask")?["ended"] == "1 Thaw 612", "merger ends both")
    check(Geography.ruler(of: "salt-march", on: d("14 Thaw 612"), in: w) == nil && Geography.ruler(of: "salt-march", on: d("1 Thaw 611"), in: w) != nil, "ruler ends with the realm")
    History.undo(m, in: &w)
    check(w.entity("salt-march")?["ended"] == nil && Geography.ruler(of: "salt-march", on: d("14 Thaw 612"), in: w) != nil, "undo of a merger")
    // rename and undo
    let r = try History.record(.renamed, subjects: ["lands-of-dask"], newName: "Daskmoor", date: "1 Thaw 610", in: &w)
    check(w.entity("lands-of-dask")?.name == "Daskmoor" && w.entity("lands-of-dask")!.aliases.contains("Lands of Dask"), "rename")
    History.undo(r, in: &w)
    check(w.entity("lands-of-dask")?.name == "Lands of Dask" && !w.entity("lands-of-dask")!.aliases.contains("Lands of Dask"), "undo of a rename")
    // refusals
    check(refused { try History.record(.conquered, subjects: ["kingdom-of-tolle"], by: "salt-march", date: "1 Thaw 600", in: &w) }, "change after the end refused")
    check(refused { try History.record(.split, subjects: ["salt-march"], results: ["salt-march", "lands-of-dask"], date: "1 Thaw 600", in: &w) }, "both sides refused")
    check(refused { try History.record(.merged, subjects: ["salt-march"], results: ["lands-of-dask"], date: "1 Thaw 600", in: &w) }, "merger of one refused")
    check(refused { try History.record(.renamed, subjects: ["salt-march"], newName: " ", date: "1 Thaw 600", in: &w) }, "empty name refused")
    // calendar conversion carries change dates and Guardian sees a successor that ends first
    check(CalendarChange.plan(world: w, scenes: sc, to: WorldCalendar.preset(.real)).contains { $0.group == "events" && $0.owner == "e-split-kingdom-of-tolle" }, "change dates convert")
    check(!Guardian.run(world: before, scenes: sc).contains { $0.rule == "history" }, "sample has no history findings")
    var bad = before
    if let i = bad.entities.firstIndex(where: { $0.id == "lands-of-dask" }) { bad.entities[i]["ended"] = "1 Thaw 540" }
    let histIssues = Guardian.run(world: bad, scenes: sc).filter { $0.rule == "history" }
    check(histIssues.count >= 2, "a successor that ended before it began: \(histIssues.count) findings")
    let histOK = fails.isEmpty
    if !histOK { ok = false }
    print("History: \(histOK ? "ok" : "WRONG") (chronicles, filters by kind and type, lineage, conquest, merger and rename with undo, refusals, \(histIssues.count) findings for a broken succession)" + fails.map { "; " + $0 }.joined())
} catch { print("History: WRONG (\(error))"); ok = false }

// 0.17 Cartographer: maps per place, placed on the map above, scale passed down, tree of places, border proposals.
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    var w = try store.loadWorld()
    let cal = w.calendar
    func d(_ t: String) -> Int { cal.day(t)! }
    func refused(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }
    guard let world0 = w.maps.first(where: { $0.id == "saltmarch-map" }), world0.calibrated else { throw CocoaError(.fileReadCorruptFile) }
    // the tree of places: continent, state, place; a state ruled by a house lies on its continent
    let day = d("14 Thaw 612")
    let nodes = Cartography.tree(w, on: day)
    let depth = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.depth) })
    check(depth["westmarch"] == 0 && depth["salt-march"] == 1 && depth["heron-hall"] == 2, "tree: continent, state, place")
    check(Cartography.path(to: "heron-hall", on: day, in: w) == ["westmarch", "salt-march", "heron-hall"], "path down to a place")
    check(Cartography.parent(of: "salt-march", on: day, in: w) == "westmarch", "a state lies on its continent, not in its house")
    check(Cartography.path(to: "port-calder", on: day, in: w) == ["westmarch", "free-city-calder", "port-calder"], "a capital lies in its state")
    // a city map, placed on the world map around Port Calder: scale and coordinates pass down
    func v(_ n: Int, _ wd: Int, _ h: Int) -> MapVersion { MapVersion(version: n, file: "f", sha256: "s\(n)", width: wd, height: h, bytes: 1, note: "", added: "") }
    var maps = w.maps
    maps.append(AtlasMap(id: "map-port-calder", name: "Port Calder", versions: [v(1, 2400, 1600)], canonical: 1, locked: true, place: "port-calder"))
    w.maps = maps
    let pc = world0.pixel(w.coords("port-calder")!)!
    try Cartography.place("map-port-calder", on: "saltmarch-map", from: CGPoint(x: pc.x - 12, y: pc.y - 8), to: CGPoint(x: pc.x + 12, y: pc.y + 8), in: &w)
    let city = Cartography.effective(w.maps.first { $0.id == "map-port-calder" }!, in: w.maps)
    check(city.calibrated && abs(city.milesPerPixel! - world0.milesPerPixel! * 24 / 2400) < 1e-9, "scale from the parent")
    if let p = city.pixel(w.coords("port-calder")!) { check(abs(p.x - 1200) < 0.5 && abs(p.y - 800) < 0.5, "Port Calder in the middle of its own map: \(p)") } else { check(false, "pixel on the city map") }
    check(w.maps.first { $0.id == "map-port-calder" }?.milesPerPixel == nil, "a placed map stores no scale of its own")
    check(Cartography.map(of: "port-calder", in: w)?.id == "map-port-calder" && Cartography.nearestMap(for: "port-calder", on: day, in: w)?.id == "map-port-calder", "map of a place")
    check(Cartography.nearestMap(for: "heron-hall", on: day, in: w)?.id == "saltmarch-map", "nearest map falls back to the world map")
    check(Cartography.children(of: "saltmarch-map", in: w).map(\.id) == ["map-port-calder"] && Cartography.frame(of: w.maps.first { $0.id == "map-port-calder" }!)?.height == 16, "frame on the parent")
    // a district pinned on the city map gets world coordinates
    if let c = city.coords(CGPoint(x: 1800, y: 800)) { check(abs(c.0 - 140 - 600 * city.milesPerPixel!) < 1e-6 && abs(c.1) < 1e-6, "coordinates from a city pixel") }
    check(refused { try Cartography.place("saltmarch-map", on: "map-port-calder", from: .zero, to: CGPoint(x: 100, y: 100), in: &w) }, "a circle of maps refused")
    check(refused { try Cartography.place("map-port-calder", on: "saltmarch-map", from: .zero, to: CGPoint(x: 2, y: 2), in: &w) }, "a tiny frame refused")
    check(Cartography.tree(w, on: day).first { $0.id == "port-calder" }?.hasMap == true, "map icon in the tree")
    // Guardian: none for the sample, then a district pinned outside its city's map, and a map of a person
    let sc = try store.loadScenes()
    check(!Guardian.run(world: w, scenes: sc).contains { $0.rule == "maps" }, "no map findings")
    var bad = w
    let di = "x-district"
    bad.entities.append(Record(["id": .string(di), "name": .string("Far Quay"), "kind": .string("place"), "status": .string("canon"), "coords": .array([.number(150), .number(0)])]))
    bad.relations = bad.relations + [Record(["id": .string("r-x"), "a": .string(di), "b": .string("port-calder"), "kind": .string("partOf"), "status": .string("canon")])]
    var bm = bad.maps; bm.append(AtlasMap(id: "m-person", name: "Teodor", versions: [v(1, 10, 10)], canonical: 1, locked: true, place: "teodor-morrow")); bad.maps = bm
    let mapIssues = Guardian.run(world: bad, scenes: sc).filter { $0.rule == "maps" }
    check(mapIssues.count == 2, "a pin outside its city's map and a map of a person: \(mapIssues.count) findings")
    // border proposals: regions that touch, with no border yet; an existing border is not proposed again
    let props = Cartography.borderProposals(w, on: d("1 Thaw 600"))
    check(!props.contains { Set([$0.a, $0.b]) == ["salt-march", "lands-of-dask"] }, "no proposal where a border exists")
    var w5 = w
    var l5 = w5.maps
    if let i = l5.firstIndex(where: { $0.id == "map-port-calder" }) {
        l5[i].layers = [MapLayer(id: "t", name: "T", color: "#D9A84E", features: [
            MapFeature(id: "a", name: "A", kind: .region, points: [[0, 0], [100, 0], [100, 100], [0, 100]], entity: "old-a"),
            MapFeature(id: "b", name: "B", kind: .region, points: [[100, 0], [200, 0], [200, 100], [100, 100]], entity: "old-b"),
            MapFeature(id: "c", name: "C", kind: .region, points: [[600, 600], [700, 600], [700, 700]], entity: "old-c")])]
    }
    w5.maps = l5
    for x in ["old-a", "old-b", "old-c"] { w5.entities.append(Record(["id": .string(x), "name": .string(x), "kind": .string("place"), "status": .string("canon")])) }
    let p5 = Cartography.borderProposals(w5, on: day)
    check(p5.contains { $0.a == "old-a" && $0.b == "old-b" } && !p5.contains { $0.a == "old-c" || $0.b == "old-c" }, "touching regions proposed, apart ones not")
    try Geography.addBorder("old-a", "old-b", kind: .land, in: &w5)
    check(!Cartography.borderProposals(w5, on: day).contains { $0.a == "old-a" && $0.b == "old-b" }, "an accepted proposal goes away")
    let cartoOK = fails.isEmpty
    if !cartoOK { ok = false }
    print("Cartographer: \(cartoOK ? "ok" : "WRONG") (tree of places, path, map placed on the world map with scale and coordinates passed down, refusals, \(mapIssues.count) map findings, border proposals from touching regions)" + fails.map { "; " + $0 }.joined())
} catch { print("Cartographer: WRONG (\(error))"); ok = false }

// 0.18 Globe: the world map on a planet (a patch, or the whole planet for a 2:1 map), places and drawn layers on it.
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) < e }
    var w = try store.loadWorld()
    let cal = w.calendar
    let day = cal.day("1 Thaw 600")!
    guard let base = Globe.baseMap(w), base.id == "saltmarch-map", let bv = base.current else { throw CocoaError(.fileReadCorruptFile) }
    // the sample map is a patch: its middle at the default latitude and longitude, its size from its scale
    let s = Globe.setup(w)
    check(!Globe.isWholePlanet(base) && s.circumference == Globe.earthMiles && s.lat == 35 && s.lon == 10, "the sample map lies on the planet as a patch")
    let mid = Globe.latLon(pixel: CGPoint(x: bv.width / 2, y: bv.height / 2), base: base, setup: s)!
    check(near(mid.lat, 35) && near(mid.lon, 10), "middle of the map at 35, 10")
    let top = Globe.latLon(pixel: CGPoint(x: bv.width / 2, y: 0), base: base, setup: s)!
    check(near(top.lat - 35, Double(bv.height) / 2 * base.milesPerPixel! * 360 / Globe.earthMiles), "north edge from miles: \(top.lat)")
    // there and back: pixel, latitude and longitude, pixel
    for p in [CGPoint(x: 100, y: 200), CGPoint(x: 1900, y: 2900), CGPoint(x: 1024, y: 10)] {
        let ll = Globe.latLon(pixel: p, base: base, setup: s)!
        let q = Globe.pixel(ll, base: base, setup: s)!
        check(abs(q.x - p.x) < 0.01 && abs(q.y - p.y) < 0.01, "pixel round trip \(p) -> \(q)")
    }
    let v = Globe.vector(LatLon(35, 10)), back = Globe.latLon(vector: v)
    check(near(back.lat, 35) && near(back.lon, 10) && near(v.x * v.x + v.y * v.y + v.z * v.z, 1), "vector round trip")
    check(near(Globe.wrap(190), -170) && abs(Globe.wrap(-540)) == 180, "longitude wraps")
    // places: every place with coordinates that exists on the day, at the latitude of its pixel
    let pins = Globe.pins(w, on: day)
    let placed = w.entities.filter { $0.kind == "place" && w.coords($0.id) != nil && w.exists($0, on: day) }
    check(pins.count == placed.count && pins.count >= 8, "pins for the places: \(pins.count)")
    if let pc = pins.first(where: { $0.id == "port-calder" }), let px = base.pixel(w.coords("port-calder")!), let ll = Globe.latLon(pixel: px, base: base, setup: s) {
        check(near(pc.at.lat, ll.lat) && near(pc.at.lon, ll.lon), "Port Calder at its pixel")
    } else { check(false, "Port Calder pin") }
    // drawn layers on the day: borders closed, roads open; a region holds its places
    let lines = Globe.lines(w, on: day)
    check(lines.contains { $0.closed && $0.entity == "salt-march" } && lines.contains { !$0.closed }, "borders and roads: \(lines.count)")
    if let hh = pins.first(where: { $0.id == "heron-hall" }) { check(Globe.region(at: hh.at, in: w, on: day) == "salt-march", "Heron Hall lies in the Salt March region") }
    check(Globe.region(at: LatLon(-40, -120), in: w, on: day) == nil, "open ocean is no region")
    // names: continents far, states closer, places close
    let labels = Globe.labels(w, on: day)
    check(labels.contains { $0.tier == 0 && $0.id == "westmarch" } && labels.contains { $0.tier == 1 && $0.id == "salt-march" } && labels.filter { $0.tier == 2 }.count == pins.count, "names in three tiers")
    // a city map placed on the world map becomes a smaller patch over the world patch, around Port Calder
    var maps = w.maps
    maps.append(AtlasMap(id: "map-pc", name: "Port Calder", versions: [MapVersion(version: 1, file: "f", sha256: "s", width: 2400, height: 1600, bytes: 1, note: "", added: "")], canonical: 1, locked: true, place: "port-calder"))
    w.maps = maps
    let pcp = base.pixel(w.coords("port-calder")!)!
    try Cartography.place("map-pc", on: "saltmarch-map", from: CGPoint(x: pcp.x - 12, y: pcp.y - 8), to: CGPoint(x: pcp.x + 12, y: pcp.y + 8), in: &w)
    let patches = Globe.patches(w, n: 4)
    check(patches.map(\.id) == ["saltmarch-map", "map-pc"] && patches[1].depth == 1 && patches[1].grid.count == 25, "world and city patches")
    if let city = patches.last, let pc = pins.first(where: { $0.id == "port-calder" }) {
        check(Globe.angle(city.grid[12], pc.at) < 1e-4, "the city patch is centred on Port Calder")
    }
    // a 2:1 map is the whole planet: its corners are the poles and the date line, and it sets the circumference
    var whole = w
    whole.maps = [AtlasMap(id: "planet", name: "Planet", versions: [MapVersion(version: 1, file: "p", sha256: "p", width: 4000, height: 2000, bytes: 1, note: "", added: "")], canonical: 1, locked: true, milesPerPixel: 6, origin: [2000, 1000])]
    whole.raw["globe"] = nil
    let ws = Globe.setup(whole), wm = whole.maps[0]
    check(Globe.isWholePlanet(wm) && ws.circumference == 24_000, "a 2:1 map is the whole planet, 24000 miles around")
    let tl = Globe.latLon(pixel: .zero, base: wm, setup: ws)!, c = Globe.latLon(pixel: CGPoint(x: 2000, y: 1000), base: wm, setup: ws)!
    check(near(tl.lat, 90) && near(tl.lon, -180) && near(c.lat, 0) && near(c.lon, 0), "poles and date line")
    check(Globe.patches(whole).isEmpty && Globe.extent(whole) == 360, "no patch for the whole planet")
    // setup is kept in the world and checked
    try Globe.setSetup(GlobeSetup(circumference: 12_000, lat: -20, lon: 140), in: &w)
    check(Globe.setup(w) == GlobeSetup(circumference: 12_000, lat: -20, lon: 140), "planet setup saved")
    check((try? Globe.setSetup(GlobeSetup(circumference: 10, lat: 0, lon: 0), in: &w)) == nil && (try? Globe.setSetup(GlobeSetup(circumference: 9000, lat: 85, lon: 0), in: &w)) == nil, "a tiny planet and a map at the pole refused")
    let globeOK = fails.isEmpty
    if !globeOK { ok = false }
    print("Globe: \(globeOK ? "ok" : "WRONG") (map as a patch and as the whole planet, round trips, \(pins.count) places, \(lines.count) lines on 1 Thaw 600, names in three tiers, city patch, setup)" + fails.map { "; " + $0 }.joined())
} catch { print("Globe: WRONG (\(error))"); ok = false }

// 0.22 Globe land: a map lies on the planet only through its land mask; frame, cartouche, compass and scale fall off.
// Read on the maps of the Blood Legacy sample (drawn maps with all of these), points given as shares of the image.
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    let sample = root.appendingPathComponent("SampleWorld")
    let w = try ProjectStore(url: sample).loadWorld()
    let maps = w.maps
    func map(_ id: String) throws -> (AtlasMap, LandMaskSource, CGImage, CGImage) {
        guard let m = maps.first(where: { $0.id == id }), let s = LandMask.source(m, in: w),
              let img = LandMask.loadImage(sample.appendingPathComponent(s.file), maxSide: LandMask.maxSide),
              let mask = LandMask.compute(img, s) else { throw CocoaError(.fileReadCorruptFile) }
        return (m, s, img, mask)
    }
    func land(_ mask: CGImage, _ s: LandMaskSource, _ x: Double, _ y: Double) -> Bool {
        LandMask.isLand(mask, at: CGPoint(x: x * Double(s.width), y: y * Double(s.height)), imageSize: CGSize(width: s.width, height: s.height))
    }
    /// Places of the map's own region that have coordinates: how many of them lie on land.
    var missed: [String] = []
    func placesOnLand(_ m: AtlasMap, _ s: LandMaskSource, _ mask: CGImage) -> (Int, Int) {
        let e = Cartography.effective(m, in: maps)
        var n = 0, on = 0
        for p in w.entities where p.kind == "place" {
            guard let c = w.coords(p.id), let px = e.pixel(c),
                  s.seeds.contains(where: { Globe.contains($0.map { LatLon(Double($0.y), Double($0.x)) }, LatLon(Double(px.y), Double(px.x))) }) else { continue }
            n += 1
            // a port on the coastline or a town on a border is on land when land lies within 1% of the map's width
            let r = Double(s.width) * 0.01, size = CGSize(width: s.width, height: s.height)
            let near = [(0.0, 0.0), (r, 0), (-r, 0), (0, r), (0, -r)].contains { LandMask.isLand(mask, at: CGPoint(x: Double(px.x) + $0.0, y: Double(px.y) + $0.1), imageSize: size) }
            if near { on += 1 }
            else { missed.append(p.id + String(format: " at %.3f,%.3f", Double(px.x) / Double(s.width), Double(px.y) / Double(s.height))) }
        }
        return (on, n)
    }
    let started = Date()
    // a state's map: Morvane, with its cartouche (bottom left), compass (bottom right) and scale (top right)
    let (mv, mvs, mvImg, mvMask) = try map("map-morvane")
    check(!mvs.point && mvs.seeds.count == 1, "Morvane grows from its own region")
    check(!land(mvMask, mvs, 0.085, 0.88), "Morvane: the title cartouche is not land")
    check(!land(mvMask, mvs, 0.94, 0.86), "Morvane: the compass rose is not land")
    check(!land(mvMask, mvs, 0.89, 0.08), "Morvane: the scale bar is not land")
    check(!land(mvMask, mvs, 0.005, 0.5) && !land(mvMask, mvs, 0.5, 0.995), "Morvane: the frame is not land")
    check(land(mvMask, mvs, 0.5, 0.5) && land(mvMask, mvs, 0.3, 0.3), "Morvane: the heartland is land")
    let mvShare = LandMask.landShare(mvMask)
    check(mvShare > 0.5 && mvShare < 0.85, "Morvane land share \(mvShare)")
    let (mvOn, mvN) = placesOnLand(mv, mvs, mvMask)
    check(mvN >= 5 && Double(mvOn) >= Double(mvN) * 0.9, "Morvane: places on land \(mvOn)/\(mvN), off: \(missed.joined(separator: ", "))")
    // a continent's map: Tharn, three realms in one shape
    let (_, ths, _, thMask) = try map("map-tharn")
    check(!land(thMask, ths, 0.93, 0.1), "Tharn: the title cartouche is not land")
    check(!land(thMask, ths, 0.9, 0.92), "Tharn: the scale bar is not land")
    check(!land(thMask, ths, 0.05, 0.88), "Tharn: the compass rose is not land")
    check(land(thMask, ths, 0.3, 0.3) && land(thMask, ths, 0.3, 0.65) && land(thMask, ths, 0.75, 0.55), "Tharn: Skarngard, Morvane and Ushtar are land")
    let thShare = LandMask.landShare(thMask)
    check(thShare > 0.4 && thShare < 0.75, "Tharn land share \(thShare)")
    // the world map: two continents on parchment
    let (_, wds, _, wdMask) = try map("map-world")
    check(!land(wdMask, wds, 0.1, 0.9) && !land(wdMask, wds, 0.92, 0.8) && !land(wdMask, wds, 0.25, 0.45), "world: cartouche, compass and ocean are not land")
    check(land(wdMask, wds, 0.45, 0.35) && land(wdMask, wds, 0.53, 0.65), "world: Tharn and Ymar are land")
    let wdShare = LandMask.landShare(wdMask)
    check(wdShare > 0.03 && wdShare < 0.2, "world land share \(wdShare)")
    // rough regions that cross the coast must not drag the sea in: Velisse's isles region spans the Sundered Sea,
    // Skarngard's region reaches past its north-east coast and over its scale bar
    let (_, vls, _, vlMask) = try map("map-velisse")
    check(!land(vlMask, vls, 0.5, 0.15) && !land(vlMask, vls, 0.3, 0.12) && land(vlMask, vls, 0.5, 0.6), "Velisse: the Sundered Sea is not land, the mainland is")
    let (_, sks, _, skMask) = try map("map-skarngard")
    check(!land(skMask, sks, 0.88, 0.12) && !land(skMask, sks, 0.08, 0.08) && !land(skMask, sks, 0.08, 0.93) && land(skMask, sks, 0.5, 0.5), "Skarngard: north-east sea, cartouche and scale are not land, the heartland is")
    // a town's map: a soft disc without the corners
    let (_, als, _, alMask) = try map("map-aldermere")
    check(als.point && land(alMask, als, 0.5, 0.5) && !land(alMask, als, 0.08, 0.08) && !land(alMask, als, 0.82, 0.88), "Aldermere: town map as a disc, compass and cartouche out")
    // the mask in use: clear where it is not land; a child cut by its parent's mask
    if let rgba = LandMask.apply(mvImg, mask: mvMask), let a = LandMask.rgba(rgba, background: false) {
        let W = rgba.width
        func alpha(_ px: [UInt8], _ x: Double, _ y: Double) -> UInt8 { px[(min(rgba.height - 1, Int(y * Double(rgba.height))) * W + min(W - 1, Int(x * Double(W)))) * 4 + 3] }
        check(alpha(a, 0.085, 0.88) == 0 && alpha(a, 0.5, 0.5) == 255, "masked image: cartouche clear, land opaque")
        // Morvane lies on Tharn: cut by Tharn's mask, what is sea on Tharn stays clear in Morvane too
        let full = LandMask.gray([UInt8](repeating: 255, count: mvImg.width * mvImg.height), mvImg.width, mvImg.height)!
        if let r = mv.rect, r.count == 3,
           let clipped = LandMask.apply(mvImg, mask: full, clip: (thMask, CGRect(x: r[0], y: r[1], width: r[2], height: r[2] * Double(mvs.height) / Double(mvs.width)), CGSize(width: ths.width, height: ths.height))),
           let b = LandMask.rgba(clipped, background: false) {
            check(alpha(b, 0.5, 0.5) > 200 && alpha(b, 0.5, 0.99) < 60, "child cut by the parent's mask: inland kept (\(alpha(b, 0.5, 0.5))), the parent's sea clear (\(alpha(b, 0.5, 0.99)))")
        } else { check(false, "clip by the parent") }
    } else { check(false, "apply the mask") }
    // cache: made once, the same file the second time, a mask corrected by hand wins
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lw-landmask-\(getpid())", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    try FileManager.default.createDirectory(at: tmp.appendingPathComponent("maps"), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: LandMask.cacheURL(als))
    let u1 = LandMask.ensure(als, world: sample), u2 = LandMask.ensure(als, world: sample)
    check(u1 != nil && u1 == u2 && u1 == LandMask.cacheURL(als), "automatic mask kept in Caches")
    _ = LandMask.write(alMask, to: tmp.appendingPathComponent("maps/aldermere-mask.png"))
    var edited = als; edited.edited = "maps/aldermere-mask.png"
    check(LandMask.ensure(edited, world: tmp) == tmp.appendingPathComponent("maps/aldermere-mask.png"), "a corrected mask in the world wins")
    // the world check: a corrected mask must exist, lie in maps/ and have its map's proportions
    func ver(_ mask: String?, _ wd: Int = 1200, _ h: Int = 1200) -> MapVersion { MapVersion(version: 1, file: "f", sha256: "s", width: wd, height: h, bytes: 1, note: "", added: "", landMask: mask) }
    check(LandMask.problem(ver(nil), world: tmp) == nil && LandMask.problem(ver("maps/aldermere-mask.png"), world: tmp) == nil, "a good corrected mask passes")
    check(LandMask.problem(ver("maps/none.png"), world: tmp)?.contains("missing") == true, "a missing mask is found")
    check(LandMask.problem(ver("../x.png"), world: tmp)?.contains("maps folder") == true, "a mask outside maps/ is refused")
    check(LandMask.problem(ver("maps/aldermere-mask.png", 2400, 1200), world: tmp)?.contains("proportions") == true, "a mask in other proportions is found")
    var moved = als; moved.seeds = [[CGPoint(x: 1, y: 1), CGPoint(x: 9, y: 1), CGPoint(x: 9, y: 9)]]
    check(LandMask.cacheURL(moved) != LandMask.cacheURL(als), "a new seed makes a new mask")
    // correcting by hand (Cartographer › Land for Globe): brush, box, save into the world, back to automatic
    if var c = LandMaskCanvas(alMask) {
        let mid = CGPoint(x: c.width / 2, y: c.height / 2), corner = CGPoint(x: 10, y: 10)
        let before = c.landShare
        c.stroke(from: corner, to: CGPoint(x: 60, y: 10), radius: 8, land: true)
        check(c.pixels[10 * c.width + 30] == 255 && c.landShare > before, "brush adds land along the stroke")
        c.fill(CGRect(x: mid.x - 20, y: mid.y - 20, width: 40, height: 40), land: false)
        check(c.pixels[Int(mid.y) * c.width + Int(mid.x)] == 0, "a box takes land out")
        c.stroke(from: mid, to: mid, radius: 5, land: true)
        check(c.pixels[Int(mid.y) * c.width + Int(mid.x)] == 255 && c.pixels[Int(mid.y - 15) * c.width + Int(mid.x)] == 0, "a dab gives back only what it covers")
        check(c.overlay() != nil && c.image()?.width == c.width, "overlay and image of the canvas")
        var w2 = w
        let rel = try LandMask.saveEdited(c, map: "map-aldermere", in: &w2, world: tmp)
        let v2 = w2.maps.first { $0.id == "map-aldermere" }!.current!
        check(v2.landMask == rel && FileManager.default.fileExists(atPath: tmp.appendingPathComponent(rel).path) && LandMask.problem(v2, world: tmp) == nil, "a saved correction lies in the world and passes the check")
        let s2 = LandMask.source(w2.maps.first { $0.id == "map-aldermere" }!, in: w2)!
        if let u = LandMask.ensure(s2, world: tmp), let back = LandMask.loadImage(u, maxSide: 4096), let cb = LandMaskCanvas(back) {
            check(u.path.hasSuffix(rel) && cb.pixels[Int(mid.y) * cb.width + Int(mid.x)] == 255 && cb.pixels[10 * cb.width + 30] == 255, "the globe uses the correction")
        } else { check(false, "read the correction back") }
        // hand-drawn land stays where the parent shows sea; the rest of the map is still cut by the parent
        if let auto = LandMask.automatic(w.maps.first { $0.id == "map-aldermere" }!, in: w, world: tmp), let edit = c.image(),
           let drawn = LandMask.drawnLand(edit, automatic: auto), let dc = LandMaskCanvas(drawn) {
            check(dc.pixels[10 * dc.width + 30] > 200 && dc.pixels[Int(mid.y) * dc.width + Int(mid.x)] < 30 && LandMask.drawnLand(auto, automatic: auto) == nil, "drawn land is what the correction added, nothing for an unchanged mask")
            let img = LandMask.gray([UInt8](repeating: 200, count: c.width * c.height), c.width, c.height)!
            let sea = LandMask.gray([UInt8](repeating: 0, count: 100 * 100), 100, 100)!
            let cut = (mask: sea, rect: CGRect(x: 0, y: 0, width: 100, height: 100), parentSize: CGSize(width: 100, height: 100))
            let a1 = LandMask.apply(img, mask: edit, clip: cut).flatMap { LandMask.rgba($0, background: false) }, a2 = LandMask.apply(img, mask: edit, clip: cut, drawn: drawn).flatMap { LandMask.rgba($0, background: false) }
            let at = { (px: [UInt8], x: Int, y: Int) in px[(y * c.width + x) * 4 + 3] }
            if let a1, let a2 { check(at(a1, 30, 10) < 30 && at(a2, 30, 10) > 200 && at(a2, c.width / 2 + 30, c.height / 2 + 30) < 30, "over the parent's sea only the drawn land shows") }
            else { check(false, "apply with drawn land") }
        } else { check(false, "drawn land from a correction") }
        let rel2 = try LandMask.saveEdited(c, map: "map-aldermere", in: &w2, world: tmp)
        check(rel2 != rel && !FileManager.default.fileExists(atPath: tmp.appendingPathComponent(rel).path), "a new save replaces the old file")
        LandMask.dropEdited(map: "map-aldermere", in: &w2, world: tmp)
        check(w2.maps.first { $0.id == "map-aldermere" }!.current!.landMask == nil && !FileManager.default.fileExists(atPath: tmp.appendingPathComponent(rel2).path), "back to automatic removes the correction")
        check((try? LandMask.saveEdited(c, map: "no-such-map", in: &w2, world: tmp)) == nil, "no correction for a map that is not there")
    } else { check(false, "canvas from a mask") }
    // taking a world out of the Universum: only a world folder moves, and it moves whole (to a stand-in Trash here)
    do {
        let bin = tmp.appendingPathComponent("trash-bin", isDirectory: true), doomed = tmp.appendingPathComponent("Doomed.lorewright", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: doomed.appendingPathComponent("manuscript"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: doomed.appendingPathComponent("world.json"))
        let fake: (URL) throws -> URL? = { u in let to = bin.appendingPathComponent(u.lastPathComponent); try FileManager.default.moveItem(at: u, to: to); return to }
        let went = try ProjectStore.moveToTrash(doomed, trash: fake)
        check(went.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("world.json").path) && FileManager.default.fileExists(atPath: $0.appendingPathComponent("manuscript").path) } == true && !FileManager.default.fileExists(atPath: doomed.path), "a world moves whole to the Trash")
        let plain = tmp.appendingPathComponent("not-a-world", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        check((try? ProjectStore.moveToTrash(plain, trash: fake)) == nil && FileManager.default.fileExists(atPath: plain.path), "a folder without world.json is left alone")
        check((try? ProjectStore.moveToTrash(tmp.appendingPathComponent("world.json"), trash: fake)) == nil, "a file is left alone")
        let viaLink = bin.path.hasPrefix("/private/") ? String(bin.path.dropFirst(8)) : "/private" + bin.path
        check(ProjectStore.samePlace(URL(fileURLWithPath: bin.path + "/"), bin) && ProjectStore.samePlace(URL(fileURLWithPath: viaLink), bin) && !ProjectStore.samePlace(bin, plain), "the same world whatever its slash or link")
    } catch { check(false, "world to the Trash: \(error)") }
    let secs = Date().timeIntervalSince(started)
    let landOK = fails.isEmpty
    if !landOK { ok = false }
    print("Globe land: \(landOK ? "ok" : "WRONG") (Morvane \(Int(mvShare * 100))%, Tharn \(Int(thShare * 100))%, world \(Int(wdShare * 100))% land; cartouches, compasses, scales and frames off; \(mvOn)/\(mvN) places on land; town as a disc; parent cut; cache; correction by hand; world to the Trash; \(String(format: "%.1f", secs)) s)" + fails.map { "; " + $0 }.joined())
} catch { print("Globe land: WRONG (\(error))"); ok = false }

// Audit 0.12: an export folder with links in it is read without following them; a restore swaps files whole.
do {
    var fails: [String] = []
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lw-audit-\(getpid())", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    try Data(#"{"name": "Ada Fenn", "entityClass": "Character"}"#.utf8).write(to: tmp.appendingPathComponent("ada.json"))
    try FileManager.default.createSymbolicLink(atPath: tmp.appendingPathComponent("zero.json").path, withDestinationPath: "/dev/zero")
    try FileManager.default.createSymbolicLink(atPath: tmp.appendingPathComponent("outside.json").path, withDestinationPath: path + "/world.json")
    let started = Date()
    let r = Migration.read(folder: tmp)
    if r.entries.map(\.name) != ["Ada Fenn"] { fails.append("read \(r.entries.map(\.name))") }
    if Date().timeIntervalSince(started) > 5 { fails.append("slow") }
    // restore
    let wdir = tmp.appendingPathComponent("w.lorewright", isDirectory: true)
    try FileManager.default.createDirectory(at: wdir.appendingPathComponent("manuscript"), withIntermediateDirectories: true)
    try Data("{\"v\": 1}".utf8).write(to: wdir.appendingPathComponent("world.json"))
    let st = ProjectStore(url: wdir)
    let b = try st.backup(reason: "audit", prune: false)
    try Data("{\"v\": 2}".utf8).write(to: wdir.appendingPathComponent("world.json"))
    try st.restore(b)
    if (try? String(contentsOf: wdir.appendingPathComponent("world.json"), encoding: .utf8)) != "{\"v\": 1}" { fails.append("restore") }
    let left = (try? FileManager.default.contentsOfDirectory(atPath: wdir.path))?.filter { $0.hasPrefix(".restore-") } ?? []
    if !left.isEmpty { fails.append("leftovers \(left)") }
    let auditOK = fails.isEmpty
    print("Audit checks: \(auditOK ? "ok" : "WRONG") (links in an export are not followed, /dev/zero does not hang the import; restore swaps files whole)" + fails.map { "; " + $0 }.joined())
    ok = auditOK && ok
}

// Moving in from other tools: three small exports, each read on its own.
do {
    let base = root.appendingPathComponent("Fixtures/migration")
    var fails: [String] = []
    let wa = Migration.read(folder: base.appendingPathComponent("worldanvil"))
    let ka = Migration.read(folder: base.appendingPathComponent("kanka"))
    let cf = Migration.read(folder: base.appendingPathComponent("campfire"))
    if wa.tool != .worldAnvil || ka.tool != .kanka || cf.tool != .campfire { fails.append("tools \(wa.tool) \(ka.tool) \(cf.tool)") }
    func kind(_ r: (tool: Migration.Tool, entries: [ImportedEntry]), _ n: String) -> String? { r.entries.first { $0.name == n }?.kind }
    let kinds = [kind(wa, "Maren Holt"), kind(wa, "The Drowned Bell"), kind(ka, "Odo Fenn"), kind(ka, "House Fenn"), kind(ka, "The Salt Steps"), kind(cf, "Tamsin Reed"), kind(cf, "Reed Archive")]
    if kinds != ["person", "item", "person", "family", "place", "person", "place"] { fails.append("kinds \(kinds)") }
    let maren = wa.entries.first { $0.name == "Maren Holt" }
    if maren?.note.contains("[b]") != false || maren?.note.contains("Heron Hall") != true || maren?.aliases != ["the ferrywoman", "Old Maren"] || maren?.born != "4 Sowing 579" { fails.append("World Anvil text, aliases or birth: \(String(describing: maren))") }
    if ka.entries.first(where: { $0.name == "Odo Fenn" })?.isPrivate != true || ka.entries.contains(where: { $0.note.contains("<") || $0.note.contains("&amp;") }) { fails.append("Kanka private flag or HTML left") }
    if cf.entries.first(where: { $0.name == "Tamsin Reed" })?.note.contains("Role: Archivist") != true { fails.append("Campfire panels") }
    let fw = Migration.findings(wa, world: world), fc = Migration.findings(cf, world: world)
    let newWA = fw.filter { $0.kind == .entry }.map(\.name).sorted()
    if newWA != ["Maren Holt", "The Drowned Bell"] || !fw.contains(where: { $0.kind == .alias && $0.value == "Vane" && $0.entity == "ilvane-morrow" }) { fails.append("World Anvil findings \(newWA)") }
    if !fc.contains(where: { $0.kind == .known && $0.entity == "hesk" }) || !fc.contains(where: { $0.kind == .alias && $0.value == "Old Hesk" }) { fails.append("Campfire findings for Hesk") }
    let migOK = fails.isEmpty
    print("Migration: \(migOK ? "ok" : "WRONG") (World Anvil \(wa.entries.count), Kanka \(ka.entries.count), Campfire \(cf.entries.count) entries; kinds, notes without markup, aliases, private flag; known names become aliases or stay out)" + fails.map { "; " + $0 }.joined())
    ok = migOK && ok
}

// 0.21 to 0.23 Tasks: quick add, groups, closing by itself, file round trip, the Dashboard numbers, and two-way sync
// with a Reminders list in memory (the writer's Reminders are never touched by lw-check).
do {
    var fails: [String] = []
    func check(_ c: Bool, _ what: String) { if !c { fails.append(what) } }
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 8))! // a Thursday
    func at(_ d: Int, _ h: Int? = nil, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h ?? 0, minute: h == nil ? 0 : m))! }
    let sc = [(id: "b1-c08-s3", title: "Sablemouth"), (id: "b1-c08-s2", title: "The Iron Maw"), (id: "x", title: "The Iron")]
    // quick add
    var q = QuickAdd.parse("Revise The Iron Maw tomorrow 9am #revise", now: now, calendar: cal, scenes: sc)
    check(q.title == "Revise The Iron Maw" && q.kind == .revise && q.due == at(11, 9) && q.dueHasTime && q.link?.id == "b1-c08-s2", "quick add 1: \(q)")
    q = QuickAdd.parse("Fix ring date in Sablemouth friday 7:30 #continuity !high", now: now, calendar: cal, scenes: sc)
    check(q.kind == .continuity && q.due == at(11, 7, 30) && q.priority == 1 && q.link?.label == "Sablemouth" && q.title == "Fix ring date in Sablemouth", "quick add 2: \(q)")
    q = QuickAdd.parse("Draft chapter 9 on thursday", now: now, calendar: cal)
    check(q.due == at(17) && !q.dueHasTime && q.link == nil, "the same weekday means next week: \(String(describing: q.due))")
    q = QuickAdd.parse("Call the editor at 7:00", now: now, calendar: cal)
    check(q.due == at(11, 7) && q.title == "Call the editor", "a time already past today goes to tomorrow: \(q)")
    q = QuickAdd.parse("Book I to beta readers 31 Dec #milestone", now: now, calendar: cal)
    check(q.kind == .milestone && q.due == at(31) && q.title == "Book I to beta readers", "day and month: \(q)")
    q = QuickAdd.parse("Research galley benches next week #research", now: now, calendar: cal)
    check(q.due == at(14) && q.kind == .research, "next week is Monday: \(String(describing: q.due))")
    // groups
    var t1 = WorldTask(title: "a", due: at(9), now: now), t2 = WorldTask(title: "b", due: at(10, 6), dueHasTime: true, now: now)
    let t3 = WorldTask(title: "c", due: at(12), now: now), t4 = WorldTask(title: "d", now: now)
    check([t1, t2, t3, t4].map { TaskGroup.of($0, now: now, calendar: cal) } == [.overdue, .today, .upcoming, .someday], "groups")
    t1.setDone(true, now: now); check(TaskGroup.of(t1, now: now, calendar: cal) == .done && t1.completed == now, "done")
    t2.priority = 1
    check(TaskBook(tasks: [t4, t3, t1, t2]).sorted.map(\.title) == ["b", "c", "d", "a"], "order")
    // closing by itself
    var book = TaskBook(tasks: [
        WorldTask(id: "i", title: "fix", kind: .continuity, link: TaskLink(kind: "issue", id: "range|s1|x|", label: "f"), now: now),
        WorldTask(id: "b", title: "review", kind: .importReview, link: TaskLink(kind: "batch", id: "B1", label: "b"), now: now),
        WorldTask(id: "c", title: "name", link: TaskLink(kind: "comment", id: "C1", label: "c"), now: now),
        WorldTask(id: "g", title: "draft", link: TaskLink(kind: "chapter", id: "1:9", label: "Ch. 9"), now: now),
        WorldTask(id: "k", title: "keep", link: TaskLink(kind: "issue", id: "still", label: "s"), now: now)])
    book.tasks[3].wordGoal = 2000; book.tasks[3].wordStart = 100
    var closed = TaskAutoClose.apply(&book, open: .init(issues: ["still"], batches: ["B1"], comments: ["C1"], words: ["chapter:1:9": 1500]), now: now)
    check(closed == ["i"] && book.tasks[0].closedBy == "guardian", "a fixed finding closes its task: \(closed)")
    closed = TaskAutoClose.apply(&book, open: .init(issues: ["still"], batches: [], comments: [], words: ["chapter:1:9": 2100]), now: now)
    check(Set(closed) == ["b", "c", "g"] && !book.tasks[4].done, "batch, comment and word goal close theirs: \(closed)")
    // file round trip
    let tmpT = FileManager.default.temporaryDirectory.appendingPathComponent("lw-tasks-\(getpid())", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmpT) }
    try FileManager.default.createDirectory(at: tmpT, withIntermediateDirectories: true)
    let ts = ProjectStore(url: tmpT)
    check(ts.loadTasks() == TaskBook(), "no tasks.json is an empty book")
    try ts.save(tasks: book)
    check(ts.loadTasks().tasks.map(\.id) == book.tasks.map(\.id) && ts.loadTasks().tasks[3].wordGoal == 2000, "tasks.json round trip")
    // dashboard numbers: goal 1000; 7, 8, 9 Dec met, 6 Dec not; today 640 so far
    let base = ["2026-12-05": 1000, "2026-12-06": 2500, "2026-12-07": 2700, "2026-12-08": 3800, "2026-12-09": 5000, "2026-12-10": 6100]
    let st = WritingStats.make(baselines: base, total: 6740, goal: 1000, now: now, days: 7, calendar: cal)
    check(st.days == [0, 1500, 200, 1100, 1200, 1100, 640] && st.today == 640 && st.streak == 3 && st.best == 3, "writing stats \(st)")
    let st2 = WritingStats.make(baselines: base, total: 7200, goal: 1000, now: now, days: 7, calendar: cal)
    check(st2.streak == 4 && st2.best == 4, "today's goal met adds to the streak \(st2)")
    // sync
    let rem = MemoryReminderStore()
    var sb = TaskBook(tasks: [WorldTask(id: "t1", title: "Revise Sablemouth", due: at(10, 9), dueHasTime: true, now: now),
                              WorldTask(id: "t2", title: "Research benches", now: now)])
    var r = TaskSync.run(&sb, store: rem, now: now)
    check(r.created == 2 && rem.items.count == 2 && sb.tasks.allSatisfy { $0.reminderID != nil && $0.synced == $0.fields }, "first sync creates reminders: \(r.summary)")
    check(rem.items.values.contains { $0.url == URL(string: "lorewright://task/t1") }, "the reminder links back to the task")
    r = TaskSync.run(&sb, store: rem, now: now)
    check(r.summary == "Up to date", "second sync changes nothing: \(r.summary)")
    // done on the iPhone, title changed here: both kept
    let id1 = sb.tasks[0].reminderID!, id2 = sb.tasks[1].reminderID!
    rem.edit(id1, at: now.addingTimeInterval(60)) { $0.done = true }
    sb.tasks[0].title = "Revise “Sablemouth”"; sb.tasks[0].modified = now.addingTimeInterval(30)
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(90))
    check(sb.tasks[0].done && sb.tasks[0].completed != nil && rem.items[id1]?.fields.title == "Revise “Sablemouth”" && rem.items[id1]?.fields.done == true, "fields from both sides merge: \(r.summary)")
    // the same field on both sides: the newer wins
    rem.edit(id2, at: now.addingTimeInterval(200)) { $0.notes = "from the iPhone" }
    sb.tasks[1].notes = "from Lorewright"; sb.tasks[1].modified = now.addingTimeInterval(100)
    _ = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(300))
    check(sb.tasks[1].notes == "from the iPhone" && rem.items[id2]?.fields.notes == "from the iPhone", "newer remote change wins")
    sb.tasks[1].notes = "later here"; sb.tasks[1].modified = now.addingTimeInterval(500)
    rem.edit(id2, at: now.addingTimeInterval(400)) { $0.notes = "earlier there" }
    _ = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(600))
    check(sb.tasks[1].notes == "later here" && rem.items[id2]?.fields.notes == "later here", "newer local change wins")
    // a due date with a time moved in Reminders
    rem.edit(id2, at: now.addingTimeInterval(700)) { $0.due = at(12, 10); $0.dueHasTime = true }
    _ = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(800))
    check(sb.tasks[1].due == at(12, 10) && sb.tasks[1].dueHasTime, "due date and time come back")
    // deleted in Reminders: the task stays, marked
    try rem.delete(id: id2)
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(900))
    check(sb.tasks.count == 2 && sb.tasks[1].removedRemotely && sb.tasks[1].reminderID == nil && r.removedRemotely == 1, "a reminder deleted in Reminders keeps the task")
    _ = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(950))
    check(rem.items.count == 1, "a task marked removed is not sent again")
    // an empty list that several tasks point at (a new Mac, iCloud still loading) marks nothing removed
    do {
        var nb = TaskBook(tasks: [WorldTask(title: "A", now: now), WorldTask(title: "B", now: now)])
        let full = MemoryReminderStore()
        _ = TaskSync.run(&nb, store: full, now: now)
        let rEmpty = TaskSync.run(&nb, store: MemoryReminderStore(), now: now.addingTimeInterval(10))
        check(!nb.tasks.contains { $0.removedRemotely } && nb.tasks.allSatisfy { $0.reminderID != nil } && !rEmpty.errors.isEmpty, "an empty Reminders list does not mark every task removed")
    }
    // added on the iPhone: a new task without a link
    _ = rem.add(title: "Map Sablemouth harbour", at: now.addingTimeInterval(1000))
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(1100))
    check(r.imported == 1 && sb.tasks.last?.fromReminders == true && sb.tasks.last?.title == "Map Sablemouth harbour" && sb.tasks.last?.link == nil, "a reminder made in Reminders becomes a task")
    // deleted here with "also delete from Reminders"
    let gone = sb.tasks.removeLast()
    sb.pendingRemoteDeletes = [gone.reminderID!]
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(1200))
    check(r.deleted == 1 && rem.items[gone.reminderID!] == nil && sb.pendingRemoteDeletes.isEmpty, "deleting here deletes the reminder when asked")
    // a restored backup lost the reminder ids: matched again by the lorewright:// link, no duplicate
    sb.tasks[0].reminderID = nil; sb.tasks[0].synced = nil
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(1300))
    check(r.created == 0 && rem.items.count == 1 && sb.tasks[0].reminderID == id1, "matched by link after a restore: \(r.summary)")
    // a failing create keeps the task and reports
    sb.tasks.append(WorldTask(id: "t3", title: "new", now: now))
    rem.failNext = true
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(1400))
    check(r.errors.count == 1 && sb.tasks[2].reminderID == nil, "a failed create is reported and retried later")
    r = TaskSync.run(&sb, store: rem, now: now.addingTimeInterval(1500))
    check(r.created == 1 && sb.tasks[2].reminderID != nil, "and the retry works")
    // writing sessions: Mon, Wed, Fri at 07:00 from 10 to 31 Dec
    let starts = SessionPlan.starts(weekdays: [2, 4, 6], hour: 7, minute: 0, from: now, until: at(31), calendar: cal)
    check(starts.count == 9 && starts.first == at(11, 7) && starts.last == at(30, 7), "session plan \(starts.count)")
    // the sample world's tasks: every link points at something in the sample, dates move to the day of the copy
    let sw = URL(fileURLWithPath: "SampleWorld")
    if FileManager.default.fileExists(atPath: sw.appendingPathComponent("tasks.json").path) {
        let st = ProjectStore(url: sw)
        var sbk = st.loadTasks()
        let w = try st.loadWorld()
        let sceneIDs = Set(((try? FileManager.default.contentsOfDirectory(atPath: sw.appendingPathComponent("manuscript").path)) ?? []).map { ($0 as NSString).deletingPathExtension })
        let cj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: sw.appendingPathComponent("comments.json"))))
        let commentIDs = Set(((cj as? [[String: Any]]) ?? ((cj as? [String: Any])?["comments"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String })
        let bad = sbk.tasks.compactMap(\.link).filter { l in
            switch l.kind {
            case "scene": return !sceneIDs.contains(l.id)
            case "comment": return !commentIDs.contains(l.id)
            case "entry": return w.entity(l.id) == nil
            case "chapter": return !sceneIDs.contains { $0.hasPrefix("b\(l.id.split(separator: ":").first ?? "")-c" + String(format: "%02d", Int(l.id.split(separator: ":").last ?? "") ?? 0)) }
            default: return false
            }
        }
        check(sbk.tasks.count >= 5 && sbk.sampleAnchor != nil && bad.isEmpty, "sample tasks: \(sbk.tasks.count), broken links \(bad.map(\.id))")
        let firstDue = sbk.tasks.first { $0.id == "sample-kingshowe-date" }?.due
        sbk.rebaseSample(to: at(20), calendar: cal)
        let moved = sbk.tasks.first { $0.id == "sample-kingshowe-date" }?.due
        check(sbk.sampleAnchor == nil && firstDue != nil && moved.map { cal.isDate($0, inSameDayAs: at(20)) } == true, "sample task dates move to the day of the copy")
    }
    let tasksOK = fails.isEmpty
    print("Tasks: \(tasksOK ? "ok" : "WRONG") (quick add, groups, closing by Guardian, Inbox, comment and word goal, tasks.json, writing streak, two-way sync with a list in memory, writing sessions)" + fails.map { "; " + $0 }.joined())
    ok = tasksOK && ok
} catch { print("Tasks: WRONG (\(error))"); ok = false }

print(ok ? "\nlw-check: everything passed" : "\nlw-check: FAILED (see WRONG, FAILED, MISSED, UNEXPECTED and PROBLEM above)")
exit(ok ? 0 : 1)
