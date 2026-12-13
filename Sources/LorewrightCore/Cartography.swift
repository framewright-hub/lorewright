import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Cartographer (0.17): a map per place (a country, a region, a city, a building), the same Atlas map with its
// versions, layers in time and drawing, pinned to a Codex entry. A map placed on the map above it takes its scale
// and coordinates from it, so a district pinned on a city map gets coordinates in miles like every other place,
// and the Guardian's travel rule reads them. The tree of places follows Part of and the continent of an entry.

public enum Cartography {
    public static let placeKinds: Set<String> = ["continent", "state", "place"]

    // MARK: maps of places

    public static func map(of place: String, in w: World) -> AtlasMap? { w.maps.first { $0.place == place } }

    /// The world maps: maps not pinned to a place.
    public static func worldMaps(_ w: World) -> [AtlasMap] { w.maps.filter { $0.place == nil } }

    /// A map with the scale and origin it takes from the map it lies on. A map placed on a calibrated parent
    /// always follows the parent; a map without a place on a parent keeps its own calibration.
    public static func effective(_ m: AtlasMap, in maps: [AtlasMap]) -> AtlasMap {
        var seen = Set<String>()
        func cal(_ m: AtlasMap) -> (Double, [Double])? {
            guard seen.insert(m.id).inserted else { return nil }
            if let pid = m.parent, let r = m.rect, r.count == 3, r[2] > 0, let p = maps.first(where: { $0.id == pid }), let w = m.current?.width, w > 0,
               let (ps, po) = cal(p) {
                let s = ps * r[2] / Double(w)
                // the child's pixel 0,0 is the parent's pixel r.x, r.y
                let c0 = ((r[0] - po[0]) * ps, (po[1] - r[1]) * ps)
                return (s, [-c0.0 / s, c0.1 / s])
            }
            if let s = m.milesPerPixel, s > 0, let o = m.origin, o.count == 2 { return (s, o) }
            return nil
        }
        var out = m
        if m.parent != nil, m.rect != nil, let (s, o) = cal(m) { out.milesPerPixel = s; out.origin = o }
        return out
    }

    /// What is stored for a map: a map that follows its parent keeps no scale of its own.
    public static func stored(_ m: AtlasMap, in maps: [AtlasMap]) -> AtlasMap {
        var out = m
        if m.parent != nil, m.rect != nil, effective(m, in: maps).calibrated { out.milesPerPixel = nil; out.origin = nil }
        return out
    }

    /// Places a map on another one: two corners in the parent's pixels. The height follows the child's image.
    public static func place(_ child: String, on parent: String, from a: CGPoint, to b: CGPoint, in w: inout World) throws {
        var maps = w.maps
        guard let i = maps.firstIndex(where: { $0.id == child }), maps.contains(where: { $0.id == parent }) else { throw Geography.Refusal("Both maps must exist.") }
        guard child != parent else { throw Geography.Refusal("A map cannot lie on itself.") }
        // no circles: the parent must not lie (directly or not) on the child
        var cur: String? = parent, guardN = 0
        while let c = cur, guardN < 50 {
            if c == child { throw Geography.Refusal("\(maps[i].name) already holds that map; it cannot also lie on it.") }
            cur = maps.first { $0.id == c }?.parent; guardN += 1
        }
        let x = min(a.x, b.x), width = abs(b.x - a.x)
        guard width >= 4 else { throw Geography.Refusal("Drag a larger frame: it is only \(Int(width)) pixels wide.") }
        let y = min(a.y, b.y)
        maps[i].parent = parent
        maps[i].rect = [Double(x), Double(y), Double(width)]
        maps[i] = stored(maps[i], in: maps)
        w.maps = maps
    }

    /// The frame of a child map on its parent, in the parent's pixels.
    public static func frame(of m: AtlasMap) -> CGRect? {
        guard let r = m.rect, r.count == 3, let v = m.current, v.width > 0 else { return nil }
        return CGRect(x: r[0], y: r[1], width: r[2], height: r[2] * Double(v.height) / Double(v.width))
    }

    /// Maps that lie on a map.
    public static func children(of mapID: String, in w: World) -> [AtlasMap] { w.maps.filter { $0.parent == mapID }.sorted { $0.name < $1.name } }

    public static let gridNote = "Globe placement grid"

    /// A calibrated 2:1 frame for authors starting with separate maps. The grid
    /// stays in the Atlas. On the globe only maps placed on it supply terrain.
    public static func placementGrid(in w: World, folder: URL) throws -> AtlasMap {
        guard worldMaps(w).isEmpty else { throw Geography.Refusal("This world already has a base map.") }
        let sheet = try blankSheet(named: "World Grid", width: 4096, height: 2048)
        defer { try? FileManager.default.removeItem(at: sheet.deletingLastPathComponent()) }
        var id = "map-world-grid"
        while w.maps.contains(where: { $0.id == id }) { id += "-1" }
        var grid = try Atlas.importImage(sheet, world: folder, into: nil, name: "World Grid", note: gridNote, newID: id)
        grid.milesPerPixel = Globe.setup(w).circumference / 4096
        grid.origin = [2048, 1024]
        return grid
    }

