import Foundation

// Geography (0.15): continents, seas and oceans, and states as Codex entries of their own kinds, so search,
// Guardian, MCP and export see them. A state is its own object, not a house (decision 4 of 9.12): a house may rule
// it, through a "ruledBy" fact, which the realm tree already reads. Borders are kept once per pair in
// world.raw["borders"] and shown on both sides. Relations between states are the same records as in Factions.

public enum Geography {
    public static let kinds = ["continent", "sea", "state"]
    public static let stateTypes = ["Kingdom", "Country", "Empire", "Lands of…", "Principality", "Duchy", "March", "Barony", "County", "Republic", "Free city", "Confederation", "Tribal lands"]
    public static let waterTypes = ["Sea", "Ocean", "Bay", "Gulf", "Strait", "Lake"]
    public static let terrains = ["mountains", "hills", "plains", "steppe", "forest", "jungle", "wetlands", "desert", "tundra", "glacier", "coast", "islands", "volcanic", "river valley"]
    public static let climates = ["polar", "subarctic", "cold oceanic", "temperate", "continental", "mediterranean", "arid", "tropical"]
    /// Entries that can have a border: states, the old realm kinds, places, continents and waters.
    public static let borderKinds: Set<String> = ["state", "continent", "sea", "place", "family", "group", "realm", "country", "faction"]

    public enum BorderKind: String, CaseIterable, Identifiable, Sendable {
        case land, river, mountains, coast, sea
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    public struct Refusal: Error, CustomStringConvertible { public let description: String; init(_ s: String) { description = s } }

    public static func title(_ kind: String) -> String {
        switch kind { case "continent": return "Continent"; case "sea": return "Sea or ocean"; case "state": return "State"; default: return kind.capitalized }
    }

    // MARK: entries

    /// A new entry of a geography kind, as a Draft until the author makes it canon.
    @discardableResult
    public static func create(_ kind: String, name: String, in w: inout World) -> String {
        let id = w.newID(for: name)
        var raw: [String: JSONValue] = ["id": .string(id), "name": .string(name), "kind": .string(kind), "status": .string("draft"), "aliases": .array([])]
        if kind == "sea" { raw["waterType"] = .string(name.lowercased().contains("ocean") ? "Ocean" : "Sea") }
        if kind == "state" { raw["rank"] = .string("Kingdom") }
        w.entities.append(Record(raw))
        return id
    }

    public static func entries(_ kind: String, in w: World) -> [Record] { w.entities.filter { $0.kind == kind }.sorted { $0.name < $1.name } }

