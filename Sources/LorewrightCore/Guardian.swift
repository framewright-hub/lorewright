import Foundation

/// One Guardian finding. `key` is stable so an "It Is on Purpose" mark survives a re-check.
public struct Issue: Identifiable, Equatable, Sendable {
    public let rule: String
    public let scene: String?
    public let entity: String
    public let attribute: String?
    public let message: String
    public var onPurpose: Bool
    public var id: String { "\(rule)|\(scene ?? "")|\(entity)|\(attribute ?? "")" }

    public var ruleTitle: String {
        switch rule {
        case "alive": return "Not alive on this date"
        case "two-places": return "In two places at once"
        case "travel": return "Travel too fast"
        case "age": return "Age does not match"
        case "relation": return "Family relation does not match"
        case "attribute": return "Fact has changed"
        case "cause-order": return "Event before its cause"
        default: return rule
        }
    }
}

/// Deterministic continuity rules (moved into the MVP on 9.12.2026). No AI, no network. Only canon facts
/// are used to flag text; Draft and To Decide never raise an issue. Same rules as the stage 0 oracle check.py.
public struct Guardian {
    public let world: World
    public let scenes: [Scene]
    let cal: WorldCalendar
    let E: [String: Record]
    var issues: [Issue] = []

    public init(world: World, scenes: [Scene]) {
        self.world = world
        self.cal = world.calendar
        var e: [String: Record] = [:]
        for r in world.entities { e[r.id] = r }
        self.E = e
        let c = world.calendar
        self.scenes = scenes.filter { c.day($0.date) != nil }
            .sorted { (c.day($0.date)!, $0.id) < (c.day($1.date)!, $1.id) }
    }

    public static func run(world: World, scenes: [Scene]) -> [Issue] {
        var g = Guardian(world: world, scenes: scenes)
        g.ruleAlive(); g.ruleTwoPlaces(); g.ruleTravel(); g.ruleAge(); g.ruleRelation(); g.ruleAttribute(); g.ruleCauseOrder()
        return g.issues
    }

    func canon(_ id: String) -> Bool { E[id]?.isCanon ?? false }
    func name(_ id: String?) -> String { id.flatMap { E[$0]?.name } ?? id ?? "?" }
    func day(_ s: Scene) -> Int { cal.day(s.date)! }

    mutating func add(_ rule: String, _ scene: String?, _ entity: String, _ msg: String, attribute: String? = nil) {
        let purpose = world.onPurpose.contains {
            $0["rule"] == rule && $0["scene"] == scene && $0["entity"] == entity && ($0["attribute"] == nil || $0["attribute"] == attribute)
        }
        let i = Issue(rule: rule, scene: scene, entity: entity, attribute: attribute, message: msg, onPurpose: purpose)
        if !issues.contains(where: { $0.id == i.id }) { issues.append(i) }
    }

    // R1
    mutating func ruleAlive() {
        for s in scenes {
            for p in s.present where canon(p) {
                let e = E[p]!
                if let b = cal.day(e["born"]), day(s) < b {
                    add("alive", s.id, p, "\(e.name) is on stage on \(s.date!) but is born \(e["born"]!).")
                }
                if let d = cal.day(e["died"]), day(s) >= d {
                    add("alive", s.id, p, "\(e.name) is on stage on \(s.date!) but died \(e["died"]!).")
                }
            }
        }
    }

    // R2
    mutating func ruleTwoPlaces() {
        for s in scenes {
            for p in s.present where canon(p) {
                for f in world.facts(for: p, attribute: "location", on: day(s), canonOnly: true)
                where f.raw["firm"]?.bool == true && f["value"] != s.place {
                    add("two-places", s.id, p, "\(name(p)) is in \(name(s.place)) on \(s.date!), canon has them in \(name(f["value"])) (\(f["source"] ?? "canon")).")
                }
            }
        }
        var byDay: [String: [(place: String, scene: String)]] = [:]
        for s in scenes { for p in s.present { byDay["\(p)|\(day(s))", default: []].append((s.place ?? "", s.id)) } }
        for (k, v) in byDay.sorted(by: { $0.key < $1.key }) {
            let p = String(k.split(separator: "|")[0])
            if Set(v.map(\.place)).count > 1 && canon(p) {
                for x in v { add("two-places", x.scene, p, "\(name(p)) is in several places on the same day.") }
            }
        }
    }

