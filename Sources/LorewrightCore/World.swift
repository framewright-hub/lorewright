import Foundation

/// One custom calendar per world (MVP B7). Dates are absolute day numbers; text form is "D Month YYYY".
/// Months may differ in length; a week is optional. Approximate dates ("about 540", "winter 571", "late 612")
/// are read too: `day` gives a representative day and `range` the days the text can mean.
public struct WorldCalendar: Equatable, Sendable {
    public var name: String
    public var era: String
    public var months: [String]
    public var monthLengths: [Int]
    public var weekdays: [String]

    /// The usual month length (the first month's); kept for older code and texts.
    public var daysPerMonth: Int { monthLengths.first ?? 30 }
    public var daysPerYear: Int { monthLengths.reduce(0, +) }
    public var sameLengthMonths: Bool { Set(monthLengths).count <= 1 }

    public init(name: String, era: String, months: [String], daysPerMonth: Int, weekdays: [String] = []) {
        self.init(name: name, era: era, months: months, monthLengths: Array(repeating: daysPerMonth, count: months.count), weekdays: weekdays)
    }

    public init(name: String, era: String, months: [String], monthLengths: [Int], weekdays: [String] = []) {
        self.name = name; self.era = era; self.months = months; self.weekdays = weekdays
        self.monthLengths = months.indices.map { $0 < monthLengths.count ? max(1, monthLengths[$0]) : (monthLengths.last ?? 30) }
    }

    public static let standard = WorldCalendar(name: "Calendar", era: "",
        months: ["Month 1", "Month 2", "Month 3", "Month 4", "Month 5", "Month 6",
                 "Month 7", "Month 8", "Month 9", "Month 10", "Month 11", "Month 12"], daysPerMonth: 30)

    /// Day of the year on which month `m` starts.
    public func monthStart(_ m: Int) -> Int { monthLengths.prefix(max(0, min(m, monthLengths.count))).reduce(0, +) }

    /// Month index and day of month (1-based) for a day of the year.
    public func monthAndDay(ofYearDay t: Int) -> (month: Int, day: Int) {
        var rest = t
        for (i, len) in monthLengths.enumerated() {
            if rest < len { return (i, rest + 1) }
            rest -= len
        }
        return (months.count - 1, monthLengths.last ?? 1)
    }

    static let approxWords: Set<String> = ["about", "around", "circa", "c.", "ca.", "approximately", "roughly", "~"]
    static let seasons: [String: Double] = ["spring": 0, "summer": 0.25, "autumn": 0.5, "fall": 0.5, "winter": 0.75]
    static let parts: [String: Double] = ["early": 0, "mid": 1.0 / 3, "middle": 1.0 / 3, "late": 2.0 / 3]

    /// Exact days and the span an approximate text can mean.
    public func range(_ text: String?) -> ClosedRange<Int>? {
        guard let text, !text.isEmpty else { return nil }
        var words = text.lowercased().replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
            .filter { $0 != era.lowercased() && $0 != "of" && $0 != "in" }
        let approx = words.first.map { WorldCalendar.approxWords.contains($0) } ?? false
        if approx { words.removeFirst() }
        if words.count == 2, let y = Int(words[1]) {
            if let s = WorldCalendar.seasons[words[0]] {
                let a = y * daysPerYear + Int(Double(daysPerYear) * s)
                return a...(a + daysPerYear / 4 - 1)
            }
            if let p = WorldCalendar.parts[words[0]] {
                let a = y * daysPerYear + Int(Double(daysPerYear) * p)
                return a...(a + daysPerYear / 3 - 1)
            }
        }
        guard let d = exactDay(approx ? String(text.split(separator: " ").dropFirst().joined(separator: " ")) : text) else { return nil }
        if approx {
            let onlyYear = words.count == 1
            let spread = onlyYear ? daysPerYear * 2 : 30
            return (d - spread)...(d + (onlyYear ? daysPerYear * 3 - 1 : spread))
        }
        // "612" means the whole year, "Thaw 612" the whole month.
        let p = parts(text)
        if p.count == 1 { return d...(d + daysPerYear - 1) }
        if p.count == 2, let m = months.firstIndex(of: p[0]) { return d...(d + monthLengths[m] - 1) }
        return d...d
    }

    /// True for texts such as "about 540" or "winter 571".
    public func isApproximate(_ text: String?) -> Bool {
        guard let w = text?.lowercased().split(separator: " ").first.map(String.init) else { return false }
        return WorldCalendar.approxWords.contains(w) || WorldCalendar.seasons[w] != nil || WorldCalendar.parts[w] != nil
    }

