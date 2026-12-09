import Foundation
import CoreGraphics

// Atlas in time (plan M4, stage 2 leftovers): a map has drawn layers whose regions, roads and labels hold for a
// span of world time, versions of the map can start on a world date, and places appear on the map only between
// their founding and their end. Everything follows the world date slider.

public struct MapFeature: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case region, line, label }
    public var id: String
    public var name: String
    public var kind: Kind
    public var points: [[Double]]       // image pixels of the map's canonical version
    public var from: String?
    public var until: String?
    public var entity: String?          // a Codex entry this shows (a realm, a road)
    public var note: String?

    public init(id: String, name: String, kind: Kind, points: [[Double]], from: String? = nil, until: String? = nil, entity: String? = nil, note: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.points = points; self.from = from; self.until = until; self.entity = entity; self.note = note
    }

    public var cgPoints: [CGPoint] { points.compactMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } }

    /// Where its name goes: the label point, the middle of a line, the centre of a region.
    public var labelPoint: CGPoint? {
        let p = cgPoints
        guard !p.isEmpty else { return nil }
        switch kind {
        case .label: return p[0]
        case .line: return p[p.count / 2]
        case .region:
            // area centroid, the plain average for a degenerate polygon
            var a = 0.0, cx = 0.0, cy = 0.0
            for i in 0..<p.count {
                let q = p[i], r = p[(i + 1) % p.count]
                let c = Double(q.x * r.y - r.x * q.y)
                a += c; cx += Double(q.x + r.x) * c; cy += Double(q.y + r.y) * c
            }
            if abs(a) < 1e-6 { return CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count)) }
            return CGPoint(x: cx / (3 * a), y: cy / (3 * a))
        }
    }

    /// Shown on a world day: from its start (inclusive) to its end (exclusive). A date the calendar cannot read
    /// does not hide the feature.
    public func visible(on day: Int, calendar: WorldCalendar) -> Bool {
        if let f = from, let d = calendar.day(f), d > day { return false }
        if let u = until, let d = calendar.day(u), d <= day { return false }
        return true
    }

    public func span(_ calendar: WorldCalendar) -> String {
        switch (from?.isEmpty == false ? from : nil, until?.isEmpty == false ? until : nil) {
        case (nil, nil): return "always"
        case (let f?, nil): return "from \(f)"
        case (nil, let u?): return "until \(u)"
        case (let f?, let u?): return "\(f) to \(u)"
        }
    }
}

public struct MapLayer: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var color: String            // hex, #RRGGBB
    public var visible: Bool
    public var features: [MapFeature]
    public var source: String?          // "Azgaar" for an imported layer

    public init(id: String, name: String, color: String, visible: Bool = true, features: [MapFeature] = [], source: String? = nil) {
        self.id = id; self.name = name; self.color = color; self.visible = visible; self.features = features; self.source = source
    }

    public static let palette = ["#D9A84E", "#C2533F", "#3F8F8A", "#7A5BA6", "#4C7DBF", "#8A9A3F"]
}

public extension AtlasMap {
    /// The version that shows the world on a day: the latest one dated on or before it. Without dated versions,
    /// the canonical one.
    func version(on day: Int, calendar: WorldCalendar) -> MapVersion? {
        let dated = versions.compactMap { v in v.from.flatMap { calendar.day($0) }.map { (v, $0) } }
        guard !dated.isEmpty else { return current }
        if let best = dated.filter({ $0.1 <= day }).max(by: { $0.1 < $1.1 }) { return best.0 }
        // before the first dated version: the undated canonical one if there is one, else the earliest
        if let c = current, c.from == nil { return c }
        return dated.min { $0.1 < $1.1 }?.0
    }

    var dated: Bool { versions.contains { $0.from != nil } }

    func features(on day: Int, calendar: WorldCalendar) -> [(layer: MapLayer, feature: MapFeature)] {
        (layers ?? []).filter(\.visible).flatMap { l in l.features.filter { $0.visible(on: day, calendar: calendar) }.map { (l, $0) } }
    }
}

public extension Atlas {
    static let startFields = ["founded", "built", "established", "born"]
    static let endFields = ["destroyed", "abandoned", "fell", "ended", "dissolved", "died"]

    /// A place exists on a day unless it was founded later or ended before. Places without dates always exist.
    static func exists(_ r: Record, on day: Int, calendar: WorldCalendar) -> Bool {
        for k in startFields { if let d = calendar.day(r[k]), d > day { return false } }
        for k in endFields { if let d = calendar.day(r[k]), d <= day { return false } }
        return true
    }
}

// MARK: - Azgaar Fantasy Map Generator

