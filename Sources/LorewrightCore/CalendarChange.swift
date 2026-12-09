import Foundation

/// Changing the calendar of a world that already has dates (0.14). Every date the app reads (born, died, founded,
/// ended, from, until, a scene's or an event's date) is read with the old calendar and written with the new one.
/// By decision of 9.12 the day count is kept: the same day stays the same day, so with longer years the year numbers
/// fall. The other choice keeps every year number and moves the date to the same point of its year.
/// Texts that cannot be read go to a list for the author and stay as they are. Dates inside the prose are not touched.
public enum CalendarChange {
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        case days, keepYears
        public var id: String { rawValue }
        public var title: String { self == .days ? "Keep the day count" : "Keep the year numbers" }
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public var id: String { "\(owner)|\(key)|\(index)" }
        /// "entities", "facts", "relations", "scene" …
        public var group: String
        public var owner: String
        public var label: String
        public var key: String
        public var index: Int
        public var old: String
        /// nil: could not be read, stays as it is.
        public var new: String?
        public var changed: Bool { new != nil && new != old }
    }

    public static let keys: Set<String> = ["born", "died", "founded", "ended", "from", "until", "date"]

    /// One date text in the new calendar, or nil when the old calendar cannot read it.
    public static func convert(_ text: String, from a: WorldCalendar, to b: WorldCalendar, mode: Mode = .days) -> String? {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return text }
        // a time of day stays as it is ("3 Thaw 612, 14:00")
        var time = ""
        if let r = t.range(of: ", ", options: .backwards), t[r.upperBound...].contains(":") { time = String(t[r.lowerBound...]); t = String(t[..<r.lowerBound]) }
        func move(_ d: Int) -> Int {
            guard mode == .keepYears else { return d }
            let y = a.year(d)
            let f = Double(d - a.yearStart(y)) / Double(a.yearLength(y))
            return b.yearStart(y) + min(Int(f * Double(b.yearLength(y))), b.yearLength(y) - 1)
        }
        // a yearly day without a year ("15 Frost")
        if let yd = a.yearDay(t) {
            let f = Double(yd) / Double(a.daysPerYear)
            let n = mode == .days ? min(yd, b.daysPerYear - 1) : min(Int(f * Double(b.daysPerYear)), b.daysPerYear - 1)
            let (m, d) = b.monthAndDay(ofYearDay: n)
            return "\(d) \(b.months[m])" + time
        }
        // a leading word that makes it approximate ("about", "winter", "late") stays, the rest is converted
        let first = t.split(separator: " ").first.map { String($0).lowercased() } ?? ""
        if WorldCalendar.approxWords.contains(first) || WorldCalendar.seasons[first] != nil || WorldCalendar.parts[first] != nil {
            let lead = String(t.split(separator: " ")[0])
            let rest = t.split(separator: " ").dropFirst().joined(separator: " ")
            let restWords = rest.split(separator: " ").map { $0.lowercased() }.filter { $0 != "of" && $0 != "in" }.joined(separator: " ")
            guard let inner = WorldCalendar.seasons[first] != nil || WorldCalendar.parts[first] != nil
                    ? yearOnly(restWords, a, b, move) : convert(rest, from: a, to: b, mode: mode) else { return nil }
            return "\(lead) \(inner)" + time
        }
        let (w, before) = a.words(t)
        let p = a.joined(w)
        guard let d = a.exactDay(w, before: before) else { return nil }
        let n = move(d)
        switch p.count {
        case 3: return b.format(n) + time
        case 2:
            let y = b.year(n), (m, _) = b.monthAndDay(ofYearDay: n - b.yearStart(y), year: y)
            return "\(b.months[m]) \(b.yearText(y))" + time
        default: return b.yearText(b.year(n)) + time
        }
    }

    static func yearOnly(_ s: String, _ a: WorldCalendar, _ b: WorldCalendar, _ move: (Int) -> Int) -> String? {
        let (w, before) = a.words(s)
        guard w.count == 1, let d = a.exactDay(w, before: before) else { return nil }
        return b.yearText(b.year(move(d)))
    }

    /// Every date in the world and the manuscript, before and after.
    public static func plan(world: World, scenes: [Scene], to b: WorldCalendar, mode: Mode = .days) -> [Item] {
        let a = world.calendar
        var out: [Item] = []
        func scan(_ group: String, _ recs: [Record]) {
            for (i, r) in recs.enumerated() {
                for k in keys.sorted() {
                    guard let v = r[k] else { continue }
                    let label: String
                    switch group {
                    case "facts": label = "\(world.entity(r["entity"])?.name ?? r["entity"] ?? "?") · \(r["attribute"] ?? "fact")"
                    case "relations": label = "\(world.entity(r["a"])?.name ?? r["a"] ?? "?") and \(world.entity(r["b"])?.name ?? r["b"] ?? "?") · \(r["kind"] ?? "relation")"
                    default: label = r["name"] ?? r.id
                    }
                    out.append(Item(group: group, owner: r.id, label: label, key: k, index: i, old: v, new: convert(v, from: a, to: b, mode: mode)))
                }
            }
        }
        scan("entities", world.entities); scan("facts", world.facts); scan("events", world.events); scan("onPurpose", world.onPurpose)
        for (k, v) in world.raw.sorted(by: { $0.key < $1.key }) where !["entities", "facts", "events", "onPurpose", "calendar"].contains(k) {
            guard let arr = v.array else { continue }
            let recs = arr.compactMap { $0.object.map(Record.init) }
            if recs.count == arr.count { scan(k, recs) }
        }
        for (i, sc) in scenes.enumerated() {
            if let d = sc.date { out.append(Item(group: "scene", owner: sc.id, label: sc.title, key: "date", index: i, old: d, new: convert(d, from: a, to: b, mode: mode))) }
        }
        return out
    }

    /// Writes the new calendar and every converted date; unreadable dates stay as they were.
    public static func apply(_ items: [Item], to b: WorldCalendar, world: inout World, scenes: inout [Scene], mode: Mode = .days) {
        let a = world.calendar
        var raw = world.raw
        var entities = world.entities, facts = world.facts, events = world.events, onPurpose = world.onPurpose
        var other: [String: [Record]] = [:]
        for it in items where it.changed {
            let v = it.new!
            switch it.group {
            case "entities": if it.index < entities.count, entities[it.index].id == it.owner { entities[it.index][it.key] = v }
            case "facts": if it.index < facts.count, facts[it.index].id == it.owner { facts[it.index][it.key] = v }
            case "events": if it.index < events.count, events[it.index].id == it.owner { events[it.index][it.key] = v }
            case "onPurpose": if it.index < onPurpose.count, onPurpose[it.index].id == it.owner { onPurpose[it.index][it.key] = v }
            case "scene": if it.index < scenes.count, scenes[it.index].id == it.owner { scenes[it.index]["date"] = v }
            default:
                if other[it.group] == nil { other[it.group] = (raw[it.group]?.array ?? []).compactMap { $0.object.map(Record.init) } }
                if it.index < other[it.group]!.count, other[it.group]![it.index].id == it.owner { other[it.group]![it.index][it.key] = v }
            }
        }
        for (k, recs) in other { raw[k] = .array(recs.map { .object($0.raw) }) }
        if let y = raw["startYear"]?.number.map(Int.init) {
            let d = a.yearStart(y)
            raw["startYear"] = .number(Double(mode == .days ? b.year(d) : y))
        }
        raw["calendar"] = .object(WorldCalendar.encode(b))
        world.raw = raw
        world.entities = entities; world.facts = facts; world.events = events; world.onPurpose = onPurpose
    }

    /// Dates outside the world's range, for Guardian.
    public static func outOfRange(world: World, scenes: [Scene]) -> [Item] {
        let c = world.calendar
        guard let r = c.dayRange else { return [] }
        return plan(world: world, scenes: scenes, to: c).filter { it in
            guard let d = c.day(it.old) else { return false }
            return !r.contains(d)
        }
    }
}
