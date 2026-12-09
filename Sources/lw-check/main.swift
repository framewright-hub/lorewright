import Foundation
import LorewrightCore
import CoreGraphics
import ImageIO

// Runs the Guardian on a world folder and, if key.json is there, compares with the answer key.
// Usage: lw-check <world folder> [--quiet]   Exit 0 when every rule error is found and no trap is sprung.

let args = CommandLine.arguments.dropFirst()
guard let path = args.first(where: { !$0.hasPrefix("--") }) else {
    print("usage: lw-check <world folder> [--quiet]"); exit(2)
}
let quiet = args.contains("--quiet")
let store = ProjectStore(url: URL(fileURLWithPath: path))
let world = try store.loadWorld()
let scenes = try store.loadScenes()
let t0 = Date()
let issues = Guardian.run(world: world, scenes: scenes)
let ms = Date().timeIntervalSince(t0) * 1000

let words = scenes.reduce(0) { $0 + $1.wordCount }
print("World: \(world.entities.count) entries, \(world.facts.count) facts, \(world.events.count) events; manuscript \(scenes.count) scenes, \(words) words.")
print("Guardian: \(issues.count) issues in \(String(format: "%.1f", ms)) ms.")

var ok = true
let keyURL = store.url.appendingPathComponent("key.json")
if let data = try? Data(contentsOf: keyURL), let key = try? JSONDecoder().decode([String: JSONValue].self, from: data) {
    func k(_ r: Record) -> String { "\(r["rule"] ?? "")|\(r["scene"] ?? "")|\(r["entity"] ?? "")" }
    func k(_ i: Issue) -> String { "\(i.rule)|\(i.scene ?? "")|\(i.entity)" }
    func recs(_ n: String) -> [Record] { (key[n]?.array ?? []).compactMap { $0.object.map(Record.init) } }
    let found = Dictionary(issues.map { (k($0), $0) }, uniquingKeysWith: { a, _ in a })
    let expected = recs("rules"), purpose = recs("onPurpose"), traps = recs("traps")
    let miss = expected.filter { found[k($0)] == nil }.map(\.id)
    let phit = purpose.filter { found[k($0)]?.onPurpose == true }
    let sprung = traps.filter { found[k($0)] != nil }.map(\.id)
    let known = Set(expected.map(k) + purpose.map(k))
    let extra = issues.filter { !known.contains(k($0)) }
    print("Rule errors found: \(expected.count - miss.count)/\(expected.count)  missed: \(miss.isEmpty ? "none" : miss.joined(separator: ", "))")
    print("On purpose found and marked: \(phit.count)/\(purpose.count)")
    print("Traps sprung: \(sprung.count)/\(traps.count) \(sprung.joined(separator: ", "))")
    print("Unexpected reports (false alarms): \(extra.count)")
    ok = miss.isEmpty && phit.count == purpose.count && sprung.isEmpty && extra.isEmpty
    if !quiet { for x in extra { print("UNEXPECTED [\(x.rule)] \(x.scene ?? "data"): \(x.message)") } }
}
if !quiet {
    print("")
    for i in issues.sorted(by: { ($0.scene ?? "", $0.rule) < ($1.scene ?? "", $1.rule) }) {
        print("[\(i.rule)] \(i.scene ?? "data"): \(i.message)\(i.onPurpose ? " (marked on purpose)" : "")")
    }
}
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
    if !quiet { for f in found { print("  [\(f.kind.rawValue)] \(f.name) \(f.attribute ?? "") \(f.value ?? "") \(f.canonValue.map { "(canon \($0))" } ?? "")") } }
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
    let scan = URL(fileURLWithPath: "Tests/Fixtures/scanned-notes.pdf")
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
let saltCal = try! ProjectStore(url: URL(fileURLWithPath: CommandLine.arguments[1])).loadWorld().calendar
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
    let st = ProjectStore(url: URL(fileURLWithPath: CommandLine.arguments[1]))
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
    if CommandLine.arguments.contains("--verbose") {
        print("  checks:", b5, "teo", teo.count)
        for r in idx.meaning("the mountain road is closed by snow", minScore: -1).prefix(8) { print("  meaning:", String(format: "%.2f", r.score), idx.docs[r.doc].ref, idx.docs[r.doc].text.prefix(80)) }
    }
    ok = ok && !b5.contains(false)
}

// E1: the whole-project export is the world folder; opening the copy gives the same Codex and manuscript.
do {
    let src = URL(fileURLWithPath: CommandLine.arguments[1])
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
if let i = CommandLine.arguments.firstIndex(of: "--book-out"), i + 1 < CommandLine.arguments.count {
    let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1], isDirectory: true)
    let b = Book.from(world: world, scenes: scenes, book: 1, author: "Lorewright Sample")
    for f in PrintFormat.allCases { let r = try Workshop.pdf(b, format: f, to: dir.appendingPathComponent("book-\(f.rawValue).pdf")); print("  \(f.rawValue): \(r.pages) pages, chapters at \(r.chapterPages)") }
    try Workshop.epub(b).write(to: dir.appendingPathComponent("book.epub"))
}

// Optional: run the AI questions from key.json against a real local model.
// lw-check SampleWorld --ai ollama:llama3.2:3b   (or apple, or lmstudio:<model>)
if let i = CommandLine.arguments.firstIndex(of: "--ai"), i + 1 < CommandLine.arguments.count {
    let spec = CommandLine.arguments[i + 1].split(separator: ":", maxSplits: 1).map(String.init)
    var s = AISettings(); s.enabled = true
    s.provider = AIProvider(rawValue: spec[0]) ?? .ollama
    if spec.count > 1 { s.model = spec[1] }
    let keyData = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("key.json"))
    let cases = (try JSONDecoder().decode(JSONValue.self, from: keyData).object?["ai"]?.array ?? []).compactMap(\.object)
    for c in cases {
        guard let id = c["id"]?.string, let sid = c["scene"]?.string, let sc = scenes.first(where: { $0.id == sid }) else { continue }
        let checks = AIContext.sentenceChecks(world: world, scene: sc, day: world.calendar.day(sc.date))
        if CommandLine.arguments.contains("--ai-dump") { print("--- \(id): \(checks.count) sentences"); continue }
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

exit(ok ? 0 : 1)
