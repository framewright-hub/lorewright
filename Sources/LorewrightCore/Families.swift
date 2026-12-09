import Foundation

// Families and factions (plan M2, M5). People keep their parents in the entry ("parents": [ids]); how a child belongs
// to a parent (adopted, born out of wedlock, uncertain, secret) is "parentLinks": {parent id: kind}. Marriages are
// "spouse" facts with dates, as before. Everything else between two entries (alliance, war, mentor, enemy...) is a
// record in "relations" with from and until in the world calendar.

public enum RelationKind: String, CaseIterable, Sendable, Identifiable {
    // between realms, houses and groups
    case alliance, peace, tension, war, vassal
    // a realm inside a larger one (a province of a kingdom, a town of a house)
    case partOf
    // between people
    case ally, enemy, mentor, loyal, rival
    // bonds outside blood (shown as lines in Families)
    case lover, sworn, betrothed, guardian, foster
    // another realm on the same land from a date (History, 0.16)
    case succeededBy
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .alliance: return "Alliance"
        case .peace: return "Peace"
        case .tension: return "Tension"
        case .war: return "War"
        case .vassal: return "Vassal of"
        case .partOf: return "Part of"
        case .ally: return "Ally"
        case .enemy: return "Enemy"
        case .mentor: return "Mentor of"
        case .loyal: return "Loyal to"
        case .rival: return "Rival"
        case .lover: return "Lover"
        case .sworn: return "Sworn sibling"
        case .betrothed: return "Betrothed"
        case .guardian: return "Guardian of"
        case .foster: return "Foster parent of"
        case .succeededBy: return "Succeeded by"
        }
    }
    /// How a directed relation reads from the other side ("Apprentice of" for "Mentor of").
    public var reverseTitle: String? {
        switch self {
        case .mentor: return "Apprentice of"
        case .guardian: return "Ward of"
        case .foster: return "Foster child of"
        case .vassal: return "Overlord of"
        case .partOf: return "Holds"
        case .succeededBy: return "Successor of"
        default: return nil
        }
    }
    /// Bonds outside blood that Families draws between people.
    public var isBond: Bool { [.lover, .sworn, .mentor, .betrothed, .guardian, .foster].contains(self) }
    /// Kinds offered in the Bonds menu of a person, in that order.
    public static let bonds: [RelationKind] = [.lover, .betrothed, .sworn, .mentor, .guardian, .foster]
    public var diplomatic: Bool { [.alliance, .peace, .tension, .war, .vassal, .partOf].contains(self) }
    /// Directed relations read "a is <title> b"; the others go both ways.
    public var directed: Bool { [.vassal, .partOf, .mentor, .loyal, .guardian, .foster, .succeededBy].contains(self) }
    /// Relations between people (not realms, not succession).
    public var personal: Bool { !diplomatic && self != .succeededBy }
    /// Kinds that place "a" under "b" in the realm tree.
    public var hierarchical: Bool { self == .vassal || self == .partOf }
}

public enum ParentLink: String, CaseIterable, Sendable, Identifiable {
    case birth, adopted, outOfWedlock, uncertain, secret
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .birth: return "By birth"
        case .adopted: return "Adopted"
        case .outOfWedlock: return "Born out of wedlock"
        case .uncertain: return "Uncertain"
        case .secret: return "Secret (author only)"
        }
    }
}

public extension World {
    var relations: [Record] {
        get { (raw["relations"]?.array ?? []).compactMap { $0.object.map(Record.init) } }
        set { raw["relations"] = .array(newValue.map { .object($0.raw) }) }
    }

    func parentLink(child: String, parent: String) -> ParentLink {
        guard let o = entity(child)?.raw["parentLinks"]?.object, let s = o[parent]?.string else { return .birth }
        return ParentLink(rawValue: s) ?? .birth
    }

    func children(of id: String) -> [Record] { entities.filter { $0.list("parents").contains(id) } }

