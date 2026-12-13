import Foundation
import CoreGraphics

// Globe (0.18): the world as a planet. The globe only shows what the world already holds (the world map, the
// maps of places from Cartographer, drawn layers on the world date, places with coordinates); it is never a
// source of data. A world map twice as wide as high is taken as the whole planet (pole to pole, an
// equirectangular image, as Azgaar exports it). Any other world map lies on the planet as a patch: its centre
// at a latitude and longitude, its size from its scale in miles and the planet's circumference.

public struct GlobeSetup: Codable, Equatable, Sendable {
    /// Miles around the equator.
    public var circumference: Double
    /// Where the middle of a world map that is not the whole planet lies.
    public var lat: Double
    public var lon: Double

    public init(circumference: Double = 24_900, lat: Double = 35, lon: Double = 10) {
        self.circumference = circumference; self.lat = lat; self.lon = lon
    }
}

public struct LatLon: Equatable, Hashable, Sendable {
    public var lat: Double, lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
}

public enum Globe {
    public static let earthMiles = 24_900.0

    // MARK: setup

    /// The calibrated world map the globe is built from (the first world map; Cartographer maps are patches on it).
    public static func baseMap(_ w: World) -> AtlasMap? {
        let worlds = Cartography.worldMaps(w)
        return worlds.first { $0.calibrated } ?? worlds.first
    }

    /// A map whose image is twice as wide as high (within 5%) covers the whole planet.
    public static func isWholePlanet(_ m: AtlasMap?) -> Bool {
        guard let v = m?.current, v.height > 0 else { return false }
        let r = Double(v.width) / Double(v.height)
        return r > 1.9 && r < 2.1
    }

    public static func setup(_ w: World) -> GlobeSetup {
        if let o = w.raw["globe"], let d = try? JSONEncoder().encode(o), let s = try? JSONDecoder().decode(GlobeSetup.self, from: d), s.circumference > 0 { return s }
        var s = GlobeSetup()
        // a whole-planet map tells the size of the planet itself
        if let m = baseMap(w), isWholePlanet(m), let v = m.current, let mpp = m.milesPerPixel { s.circumference = Double(v.width) * mpp; s.lat = 0; s.lon = 0 }
        return s
    }

    public static func setSetup(_ s: GlobeSetup, in w: inout World) throws {
        guard s.circumference >= 100 else { throw GlobeError.reason("A planet must be at least 100 miles around.") }
        guard (-80...80).contains(s.lat), (-180...180).contains(s.lon) else { throw GlobeError.reason("Latitude runs from -80 to 80 and longitude from -180 to 180.") }
        if let d = try? JSONEncoder().encode(s), let v = try? JSONDecoder().decode(JSONValue.self, from: d) { w.raw["globe"] = v }
    }

    public enum GlobeError: LocalizedError {
        case reason(String)
        public var errorDescription: String? { if case .reason(let s) = self { return s }; return nil }
    }

    // MARK: projection

    /// Latitude and longitude of a pixel of the base map.
    public static func latLon(pixel p: CGPoint, base m: AtlasMap, setup s: GlobeSetup) -> LatLon? {
        guard let v = m.current, v.width > 0, v.height > 0 else { return nil }
        let W = Double(v.width), H = Double(v.height)
        if isWholePlanet(m) {
            return LatLon(90 - Double(p.y) / H * 180, Double(p.x) / W * 360 - 180)
        }
        // miles per pixel: the map's own scale, or the map spread over a sixth of the planet if it has none
        let mpp = m.milesPerPixel ?? (s.circumference / 6 / max(W, H))
        let deg = 360 / s.circumference
        let dy = (H / 2 - Double(p.y)) * mpp, dx = (Double(p.x) - W / 2) * mpp
        let lat = max(-89.9, min(89.9, s.lat + dy * deg))
        let lon = s.lon + dx * deg / max(0.05, cos(lat * .pi / 180))
        return LatLon(lat, wrap(lon))
    }