/// Reads the full JSON export of Azgaar's Fantasy Map Generator (Tools, Export, Export to JSON, Full). Burgs become
/// places with coordinates, states become groups and a layer of realm names, notable markers a layer of labels.
public enum Azgaar {
    public struct Burg: Sendable, Equatable { public var name: String; public var x: Double; public var y: Double; public var state: Int; public var capital: Bool; public var population: Double?; public var port: Bool }
    public struct State: Sendable, Equatable { public var id: Int; public var name: String; public var fullName: String?; public var form: String?; public var pole: [Double]?; public var capital: Int? }
    public struct Marker: Sendable, Equatable { public var name: String; public var type: String; public var x: Double; public var y: Double; public var legend: String? }
    public struct Map: Sendable {
        public var name: String
        public var width: Double, height: Double
        public var distanceScale: Double      // units per Azgaar pixel
        public var unit: String               // mi, km, …
        public var burgs: [Burg]
        public var states: [State]
        public var markers: [Marker]
        public var version: String
        /// Miles per Azgaar pixel.
        public var milesPerUnit: Double {
            switch unit.lowercased() {
            case "km": return distanceScale * 0.621371
            case "m": return distanceScale * 0.000621371
            case "league", "leagues": return distanceScale * 3
            case "nmi", "nm": return distanceScale * 1.15078
            default: return distanceScale
            }
        }
    }

    public enum ReadError: Error, LocalizedError {
        case notAzgaar
        public var errorDescription: String? { "This is not a full JSON export of Azgaar's Fantasy Map Generator. In Azgaar, use Tools, Export, Export to JSON, Full." }
    }