    func coords(_ id: String?) -> (Double, Double)? {
        guard let id, let a = E[id]?.raw["coords"]?.array, a.count == 2, let x = a[0].number, let y = a[1].number else { return nil }
        return (x, y)
    }

    // R3
    mutating func ruleTravel() {
        let speed = world.travelSpeed
        var last: [String: Scene] = [:]
        for s in scenes {
            for p in s.present where canon(p) {
                if let prev = last[p], prev.place != s.place, let a = coords(prev.place), let b = coords(s.place) {
                    let miles = hypot(b.0 - a.0, b.1 - a.1)
                    let need = miles / speed
                    let have = Double(day(s) - day(prev))
                    if need > have {
                        add("travel", s.id, p, "\(name(p)): \(name(prev.place)) (\(prev.date!)) to \(name(s.place)) (\(s.date!)) is \(Int(miles.rounded())) miles in \(Int(have)) days; needs \(String(format: "%.1f", need)) days on horseback.")
                    }
                }
                last[p] = s
            }
        }
    }

    // ---------- text helpers ----------
    static func sentences(_ text: String) -> [String] {
        let t = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let re = try! NSRegularExpression(pattern: "(?<=[.!?”])\\s+(?=[“A-Z])")
        let ns = t as NSString
        var out: [String] = [], start = 0
        for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
            start = NSMaxRange(m.range)
        }
        out.append(ns.substring(from: start))
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    lazy var aliasRegexes: [(NSRegularExpression, String, String)] = {
        var out: [(NSRegularExpression, String, String)] = []
        for e in world.entities {
            for a in Set([e.name] + e.aliases) {
                let re = try! NSRegularExpression(pattern: "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: a) + "(?![A-Za-z])")
                out.append((re, e.id, e.kind))
            }
        }
        return out
    }()

    mutating func findEntities(_ sentence: String, kinds: Set<String>? = nil) -> [(Int, String)] {
        var cands: [(Int, Int, String)] = []
        let ns = sentence as NSString
        for (re, id, kind) in aliasRegexes where kinds == nil || kinds!.contains(kind) {
            for m in re.matches(in: sentence, range: NSRange(location: 0, length: ns.length)) {
                cands.append((m.range.location, NSMaxRange(m.range), id))
            }
        }
        cands.sort { ($0.0, -($0.1 - $0.0)) < ($1.0, -($1.1 - $1.0)) }
        var out: [(Int, String)] = [], last = -1
        for c in cands where c.0 >= last { out.append((c.0, c.2)); last = c.1 }
        return out
    }

    static let units = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(separator: " ").map(String.init)
    static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
    static func number(_ w: String) -> Int? {
        let w = w.lowercased()
        if let n = Int(w) { return n }
        if let i = units.firstIndex(of: w) { return i }
        if let t = tens[w] { return t }
        let p = w.split(separator: "-", maxSplits: 1).map(String.init)
        if p.count == 2, let t = tens[p[0]], let u = units.firstIndex(of: p[1]) { return t + u }
        return nil
    }
    static let numWord = "(\\d{1,3}|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:-(?:one|two|three|four|five|six|seven|eight|nine))?|" + units.dropFirst().joined(separator: "|") + ")"
    static let agePatterns: [NSRegularExpression] = [
        "\\b(?:barely|nearly|not yet|almost|just)\\s+" + numWord + "\\b",
        "\\b" + numWord + "[- ]years?[- ]old\\b",
        "\\baged\\s+" + numWord + "\\b",
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    // R4
    mutating func ruleAge() {
        for s in scenes {
            for sent in Self.sentences(s.body) {
                let ments = findEntities(sent, kinds: ["person"])
                if ments.isEmpty { continue }
                let ns = sent as NSString
                for pat in Self.agePatterns {
                    for m in pat.matches(in: sent, range: NSRange(location: 0, length: ns.length)) {
                        guard let n = Self.number(ns.substring(with: m.range(at: 1))) else { continue }
                        let before = ments.filter { $0.0 <= m.range.location }
                        let eid = (before.last ?? ments[0]).1
                        guard canon(eid), let born = cal.day(E[eid]!["born"]) else { continue }
                        let real = cal.years(from: born, to: day(s))
                        if abs(real - n) > 1 {
                            add("age", s.id, eid, "“\(ns.substring(with: m.range))” but \(name(eid)) is \(real) on \(s.date!).")
                        }
                    }
                }
            }
        }
    }

    static let rels: [String: (String, String?)] = ["brother": ("sibling", "M"), "sister": ("sibling", "F"), "cousin": ("cousin", nil),
        "father": ("parent", "M"), "mother": ("parent", "F"), "son": ("child", "M"), "daughter": ("child", "F")]

    func relation(_ a: String, _ b: String) -> String? {
        let pa = Set(E[a]?.list("parents") ?? []), pb = Set(E[b]?.list("parents") ?? [])
        if pb.contains(a) { return "parent" }
        if pa.contains(b) { return "child" }
        if !pa.isDisjoint(with: pb) { return "sibling" }
        for x in pa { for y in pb where !Set(E[x]?.list("parents") ?? []).isDisjoint(with: Set(E[y]?.list("parents") ?? [])) { return "cousin" } }
        return nil
    }

    // R5
    mutating func ruleRelation() {
        var names: [String: String] = [:]
        for e in world.entities where e.kind == "person" {
            for a in ([e.name] + e.aliases).sorted(by: { $0.count > $1.count }) { names[a] = e.id }
        }
        guard !names.isEmpty else { return }
        let alt = names.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let re = try! NSRegularExpression(pattern: "(?<![A-Za-z])(" + alt + "), (" + alt + ")[’']s (" + Self.rels.keys.joined(separator: "|") + ")\\b")
        for s in scenes {
            let t = s.body.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            let ns = t as NSString
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                let a = names[ns.substring(with: m.range(at: 1))]!, b = names[ns.substring(with: m.range(at: 2))]!
                let word = ns.substring(with: m.range(at: 3))
                guard canon(a), canon(b), let (want, sex) = Self.rels[word] else { continue }
                let got = relation(a, b)
                if got != want || (sex != nil && E[a]!["sex"] != sex) {
                    add("relation", s.id, a, "“\(ns.substring(with: m.range))” but \(name(a)) is \(name(b))'s \(got ?? "no relation in the tree").")
                }
            }
        }
    }

    // R6
    mutating func ruleAttribute() {
        let spec = world.attributeSpec
        var subjects: [(String, String)] = []
        for f in world.facts where f.isCanon && spec[f["attribute"] ?? ""] != nil {
            let k = (f["entity"]!, f["attribute"]!)
            if !subjects.contains(where: { $0 == k }) { subjects.append(k) }
        }
        for s in scenes {
            for sent in Self.sentences(s.body) {
                let ments = Set(findEntities(sent).map(\.1))
                let r = NSRange(location: 0, length: (sent as NSString).length)
                for (ent, attr) in subjects where ments.contains(ent) {
                    let sp = spec[attr]!
                    let hasKeyword = sp.keywords.contains {
                        (try! NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: $0) + "\\b", options: .caseInsensitive)).firstMatch(in: sent, range: r) != nil
                    }
                    guard hasKeyword else { continue }
                    let said = Set(sp.values.filter { _, words in words.contains {
                        (try! NSRegularExpression(pattern: "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: $0) + "(?![A-Za-z])")).firstMatch(in: sent, range: r) != nil
                    } }.keys)
                    guard !said.isEmpty else { continue }
                    let now = Set(world.facts(for: ent, attribute: attr, on: day(s), canonOnly: true).compactMap { $0["value"] })
                    if !now.isEmpty && said.isDisjoint(with: now) {
                        add("attribute", s.id, ent, "\(name(ent)), \(attr.humanized): text says \(said.sorted().map { E[$0]?.name ?? $0 }.joined(separator: ", ")), canon on \(s.date!) is \(now.sorted().map { E[$0]?.name ?? $0 }.joined(separator: ", ")).", attribute: attr)
                    }
                }
            }
        }
    }

    // R7
    mutating func ruleCauseOrder() {
        var ev: [String: Record] = [:]
        for e in world.events { ev[e.id] = e }
        for e in world.events {
            for c in e.list("causedBy") {
                if let cd = cal.day(ev[c]?["date"]), let ed = cal.day(e["date"]), cd > ed {
                    add("cause-order", nil, e.id, "“\(e.name)” (\(e["date"]!)) is before its cause “\(ev[c]!.name)” (\(ev[c]!["date"]!)).")
                }
            }
        }
    }
}