    /// The base map pixel of a latitude and longitude (the inverse of `latLon(pixel:)`).
    public static func pixel(_ ll: LatLon, base m: AtlasMap, setup s: GlobeSetup) -> CGPoint? {
        guard let v = m.current, v.width > 0, v.height > 0 else { return nil }
        let W = Double(v.width), H = Double(v.height)
        if isWholePlanet(m) { return CGPoint(x: (wrap(ll.lon) + 180) / 360 * W, y: (90 - ll.lat) / 180 * H) }
        let mpp = m.milesPerPixel ?? (s.circumference / 6 / max(W, H))
        let deg = 360 / s.circumference
        let dy = (ll.lat - s.lat) / deg, dx = wrap(ll.lon - s.lon) * max(0.05, cos(ll.lat * .pi / 180)) / deg
        return CGPoint(x: W / 2 + dx / mpp, y: H / 2 - dy / mpp)
    }

    /// What every projection needs, read from the world once (the maps are decoded from JSON on each read).
    public struct Frame: Sendable {
        public var maps: [AtlasMap]
        public var base: AtlasMap?
        public var setup: GlobeSetup
        public init(_ w: World) { maps = w.maps; base = Globe.baseMap(w); setup = Globe.setup(w) }
    }

    /// Latitude and longitude of coordinates in miles (a place), through the base map.
    public static func latLon(miles c: (Double, Double), in w: World) -> LatLon? { latLon(miles: c, Frame(w)) }

    public static func latLon(miles c: (Double, Double), _ f: Frame) -> LatLon? {
        guard let m = f.base, let p = m.pixel(c) else { return nil }
        return latLon(pixel: p, base: m, setup: f.setup)
    }

    /// Latitude and longitude of a pixel of any map: the base map directly, a placed map through its scale.
    public static func latLon(pixel p: CGPoint, on map: AtlasMap, in w: World) -> LatLon? { latLon(pixel: p, on: Cartography.effective(map, in: w.maps), Frame(w)) }

    /// The same with the map's effective calibration already worked out.
    static func latLon(pixel p: CGPoint, on e: AtlasMap, _ f: Frame) -> LatLon? {
        guard let base = f.base else { return nil }
        if e.id == base.id { return latLon(pixel: p, base: base, setup: f.setup) }
        // A frame is a pixel transform, even before the author calibrates the world in miles.
        if let location = basePixel(p, on: e, frame: f) {
            return latLon(pixel: location, base: base, setup: f.setup)
        }
        guard let c = e.coords(p), let bp = base.pixel(c) else { return nil }
        return latLon(pixel: bp, base: base, setup: f.setup)
    }

    public static func basePixel(_ p: CGPoint, on map: AtlasMap, frame f: Frame) -> CGPoint? {
        var q = p, current = map, visited = Set<String>()
        while current.id != f.base?.id {
            guard visited.insert(current.id).inserted, let parent = current.parent,
                  let next = f.maps.first(where: { $0.id == parent }),
                  let v = current.current, v.width > 0, let rect = Cartography.frame(of: current),
                  rect.size.width > 0 else { return nil }
            let scale = rect.width / Double(v.width)
            q = CGPoint(x: rect.minX + q.x * scale, y: rect.minY + q.y * scale)
            current = next
        }
        return q
    }

    /// Intersect a camera ray with the unit globe. Moving the camera, rather than a texture,
    /// keeps the same geographical point under the pointer across every map level.
    public static func ground(center: LatLon, altitude: Double, slope: CGPoint) -> LatLon? {
        let c = 1 + altitude, u = Double(slope.x), v = Double(slope.y)
        let discriminant = 1 - (u*u + v*v) * (c*c - 1)
        guard discriminant >= 0 else { return nil }
        let t = (c*c - 1) / (c + sqrt(discriminant))
        let a = center.lat * .pi / 180, b = center.lon * .pi / 180
        let up = (c-t)*sin(a) + t*v*cos(a), forward = (c-t)*cos(a) - t*v*sin(a)
        return latLon(vector: (forward*sin(b) + t*u*cos(b), up, forward*cos(b) - t*u*sin(b)))
    }