    /// Spouses ever recorded (facts "spouse" in either direction) plus the other parent of a shared child.
    func partners(of id: String) -> [String] {
        var out: [String] = []
        for f in facts where f["attribute"] == "spouse" {
            if f["entity"] == id, let v = f["value"] { out.append(v) }
            if f["value"] == id, let e = f["entity"] { out.append(e) }
        }
        for c in children(of: id) { for p in c.list("parents") where p != id { out.append(p) } }
        var seen = Set<String>()
        return out.filter { entity($0) != nil && seen.insert($0).inserted }
    }

    /// Relations valid on a day (from inclusive, until exclusive) that involve an entry, or all of them.
    func relations(on day: Int, involving id: String? = nil) -> [Record] {
        let cal = calendar
        return relations.filter { r in
            if let id, r["a"] != id && r["b"] != id { return false }
            let a = cal.day(r["from"]), b = cal.day(r["until"])
            return (a == nil || a! <= day) && (b == nil || day < b!)
        }
    }

    /// The diplomatic relation between two parties on a day (the latest one that started).
    func diplomacy(_ a: String, _ b: String, on day: Int) -> Record? {
        let cal = calendar
        return relations(on: day).filter { r in
            (RelationKind(rawValue: r["kind"] ?? "")?.diplomatic ?? false) && ((r["a"] == a && r["b"] == b) || (r["a"] == b && r["b"] == a))
        }.max { (cal.day($0["from"]) ?? Int.min) < (cal.day($1["from"]) ?? Int.min) }
    }

    /// Whether an entry exists on a day: born/founded before, not died/ended.
    func exists(_ e: Record, on day: Int) -> Bool {
        let cal = calendar
        let start = cal.day(e["born"]) ?? cal.day(e["founded"]), end = cal.day(e["died"]) ?? cal.day(e["ended"])
        return (start == nil || start! <= day) && (end == nil || day < end!)
    }
}

// MARK: - Family tree layout

public struct TreeNode: Sendable, Identifiable, Equatable {
    public var id: String
    public var generation: Int
    public var column: Double
}

public enum FamilyTree {
    /// People of a house (or everyone with a parent link when `house` is nil) and their partners, in generations:
    /// a child is one row below its lowest parent; partners share a row.
    public static func layout(world: World, house: String?) -> [TreeNode] {
        let people = world.entities.filter { $0.kind == "person" }
        var members = Set(people.filter { house == nil ? (!$0.list("parents").isEmpty || !world.children(of: $0.id).isEmpty) : $0["family"] == house }.map(\.id))
        for m in Array(members) { for p in world.partners(of: m) { members.insert(p) } }
        // parents of members who are in no house of their own still belong in the tree
        var gen: [String: Int] = [:]
        func g(_ id: String, _ depth: Int = 0) -> Int {
            if let v = gen[id] { return v }
            if depth > 40 { return 0 }
            let ps = (world.entity(id)?.list("parents") ?? []).filter(members.contains)
            let v = ps.isEmpty ? 0 : (ps.map { g($0, depth + 1) }.max() ?? 0) + 1
            gen[id] = v
            return v
        }
        for m in members { _ = g(m) }
        // partners share the lower row of the two
        for _ in 0..<3 {
            for m in members { for p in world.partners(of: m) where members.contains(p) {
                let v = max(gen[m] ?? 0, gen[p] ?? 0); gen[m] = v; gen[p] = v
            } }
        }
        // order inside a row: by the column of the parents, couples together, then birth
        let cal = world.calendar
        var col: [String: Double] = [:]
        var out: [TreeNode] = []
        let rows = Dictionary(grouping: members, by: { gen[$0] ?? 0 })
        for r in rows.keys.sorted() {
            var ids = rows[r]!.sorted { a, b in
                let pa = parentColumn(a, world, col), pb = parentColumn(b, world, col)
                if pa != pb { return pa < pb }
                return (cal.day(world.entity(a)?["born"]) ?? 0) < (cal.day(world.entity(b)?["born"]) ?? 0)
            }
            // pull each partner next to the first of the couple
            var placed: [String] = []
            while !ids.isEmpty {
                let x = ids.removeFirst(); placed.append(x)
                for p in world.partners(of: x) { if let i = ids.firstIndex(of: p) { placed.append(ids.remove(at: i)) } }
            }
            for (i, id) in placed.enumerated() {
                col[id] = Double(i)
                out.append(TreeNode(id: id, generation: r, column: Double(i)))
            }
        }
        // centre children under their parents where the row has room
        return out
    }

