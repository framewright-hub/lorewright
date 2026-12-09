import Foundation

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

    static func readCalendar(_ raw: [String: JSONValue]) -> WorldCalendar { WorldCalendar.decode(raw["calendar"]?.object) }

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