    public static func zoomCenter(_ center: LatLon, from old: Double, to new: Double, slope: CGPoint) -> LatLon {
        guard let target = ground(center: center, altitude: old, slope: slope) else { return center }
        var result = center
        for _ in 0..<6 {
            guard let actual = ground(center: result, altitude: new, slope: slope) else { return center }
            result.lat = min(89.99, max(-89.99, result.lat + target.lat - actual.lat))
            result.lon = wrap(result.lon + wrap(target.lon - actual.lon))
        }
        return result
    }

    public static func wrap(_ lon: Double) -> Double {
        var l = lon.truncatingRemainder(dividingBy: 360)
        if l > 180 { l -= 360 }
        if l < -180 { l += 360 }
        return l
    }

    /// A point on the unit sphere: y up through the north pole, longitude 0 facing +z.
    public static func vector(_ ll: LatLon, radius r: Double = 1) -> (x: Double, y: Double, z: Double) {
        let la = ll.lat * .pi / 180, lo = ll.lon * .pi / 180
        return (r * cos(la) * sin(lo), r * sin(la), r * cos(la) * cos(lo))
    }

    public static func latLon(vector v: (x: Double, y: Double, z: Double)) -> LatLon {
        let r = max(1e-9, (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot())
        return LatLon(asin(max(-1, min(1, v.y / r))) * 180 / .pi, atan2(v.x, v.z) * 180 / .pi)
    }

    /// Angle between two points, in degrees.
    public static func angle(_ a: LatLon, _ b: LatLon) -> Double {
        let p = vector(a), q = vector(b)
        return acos(max(-1, min(1, p.x * q.x + p.y * q.y + p.z * q.z))) * 180 / .pi
    }

    // MARK: what the globe shows

    public struct Patch: Identifiable, Equatable, Sendable {
        public var id: String          // map id
        public var name: String
        public var file: String        // canonical version, relative to the world folder
        public var place: String?
        public var depth: Int          // 0 for the world map, 1 for a map placed on it, …
        /// (n + 1) × (n + 1) corners, row by row from the image's top left.
        public var grid: [LatLon]
        public var n: Int
    }

    /// The world map (when it is not the whole planet) and every Cartographer map placed on it, as patches.
    public static func patches(_ w: World, n: Int = 24) -> [Patch] { patches(Frame(w), n: n) }

    public static func patches(_ f: Frame, n: Int = 24) -> [Patch] {
        guard let base = f.base else { return [] }
        var out: [Patch] = []
        guard n > 0 else { return [] }
        let children = Dictionary(grouping: f.maps, by: { $0.parent ?? "" })
        var seen = Set<String>()
        func add(_ m: AtlasMap, depth: Int, origin: CGPoint, scale: Double) {
            guard seen.insert(m.id).inserted, let v = m.current, v.width > 0, v.height > 0 else { return }
            if depth > 0 || !isWholePlanet(m) {
                var g: [LatLon] = []
                g.reserveCapacity((n + 1) * (n + 1))
                for j in 0...n {
                    for i in 0...n {
                        let p = CGPoint(x: origin.x + scale * Double(v.width) * Double(i) / Double(n),
                                        y: origin.y + scale * Double(v.height) * Double(j) / Double(n))
                        guard let ll = latLon(pixel: p, base: base, setup: f.setup) else { return }
                        g.append(ll)
                    }
                }
                out.append(Patch(id: m.id, name: m.name, file: v.file, place: m.place, depth: depth, grid: g, n: n))
            }
            for child in (children[m.id] ?? []).sorted(by: { $0.id < $1.id }) {
                guard let r = Cartography.frame(of: child), r.size.width > 0, let cv = child.current, cv.width > 0 else { continue }
                add(child, depth: depth + 1, origin: CGPoint(x: origin.x + scale*r.minX, y: origin.y + scale*r.minY),
                    scale: scale * r.width / Double(cv.width))
            }
        }
        add(base, depth: 0, origin: .zero, scale: 1)
        return out
    }

    public struct Pin: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var at: LatLon
        public var hasMap: Bool
    }

