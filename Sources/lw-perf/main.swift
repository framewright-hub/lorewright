import Foundation
import AppKit
import LorewrightCore

// lw-perf: test data for the MVP measurements.
//   lw-perf world <dir>     a world with 5,000 Codex entries, 15,000 facts and a 150,000-word manuscript
//   lw-perf pdf <file>      a 300-page PDF of notes with a text layer
let a = CommandLine.arguments
//   lw-perf readpdf <file> <world>   reads the PDF as the Import Inbox does and times it
//   lw-perf guardian <world> times Guardian with the world's calendar and with the real one (leap years, 0.14)
guard a.count >= 3 else { print("usage: lw-perf world <dir> | pdf <file> | readpdf <file> <world> | guardian <world>"); exit(2) }
if a[1] == "guardian" {
    let st = ProjectStore(url: URL(fileURLWithPath: a[2]))
    let w = try st.loadWorld(), sc = try st.loadScenes()
    func time(_ w: World) -> Double { let t = Date(); _ = Guardian.run(world: w, scenes: sc); return Date().timeIntervalSince(t) * 1000 }
    _ = time(w)
    let own = time(w)
    var r = w, rs = sc
    let real = WorldCalendar.preset(.real)
    CalendarChange.apply(CalendarChange.plan(world: w, scenes: sc, to: real), to: real, world: &r, scenes: &rs)
    let t = Date(); var n = 0
    for d in stride(from: -500_000, to: 500_000, by: 3) { n &+= real.year(d) &+ w.calendar.year(d) }
    print(String(format: "Guardian: %.0f ms with %@, %.0f ms with the real calendar; %.0f ns per year() pair (%d)", own, w.calendar.name, { let t = Date(); _ = Guardian.run(world: r, scenes: rs); return Date().timeIntervalSince(t) * 1000 }(), Date().timeIntervalSince(t) * 1e9 / (1_000_000 / 3), n % 7))
    exit(0)
}

if a[1] == "globe" {
    // lw-perf globe <world>: what one frame of the Globe screen computes, on the world date of the world
    // (a calibrated map is added in memory when the world has none, so every place with coordinates has a pin)
    var w = try ProjectStore(url: URL(fileURLWithPath: a[2])).loadWorld()
    if Globe.baseMap(w)?.calibrated != true {
        w.maps = [AtlasMap(id: "perf-map", name: "Perf", versions: [MapVersion(version: 1, file: "f", sha256: "s", width: 4000, height: 3000, bytes: 1, note: "", added: "")], canonical: 1, locked: true, milesPerPixel: 0.5, origin: [2000, 1500])]
    }
    let day = w.calendar.day(w.raw["worldDate"]?.string) ?? 0
    let t0 = Date()
    let pins = Globe.pins(w, on: day), t1 = Date()
    let lines = Globe.lines(w, on: day), t2 = Date()
    let labels = Globe.labels(w, on: day), t3 = Date()
    let patches = Globe.patches(w), t4 = Date()
    print(String(format: "Globe: %d pins %.0f ms, %d lines %.0f ms, %d names %.0f ms, %d patches %.0f ms", pins.count, t1.timeIntervalSince(t0) * 1000, lines.count, t2.timeIntervalSince(t1) * 1000, labels.count, t3.timeIntervalSince(t2) * 1000, patches.count, t4.timeIntervalSince(t3) * 1000))
    exit(0)
}

let first = ["Ada", "Bram", "Cora", "Dain", "Elis", "Fenn", "Garet", "Hale", "Ines", "Jory", "Kael", "Lise", "Mara", "Nils", "Oren", "Pell", "Quin", "Rhea", "Sorn", "Tova"]
let last = ["Ashby", "Brook", "Calloway", "Drummond", "Ember", "Frost", "Greave", "Holt", "Ivers", "Jessop", "Kerr", "Lowell", "Marsh", "Nettle", "Orme", "Pryce", "Quill", "Rook", "Stave", "Thorne", "Underhill", "Vance", "Wick", "Yarrow", "Zeal"]
let placeA = ["North", "South", "Old", "High", "Low", "Black", "White", "Red", "Salt", "Iron"]
let placeB = ["ford", "gate", "mere", "holm", "wick", "stead", "cross", "haven", "moor", "reach"]
var rng = SystemRandomNumberGenerator()
let cal = WorldCalendar(name: "Reckoning", era: "AR", months: ["Thaw", "Sowing", "Rains", "Bloom", "Highsun", "Embers", "Harvest", "Mists", "Falling", "Frost", "Midwinter", "Deepdark"], daysPerMonth: 30)