    /// "14 Thaw 612" -> day number. Accepts "Thaw 612" (first day), "612" (first day of the year) and approximate
    /// dates ("about 540", "winter 571"), which give a representative day.
    public func day(_ text: String?) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        if let d = exactDay(text) { return d }
        let first = String(text.lowercased().split(separator: " ")[0])
        if WorldCalendar.approxWords.contains(first) { return exactDay(text.split(separator: " ").dropFirst().joined(separator: " ")) }
        return range(text)?.lowerBound
    }

    func parts(_ text: String) -> [String] {
        var parts = text.split(separator: " ").map(String.init).filter { $0 != era }
        if let first = parts.first, weekdays.contains(first.trimmingCharacters(in: CharacterSet(charactersIn: ","))) { parts.removeFirst() }
        // Month names may have spaces ("Month 1"): join everything between the day and the year.
        if parts.count > 3, Int(parts[0]) != nil, Int(parts[parts.count - 1]) != nil {
            parts = [parts[0], parts[1..<(parts.count - 1)].joined(separator: " "), parts[parts.count - 1]]
        } else if parts.count == 3, Int(parts[0]) == nil, months.contains(parts[0] + " " + parts[1]) {
            parts = [parts[0] + " " + parts[1], parts[2]]
        }
        return parts
    }

    func exactDay(_ text: String) -> Int? {
        let parts = parts(text)
        switch parts.count {
        case 3:
            guard let d = Int(parts[0]), let m = months.firstIndex(of: parts[1]), let y = Int(parts[2]), d >= 1, d <= monthLengths[m] else { return nil }
            return y * daysPerYear + monthStart(m) + d - 1
        case 2:
            guard let m = months.firstIndex(of: parts[0]), let y = Int(parts[1]) else { return nil }
            return y * daysPerYear + monthStart(m)
        case 1:
            guard let y = Int(parts[0]) else { return nil }
            return y * daysPerYear
        default: return nil
        }
    }

    public func year(_ day: Int) -> Int { Int((Double(day) / Double(daysPerYear)).rounded(.down)) }

    public func format(_ day: Int, era withEra: Bool = false) -> String {
        let y = year(day)
        let (m, d) = monthAndDay(ofYearDay: day - y * daysPerYear)
        return "\(d) \(months[m]) \(y)" + (withEra && !era.isEmpty ? " \(era)" : "")
    }

    /// The weekday name of a day, when the calendar has a week. Day 0 of year 0 is the first weekday.
    public func weekday(_ day: Int) -> String? {
        guard !weekdays.isEmpty else { return nil }
        return weekdays[((day % weekdays.count) + weekdays.count) % weekdays.count]
    }

    /// Whole years between two days (age).
    public func years(from a: Int, to b: Int) -> Int { Int((Double(b - a) / Double(daysPerYear)).rounded(.down)) }
}

extension WorldCalendar {
    /// The calendar as stored in world.json ("daysPerMonth" alone when every month has the same length).
    public static func encode(_ c: WorldCalendar) -> [String: JSONValue] {
        var o: [String: JSONValue] = ["name": .string(c.name), "era": .string(c.era),
                                      "daysPerMonth": .number(Double(c.daysPerMonth)), "months": .array(c.months.map(JSONValue.string))]
        if !c.sameLengthMonths { o["monthLengths"] = .array(c.monthLengths.map { .number(Double($0)) }) }
        if !c.weekdays.isEmpty { o["weekdays"] = .array(c.weekdays.map(JSONValue.string)) }
        return o
    }
}

/// The world: codex entries, facts with validity periods, events, calendar. Stored as world.json.
public struct World: Sendable {
    public var raw: [String: JSONValue] { didSet { calendar = World.readCalendar(raw) } }
    public var entities: [Record] { didSet { entityIndex = World.index(entities) } }
    public var facts: [Record] { didSet { factIndex = World.factIndex(facts) } }
    public var events: [Record]
    public var onPurpose: [Record]
    /// Read once per change, not on every use (a world of 5,000 entries asks for these thousands of times a redraw).
    public private(set) var calendar: WorldCalendar
    private var entityIndex: [String: Int]
    private var factIndex: [String: [Int]]

    /// Decisions on AI findings (M7 B): kept as a Guardian note, on purpose, or dismissed. A decided sentence is not raised again.
    public var aiNotes: [Record] {
        get { (raw["aiNotes"]?.array ?? []).compactMap { $0.object.map(Record.init) } }
        set { raw["aiNotes"] = .array(newValue.map { .object($0.raw) }) }
    }

    /// The language the manuscript is written in ("en", "pl"); names are found in its inflected forms.
    public var language: String {
        get { raw["language"]?.string ?? "en" }
        set { raw["language"] = .string(newValue) }
    }

