import Foundation

// History (0.16): the chronicle of a state, a house, a place or a continent, and the changes that redraw the
// political map. A change is an ordinary event (so the Timeline shows it) that also writes the relations and
// facts the realm tree and Atlas already read: Part of, Vassal of, Succeeded by, founded and ended. The event
// remembers what it wrote, so removing it takes those records back out.

public enum History {
    public enum Change: String, CaseIterable, Identifiable, Sendable {
        case founded, fell, merged, split, conquered, renamed, succeeded
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .founded: return "Founded"
            case .fell: return "Fell or vanished"
            case .merged: return "Merged"
            case .split: return "Split"
            case .conquered: return "Conquered by"
            case .renamed: return "Renamed"
            case .succeeded: return "Succeeded by"
            }
        }
        /// A short label for a segmented control.
        public var short: String {
            switch self {
            case .fell: return "Fell"
            case .conquered: return "Conquered"
            case .succeeded: return "Succeeded"
            default: return title
            }
        }
        public var help: String {
            switch self {
            case .founded: return "A realm begins; it may begin as part of another."
            case .fell: return "A realm ends; another may hold its land from then."
            case .merged: return "Two or more realms end and one realm takes their place."
            case .split: return "A realm ends and two or more take its place."
            case .conquered: return "A realm becomes part or vassal of its conqueror."
            case .renamed: return "The same realm under a new name; the old one stays as an alias."
            case .succeeded: return "Another realm on the same land, such as a council followed by a guild."
            }
        }
    }

    public struct Refusal: Error, CustomStringConvertible { public let description: String; init(_ s: String) { description = s } }

    /// Kinds whose entries have a chronicle.
    public static let chronicleKinds: Set<String> = ["state", "continent", "sea", "family", "group", "realm", "country", "faction", "place"]

    // MARK: changes

    /// Writes a change of realm as an event plus the records it implies. Returns the event id.
    /// - subjects: the realm(s) that change (merged: all that merge).
    /// - results: what comes out (merged: the new realm; split: the parts).
    /// - by: the conqueror or the successor; fell: who holds the land from then (optional).
    @discardableResult
    public static func record(_ change: Change, subjects: [String], results: [String] = [], by: String? = nil, asVassal: Bool = false,
                              newName: String? = nil, date: String, name: String? = nil, note: String? = nil, source: String? = nil,
                              status: String = "canon", in w: inout World) throws -> String {
        let cal = w.calendar
        guard let day = cal.day(date) else { throw Refusal("“\(date)” is not a date in this world's calendar.") }
        guard !subjects.isEmpty, subjects.allSatisfy({ w.entity($0) != nil }) else { throw Refusal("Choose the realm that changes.") }
        let all = subjects + results + [by].compactMap { $0 }
        guard all.allSatisfy({ w.entity($0) != nil }) else { throw Refusal("Every side must be an entry in the Codex.") }
        guard Set(all).count == all.count else { throw Refusal("A realm cannot be on both sides of the same change.") }
        func n(_ id: String) -> String { w.entity(id)?.name ?? id }
        switch change {
        case .merged: guard subjects.count >= 2, results.count == 1 else { throw Refusal("A merger needs two or more realms and the one they become.") }
        case .split: guard subjects.count == 1, results.count >= 2 else { throw Refusal("A split needs one realm and two or more parts.") }
        case .conquered, .succeeded: guard subjects.count == 1, by != nil else { throw Refusal("Choose who \(change == .conquered ? "conquers" : "follows") \(n(subjects[0])).") }
        case .renamed: guard subjects.count == 1, let nn = newName?.trimmingCharacters(in: .whitespaces), !nn.isEmpty else { throw Refusal("Give the new name.") }
        case .founded, .fell: guard subjects.count == 1 else { throw Refusal("Choose one realm.") }
        }
        // a realm cannot change after it ended or before it was founded (founding itself excepted)
        for s in subjects where change != .founded {
            if let f = cal.day(w.entity(s)?["founded"]), day < f { throw Refusal("\(n(s)) was founded \(w.entity(s)!["founded"]!), after \(date).") }
            if let e = cal.day(w.entity(s)?["ended"]), day > e { throw Refusal("\(n(s)) had already ended (\(w.entity(s)!["ended"]!)).") }
        }

        var made: [String] = []
        var was: [String: JSONValue] = [:]
        func setField(_ id: String, _ key: String, _ value: String?) {
            guard let i = w.entities.firstIndex(where: { $0.id == id }) else { return }
            let k = "\(id)|\(key)"
            if was[k] == nil { was[k] = w.entities[i][key].map { .string($0) } ?? .null }
            w.entities[i][key] = value
        }
        func relation(_ a: String, _ b: String, _ k: RelationKind) {
            var id = "r-\(a)-\(b)-\(k.rawValue)", i = 2
            while w.relations.contains(where: { $0.id == id }) { id = "r-\(a)-\(b)-\(k.rawValue)-\(i)"; i += 1 }
            w.relations = w.relations + [Record(["id": .string(id), "a": .string(a), "b": .string(b), "kind": .string(k.rawValue), "from": .string(date), "status": .string(status)])]
            made.append(id)
        }
        /// Open Part of / Vassal of links of a realm end on the date (kept as they were before it).
        func closeHierarchy(_ id: String) {
            var rels = w.relations
            for i in rels.indices where rels[i]["a"] == id && (rels[i]["kind"] == "partOf" || rels[i]["kind"] == "vassal") && rels[i]["until"] == nil {
                if let f = cal.day(rels[i]["from"]), f >= day { continue }
                was["rel|\(rels[i].id)|until"] = .null
                rels[i]["until"] = date
            }
            w.relations = rels
        }
        func end(_ id: String) {
            setField(id, "ended", date)
            // its ruler ends with it
            for i in w.facts.indices where w.facts[i]["entity"] == id && w.facts[i]["attribute"] == "ruledBy" && w.facts[i]["until"] == nil {
                was["fact|\(w.facts[i].id)|until"] = .null
                w.facts[i]["until"] = date
            }
        }
        func begin(_ id: String) { if w.entity(id)?["founded"] == nil || cal.day(w.entity(id)?["founded"]).map({ $0 > day }) == true { setField(id, "founded", date) } }

        let s0 = subjects[0]
        var title = name
        switch change {
        case .founded:
            setField(s0, "founded", date)
            if let by { relation(s0, by, asVassal ? .vassal : .partOf) }
            title = title ?? "\(n(s0)) founded"
        case .fell:
            end(s0)
            if let by { relation(s0, by, .succeededBy) }
            title = title ?? "\(n(s0)) falls"
        case .merged:
            for s in subjects { end(s); relation(s, results[0], .succeededBy) }
            begin(results[0])
            title = title ?? "\(subjects.map(n).joined(separator: " and ")) merge into \(n(results[0]))"
        case .split:
            end(s0)
            for r in results { begin(r); relation(s0, r, .succeededBy) }
            title = title ?? "\(n(s0)) splits into \(results.map(n).joined(separator: " and "))"
        case .conquered:
            closeHierarchy(s0)
            relation(s0, by!, asVassal ? .vassal : .partOf)
            title = title ?? "\(n(by!)) conquers \(n(s0))"
        case .renamed:
            let old = n(s0), nn = newName!.trimmingCharacters(in: .whitespaces)
            if let i = w.entities.firstIndex(where: { $0.id == s0 }) {
                was["\(s0)|name"] = .string(old)
                was["\(s0)|aliases"] = .array(w.entities[i].aliases.map { .string($0) })
                w.entities[i]["name"] = nn
                w.entities[i].raw["aliases"] = .array((w.entities[i].aliases + [old]).map { .string($0) })
            }
            var fid = "f-name-\(s0)", i = 2
            while w.facts.contains(where: { $0.id == fid }) { fid = "f-name-\(s0)-\(i)"; i += 1 }
            w.facts.append(Record(["id": .string(fid), "entity": .string(s0), "attribute": .string("formerName"), "value": .string(old), "until": .string(date), "status": .string(status)]))
            made.append(fid)
            title = title ?? "\(old) becomes \(nn)"
        case .succeeded:
            end(s0)
            relation(s0, by!, .succeededBy)
            begin(by!)
            title = title ?? "\(n(by!)) follows \(n(s0))"
        }

        var id = "e-\(change.rawValue)-\(s0)", i = 2
        while w.events.contains(where: { $0.id == id }) { id = "e-\(change.rawValue)-\(s0)-\(i)"; i += 1 }
        var raw: [String: JSONValue] = ["id": .string(id), "name": .string(title!), "date": .string(date), "status": .string(status),
                                        "change": .string(change.rawValue), "subjects": .array(subjects.map { .string($0) })]
        if !results.isEmpty { raw["results"] = .array(results.map { .string($0) }) }
        if let by { raw["by"] = .string(by) }
        if asVassal { raw["asVassal"] = .bool(true) }
        if change == .renamed { raw["newName"] = .string(newName!.trimmingCharacters(in: .whitespaces)) }
        if let note, !note.isEmpty { raw["note"] = .string(note) }
        if let source, !source.isEmpty { raw["source"] = .string(source) }
        if !made.isEmpty { raw["made"] = .array(made.map { .string($0) }) }
        if !was.isEmpty { raw["was"] = .object(was) }
        w.events.append(Record(raw))
        return id
    }

    /// Removes a change event and puts back what it wrote.
    public static func undo(_ eventId: String, in w: inout World) {
        guard let e = w.events.first(where: { $0.id == eventId }) else { return }
        let made = Set(e.list("made"))
        w.relations = w.relations.filter { !made.contains($0.id) }
        w.facts.removeAll { made.contains($0.id) }
        for (k, v) in e.raw["was"]?.object ?? [:] {
            let parts = k.split(separator: "|").map(String.init)
            if parts[0] == "rel", parts.count == 3 {
                var rels = w.relations
                if let i = rels.firstIndex(where: { $0.id == parts[1] }) { rels[i][parts[2]] = v.string }
                w.relations = rels
            } else if parts[0] == "fact", parts.count == 3 {
                if let i = w.facts.firstIndex(where: { $0.id == parts[1] }) { w.facts[i][parts[2]] = v.string }
            } else if parts.count == 2, let i = w.entities.firstIndex(where: { $0.id == parts[0] }) {
                if case .array = v { w.entities[i].raw[parts[1]] = v } else { w.entities[i][parts[1]] = v.string }
            }
        }
        w.events.removeAll { $0.id == eventId }
    }

    // MARK: chronicle

    public struct Row: Identifiable, Hashable, Sendable {
        public enum Kind: String, Sendable { case founding, ending, change, event, rule, relation, border, terrain, name }
        public let id: String
        public let day: Int?
        public let date: String
        public let title: String
        public let detail: String
        public let kind: Kind
        /// The record behind the row: an event, relation, fact, border or entry id.
        public let source: String
        /// Whose chronicle the row belongs to.
        public let subject: String
        public let canon: Bool
    }

    /// Everything dated that concerns an entry: its founding and end, changes of realm, events at it or at places
    /// inside it, rulers, relations, dated borders, terrain and former names. Oldest first; undated rows last.
    public static func chronicle(of id: String, in w: World) -> [Row] {
        guard let e = w.entity(id) else { return [] }
        let cal = w.calendar
        func n(_ x: String?) -> String { x.flatMap { w.entity($0)?.name } ?? (x ?? "?") }
        var rows: [Row] = []
        func add(_ rid: String, _ date: String?, _ title: String, _ detail: String = "", _ kind: Row.Kind, _ source: String, canon: Bool = true) {
            guard let date, !date.isEmpty else { return }
            rows.append(Row(id: "\(id)|\(rid)", day: cal.day(date), date: date, title: title, detail: detail, kind: kind, source: source, subject: id, canon: canon))
        }
        let changes = w.events.filter { $0["change"] != nil }
        let changeIDs = Set(changes.flatMap { $0.list("made") })
        let foundedBy = changes.contains { ev in (ev.list("subjects") + ev.list("results") + [ev["by"]].compactMap { $0 }).contains(id) && ev["date"] == e["founded"] }
        let endedBy = changes.contains { ev in ev.list("subjects").contains(id) && ev["date"] == e["ended"] }
        if !foundedBy { add("\(id)-founded", e["founded"], "Founded", "", .founding, id) }
        if !endedBy { add("\(id)-ended", e["ended"] ?? e["destroyed"], e["destroyed"] != nil ? "Destroyed" : "Ended", "", .ending, id) }
        for ev in w.events {
            let canon = (ev["status"] ?? "canon") == "canon"
            if let c = ev["change"].flatMap(Change.init(rawValue:)) {
                let involved = ev.list("subjects") + ev.list("results") + [ev["by"]].compactMap { $0 }
                guard involved.contains(id) else { continue }
                let role: String
                if ev.list("subjects").contains(id) { role = c.title }
                else if ev.list("results").contains(id) { role = c == .split ? "Split from \(ev.list("subjects").map(n).joined(separator: ", "))" : "Formed by merger" }
                else { role = c == .conquered ? "Conquers \(n(ev.list("subjects").first))" : "Follows \(n(ev.list("subjects").first))" }
                add(ev.id, ev["date"], ev.name, role + (ev["note"].map { ". \($0)" } ?? ""), .change, ev.id, canon: canon)
                continue
            }
            let here = ev.list("subjects").contains(id) || ev["place"] == id || {
                guard let p = ev["place"], let d = cal.day(ev["date"]) else { return false }
                return Realms.overlords(of: p, in: w, on: d).contains(id)
            }()
            if here { add(ev.id, ev["date"], ev.name, [ev["place"].flatMap { $0 == id ? nil : "at \(n($0))" }, ev["note"]].compactMap { $0 }.joined(separator: ". "), .event, ev.id, canon: canon) }
        }
        for f in w.facts where f["entity"] == id {
            let canon = (f["status"] ?? "canon") == "canon"
            switch f["attribute"] {
            case "ruledBy":
                if !changeIDs.contains(f.id) {
                    add("\(f.id)-from", f["from"], "Ruled by \(n(f["value"]))", "", .rule, f.id, canon: canon)
                    add("\(f.id)-until", f["until"], "Rule of \(n(f["value"])) ends", "", .rule, f.id, canon: canon)
                }
            case "terrain": add(f.id, f["from"], "Terrain: \(f["value"] ?? "")", "", .terrain, f.id, canon: canon)
            case "formerName": if !changeIDs.contains(f.id) { add(f.id, f["until"], "Known as \(f["value"] ?? "") until now", "", .name, f.id, canon: canon) }
            default: break
            }
        }
        // who it ruled (a house rules a state)
        for f in w.facts where f["attribute"] == "ruledBy" && f["value"] == id {
            add("\(f.id)-rules", f["from"], "Rules \(n(f["entity"]))", "", .rule, f.id)
            add("\(f.id)-rules-end", f["until"], "No longer rules \(n(f["entity"]))", "", .rule, f.id)
        }
        for r in w.relations where (r["a"] == id || r["b"] == id) && !changeIDs.contains(r.id) {
            guard let k = RelationKind(rawValue: r["kind"] ?? ""), k.diplomatic || k == .succeededBy else { continue }
            let o = r["a"] == id ? r["b"] : r["a"]
            let label = k.directed && r["b"] == id ? (k.reverseTitle ?? k.title) : k.title
            let canon = (r["status"] ?? "canon") == "canon"
            add("\(r.id)-from", r["from"], "\(label) \(n(o))", r["note"] ?? "", .relation, r.id, canon: canon)
            add("\(r.id)-until", r["until"], "\(label) \(n(o)) ends", "", .relation, r.id, canon: canon)
        }
        for b in Geography.borders(of: id, in: w) {
            let o = Geography.other(b, than: id)
            add("\(b.id)-from", b["from"], "\(b["kind"]?.capitalized ?? "") border with \(n(o))", b["note"] ?? "", .border, b.id)
            add("\(b.id)-until", b["until"], "\(b["kind"]?.capitalized ?? "") border with \(n(o)) ends", "", .border, b.id)
        }
        return rows.sorted { ($0.day ?? Int.max, $0.title) < ($1.day ?? Int.max, $1.title) }
    }

    // MARK: filters

    /// A filter by kind: entity kinds and, for states and realms, their type (Kingdom, March…).
    public struct KindFilter: Hashable, Identifiable, Sendable {
        public let id: String
        public let title: String
        public let kind: String?
        public let rank: String?
        public static let all = KindFilter(id: "all", title: "All", kind: nil, rank: nil)
        public func matches(_ e: Record) -> Bool {
            if let kind, e.kind != kind { return false }
            if let rank, e["rank"] != rank { return false }
            return true
        }
    }

    /// The kind filters a world offers: kinds that have entries with a chronicle, then each type of state in use.
    public static func kindFilters(_ w: World) -> [KindFilter] {
        let titles = ["continent": "Continents", "sea": "Seas and oceans", "state": "States", "family": "Houses", "group": "Groups", "place": "Places"]
        let order = ["continent", "sea", "state", "family", "group", "place"]
        var out = [KindFilter.all]
        let kinds = Set(w.entities.map(\.kind))
        for k in order where kinds.contains(k) { out.append(KindFilter(id: k, title: titles[k]!, kind: k, rank: nil)) }
        let ranks = Set(w.entities.filter { $0.kind == "state" || $0.kind == "family" || $0.kind == "group" }.compactMap { $0["rank"] })
        for r in ranks.sorted() { out.append(KindFilter(id: "rank:\(r)", title: r, kind: nil, rank: r)) }
        return out
    }

    /// Entries a kind filter selects, by name.
    public static func entries(_ f: KindFilter, in w: World) -> [Record] {
        w.entities.filter { chronicleKinds.contains($0.kind) && f.matches($0) }.sorted { $0.name < $1.name }
    }

    /// The combined chronicle of several entries; a row shared by two of them (a merger, a war) appears once.
    public static func chronicle(of ids: [String], in w: World) -> [Row] {
        var seen = Set<String>(), out: [Row] = []
        for id in ids { for r in chronicle(of: id, in: w) where seen.insert(r.source + "|" + r.date + "|" + r.title).inserted { out.append(r) } }
        return out.sorted { ($0.day ?? Int.max, $0.title) < ($1.day ?? Int.max, $1.title) }
    }

    // MARK: lineage

    public struct Span: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let start: Int?
        public let end: Int?
        public let rank: String?
    }

    /// The realms of the lineage chart (states, and houses or groups with a founding date or a successor),
    /// and the successions between them.
    public static func lineage(_ w: World, filter: KindFilter = .all) -> (spans: [Span], links: [(from: String, to: String, day: Int?, change: String)]) {
        let cal = w.calendar
        let succ = w.relations.filter { $0["kind"] == "succeededBy" }
        let linked = Set(succ.flatMap { [$0["a"] ?? "", $0["b"] ?? ""] })
        let realms = w.entities.filter { e in
            (e.kind == "state" || ((e.kind == "family" || e.kind == "group") && (e["founded"] != nil || linked.contains(e.id)))) && filter.matches(e)
        }
        let spans = realms.map { Span(id: $0.id, name: $0.name, start: cal.day($0["founded"]), end: cal.day($0["ended"]), rank: $0["rank"]) }
            .sorted { ($0.start ?? Int.min, $0.name) < ($1.start ?? Int.min, $1.name) }
        let ids = Set(spans.map(\.id))
        let changes = w.events.filter { $0["change"] != nil }
        let links = succ.filter { ids.contains($0["a"] ?? "") && ids.contains($0["b"] ?? "") }.map { r -> (String, String, Int?, String) in
            let ev = changes.first { $0.list("made").contains(r.id) }
            return (r["a"]!, r["b"]!, cal.day(r["from"]), ev?["change"] ?? "succeeded")
        }
        return (spans, links.map { (from: $0.0, to: $0.1, day: $0.2, change: $0.3) })
    }

    // MARK: checks

    /// Things in the history that cannot be true: a change to a realm that did not exist on that day, a successor
    /// that ended before the realm it follows, a change event whose sides are gone.
    public static func problems(_ w: World) -> [(entity: String, text: String)] {
        let cal = w.calendar
        var out: [(String, String)] = []
        func n(_ x: String) -> String { w.entity(x)?.name ?? x }
        for ev in w.events where ev["change"] != nil && (ev["status"] ?? "canon") == "canon" {
            guard let day = cal.day(ev["date"]) else { continue }
            let involved = ev.list("subjects") + ev.list("results") + [ev["by"]].compactMap { $0 }
            for x in involved {
                guard let e = w.entity(x) else { out.append((ev.id, "“\(ev.name)” names an entry that no longer exists.")); continue }
                let isResult = ev.list("results").contains(x) || (ev["change"] == "succeeded" && ev["by"] == x)
                if !isResult, ev["change"] != "founded", let f = cal.day(e["founded"]), day < f {
                    out.append((x, "“\(ev.name)” (\(ev["date"]!)) happens before \(n(x)) was founded (\(e["founded"]!)).")) }
                if let end = cal.day(e["ended"]), day > end, !(ev.list("subjects").contains(x) && end == day) {
                    out.append((x, "“\(ev.name)” (\(ev["date"]!)) happens after \(n(x)) ended (\(e["ended"]!)).")) }
            }
        }
        for r in w.relations where r["kind"] == "succeededBy" && (r["status"] ?? "canon") == "canon" {
            guard let a = r["a"], let b = r["b"], let ea = w.entity(a), let eb = w.entity(b) else { continue }
            if let endB = cal.day(eb["ended"]), let endA = cal.day(ea["ended"]), endB < endA {
                out.append((b, "\(eb.name) follows \(ea.name) but ended first (\(eb["ended"]!), \(ea["ended"]!)).")) }
            if let from = cal.day(r["from"]), let endA = cal.day(ea["ended"]), from < endA {
                out.append((a, "\(eb.name) follows \(ea.name) from \(r["from"]!), while \(ea.name) still lasts until \(ea["ended"]!)).")) }
        }
        return out
    }
}