if a[1] == "tiles" {
    // lw-perf tiles <world dir>: time the tile pyramid of every map version (cache cleared first)
    let root = URL(fileURLWithPath: a[2])
    let w = try World.decode(Data(contentsOf: root.appendingPathComponent("world.json")))
    for m in w.maps { for v in m.versions {
        try? FileManager.default.removeItem(at: Atlas.tileDir(v.sha256))
        let t0 = Date(); try Atlas.buildTiles(v, world: root)
        print("\(m.name) v\(v.version) \(v.width)x\(v.height): tiles in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
    } }
    exit(0)
}

if a[1] == "world" {
    let url = URL(fileURLWithPath: a[2])
    var w = World.empty(name: "Big World", calendar: cal)
    var ents: [JSONValue] = [], facts: [JSONValue] = []
    var names: [String] = []
    for i in 0..<5000 {
        let person = i % 5 != 0
        let name = person ? "\(first[i % first.count]) \(last[(i / first.count) % last.count])\(i >= 500 ? " \(i)" : "")"
                          : "\(placeA[i % placeA.count])\(placeB[(i / 10) % placeB.count])\(i >= 100 ? " \(i)" : "")"
        names.append(name)
        let id = "e\(i)"
        var o: [String: JSONValue] = ["id": .string(id), "name": .string(name), "kind": .string(person ? "person" : "place"), "status": .string("canon")]
        if person { o["born"] = .string("\(1 + i % 28) \(cal.months[i % 12]) \(540 + i % 60)") }
        ents.append(.object(o))
        for k in 0..<3 {
            facts.append(.object(["id": .string("f\(i)-\(k)"), "entity": .string(id), "attribute": .string(["rank", "home", "allegiance"][k]),
                                  "value": .string("value \(k) of \(i)"), "from": .string("1 Thaw \(590 + k * 5)"),
                                  "until": k < 2 ? .string("1 Thaw \(595 + k * 5)") : .null, "status": .string("canon")]))
        }
    }
    w.raw["entities"] = .array(ents); w.raw["facts"] = .array(facts)
    let store = try ProjectStore.create(at: url, world: World(raw: w.raw))
    let words = ["the", "road", "went", "north", "past", "the", "salt", "pans", "and", "nobody", "spoke", "of", "it", "again", "while", "rain", "fell", "on", "old", "walls"]
    var total = 0
    for s in 0..<100 {
        var body = ""
        while body.split(separator: " ").count < 1560 {
            var para: [String] = []
            for k in 0..<60 { para.append(k % 12 == 5 ? names[Int.random(in: 0..<names.count, using: &rng)] : words[Int.random(in: 0..<words.count, using: &rng)]) }
            body += para.joined(separator: " ").capitalized(with: nil).prefix(1) + para.joined(separator: " ").dropFirst() + ".\n\n"
        }
        let id = String(format: "b1-c%02d-s1", s + 1)
        let sc = Scene(meta: [("id", id), ("book", "1"), ("chapter", "\(s + 1)"), ("title", "Scene \(s + 1)"), ("date", "\(1 + s % 28) Rains \(600 + s / 12)")], body: body, fileName: id + ".md")
        try store.save(scene: sc)
        total += sc.wordCount
    }
    print("world: 5000 entries, \(facts.count) facts, 100 scenes, \(total) words -> \(url.path)")
} else if a[1] == "pdf" {
    let url = URL(fileURLWithPath: a[2])
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { exit(1) }
    let font = NSFont(name: "Times New Roman", size: 11) ?? .systemFont(ofSize: 11)
    for p in 0..<300 {
        ctx.beginPDFPage(nil)
        var text = "Notes, page \(p + 1)\n\n"
        for k in 0..<38 {
            let n = first[(p + k) % first.count] + " " + last[(p * 3 + k) % last.count]
            text += "\(n) rode from \(placeA[k % 10])\(placeB[p % 10]) to the salt pans in \(cal.months[k % 12]) \(600 + p % 12), and swore to keep the road open.\n"
        }
        let s = NSAttributedString(string: text, attributes: [.font: font])
        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(s), CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 50, dy: 50), transform: nil), nil)
        CTFrameDraw(frame, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    print("pdf: 300 pages -> \(url.path)")
}

if a[1] == "readpdf" {
    let t0 = Date()
    var ocr = 0
    let text = InboxReader.pdfText(URL(fileURLWithPath: a[2]), ocrPages: &ocr) ?? ""
    let t1 = Date()
    let world = try ProjectStore(url: URL(fileURLWithPath: a[3])).loadWorld()
    let found = InboxReader.read(text, source: "big.pdf", world: world)
    let t2 = Date()
    print(String(format: "readpdf: %d words, %d OCR pages, text %.1f s, Inbox reading %.1f s, %d findings", text.split(whereSeparator: \.isWhitespace).count, ocr, t1.timeIntervalSince(t0), t2.timeIntervalSince(t1), found.count))
}

if a[1] == "guardian" {
    let st = ProjectStore(url: URL(fileURLWithPath: a[2]))
    let w = try st.loadWorld(), scs = try st.loadScenes()
    let t0 = Date()
    let issues = Guardian.run(world: w, scenes: scs)
    let t1 = Date()
    let idx = SearchIndex(docs: SearchIndex.docs(scenes: scs, world: w))
    let t2 = Date()
    _ = idx.words("salt road")
    let t3 = Date()
    print(String(format: "guardian: %d issues in %.0f ms; search index %d documents in %.0f ms, query %.1f ms", issues.count, t1.timeIntervalSince(t0) * 1000, idx.docs.count, t2.timeIntervalSince(t1) * 1000, t3.timeIntervalSince(t2) * 1000))
}
