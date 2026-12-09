import Foundation

/// One Guardian finding. `key` is stable so an "It Is on Purpose" mark survives a re-check.
public struct Issue: Identifiable, Equatable, Sendable {
    public let rule: String
    public let scene: String?
    public let entity: String
    public let attribute: String?
    public let message: String
    public var onPurpose: Bool
    /// The words in the scene the finding is about, as they stand in the text (for the editor margin); nil when the text never names them.
    public var quote: String? = nil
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
        case "family": return "Family dates do not fit"
        case "range": return "Date outside the world's range"
        case "geography": return "Geography does not fit"
        case "history": return "History does not fit"
        case "maps": return "Map of a place does not fit"
        case "ai": return "AI: worth a look"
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
    let language: String

    public init(world: World, scenes: [Scene]) {
        self.world = world
        self.cal = world.calendar
        self.language = world.language
        var e: [String: Record] = [:]
        for r in world.entities { e[r.id] = r }
        self.E = e
        let c = world.calendar
        self.scenes = scenes.filter { c.day($0.date) != nil }
            .sorted { (c.day($0.date)!, $0.id) < (c.day($1.date)!, $1.id) }
    }

    public static func run(world: World, scenes: [Scene]) -> [Issue] {
        var g = Guardian(world: world, scenes: scenes)
        g.ruleAlive(); g.ruleTwoPlaces(); g.ruleTravel(); g.ruleAge(); g.ruleRelation(); g.ruleAttribute(); g.ruleCauseOrder(); g.ruleFamily(); g.ruleRange(); g.ruleGeography(); g.ruleHistory(); g.ruleMaps(); g.aiNotes()
        return g.issues
    }

    func canon(_ id: String) -> Bool { E[id]?.isCanon ?? false }
    func name(_ id: String?) -> String { id.flatMap { E[$0]?.name } ?? id ?? "?" }
    func day(_ s: Scene) -> Int { cal.day(s.date)! }

    mutating func add(_ rule: String, _ scene: String?, _ entity: String, _ msg: String, attribute: String? = nil, quote: String? = nil) {
        let purpose = world.onPurpose.contains {
            $0["rule"] == rule && $0["scene"] == scene && $0["entity"] == entity && ($0["attribute"] == nil || $0["attribute"] == attribute)
        }
        var q = quote
        if q == nil, let scene, let sc = scenes.first(where: { $0.id == scene }) { q = firstMention(entity, in: sc.body) }
        let i = Issue(rule: rule, scene: scene, entity: entity, attribute: attribute, message: msg, onPurpose: purpose, quote: q)
        if !issues.contains(where: { $0.id == i.id }) { issues.append(i) }
    }

    /// The first place the scene's text names the entity, for rules that judge who is on stage rather than a phrase.
    mutating func firstMention(_ entity: String, in body: String) -> String? {
        if scanners["*"] == nil { scanners["*"] = MentionIndex(entities: world.entities, language: language) }
        let ns = body as NSString
        return scanners["*"]!.scan(ns).first { $0.entity == entity }.map { ns.substring(with: $0.range) }
    }

    // R8: dates in a family or a bond that cannot be right (canon entries only, no scene needed)
    /// Maps of places that point nowhere, two maps for one place, pins outside their place's map (Cartographer, 0.17).
    mutating func ruleMaps() {
        for p in Cartography.problems(world) { add("maps", nil, p.entity, p.text, attribute: String(p.text.prefix(40))) }
    }

    /// Changes of realm on days a side did not exist, successors that end first (History, 0.16).
    mutating func ruleHistory() {
        for p in History.problems(world) { add("history", nil, p.entity, p.text, attribute: String(p.text.prefix(40))) }
    }

    /// Borders while a side did not exist, capitals that are not places (Geography, 0.15).
    mutating func ruleGeography() {
        var seen = Set<String>()   // a border is checked from both sides; report it once
        for e in world.entities where e.isCanon && (Geography.kinds.contains(e.kind) || !Geography.borders(of: e.id, in: world).isEmpty) {
            for m in Geography.problems(of: e.id, in: world) where seen.insert(m).inserted { add("geography", nil, e.id, m, attribute: String(m.prefix(40))) }
        }
    }

