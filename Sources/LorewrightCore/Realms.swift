import Foundation

// Realm hierarchy (plan M5, stage 2 leftovers): which realm sits inside which on a world date. It is read from what
// the world already records, so nothing is stored twice: "Vassal of" and "Part of" relations (a under b) and
// "ruledBy" facts (a place ruled by a house or group). Each link holds for its span of world time; a newer link
// replaces an older one that is still open.

public enum Realms {
    public struct Link: Sendable, Equatable {
        public var child: String, parent: String
        public var kind: String          // vassal, partOf, ruledBy
        public var from: String?, until: String?
        public var canon: Bool
        public var source: String        // relation or fact id
        public var title: String { kind == "ruledBy" ? "Ruled by" : RelationKind(rawValue: kind)?.title ?? kind }
    }

    public struct Node: Sendable, Identifiable, Equatable {
        public var id: String
        public var name: String
        public var kind: String
        public var rank: String?
        public var link: Link?           // to its parent
        public var depth: Int
        public var exists: Bool
    }

    public struct Problem: Sendable, Equatable {
        public enum Kind: String, Sendable { case cycle, twoParents }
        public var kind: Kind
        public var entities: [String]
        public var text: String
    }

    public static let ranks = ["Empire", "Kingdom", "Principality", "Duchy", "March", "County", "Barony", "Province", "City", "Free city", "Order", "Company"]

    /// Every hierarchical link ever recorded.
    public static func allLinks(_ w: World) -> [Link] {
        var out: [Link] = []
        for r in w.relations {
            guard let k = RelationKind(rawValue: r["kind"] ?? ""), k.hierarchical, let a = r["a"], let b = r["b"], a != b else { continue }
            out.append(Link(child: a, parent: b, kind: k.rawValue, from: r["from"], until: r["until"], canon: (r["status"] ?? "canon") == "canon", source: r["id"] ?? ""))
        }
        for f in w.facts where f["attribute"] == "ruledBy" {
            guard let a = f["entity"], let b = f["value"], a != b, w.entity(b) != nil else { continue }
            out.append(Link(child: a, parent: b, kind: "ruledBy", from: f["from"], until: f["until"], canon: f.isCanon, source: f["id"] ?? ""))
        }
        return out
    }

    /// Links valid on a day; for each child the one that started last wins, the rest are reported.
    public static func links(_ w: World, on day: Int, canonOnly: Bool = false) -> (links: [String: Link], problems: [Problem]) {
        let cal = w.calendar
        var by: [String: [Link]] = [:]
        for l in allLinks(w) where !canonOnly || l.canon {
            let a = cal.day(l.from), b = cal.day(l.until)
            if (a == nil || a! <= day) && (b == nil || day < b!) { by[l.child, default: []].append(l) }
        }
        var out: [String: Link] = [:], problems: [Problem] = []
        for (child, ls) in by {
            let sorted = ls.sorted { (cal.day($0.from) ?? Int.min, $0.kind == "ruledBy" ? 0 : 1) < (cal.day($1.from) ?? Int.min, $1.kind == "ruledBy" ? 0 : 1) }
            let best = sorted.last!
            out[child] = best
            let others = Set(sorted.dropLast().map(\.parent)).subtracting([best.parent])
            // two open links that started on the same day to different parents: the author has to choose
            let tied = sorted.dropLast().filter { cal.day($0.from) == cal.day(best.from) && $0.parent != best.parent }
            if !tied.isEmpty {
                let names = ([best.parent] + tied.map(\.parent)).map { w.entity($0)?.name ?? $0 }
                problems.append(Problem(kind: .twoParents, entities: [child] + [best.parent] + tied.map(\.parent),
                                        text: "\(w.entity(child)?.name ?? child) is under \(names.joined(separator: " and ")) at once from \(best.from ?? "the start")."))
            }
            _ = others
        }
        // cycles: follow parents; a chain that comes back is cut at its newest link
        var cut = Set<String>()
        for start in out.keys.sorted() {
            var seen: [String] = [], cur: String? = start
            while let c = cur, !cut.contains(c), let l = out[c] {
                if let i = seen.firstIndex(of: c) {
                    let loop = Array(seen[i...])
                    let newest = loop.max { (cal.day(out[$0]?.from) ?? Int.min) < (cal.day(out[$1]?.from) ?? Int.min) }!
                    cut.insert(newest)
                    problems.append(Problem(kind: .cycle, entities: loop, text: "\(loop.map { w.entity($0)?.name ?? $0 }.joined(separator: " → ")) → \(w.entity(c)?.name ?? c) goes in a circle; \(w.entity(newest)?.name ?? newest) is shown at the top."))
                    break
                }
                seen.append(c); cur = l.parent
            }
        }
        for c in cut { out[c] = nil }
        return (out, problems)
    }