    /// Terrain on a day: a dated "terrain" fact (comma separated, "wetlands, coast") wins over the entry's own list,
    /// so a marsh drained in 640 can stop being wetlands from then on.
    public static func terrain(of id: String, on day: Int?, in w: World) -> [String] {
        let cal = w.calendar
        if let day {
            let dated = w.facts.filter { $0["entity"] == id && $0["attribute"] == "terrain" }.filter { f in
                (cal.day(f["from"]).map { $0 <= day } ?? true) && (cal.day(f["until"]).map { day < $0 } ?? true)
            }
            if let f = dated.max(by: { (cal.day($0["from"]) ?? Int.min) < (cal.day($1["from"]) ?? Int.min) }) {
                return (f["value"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
        }
        return w.entity(id)?.list("terrain") ?? []
    }

    // MARK: borders

    public static func allBorders(_ w: World) -> [Record] { (w.raw["borders"]?.array ?? []).compactMap { $0.object.map(Record.init) } }

    static func setBorders(_ b: [Record], _ w: inout World) { w.raw["borders"] = .array(b.map { .object($0.raw) }) }

    /// Borders of an entry, on a day when one is given.
    public static func borders(of id: String, on day: Int? = nil, in w: World) -> [Record] {
        let cal = w.calendar
        return allBorders(w).filter { r in
            guard r["a"] == id || r["b"] == id else { return false }
            guard let day else { return true }
            return (cal.day(r["from"]).map { $0 <= day } ?? true) && (cal.day(r["until"]).map { day < $0 } ?? true)
        }
    }

    public static func other(_ r: Record, than id: String) -> String { r["a"] == id ? r["b"] ?? "" : r["a"] ?? "" }

    @discardableResult
    public static func addBorder(_ a: String, _ b: String, kind: BorderKind, from: String? = nil, until: String? = nil, note: String? = nil, status: String = "canon", in w: inout World) throws -> String {
        guard a != b else { throw Refusal("A place cannot border itself.") }
        guard let ea = w.entity(a), let eb = w.entity(b) else { throw Refusal("Both sides must be entries in the Codex.") }
        guard borderKinds.contains(ea.kind), borderKinds.contains(eb.kind) else { throw Refusal("Borders are between states, lands, waters and places.") }
        let cal = w.calendar
        if let f = from, !f.isEmpty, cal.day(f) == nil { throw Refusal("“\(f)” is not a date in this world's calendar.") }
        if let u = until, !u.isEmpty, cal.day(u) == nil { throw Refusal("“\(u)” is not a date in this world's calendar.") }
        if let f = cal.day(from), let u = cal.day(until), u <= f { throw Refusal("The border ends before it begins.") }
        let open = allBorders(w).contains { r in Set([r["a"], r["b"]]) == Set([a, b]) && r["kind"] == kind.rawValue && r["until"] == nil && (until ?? "").isEmpty }
        if open { throw Refusal("\(ea.name) and \(eb.name) already share a \(kind.rawValue) border.") }
        var all = allBorders(w)
        var id = "b-\(a)-\(b)", n = 2
        while all.contains(where: { $0.id == id }) { id = "b-\(a)-\(b)-\(n)"; n += 1 }
        var raw: [String: JSONValue] = ["id": .string(id), "a": .string(a), "b": .string(b), "kind": .string(kind.rawValue), "status": .string(status)]
        if let f = from, !f.isEmpty { raw["from"] = .string(f) }
        if let u = until, !u.isEmpty { raw["until"] = .string(u) }
        if let note, !note.isEmpty { raw["note"] = .string(note) }
        all.append(Record(raw))
        setBorders(all, &w)
        return id
    }

    public static func removeBorder(_ id: String, in w: inout World) { setBorders(allBorders(w).filter { $0.id != id }, &w) }

    // MARK: rule and contents

    /// Who rules an entry on a day ("ruledBy" facts), or nil.
    public static func ruler(of id: String, on day: Int, in w: World) -> Record? {
        let cal = w.calendar
        let open = w.facts.filter { $0["entity"] == id && $0["attribute"] == "ruledBy" }.filter { f in
            (cal.day(f["from"]).map { $0 <= day } ?? true) && (cal.day(f["until"]).map { day < $0 } ?? true)
        }
        return open.max { (cal.day($0["from"]) ?? Int.min) < (cal.day($1["from"]) ?? Int.min) }
    }

    /// A new ruler from a date: the open "ruledBy" fact ends there, the new one starts. Without a date the ruler is replaced.
    public static func setRuler(_ id: String, to ruler: String?, from: String?, in w: inout World) throws {
        let cal = w.calendar
        if let r = ruler { guard r != id, w.entity(r) != nil else { throw Refusal("A state cannot rule itself.") } }
        let f = from.flatMap { $0.isEmpty ? nil : $0 }
        if let f, cal.day(f) == nil { throw Refusal("“\(f)” is not a date in this world's calendar.") }
        var facts = w.facts
        if f == nil {
            facts.removeAll { $0["entity"] == id && $0["attribute"] == "ruledBy" && $0["until"] == nil }
        } else {
            for i in facts.indices where facts[i]["entity"] == id && facts[i]["attribute"] == "ruledBy" && facts[i]["until"] == nil {
                if let s = cal.day(facts[i]["from"]), let d = cal.day(f), s >= d { facts[i]["until"] = nil; facts[i].raw["drop"] = .bool(true) }
                else { facts[i]["until"] = f }
            }
            facts.removeAll { $0.raw["drop"]?.bool == true }
        }
        if let r = ruler {
            var fid = "f-rule-\(id)", n = 2
            while facts.contains(where: { $0.id == fid }) { fid = "f-rule-\(id)-\(n)"; n += 1 }
            var raw: [String: JSONValue] = ["id": .string(fid), "entity": .string(id), "attribute": .string("ruledBy"), "value": .string(r), "status": .string("canon")]
            if let f { raw["from"] = .string(f) }
            facts.append(Record(raw))
        }
        w.facts = facts
    }

    /// Entries directly under an entry in the realm tree on a day (Part of, Vassal of, Ruled by).
    public static func contents(of id: String, on day: Int, in w: World) -> [String] {
        Realms.links(w, on: day).links.filter { $0.value.parent == id }.map(\.key).sorted { (w.entity($0)?.name ?? $0) < (w.entity($1)?.name ?? $1) }
    }

    /// Entries on a continent (its "continent" field).
    public static func on(continent id: String, in w: World) -> [Record] { w.entities.filter { $0["continent"] == id }.sorted { ($0.kind, $0.name) < ($1.kind, $1.name) } }

    // MARK: checks

    /// Things in the geography that cannot be true: a border while one side did not exist, a capital that is not a place,
    /// a continent that is not a continent.
    public static func problems(of id: String, in w: World) -> [String] {
        guard let e = w.entity(id) else { return [] }
        let cal = w.calendar
        var out: [String] = []
        for r in borders(of: id, in: w) where (r["status"] ?? "canon") == "canon" {
            let o = other(r, than: id)
            guard let eo = w.entity(o) else { out.append("A border of \(e.name) points to an entry that no longer exists."); continue }
            // the same wording from either side, so that Guardian reports a border once
            let (first, second) = r["a"] == id ? (e, eo) : (eo, e)
            for side in [first, second] {
                if let f = cal.day(side["founded"]), let s = cal.day(r["from"]), s < f {
                    out.append("The \(r["kind"] ?? "") border of \(first.name) and \(second.name) begins \(r["from"]!), before \(side.name) was founded (\(side["founded"]!)).")
                }
                if let end = cal.day(side["ended"]) {
                    let u = cal.day(r["until"])
                    if u == nil || u! > end { out.append("The \(r["kind"] ?? "") border of \(first.name) and \(second.name) \(r["until"].map { "lasts until \($0)" } ?? "has no end"), but \(side.name) ended \(side["ended"]!).") }
                }
            }
        }
        if let c = e["capital"], let ec = w.entity(c), ec.kind != "place" { out.append("The capital of \(e.name), \(ec.name), is not a place.") }
        if let c = e["continent"], let ec = w.entity(c), ec.kind != "continent" { out.append("\(e.name) lies on \(ec.name), which is not a continent.") }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }
}