    /// Places with coordinates that exist on the day.
    public static func pins(_ w: World, on day: Int) -> [Pin] {
        let f = Frame(w)
        let mapped = Set(f.maps.compactMap(\.place))
        return w.entities.filter { $0.kind == "place" && w.exists($0, on: day) }.compactMap { e in
            guard let c = w.coords(e.id), let ll = latLon(miles: c, f) else { return nil }
            return Pin(id: e.id, name: e.name, at: ll, hasMap: mapped.contains(e.id))
        }.sorted { $0.name < $1.name }
    }

    public struct Line: Identifiable, Equatable, Sendable {
        public enum Kind: String, Sendable { case border, road }
        public var id: String
        public var name: String
        public var entity: String?
        public var kind: Kind
        public var color: String
        public var closed: Bool
        public var points: [LatLon]
    }

    /// Drawn regions (as borders) and lines (as roads and rivers) of every map on the globe, on the day.
    /// Layers hidden in the Atlas stay hidden here.
    public static func lines(_ w: World, on day: Int) -> [Line] {
        let f = Frame(w)
        guard let base = f.base else { return [] }
        let shown = Set([base.id] + patches(f, n: 1).map(\.id))
        var out: [Line] = []
        for m in f.maps where shown.contains(m.id) {
            let e = Cartography.effective(m, in: f.maps)
            for l in m.layers ?? [] where l.visible {
                for ft in l.features where ft.kind != .label && ft.visible(on: day, calendar: w.calendar) {
                    let pts = ft.cgPoints.compactMap { latLon(pixel: $0, on: e, f) }
                    guard pts.count >= 2 else { continue }
                    out.append(Line(id: m.id + "/" + ft.id, name: ft.name, entity: ft.entity, kind: ft.kind == .region ? .border : .road,
                                    color: l.color, closed: ft.kind == .region, points: densify(pts, closed: ft.kind == .region)))
                }
            }
        }
        return out
    }

    /// Points no more than `step` degrees apart, so a line follows the curve of the planet.
    public static func densify(_ p: [LatLon], closed: Bool, step: Double = 2) -> [LatLon] {
        guard p.count >= 2 else { return p }
        var out: [LatLon] = []
        let segs = closed ? p.count : p.count - 1
        for i in 0..<segs {
            let a = p[i], b = p[(i + 1) % p.count]
            let n = max(1, Int(ceil(angle(a, b) / step)))
            for k in 0..<n {
                let t = Double(k) / Double(n)
                let va = vector(a), vb = vector(b)
                out.append(latLon(vector: (va.x + (vb.x - va.x) * t, va.y + (vb.y - va.y) * t, va.z + (vb.z - va.z) * t)))
            }
        }
        if !closed, let l = p.last { out.append(l) }
        return out
    }

    public struct Label: Identifiable, Equatable, Sendable {
        /// 0 continents and seas (seen from far), 1 states, 2 places (seen from close).
        public var tier: Int
        public var id: String
        public var text: String
        public var at: LatLon
    }