    static func parentColumn(_ id: String, _ w: World, _ col: [String: Double]) -> Double {
        let c = (w.entity(id)?.list("parents") ?? []).compactMap { col[$0] }
        return c.isEmpty ? 1e9 : c.reduce(0, +) / Double(c.count)
    }
}

// MARK: - GEDCOM 5.5.1

public enum GEDCOM {
    /// Fictional calendars have no GEDCOM date: the world date goes in _WDATE, the entry id in _LWID.
    public static func export(world: World) -> String {
        let people = world.entities.filter { $0.kind == "person" }
        var xref: [String: String] = [:]
        for (i, p) in people.enumerated() { xref[p.id] = "@I\(i + 1)@" }
        var lines = ["0 HEAD", "1 SOUR LOREWRIGHT", "2 NAME Lorewright", "1 GEDC", "2 VERS 5.5.1", "2 FORM LINEAGE-LINKED", "1 CHAR UTF-8",
                     "1 NOTE World: \(world.name). Dates are in the world's own calendar (\(world.calendar.name)) under _WDATE."]
        // families: one per set of parents of a child, plus each spouse fact without children
        struct Fam { var parents: [String]; var children: [String]; var married: String? }
        var fams: [String: Fam] = [:]
        for c in people {
            let ps = c.list("parents").filter { xref[$0] != nil }
            guard !ps.isEmpty else { continue }
            let key = ps.sorted().joined(separator: "+")
            fams[key, default: Fam(parents: ps.sorted(), children: [], married: nil)].children.append(c.id)
        }
        for f in world.facts where f["attribute"] == "spouse" {
            guard let a = f["entity"], let b = f["value"], xref[a] != nil, xref[b] != nil else { continue }
            let key = [a, b].sorted().joined(separator: "+")
            fams[key, default: Fam(parents: [a, b].sorted(), children: [], married: nil)].married = f["from"]
        }
        let famKeys = fams.keys.sorted()
        var famX: [String: String] = [:]
        for (i, k) in famKeys.enumerated() { famX[k] = "@F\(i + 1)@" }
        for p in people {
            lines.append("0 \(xref[p.id]!) INDI")
            let parts = p.name.split(separator: " ")
            let surname = parts.count > 1 ? String(parts.last!) : ""
            let given = parts.count > 1 ? parts.dropLast().joined(separator: " ") : p.name
            lines.append("1 NAME \(given) /\(surname)/")
            if let s = p["sex"], ["M", "F"].contains(s) { lines.append("1 SEX \(s)") }
            if let b = p["born"] { lines += ["1 BIRT", "2 _WDATE \(b)"] }
            if let d = p["died"] { lines += ["1 DEAT Y", "2 _WDATE \(d)"] }
            for (k, f) in fams where f.parents.contains(p.id) { lines.append("1 FAMS \(famX[k]!)") }
            for (k, f) in fams where f.children.contains(p.id) {
                lines.append("1 FAMC \(famX[k]!)")
                let links = f.parents.map { world.parentLink(child: p.id, parent: $0) }.filter { $0 != .birth }
                if links.contains(.adopted) { lines.append("2 PEDI adopted") }
                if links.contains(.uncertain) || links.contains(.secret) { lines.append("2 _UNCERTAIN Y") }
            }
            lines.append("1 _LWID \(p.id)")
            lines.append("1 _LWSTATUS \(p.status)")
        }
        for k in famKeys {
            let f = fams[k]!
            lines.append("0 \(famX[k]!) FAM")
            let sex = f.parents.map { world.entity($0)?["sex"] }
            for (i, p) in f.parents.enumerated() {
                let tag = sex[i] == "F" ? "WIFE" : sex[i] == "M" ? "HUSB" : (i == 0 ? "HUSB" : "WIFE")
                lines.append("1 \(tag) \(xref[p]!)")
            }
            if let m = f.married { lines += ["1 MARR", "2 _WDATE \(m)"] }
            for c in f.children { lines.append("1 CHIL \(xref[c]!)") }
        }
        lines.append("0 TRLR")
        return lines.joined(separator: "\n") + "\n"
    }

