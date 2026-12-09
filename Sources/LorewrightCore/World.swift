import Foundation

/// One custom calendar per world (MVP B7). Dates are absolute day numbers; text form is "D Month YYYY".
public struct WorldCalendar: Equatable, Sendable {
    public var name: String
    public var era: String
    public var months: [String]
    public var daysPerMonth: Int
    public var daysPerYear: Int { daysPerMonth * months.count }

    public init(name: String, era: String, months: [String], daysPerMonth: Int) {
        self.name = name; self.era = era; self.months = months; self.daysPerMonth = daysPerMonth
    }

    public static let standard = WorldCalendar(name: "Calendar", era: "",
        months: ["Month 1", "Month 2", "Month 3", "Month 4", "Month 5", "Month 6",
                 "Month 7", "Month 8", "Month 9", "Month 10", "Month 11", "Month 12"], daysPerMonth: 30)

    /// "14 Thaw 612" -> day number. Accepts "Thaw 612" (first day) and "612" (first day of the year).
    public func day(_ text: String?) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        var parts = text.split(separator: " ").map(String.init).filter { $0 != era }
        // Month names may have spaces ("Month 1"): join everything between the day and the year.
        if parts.count > 3, Int(parts[0]) != nil, Int(parts[parts.count - 1]) != nil {
            parts = [parts[0], parts[1..<(parts.count - 1)].joined(separator: " "), parts[parts.count - 1]]
        } else if parts.count == 3, Int(parts[0]) == nil, months.contains(parts[0] + " " + parts[1]) {
            parts = [parts[0] + " " + parts[1], parts[2]]
        }
        switch parts.count {
        case 3:
            guard let d = Int(parts[0]), let m = months.firstIndex(of: parts[1]), let y = Int(parts[2]) else { return nil }
            return y * daysPerYear + m * daysPerMonth + d - 1
        case 2:
            guard let m = months.firstIndex(of: parts[0]), let y = Int(parts[1]) else { return nil }
            return y * daysPerYear + m * daysPerMonth
        case 1:
            guard let y = Int(parts[0]) else { return nil }
            return y * daysPerYear
        default: return nil
        }
    }

    public func year(_ day: Int) -> Int { Int((Double(day) / Double(daysPerYear)).rounded(.down)) }

    public func format(_ day: Int, era withEra: Bool = false) -> String {
        let y = year(day)
        let inYear = day - y * daysPerYear
        let m = inYear / daysPerMonth
        let d = inYear % daysPerMonth + 1
        return "\(d) \(months[m]) \(y)" + (withEra && !era.isEmpty ? " \(era)" : "")
    }

    /// Whole years between two days (age).
    public func years(from a: Int, to b: Int) -> Int { Int((Double(b - a) / Double(daysPerYear)).rounded(.down)) }
}

/// The world: codex entries, facts with validity periods, events, calendar. Stored as world.json.
public struct World: Sendable {
    public var raw: [String: JSONValue]
    public var entities: [Record]
    public var facts: [Record]
    public var events: [Record]
    public var onPurpose: [Record]

    public init(raw: [String: JSONValue]) {
        self.raw = raw
        func records(_ k: String) -> [Record] { (raw[k]?.array ?? []).compactMap { $0.object.map(Record.init) } }
        entities = records("entities"); facts = records("facts"); events = records("events"); onPurpose = records("onPurpose")
    }

    public static func empty(name: String, calendar: WorldCalendar) -> World {
        World(raw: [
            "project": .string(name), "format": .string("lorewright/0.1"),
            "calendar": .object(["name": .string(calendar.name), "era": .string(calendar.era),
                                 "daysPerMonth": .number(Double(calendar.daysPerMonth)),
                                 "months": .array(calendar.months.map(JSONValue.string))]),
            "entities": .array([]), "facts": .array([]), "events": .array([]), "onPurpose": .array([]),
        ])
    }

    public var name: String { raw["project"]?.string ?? "Untitled World" }

    public var calendar: WorldCalendar {
        guard let c = raw["calendar"]?.object else { return .standard }
        return WorldCalendar(name: c["name"]?.string ?? "Calendar", era: c["era"]?.string ?? "",
                             months: c["months"]?.stringArray ?? WorldCalendar.standard.months,
                             daysPerMonth: Int(c["daysPerMonth"]?.number ?? 30))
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
        guard let id else { return nil }
        return entities.first { $0.id == id }
    }

    /// Facts for an entity valid on a day (from inclusive, until exclusive). `canonOnly` for the rules.
    public func facts(for entity: String, attribute: String? = nil, on day: Int, canonOnly: Bool = false) -> [Record] {
        let cal = calendar
        return facts.filter { f in
            guard f["entity"] == entity, attribute == nil || f["attribute"] == attribute else { return false }
            if canonOnly && !f.isCanon { return false }
            let a = cal.day(f["from"]), b = cal.day(f["until"])
            return (a == nil || a! <= day) && (b == nil || day < b!)
        }
    }

    public func allFacts(for entity: String) -> [Record] { facts.filter { $0["entity"] == entity } }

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
