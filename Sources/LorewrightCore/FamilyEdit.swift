import Foundation

// Editing a family from either side (plan 0.13): the Codex card of a person and the Families panel call the same
// functions, so both always show the same tree. Parents live in the child's entry ("parents"), the way they always
// have; father and mother are the parents recorded as male and female. Marriages stay "spouse" facts, bonds outside
// blood are records in "relations".

public enum FamilyRole: String, Sendable { case father, mother }

public enum FamilyEdit {
    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
        init(_ s: String) { description = s }
    }

    // MARK: reading

    public static func sex(_ role: FamilyRole) -> String { role == .father ? "M" : "F" }

    /// The father or mother of a person: the first parent recorded with that sex.
    public static func parent(_ role: FamilyRole, of child: String, in w: World) -> String? {
        (w.entity(child)?.list("parents") ?? []).first { w.entity($0)?["sex"] == sex(role) }
    }

    /// Parents that are neither the father nor the mother (a second adoptive parent, or no sex recorded).
    public static func otherParents(of child: String, in w: World) -> [String] {
        let f = parent(.father, of: child, in: w), m = parent(.mother, of: child, in: w)
        return (w.entity(child)?.list("parents") ?? []).filter { $0 != f && $0 != m }
    }

    /// Whether `ancestor` is `id` or one of its ancestors.
    public static func isAncestor(_ ancestor: String, of id: String, in w: World) -> Bool {
        var seen = Set<String>(), todo = [id]
        while let x = todo.popLast() {
            if x == ancestor { return true }
            guard seen.insert(x).inserted, seen.count < 10_000 else { continue }
            todo += w.entity(x)?.list("parents") ?? []
        }
        return false
    }

    // MARK: changing

    /// Sets or clears the father or mother. The old one is removed; a parent with no sex recorded gets it.
    public static func setParent(_ role: FamilyRole, of child: String, to parent: String?, link: ParentLink = .birth, in w: inout World) throws {
        guard let ci = w.entities.firstIndex(where: { $0.id == child }) else { throw Refusal("No entry \(child).") }
        if let parent {
            try checkParent(parent, child: child, in: w)
            if let s = w.entity(parent)?["sex"], !s.isEmpty, s != sex(role) {
                throw Refusal("\(w.entity(parent)?.name ?? parent) is recorded as \(s == "M" ? "male" : "female"). Change it in their entry first, or add them as another parent.")
            }
        }
        if let old = FamilyEdit.parent(role, of: child, in: w) { removeParent(old, of: child, in: &w) }
        guard let parent else { return }
        if let pi = w.entities.firstIndex(where: { $0.id == parent }), (w.entities[pi]["sex"] ?? "").isEmpty { w.entities[pi]["sex"] = sex(role) }
        w.entities[ci].setList("parents", w.entities[ci].list("parents") + [parent])
        setLink(child: child, parent: parent, link, in: &w)
    }

    /// Adds a parent without a role (a second adoptive parent, a foster family recorded as parents...).
    public static func addParent(_ parent: String, to child: String, link: ParentLink, in w: inout World) throws {
        try checkParent(parent, child: child, in: w)
        guard let ci = w.entities.firstIndex(where: { $0.id == child }) else { throw Refusal("No entry \(child).") }
        if link == .birth, let s = w.entity(parent)?["sex"], !s.isEmpty,
           let same = w.entity(child)?.list("parents").first(where: { w.entity($0)?["sex"] == s && w.parentLink(child: child, parent: $0) == .birth }) {
            throw Refusal("\(w.entity(child)?.name ?? child) already has a \(s == "M" ? "father" : "mother") by birth: \(w.entity(same)?.name ?? same). Remove them first, or choose another kind of link (adopted, uncertain...).")
        }
        w.entities[ci].setList("parents", w.entities[ci].list("parents") + [parent])
        setLink(child: child, parent: parent, link, in: &w)
    }

    /// Adds a child to a parent: the child's entry gets the parent, as if it had been set there.
    public static func addChild(_ child: String, to parent: String, link: ParentLink = .birth, in w: inout World) throws {
        let s = w.entity(parent)?["sex"] ?? ""
        if link == .birth, let role: FamilyRole = s == "M" ? .father : s == "F" ? .mother : nil {
            if let has = FamilyEdit.parent(role, of: child, in: w), has != parent {
                throw Refusal("\(w.entity(child)?.name ?? child) already has a \(role.rawValue): \(w.entity(has)?.name ?? has). Remove them in \(w.entity(child)?.name ?? child)'s entry first, or add the child as adopted or uncertain.")
            }
            try setParent(role, of: child, to: parent, link: link, in: &w)
        } else {
            try addParent(parent, to: child, link: link, in: &w)
        }
    }

    public static func removeParent(_ parent: String, of child: String, in w: inout World) {
        guard let ci = w.entities.firstIndex(where: { $0.id == child }) else { return }
        w.entities[ci].setList("parents", w.entities[ci].list("parents").filter { $0 != parent })
        if var o = w.entities[ci].raw["parentLinks"]?.object { o[parent] = nil; w.entities[ci].raw["parentLinks"] = o.isEmpty ? nil : .object(o) }
    }

    public static func setLink(child: String, parent: String, _ l: ParentLink, in w: inout World) {
        guard let ci = w.entities.firstIndex(where: { $0.id == child }) else { return }
        var o = w.entities[ci].raw["parentLinks"]?.object ?? [:]
        o[parent] = l == .birth ? nil : .string(l.rawValue)
        w.entities[ci].raw["parentLinks"] = o.isEmpty ? nil : .object(o)
    }

    static func checkParent(_ parent: String, child: String, in w: World) throws {
        guard parent != child else { throw Refusal("Nobody can be their own parent.") }
        guard w.entity(parent)?.kind == "person" else { throw Refusal("Only a person can be a parent.") }
        if (w.entity(child)?.list("parents") ?? []).contains(parent) { throw Refusal("\(w.entity(parent)?.name ?? parent) is already a parent of \(w.entity(child)?.name ?? child).") }
        if isAncestor(child, of: parent, in: w) {
            throw Refusal("\(w.entity(parent)?.name ?? parent) descends from \(w.entity(child)?.name ?? child), so they cannot also be their parent.")
        }
    }

    /// A new person entry (Draft) for a name typed into a family field.
    @discardableResult
    public static func createPerson(_ name: String, sex: String? = nil, family: String? = nil, in w: inout World) -> String {
        let id = w.newID(for: name)
        var r = Record(["id": .string(id), "name": .string(name), "kind": .string("person"), "status": .string("draft"), "aliases": .array([])])
        if let sex, !sex.isEmpty { r["sex"] = sex }
        if let family { r["family"] = family }
        w.entities.append(r)
        return id
    }

    /// Records a marriage as a spouse fact with dates.
    @discardableResult
    public static func marry(_ a: String, _ b: String, from: String?, until: String?, status: String = "canon", in w: inout World) throws -> String {
        guard a != b else { throw Refusal("Nobody can marry themselves.") }
        let id = w.newID(for: "f-\(a)-spouse")
        var r = Record(["id": .string(id), "entity": .string(a), "attribute": .string("spouse"), "value": .string(b),
                        "status": .string(status), "source": .string("Family")])
        r.raw["from"] = from.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        r.raw["until"] = until.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        w.facts.append(r)
        return id
    }

    public static func marriages(of id: String, in w: World) -> [Record] {
        w.facts.filter { $0["attribute"] == "spouse" && ($0["entity"] == id || $0["value"] == id) }
    }

    // MARK: bonds

    /// Adds a bond (lover, sworn sibling, mentor...) between two people. For directed kinds `a` is the mentor,
    /// guardian or foster parent.
    @discardableResult
    public static func addBond(_ kind: RelationKind, _ a: String, _ b: String, from: String?, until: String?,
                               secret: Bool = false, status: String = "canon", note: String? = nil, in w: inout World) throws -> String {
        guard a != b else { throw Refusal("A bond needs two different people.") }
        guard w.entity(a)?.kind == "person", w.entity(b)?.kind == "person" else { throw Refusal("Bonds are between people.") }
        let id = w.newID(for: "relation \(a) \(b)")
        var raw: [String: JSONValue] = ["id": .string(id), "a": .string(a), "b": .string(b), "kind": .string(kind.rawValue), "status": .string(status)]
        if let from, !from.isEmpty { raw["from"] = .string(from) }
        if let until, !until.isEmpty { raw["until"] = .string(until) }
        if secret { raw["secret"] = .bool(true) }
        if let note, !note.isEmpty { raw["note"] = .string(note) }
        w.relations = w.relations + [Record(raw)]
        return id
    }

    /// Bonds of a person, or all bonds, that hold on a day. Secret ones only when asked.
    public static func bonds(on day: Int, involving id: String? = nil, secret: Bool, in w: World) -> [Record] {
        w.relations(on: day, involving: id).filter { r in
            (RelationKind(rawValue: r["kind"] ?? "")?.isBond ?? false) && (secret || r.raw["secret"]?.bool != true)
        }
    }

    // MARK: checks

    /// Dates in a family that cannot be right. Used by the Codex card, the Families panel and Guardian.
    public static func problems(of id: String, in w: World) -> [String] {
        guard let e = w.entity(id), e.kind == "person" else { return [] }
        let cal = w.calendar
        var out: [String] = []
        let born = cal.day(e["born"])
        for p in e.list("parents") {
            guard let pe = w.entity(p) else { out.append("Parent \(p) has no entry."); continue }
            let link = w.parentLink(child: id, parent: p)
            guard link == .birth || link == .outOfWedlock || link == .secret, let born else { continue }
            if let pb = cal.day(pe["born"]), pb >= born { out.append("\(pe.name) is born \(pe["born"]!), not before their child \(e.name) (\(e["born"]!)).") }
            if let pd = cal.day(pe["died"]) {
                // a father may die before the birth, but not long before it
                let limit = pe["sex"] == "M" ? pd + max(cal.daysPerYear * 3 / 4, 1) : pd
                if born > limit { out.append("\(pe.name) died \(pe["died"]!), before \(e.name) was born (\(e["born"]!)).") }
            }
        }
        for r in w.relations where (RelationKind(rawValue: r["kind"] ?? "")?.isBond ?? false) && (r["a"] == id || r["b"] == id) {
            guard let start = cal.day(r["from"]) else { continue }
            let k = RelationKind(rawValue: r["kind"] ?? "")!
            if let d = cal.day(e["died"]), start >= d { out.append("\(k.title) bond from \(r["from"]!), but \(e.name) died \(e["died"]!).") }
            if let born, start < born { out.append("\(k.title) bond from \(r["from"]!), before \(e.name) was born (\(e["born"]!)).") }
        }
        return out
    }
}