    public struct Person: Equatable, Sendable {
        public var xref: String, name: String, sex: String?, born: String?, died: String?, lwid: String?
        public var bornPlain: String?, diedPlain: String?
    }
    public struct Family: Equatable, Sendable { public var xref: String, parents: [String], children: [String], married: String?, adopted: [String] }

    /// Reads INDI and FAM records. Real-world DATE values are kept as text when there is no _WDATE.
    public static func parse(_ text: String) -> (people: [Person], families: [Family]) {
        var people: [Person] = [], fams: [Family] = []
        var cur: Person?, fam: Family?, sub = ""
        var lastChild: String?
        var adoptedIn: [(child: String, family: String)] = []
        func flush() { if let c = cur { people.append(c) }; if let f = fam { fams.append(f) }; cur = nil; fam = nil }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{FEFF}", with: "")
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2, let level = Int(parts[0]) else { continue }
            if level == 0 {
                flush()
                if parts.count == 3 && parts[2] == "INDI" { cur = Person(xref: parts[1], name: "", sex: nil, born: nil, died: nil, lwid: nil) }
                if parts.count == 3 && parts[2] == "FAM" { fam = Family(xref: parts[1], parents: [], children: [], married: nil, adopted: []) }
                continue
            }
            let tag = parts[1], value = parts.count > 2 ? parts[2] : ""
            if level == 1 { sub = tag }
            if cur != nil {
                switch (level, tag) {
                case (1, "NAME"): cur!.name = value.replacingOccurrences(of: "/", with: "").split(separator: " ").joined(separator: " ")
                case (1, "SEX"): cur!.sex = value
                case (1, "_LWID"): cur!.lwid = value
                case (2, "_WDATE"): if sub == "BIRT" { cur!.born = value } else if sub == "DEAT" { cur!.died = value }
                case (2, "DATE"): if sub == "BIRT" { cur!.bornPlain = value } else if sub == "DEAT" { cur!.diedPlain = value }
                case (1, "FAMC"): lastChild = value
                case (2, "PEDI"): if value.lowercased() == "adopted", let f = lastChild { adoptedIn.append((cur!.xref, f)) }
                default: break
                }
            } else if fam != nil {
                switch (level, tag) {
                case (1, "HUSB"), (1, "WIFE"): fam!.parents.append(value)
                case (1, "CHIL"): fam!.children.append(value)
                case (2, "_WDATE") where sub == "MARR": fam!.married = value
                default: break
                }
            }
        }
        flush()
        for (child, f) in adoptedIn { if let i = fams.firstIndex(where: { $0.xref == f }) { fams[i].adopted.append(child) } }
        return (people, fams)
    }

    /// Merge a parsed file into the world: people found by _LWID or exact name are updated, others are added as Draft.
    public static func merge(_ g: (people: [Person], families: [Family]), into world: inout World, house: String?) -> (added: Int, updated: Int) {
        var idFor: [String: String] = [:]
        var added = 0, updated = 0
        for p in g.people {
            let existing = p.lwid.flatMap { id in world.entity(id) } ?? world.entities.first { $0.kind == "person" && $0.name == p.name }
            if let e = existing {
                idFor[p.xref] = e.id
                if let i = world.entities.firstIndex(where: { $0.id == e.id }) {
                    var r = world.entities[i]
                    if r["sex"] == nil, let s = p.sex { r.raw["sex"] = .string(s) }
                    if r["born"] == nil, let b = p.born { r.raw["born"] = .string(b) }
                    if r["died"] == nil, let d = p.died { r.raw["died"] = .string(d) }
                    if r != world.entities[i] { world.entities[i] = r; updated += 1 }
                }
            } else {
                let id = world.newID(for: p.name.isEmpty ? "person" : p.name)
                var raw: [String: JSONValue] = ["id": .string(id), "name": .string(p.name.isEmpty ? "Unnamed" : p.name), "kind": .string("person"), "status": .string("draft"),
                                                "source": .string("GEDCOM import")]
                if let s = p.sex { raw["sex"] = .string(s) }
                if let b = p.born { raw["born"] = .string(b) }
                if let d = p.died { raw["died"] = .string(d) }
                if p.born == nil, let b = p.bornPlain { raw["note"] = .string("Born \(b) (real-world date in the file)") }
                if let house { raw["family"] = .string(house) }
                world.entities.append(Record(raw)); idFor[p.xref] = id; added += 1
            }
        }
        for f in g.families {
            let ps = f.parents.compactMap { idFor[$0] }
            for c in f.children {
                guard let cid = idFor[c], let i = world.entities.firstIndex(where: { $0.id == cid }) else { continue }
                var r = world.entities[i]
                let have = r.list("parents")
                let add = ps.filter { !have.contains($0) && $0 != cid }
                if !add.isEmpty { r.setList("parents", have + add) }
                if f.adopted.contains(c) {
                    var links = r.raw["parentLinks"]?.object ?? [:]
                    for p in ps { links[p] = .string(ParentLink.adopted.rawValue) }
                    r.raw["parentLinks"] = .object(links)
                }
                if r != world.entities[i] { world.entities[i] = r }
            }
            if ps.count == 2, !world.facts.contains(where: { $0["attribute"] == "spouse" && Set([$0["entity"] ?? "", $0["value"] ?? ""]) == Set(ps) }),
               f.children.isEmpty || f.married != nil {
                var raw: [String: JSONValue] = ["id": .string(world.newID(for: "marriage \(ps[0])")), "entity": .string(ps[0]), "attribute": .string("spouse"),
                                                "value": .string(ps[1]), "status": .string("draft"), "source": .string("GEDCOM import")]
                if let m = f.married { raw["from"] = .string(m) }
                world.facts.append(Record(raw))
            }
        }
        return (added, updated)
    }

    /// lw-check: export, parse, merge into a copy without the people; the families must come back the same.
    public static func selftest(world: World) -> (ok: Bool, detail: String) {
        let text = export(world: world)
        let g = parse(text)
        var copy = world
        let people = Set(world.entities.filter { $0.kind == "person" }.map(\.id))
        copy.entities.removeAll { people.contains($0.id) }
        copy.facts.removeAll { $0["attribute"] == "spouse" }
        let r = merge(g, into: &copy, house: nil)
        var same = true
        for id in people {
            let a = Set(world.entity(id)?.list("parents") ?? [])
            let byName = copy.entities.first { $0.name == world.entity(id)?.name }
            let b = Set((byName?.list("parents") ?? []).compactMap { pid in copy.entity(pid)?.name })
            if Set(a.compactMap { world.entity($0)?.name }) != b { same = false }
            if byName?["born"] != world.entity(id)?["born"] { same = false }
        }
        let lines = text.split(separator: "\n")
        let wellFormed = lines.first == "0 HEAD" && lines.last == "0 TRLR" && lines.allSatisfy { Int($0.split(separator: " ").first ?? "") != nil }
        return (same && wellFormed && r.added == people.count, "\(g.people.count) people, \(g.families.count) families")
    }
}