    static func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }

    public static func read(_ data: Data) throws -> Map {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pack = root["pack"] as? [String: Any], pack["burgs"] != nil || pack["states"] != nil else { throw ReadError.notAzgaar }
        let info = root["info"] as? [String: Any] ?? [:]
        let settings = root["settings"] as? [String: Any] ?? [:]
        let notes = (root["notes"] as? [[String: Any]] ?? []).reduce(into: [String: (String, String)]()) { d, n in
            if let id = n["id"] as? String { d[id] = ((n["name"] as? String) ?? "", (n["legend"] as? String) ?? "") }
        }
        var burgs: [Burg] = []
        for b in pack["burgs"] as? [[String: Any]] ?? [] {
            guard let n = b["name"] as? String, !n.isEmpty, (b["removed"] as? Bool) != true, let x = num(b["x"]), let y = num(b["y"]) else { continue }
            burgs.append(Burg(name: n, x: x, y: y, state: Int(num(b["state"]) ?? 0), capital: (num(b["capital"]) ?? 0) > 0,
                              population: num(b["population"]), port: (num(b["port"]) ?? 0) > 0))
        }
        var states: [State] = []
        for s in pack["states"] as? [[String: Any]] ?? [] {
            guard let id = num(s["i"]).map(Int.init), id > 0, let n = s["name"] as? String, !n.isEmpty, (s["removed"] as? Bool) != true else { continue }
            let pole = (s["pole"] as? [Any])?.compactMap(num)
            states.append(State(id: id, name: n, fullName: s["fullName"] as? String, form: (s["formName"] as? String) ?? (s["form"] as? String),
                                pole: pole?.count == 2 ? pole : nil, capital: num(s["capital"]).map(Int.init)))
        }
        var markers: [Marker] = []
        for m in pack["markers"] as? [[String: Any]] ?? [] {
            guard let i = num(m["i"]).map(Int.init), let x = num(m["x"]), let y = num(m["y"]) else { continue }
            let note = notes["marker\(i)"]
            let name = note?.0.isEmpty == false ? note!.0 : ((m["type"] as? String) ?? "Marker").capitalized
            markers.append(Marker(name: name, type: (m["type"] as? String) ?? "", x: x, y: y, legend: note.map { Migration.plain($0.1) }.flatMap { $0.isEmpty ? nil : $0 }))
        }
        let w = num(info["width"]) ?? num(settings["graphWidth"]) ?? (burgs.map(\.x).max() ?? 0) + 1
        let h = num(info["height"]) ?? num(settings["graphHeight"]) ?? (burgs.map(\.y).max() ?? 0) + 1
        return Map(name: (info["mapName"] as? String) ?? (settings["mapName"] as? String) ?? "Azgaar map", width: w, height: h,
                   distanceScale: num(settings["distanceScale"]) ?? 3, unit: (settings["distanceUnit"] as? String) ?? "mi",
                   burgs: burgs, states: states, markers: markers, version: (info["version"] as? String) ?? "")
    }

    /// What an import does on a map image of the given size: the scale to use if the map has none, the coordinates
    /// in miles for every burg, and the layers of realm names and markers.
    public struct Plan: Sendable {
        public var milesPerPixel: Double
        public var origin: [Double]
        public var places: [(burg: Burg, coords: (Double, Double), state: String?)]
        public var realms: MapLayer?
        public var markers: MapLayer?
    }

    public static func plan(_ a: Map, image: CGSize, map: AtlasMap?) -> Plan {
        // Azgaar's image export may be larger than its graph (a PNG at 2x): image pixels per Azgaar pixel
        let k = a.width > 0 ? Double(image.width) / a.width : 1
        let s = map?.milesPerPixel ?? (a.milesPerUnit / k)
        let o = map?.origin ?? [0, Double(image.height)]
        func coords(_ x: Double, _ y: Double) -> (Double, Double) { ((x * k - o[0]) * s, (o[1] - y * k) * s) }
        let names = Dictionary(uniqueKeysWithValues: a.states.map { ($0.id, $0.name) })
        let places = a.burgs.map { b -> (Burg, (Double, Double), String?) in
            let c = coords(b.x, b.y)
            return (b, ((c.0 * 10).rounded() / 10, (c.1 * 10).rounded() / 10), names[b.state])
        }
        var realms: MapLayer?
        let rf: [MapFeature] = a.states.compactMap { st in
            let p = st.pole ?? a.burgs.first { $0.state == st.id && $0.capital }.map { [$0.x, $0.y] }
            guard let p else { return nil }
            return MapFeature(id: "azgaar-state-\(st.id)", name: st.name, kind: .label, points: [[p[0] * k, p[1] * k]], note: st.fullName)
        }
        if !rf.isEmpty { realms = MapLayer(id: "azgaar-realms", name: "Realms (Azgaar)", color: MapLayer.palette[1], features: rf, source: "Azgaar") }
        var markers: MapLayer?
        let mf = a.markers.enumerated().map { i, m in
            MapFeature(id: "azgaar-marker-\(i)", name: m.name, kind: .label, points: [[m.x * k, m.y * k]], note: m.legend)
        }
        if !mf.isEmpty { markers = MapLayer(id: "azgaar-markers", name: "Markers (Azgaar)", color: MapLayer.palette[3], visible: false, features: mf, source: "Azgaar") }
        return Plan(milesPerPixel: s, origin: o, places: places, realms: realms, markers: markers)
    }

    /// Inbox findings: new burgs and realms as entries (places carry their coordinates), known places without
    /// coordinates get them as a proposal, the rest is known.
    public static func findings(_ a: Map, plan: Plan, world: World) -> [Finding] {
        var out: [Finding] = []
        let src = "Azgaar map"
        func known(_ n: String) -> Record? {
            let k = n.lowercased()
            return world.entities.first { $0.name.lowercased() == k || $0.list("aliases").contains { $0.lowercased() == k } }
        }
        for st in a.states {
            if let k = known(st.name) { var f = Finding(kind: .known, name: st.name, source: src, example: "realm"); f.entity = k.id; out.append(f); continue }
            var f = Finding(kind: .entry, name: st.name, source: src, example: [st.fullName, st.form].compactMap { $0 }.joined(separator: ", "))
            f.entityKind = "group"
            var note = "Realm on the Azgaar map"
            if let fn = st.fullName, fn != st.name { note += ": \(fn)" }
            f.details = ["note": note + "."]
            out.append(f)
        }
        for (b, c, state) in plan.places {
            let coords = String(format: "%.1f,%.1f", c.0, c.1)
            if let k = known(b.name) {
                if world.coords(k.id) == nil, k["kind"] == "place" {
                    var f = Finding(kind: .fact, name: k.name, source: src, example: "\(b.name) on the Azgaar map, at \(Int(c.0.rounded())), \(Int(c.1.rounded())) miles.")
                    f.entity = k.id; f.attribute = "coords"; f.value = coords; f.entityKind = "place"
                    out.append(f)
                } else {
                    var f = Finding(kind: .known, name: b.name, source: src, example: "burg"); f.entity = k.id; out.append(f)
                }
                continue
            }
            var parts: [String] = [b.capital ? "Capital" : "Town"]
            if let state { parts[0] += " of \(state)" }
            if let p = b.population, p > 0 { parts.append("population about \(Int((p * 1000).rounded()).formatted())") }
            if b.port { parts.append("port") }
            var f = Finding(kind: .entry, name: b.name, source: src, example: parts.joined(separator: ", "))
            f.entityKind = "place"
            f.details = ["note": parts.joined(separator: ", ") + ". From the Azgaar map.", "coords": coords]
            out.append(f)
        }
        return out
    }
}