    /// Dates before the earliest or after the latest year set in World setup.
    mutating func ruleRange() {
        let c = world.calendar
        guard c.dayRange != nil else { return }
        let span = [c.firstYear.map { "from \(c.yearText($0, era: true))" }, c.lastYear.map { "until \(c.yearText($0, era: true))" }].compactMap { $0 }.joined(separator: " ")
        for it in CalendarChange.outOfRange(world: world, scenes: scenes) {
            if it.group == "scene" { add("range", it.owner, "", "The scene is dated \(it.old), outside the world's range (\(span)).", attribute: "date"); continue }
            guard it.group == "entities" || it.group == "events", let e = world.entity(it.owner) ?? world.events.first(where: { $0.id == it.owner }), e.isCanon || it.group == "events" else { continue }
            add("range", nil, it.owner, "\(it.label): \(it.key) \(it.old) is outside the world's range (\(span)).", attribute: it.key)
        }
    }

    mutating func ruleFamily() {
        for e in world.entities where e.kind == "person" && e.isCanon {
            for m in FamilyEdit.problems(of: e.id, in: world) { add("family", nil, e.id, m, attribute: String(m.prefix(40))) }
        }
    }

    // R1
    mutating func ruleAlive() {
        for s in scenes {
            for p in s.present where canon(p) {
                let e = E[p]!
                if let r = cal.range(e["born"]), day(s) < (cal.isApproximate(e["born"]) ? r.lowerBound : cal.day(e["born"])!) {
                    add("alive", s.id, p, "\(e.name) is on stage on \(s.date!) but is born \(e["born"]!).")
                }
                if let r = cal.range(e["died"]), day(s) >= (cal.isApproximate(e["died"]) ? r.upperBound + 1 : r.lowerBound) {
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

    /// Name scanners (the editor's mention index), one per set of kinds: a few ms per book instead of one regex per alias.
    var scanners: [String: MentionIndex] = [:]

    mutating func findEntities(_ sentence: String, kinds: Set<String>? = nil) -> [(Int, String)] {
        let key = kinds.map { $0.sorted().joined(separator: ",") } ?? "*"
        if scanners[key] == nil {
            scanners[key] = MentionIndex(entities: world.entities.filter { kinds == nil || kinds!.contains($0.kind) }, language: language)
        }
        return scanners[key]!.scan(sentence as NSString).map { ($0.range.location, $0.entity) }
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
                        guard canon(eid), !cal.isApproximate(E[eid]!["born"]), let born = cal.day(E[eid]!["born"]) else { continue }
                        let real = cal.years(from: born, to: day(s))
                        if abs(real - n) > 1 {
                            add("age", s.id, eid, "“\(ns.substring(with: m.range))” but \(name(eid)) is \(real) on \(s.date!).", quote: ns.substring(with: m.range))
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
                    add("relation", s.id, a, "“\(ns.substring(with: m.range))” but \(name(a)) is \(name(b))'s \(got ?? "no relation in the tree").", quote: ns.substring(with: m.range))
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
                    var saidWords: [String] = []
                    let said = Set(sp.values.filter { _, words in words.contains { w in
                        let hit = (try! NSRegularExpression(pattern: "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: w) + "(?![A-Za-z])")).firstMatch(in: sent, range: r)
                        if let hit { saidWords.append((sent as NSString).substring(with: hit.range)) }
                        return hit != nil
                    } }.keys)
                    guard !said.isEmpty else { continue }
                    let now = Set(world.facts(for: ent, attribute: attr, on: day(s), canonOnly: true).compactMap { $0["value"] })
                    if !now.isEmpty && said.isDisjoint(with: now) {
                        add("attribute", s.id, ent, "\(name(ent)), \(attr.humanized): text says \(said.sorted().map { E[$0]?.name ?? $0 }.joined(separator: ", ")), canon on \(s.date!) is \(now.sorted().map { E[$0]?.name ?? $0 }.joined(separator: ", ")).", attribute: attr, quote: saidWords.max { $0.count < $1.count })
                    }
                }
            }
        }
    }

    /// AI findings the author kept (or marked on purpose) stay in the Guardian beside the rules, until removed.
    mutating func aiNotes() {
        let ids = Set(scenes.map(\.id))
        for n in world.aiNotes where ["kept", "purpose"].contains(n["status"] ?? "") {
            guard let sc = n["scene"], ids.contains(sc), let sentence = n["sentence"] else { continue }
            let by = n["provider"].map { " (asked \($0))" } ?? ""
            issues.append(Issue(rule: "ai", scene: sc, entity: n.list("entities").first ?? "", attribute: String(sentence.prefix(60)),
                                message: (n["reason"] ?? "The model found a conflict with the Codex.") + by, onPurpose: n["status"] == "purpose", quote: sentence))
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