    /// Names on the globe. A state sits at the middle of its drawn regions, or at its capital or the places in it;
    /// a continent and a sea at the middle of what lies in them or is drawn for them.
    public static func labels(_ w: World, on day: Int) -> [Label] {
        let pins = pins(w, on: day)
        let pinAt = Dictionary(pins.map { ($0.id, $0.at) }, uniquingKeysWith: { a, _ in a })
        var drawn: [String: [LatLon]] = [:]
        for l in lines(w, on: day) where l.closed { if let e = l.entity { drawn[e, default: []].append(contentsOf: l.points) } }
        func middle(_ p: [LatLon]) -> LatLon? {
            guard !p.isEmpty else { return nil }
            var x = 0.0, y = 0.0, z = 0.0
            for q in p { let v = vector(q); x += v.x; y += v.y; z += v.z }
            return latLon(vector: (x, y, z))
        }
        var out: [Label] = []
        var stateAt: [String: LatLon] = [:]
        let links = Realms.links(w, on: day).links, caps = Cartography.capitals(w)
        func path(_ id: String) -> [String] {
            var p = [id], seen: Set<String> = [id]
            while let up = Cartography.parent(of: p[0], on: day, in: w, links: links, capitals: caps), seen.insert(up).inserted { p.insert(up, at: 0) }
            return p
        }
        let paths = Dictionary(pins.map { ($0.id, path($0.id)) }, uniquingKeysWith: { a, _ in a })
        for s in w.entities where s.kind == "state" && w.exists(s, on: day) {
            let inside = pins.filter { paths[$0.id]?.contains(s.id) == true }.map(\.at)
            let capital = s["capital"].flatMap { pinAt[$0] }
            if let at = middle(drawn[s.id] ?? []) ?? capital ?? middle(inside) { stateAt[s.id] = at; out.append(Label(tier: 1, id: s.id, text: s.name, at: at)) }
        }
        for c in w.entities where (c.kind == "continent" || c.kind == "sea") && w.exists(c, on: day) {
            var pts = drawn[c.id] ?? []
            if pts.isEmpty, c.kind == "continent" {
                pts = stateAt.filter { Cartography.parent(of: $0.key, on: day, in: w, links: links, capitals: caps) == c.id }.map(\.value)
                if pts.isEmpty { pts = pins.filter { paths[$0.id]?.first == c.id }.map(\.at) }
            }
            if let at = middle(pts) { out.append(Label(tier: 0, id: c.id, text: c.name, at: at)) }
        }
        out += pins.map { Label(tier: 2, id: $0.id, text: $0.name, at: $0.at) }
        return out
    }

    /// The state, house or continent whose drawn region holds a point on the day (the smallest region wins).
    public static func region(at ll: LatLon, in w: World, on day: Int) -> String? {
        var best: (String, Double)?
        for l in lines(w, on: day) where l.closed {
            guard let e = l.entity, w.entity(e) != nil, contains(l.points, ll) else { continue }
            let area = l.points.map(\.lat).max()! - l.points.map(\.lat).min()!
            if best == nil || area < best!.1 { best = (e, area) }
        }
        return best?.0
    }

    /// Point in polygon on latitude and longitude (good for regions that do not cross the date line or a pole).
    public static func contains(_ poly: [LatLon], _ p: LatLon) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i], b = poly[j]
            if (a.lat > p.lat) != (b.lat > p.lat), p.lon < (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon { inside.toggle() }
            j = i
        }
        return inside
    }

    /// How far across the base map reaches on the planet, in degrees (360 for the whole planet).
    public static func extent(_ w: World) -> Double {
        let f = Frame(w)
        guard let m = f.base, let v = m.current else { return 360 }
        if isWholePlanet(m) { return 360 }
        let s = f.setup
        guard let a = latLon(pixel: .zero, base: m, setup: s), let b = latLon(pixel: CGPoint(x: v.width, y: v.height), base: m, setup: s) else { return 360 }
        return angle(a, b)
    }
}


extension Globe.Patch {
    public var center: LatLon { grid[(n / 2) * (n + 1) + n / 2] }

    /// Sum sampled arcs so broad maps and maps crossing 180° keep their actual footprint.
    public var spanDegrees: Double {
        let mid = n / 2
        var width = 0.0, height = 0.0
        for i in 0..<n {
            let a = mid * (n + 1) + i, b = i * (n + 1) + mid
            width += Globe.angle(grid[a], grid[a + 1])
            height += Globe.angle(grid[b], grid[b + n + 1])
        }
        return max(width, height)
    }

    public var fitAltitude: Double { min(2.6, max(0.00004, spanDegrees * .pi / 180 * 1.55)) }
}