    /// The realm tree on a day, depth first, roots sorted by name. Members are realms (houses, groups, and any
    /// entry with a rank) and every entry that sits under one.
    public static func tree(_ w: World, on day: Int) -> (nodes: [Node], problems: [Problem]) {
        let (links, problems) = links(w, on: day)
        let partyKinds: Set<String> = ["family", "group", "realm", "state", "faction", "country", "organisation", "organization"]
        var members = Set(links.keys).union(links.values.map(\.parent))
        for e in w.entities where partyKinds.contains(e.kind) || e["rank"] != nil { members.insert(e.id) }
        var children: [String: [String]] = [:]
        for (c, l) in links where members.contains(c) { children[l.parent, default: []].append(c) }
        func name(_ id: String) -> String { w.entity(id)?.name ?? id }
        let roots = members.filter { links[$0] == nil }.sorted { name($0) < name($1) }
        var out: [Node] = [], visited = Set<String>()
        func walk(_ id: String, _ depth: Int) {
            guard visited.insert(id).inserted, let e = w.entity(id) else { return }
            out.append(Node(id: id, name: e.name, kind: e.kind, rank: e["rank"], link: links[id], depth: depth, exists: w.exists(e, on: day) && Atlas.exists(e, on: day, calendar: w.calendar)))
            for c in (children[id] ?? []).sorted(by: { (w.entity($0)?.kind == "place" ? 1 : 0, name($0)) < (w.entity($1)?.kind == "place" ? 1 : 0, name($1)) }) { walk(c, depth + 1) }
        }
        for r in roots { walk(r, 0) }
        return (out, problems)
    }

    /// The chain above an entry on a day, nearest first.
    public static func overlords(of id: String, in w: World, on day: Int) -> [String] {
        let (links, _) = links(w, on: day)
        var out: [String] = [], cur = links[id]?.parent
        while let c = cur, !out.contains(c), c != id { out.append(c); cur = links[c]?.parent }
        return out
    }

    /// Moves an entry under a new parent (or to the top) from a date: open hierarchical links of the entry end on
    /// that date, and a new "Part of" or "Vassal of" relation starts. Returns the new relation id.
    @discardableResult
    public static func move(_ child: String, under parent: String?, kind: RelationKind = .partOf, from date: String, status: String = "canon", source: String = "Realm tree", in w: inout World) -> String? {
        let cal = w.calendar
        guard let d = cal.day(date) else { return nil }
        var rels = w.relations
        for i in rels.indices {
            guard rels[i]["a"] == child, RelationKind(rawValue: rels[i]["kind"] ?? "")?.hierarchical == true else { continue }
            let a = cal.day(rels[i]["from"]), b = cal.day(rels[i]["until"])
            if (a == nil || a! < d) && (b == nil || b! > d) { rels[i]["until"] = date }
        }
        for i in w.facts.indices where w.facts[i]["attribute"] == "ruledBy" && w.facts[i]["entity"] == child {
            let a = cal.day(w.facts[i]["from"]), b = cal.day(w.facts[i]["until"])
            if (a == nil || a! < d) && (b == nil || b! > d) { w.facts[i].raw["until"] = .string(date) }
        }
        var id: String?
        if let parent, parent != child {
            let nid = "r-\(child)-\(parent)-\(kind.rawValue)-\(d)"
            var r = Record(["id": .string(nid), "a": .string(child), "b": .string(parent), "kind": .string(kind.rawValue),
                            "from": .string(date), "status": .string(status), "source": .string(source)])
            r.raw["until"] = .null
            rels.append(r); id = nid
        }
        w.relations = rels
        return id
    }
}