    /// A plain sheet to draw on when there is no image of a place yet: parchment with a faint grid. Written to a
    /// temporary PNG that the Atlas import then locks like any other map.
    public static func blankSheet(named name: String = "Sheet", width: Int = 2400, height: Int = 1600) throws -> URL {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.90, blue: 0.82, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.50, blue: 0.40, alpha: 0.22)); ctx.setLineWidth(1)
        for x in stride(from: 0, through: width, by: 100) { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: height)) }
        for y in stride(from: 0, through: height, by: 100) { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: width, y: y)) }
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.45, green: 0.40, blue: 0.30, alpha: 0.6)); ctx.setLineWidth(6)
        ctx.stroke(CGRect(x: 3, y: 3, width: width - 6, height: height - 6))
        guard let img = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        // the file name becomes the version's file name in the world folder, so it carries the place's name
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lorewright-sheet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("\(safe).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    // MARK: the tree of places

    public struct Node: Identifiable, Hashable, Sendable {
        public let id: String
        public let depth: Int
        public let kind: String
        public let hasMap: Bool
    }

    /// The place an entry lies in on a day: its Part of or Vassal of parent when that is a place, a state or a
    /// continent; otherwise its continent. A state ruled by a house lies on its continent, not in the house.
    /// States by their capital, for callers that ask for many parents at once.
    public static func capitals(_ w: World) -> [String: [Record]] {
        var out: [String: [Record]] = [:]
        for st in w.entities where st.kind == "state" { if let c = st["capital"], c != st.id { out[c, default: []].append(st) } }
        return out
    }

    public static func parent(of id: String, on day: Int, in w: World, links: [String: Realms.Link]? = nil, capitals: [String: [Record]]? = nil) -> String? {
        let ls = links ?? Realms.links(w, on: day).links
        var cur = id, n = 0
        while let l = ls[cur], n < 30 {
            if let p = w.entity(l.parent), placeKinds.contains(p.kind), l.kind != "ruledBy" { return p.id }
            // a house or a group in between: go on to its own parent
            if let p = w.entity(l.parent), !placeKinds.contains(p.kind) { cur = p.id; n += 1; continue }
            break
        }
        // a capital lies in its state
        let states = capitals.map { $0[id] ?? [] } ?? w.entities.filter { $0.kind == "state" && $0["capital"] == id && $0.id != id }
        if let st = states.first, w.exists(st, on: day) { return st.id }
        if let c = w.entity(id)?["continent"], c != id, w.entity(c)?.kind == "continent" { return c }
        return nil
    }

    /// Continents, then states and places under them, depth first; entries with no place above come last.
    public static func tree(_ w: World, on day: Int) -> [Node] {
        let ls = Realms.links(w, on: day).links, caps = capitals(w)
        let members = w.entities.filter { placeKinds.contains($0.kind) }
        let mapped = Set(w.maps.compactMap(\.place))
        var children: [String: [Record]] = [:], roots: [Record] = []
        for e in members {
            if let p = parent(of: e.id, on: day, in: w, links: ls, capitals: caps) { children[p, default: []].append(e) } else { roots.append(e) }
        }
        func order(_ a: Record, _ b: Record) -> Bool {
            let rank = ["continent": 0, "state": 1, "place": 2]
            return (rank[a.kind] ?? 3, a.name) < (rank[b.kind] ?? 3, b.name)
        }
        var out: [Node] = [], seen = Set<String>()
        func walk(_ e: Record, _ d: Int) {
            guard seen.insert(e.id).inserted else { return }
            out.append(Node(id: e.id, depth: d, kind: e.kind, hasMap: mapped.contains(e.id)))
            for c in (children[e.id] ?? []).sorted(by: order) { walk(c, d + 1) }
        }
        for r in roots.sorted(by: order) { walk(r, 0) }
        return out
    }

    /// The way down to a place: World, its continent, its state, …, the place.
    public static func path(to id: String, on day: Int, in w: World) -> [String] {
        let ls = Realms.links(w, on: day).links
        var out = [id], cur = id
        while let p = parent(of: cur, on: day, in: w, links: ls), !out.contains(p), out.count < 30 { out.insert(p, at: 0); cur = p }
        return out
    }

    /// The nearest map at or above a place: its own map, else the map of the place it lies in, else a world map.
    public static func nearestMap(for id: String, on day: Int, in w: World) -> AtlasMap? {
        for p in path(to: id, on: day, in: w).reversed() { if let m = map(of: p, in: w) { return m } }
        return worldMaps(w).first
    }

    // MARK: borders from drawn regions

    public struct BorderProposal: Identifiable, Hashable, Sendable {
        public var id: String { "\(a)|\(b)" }
        public let a: String, b: String
        public let map: String
        public let regions: [String]
    }

    /// Regions drawn for two entries that touch on a map on a day, where the Geography has no border between
    /// the two yet. A proposal only: the author adds it, or not.
    public static func borderProposals(_ w: World, on day: Int, tolerance: Double = 0.012) -> [BorderProposal] {
        let cal = w.calendar
        var out: [String: BorderProposal] = [:]
        for m in w.maps {
            guard let v = m.current else { continue }
            let tol = tolerance * Double(max(v.width, v.height))
            let regions = m.features(on: day, calendar: cal).map(\.feature).filter { $0.kind == .region && $0.entity != nil && $0.points.count >= 3 }
            for i in regions.indices { for j in regions.indices where j > i {
                let ra = regions[i], rb = regions[j]
                guard let ea = ra.entity, let eb = rb.entity, ea != eb,
                      let xa = w.entity(ea), let xb = w.entity(eb),
                      Geography.borderKinds.contains(xa.kind), Geography.borderKinds.contains(xb.kind) else { continue }
                if Geography.borders(of: ea, in: w).contains(where: { Geography.other($0, than: ea) == eb }) { continue }
                guard touch(ra.cgPoints, rb.cgPoints, tol) else { continue }
                let (a, b) = ea < eb ? (ea, eb) : (eb, ea)
                if out["\(a)|\(b)"] == nil { out["\(a)|\(b)"] = BorderProposal(a: a, b: b, map: m.id, regions: [ra.name, rb.name]) }
            } }
        }
        return out.values.sorted { ((w.entity($0.a)?.name ?? ""), (w.entity($0.b)?.name ?? "")) < ((w.entity($1.a)?.name ?? ""), (w.entity($1.b)?.name ?? "")) }
    }

    /// Two polygons touch when an edge of one crosses an edge of the other, or a corner of one lies within the
    /// tolerance of the other's outline.
    static func touch(_ p: [CGPoint], _ q: [CGPoint], _ tol: Double) -> Bool {
        func edges(_ s: [CGPoint]) -> [(CGPoint, CGPoint)] { s.indices.map { (s[$0], s[($0 + 1) % s.count]) } }
        let ep = edges(p), eq = edges(q)
        for a in ep { for b in eq where cross(a.0, a.1, b.0, b.1) { return true } }
        for c in p { for e in eq where dist(c, e.0, e.1) <= tol { return true } }
        for c in q { for e in ep where dist(c, e.0, e.1) <= tol { return true } }
        return false
    }

    static func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func o(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> Double { Double((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)) }
        let d1 = o(a, b, c), d2 = o(a, b, d), d3 = o(c, d, a), d4 = o(c, d, b)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }

    static func dist(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), l = dx * dx + dy * dy
        guard l > 0 else { return hypot(Double(p.x - a.x), Double(p.y - a.y)) }
        let t = max(0, min(1, (Double(p.x - a.x) * dx + Double(p.y - a.y) * dy) / l))
        return hypot(Double(p.x) - (Double(a.x) + t * dx), Double(p.y) - (Double(a.y) + t * dy))
    }

    // MARK: checks

    /// A map pinned to an entry that is gone or is not a place, two maps for one place, a map on a parent that
    /// does not exist, a place whose pin lies outside the frame of its own place's map.
    public static func problems(_ w: World) -> [(entity: String, text: String)] {
        var out: [(String, String)] = []
        let maps = w.maps
        var byPlace: [String: [AtlasMap]] = [:]
        for m in maps {
            if let p = m.place {
                byPlace[p, default: []].append(m)
                if w.entity(p) == nil { out.append((m.id, "The map “\(m.name)” belongs to an entry that no longer exists.")) }
                else if !placeKinds.contains(w.entity(p)!.kind) { out.append((p, "The map “\(m.name)” belongs to \(w.entity(p)!.name), which is not a place, a state or a continent.")) }
            }
            if let pid = m.parent, !maps.contains(where: { $0.id == pid }) { out.append((m.place ?? m.id, "The map “\(m.name)” lies on a map that no longer exists.")) }
        }
        for (p, ms) in byPlace where ms.count > 1 { out.append((p, "\(w.entity(p)?.name ?? p) has \(ms.count) maps: \(ms.map(\.name).joined(separator: ", ")). Cartographer opens only the first.")) }
        // a place inside a mapped place should lie inside that map's frame
        let day = w.calendar.dayRange?.upperBound ?? Int.max / 4
        for m in maps where m.place != nil && m.parent != nil {
            let e = effective(m, in: maps)
            guard e.calibrated, let v = e.current else { continue }
            let inside = Realms.links(w, on: day).links.filter { $0.value.parent == m.place && $0.value.kind != "ruledBy" }.map(\.key)
            for id in inside {
                guard let c = w.coords(id), let px = e.pixel(c) else { continue }
                if px.x < 0 || px.y < 0 || px.x > CGFloat(v.width) || px.y > CGFloat(v.height) {
                    out.append((id, "\(w.entity(id)?.name ?? id) is part of \(w.entity(m.place!)?.name ?? ""), but its pin lies outside the map “\(m.name)”."))
                }
            }
        }
        return out
    }
}