    public init(raw: [String: JSONValue]) {
        self.raw = raw
        func records(_ k: String) -> [Record] { (raw[k]?.array ?? []).compactMap { $0.object.map(Record.init) } }
        entities = records("entities"); facts = records("facts"); events = records("events"); onPurpose = records("onPurpose")
        calendar = World.readCalendar(raw)
        entityIndex = World.index(entities)
        factIndex = World.factIndex(facts)
    }

    static func index(_ e: [Record]) -> [String: Int] {
        var d: [String: Int] = [:]; d.reserveCapacity(e.count)
        for (i, r) in e.enumerated() where d[r.id] == nil { d[r.id] = i }
        return d
    }

    static func factIndex(_ f: [Record]) -> [String: [Int]] {
        var d: [String: [Int]] = [:]
        for (i, r) in f.enumerated() { d[r["entity"] ?? "", default: []].append(i) }
        return d
    }

    public static func empty(name: String, calendar: WorldCalendar) -> World {
        World(raw: [
            "project": .string(name), "format": .string("lorewright/0.1"),
            "calendar": .object(WorldCalendar.encode(calendar)),
            "entities": .array([]), "facts": .array([]), "events": .array([]), "onPurpose": .array([]),
        ])
    }

    public var name: String { raw["project"]?.string ?? "Untitled World" }

    static func readCalendar(_ raw: [String: JSONValue]) -> WorldCalendar {
        guard let c = raw["calendar"]?.object else { return .standard }
        let months = c["months"]?.stringArray ?? WorldCalendar.standard.months
        let lengths = (c["monthLengths"]?.array ?? []).compactMap { $0.number.map(Int.init) }
        return WorldCalendar(name: c["name"]?.string ?? "Calendar", era: c["era"]?.string ?? "", months: months,
                             monthLengths: lengths.isEmpty ? Array(repeating: Int(c["daysPerMonth"]?.number ?? 30), count: months.count) : lengths,
                             weekdays: c["weekdays"]?.stringArray ?? [])
    }

    public var travelSpeed: Double {
        guard let t = raw["travel"]?.object, let speeds = t["speeds"]?.object else { return 30 }
        let def = t["default"]?.string ?? "horse"
        return speeds[def]?.number ?? 30
    }

    public var attributeSpec: [String: (keywords: [String], values: [String: [String]])] {
        var out: [String: (keywords: [String], values: [String: [String]])] = [:]
        for (k, v) in raw["attributes"]?.object ?? [:] {
            guard let o = v.object else { continue }
            var vals: [String: [String]] = [:]
            for (vk, vv) in o["values"]?.object ?? [:] { vals[vk] = vv.stringArray }
            out[k] = (o["keywords"]?.stringArray ?? [], vals)
        }
        return out
    }

    public func entity(_ id: String?) -> Record? {
        guard let id, let i = entityIndex[id], i < entities.count else { return nil }
        return entities[i]
    }

    /// Facts for an entity valid on a day (from inclusive, until exclusive). `canonOnly` for the rules.
    public func facts(for entity: String, attribute: String? = nil, on day: Int, canonOnly: Bool = false) -> [Record] {
        let cal = calendar
        return allFacts(for: entity).filter { f in
            guard attribute == nil || f["attribute"] == attribute else { return false }
            if canonOnly && !f.isCanon { return false }
            let a = cal.day(f["from"]), b = cal.day(f["until"])
            return (a == nil || a! <= day) && (b == nil || day < b!)
        }
    }

    public func allFacts(for entity: String) -> [Record] { (factIndex[entity] ?? []).compactMap { $0 < facts.count ? facts[$0] : nil } }

    /// The JSON to write back, with edited records merged into the original object.
    public func encoded() throws -> Data {
        var r = raw
        r["entities"] = .array(entities.map { .object($0.raw) })
        r["facts"] = .array(facts.map { .object($0.raw) })
        r["events"] = .array(events.map { .object($0.raw) })
        r["onPurpose"] = .array(onPurpose.map { .object($0.raw) })
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(r)
    }

    public static func decode(_ data: Data) throws -> World {
        World(raw: try JSONDecoder().decode([String: JSONValue].self, from: data))
    }

    /// A readable id from a name: "Port Calder" -> "port-calder", unique in this world.
    public func newID(for name: String) -> String {
        let base = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        var id = base.isEmpty ? "entry" : base, n = 2
        let taken = Set(entities.map(\.id) + facts.map(\.id) + events.map(\.id))
        while taken.contains(id) { id = "\(base)-\(n)"; n += 1 }
        return id
    }
}
