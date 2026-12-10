import Foundation
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// Atlas (plan M4): a map never changes without a decision. Each import is a numbered version with its SHA-256;
// the canonical version is locked, and a change to its file on disk is found the next time the Atlas opens.
// Places keep their coordinates in miles (the Guardian's travel rule reads them); a map only holds its scale and
// where coordinate 0,0 lies, so pinning a place on the map writes the place's coordinates.

public struct MapVersion: Codable, Equatable, Sendable, Identifiable {
    public var version: Int
    public var file: String          // relative to the world folder: maps/<map id>/v<n>-<name>
    public var sha256: String
    public var width: Int
    public var height: Int
    public var bytes: Int64
    public var note: String
    public var added: String         // ISO date on this Mac
    /// The world date from which this version shows the world (borders after a war); nil for a version without a date.
    public var from: String? = nil
    /// Globe (0.22): a land mask corrected by hand, relative to the world folder (white is land, the image's
    /// proportions); nil while the globe uses the automatic mask it keeps in Caches. See `LandMask`.
    public var landMask: String? = nil
    public var id: Int { version }

    public init(version: Int, file: String, sha256: String, width: Int, height: Int, bytes: Int64, note: String, added: String, from: String? = nil, landMask: String? = nil) {
        self.version = version; self.file = file; self.sha256 = sha256; self.width = width; self.height = height
        self.bytes = bytes; self.note = note; self.added = added; self.from = from; self.landMask = landMask
    }
}

public struct AtlasMap: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var versions: [MapVersion]
    public var canonical: Int        // version number
    public var locked: Bool
    public var milesPerPixel: Double?
    public var origin: [Double]?     // pixel of coordinate 0,0 (x right, y down in the image; coordinate y points north)
    /// Drawn layers over the map (regions, roads, labels), each feature valid for a span of world time.
    public var layers: [MapLayer]? = nil
    /// Cartographer (0.17): the Codex place this map shows (a country, a city, a building); nil for a world map.
    public var place: String? = nil
    /// The map this one lies on, and where: x, y, width in that map's image pixels (height follows the image).
    /// With both set and the parent calibrated, scale and coordinates pass down to this map.
    public var parent: String? = nil
    public var rect: [Double]? = nil

    public init(id: String, name: String, versions: [MapVersion], canonical: Int, locked: Bool, milesPerPixel: Double? = nil, origin: [Double]? = nil, layers: [MapLayer]? = nil,
                place: String? = nil, parent: String? = nil, rect: [Double]? = nil) {
        self.id = id; self.name = name; self.versions = versions; self.canonical = canonical; self.locked = locked
        self.milesPerPixel = milesPerPixel; self.origin = origin; self.layers = layers
        self.place = place; self.parent = parent; self.rect = rect
    }

    public var current: MapVersion? { versions.first { $0.version == canonical } ?? versions.last }
    public var calibrated: Bool { milesPerPixel != nil && origin?.count == 2 }

    /// Image pixel for coordinates in miles.
    public func pixel(_ c: (Double, Double)) -> CGPoint? {
        guard let s = milesPerPixel, s > 0, let o = origin, o.count == 2 else { return nil }
        return CGPoint(x: o[0] + c.0 / s, y: o[1] - c.1 / s)
    }

    /// Coordinates in miles for an image pixel.
    public func coords(_ p: CGPoint) -> (Double, Double)? {
        guard let s = milesPerPixel, s > 0, let o = origin, o.count == 2 else { return nil }
        return ((Double(p.x) - o[0]) * s, (o[1] - Double(p.y)) * s)
    }
}

public extension World {
    var maps: [AtlasMap] {
        get {
            guard let a = raw["maps"], let d = try? JSONEncoder().encode(a) else { return [] }
            return (try? JSONDecoder().decode([AtlasMap].self, from: d)) ?? []
        }
        set {
            if let d = try? JSONEncoder().encode(newValue), let v = try? JSONDecoder().decode(JSONValue.self, from: d) { raw["maps"] = v }
        }
    }

    /// Coordinates of a place in miles, if it has them.
    func coords(_ id: String?) -> (Double, Double)? {
        guard let a = entity(id)?.raw["coords"]?.array, a.count == 2, let x = a[0].number, let y = a[1].number else { return nil }
        return (x, y)
    }

    /// Travel speeds from world.json (miles a day), the default first.
    var travelSpeeds: [(name: String, milesPerDay: Double)] {
        guard let t = raw["travel"]?.object, let s = t["speeds"]?.object else { return [("horse", 30), ("foot", 20)] }
        let def = t["default"]?.string ?? "horse"
        return s.compactMap { k, v in v.number.map { (k, $0) } }.sorted { ($0.name == def ? 0 : 1, $0.name) < ($1.name == def ? 0 : 1, $1.name) }
    }
}

public enum Atlas {
    public static let tileSize = 512

    public static func sha256(of url: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var h = SHA256()
        while let chunk = try fh.read(upToCount: 4 << 20), !chunk.isEmpty { h.update(data: chunk) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func imageSize(_ url: URL) -> (Int, Int)? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    public static let imageTypes: [UTType] = [.png, .jpeg, .tiff, .heic, .webP, .pdf]

    /// Copy an image into the world as a new map or a new version of `into`. The copy is made read-only.
    public static func importImage(_ src: URL, world worldURL: URL, into existing: AtlasMap?, name: String, note: String, newID: String) throws -> AtlasMap {
        var image = src
        var tmp: URL?
        if src.pathExtension.lowercased() == "pdf" { image = try rasterizePDF(src); tmp = image }
        defer { if let tmp { try? FileManager.default.removeItem(at: tmp) } }
        guard let (w, h) = imageSize(image) else { throw CocoaError(.fileReadCorruptFile) }
        let id = existing?.id ?? newID
        let n = (existing?.versions.map(\.version).max() ?? 0) + 1
        let dir = worldURL.appendingPathComponent("maps/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = image.lastPathComponent.replacingOccurrences(of: "/", with: "-")
        let dest = dir.appendingPathComponent("v\(n)-\(safe)")
        try FileManager.default.copyItem(at: image, to: dest)
        try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: dest.path)
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let v = MapVersion(version: n, file: "maps/\(id)/\(dest.lastPathComponent)", sha256: try sha256(of: dest), width: w, height: h,
                           bytes: bytes, note: note, added: ISO8601DateFormatter().string(from: Date()))
        if var m = existing {
            // a new version keeps the scale only when the image has the same size
            if let old = m.current, old.width != w || old.height != h { m.milesPerPixel = nil; m.origin = nil }
            m.versions.append(v); m.canonical = n; m.locked = true
            return m
        }
        return AtlasMap(id: id, name: name, versions: [v], canonical: n, locked: true, milesPerPixel: nil, origin: nil)
    }

    /// First page of a PDF map at 300 dpi, longest side at most 16384 px.
    static func rasterizePDF(_ url: URL) throws -> URL {
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { throw CocoaError(.fileReadCorruptFile) }
        let box = page.getBoxRect(.mediaBox)
        let scale = min(300.0 / 72, 16384 / max(box.width, box.height))
        let w = Int(box.width * scale), h = Int(box.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale); ctx.drawPDFPage(page)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".png")
        guard let img = ctx.makeImage(), let d = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(d, img, nil)
        guard CGImageDestinationFinalize(d) else { throw CocoaError(.fileWriteUnknown) }
        return out
    }

    public enum Integrity: Equatable, Sendable { case unchanged, changed(String), missing }

    public static func check(_ v: MapVersion, world worldURL: URL) -> Integrity {
        let url = worldURL.appendingPathComponent(v.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let sha = try? sha256(of: url) else { return .missing }
        return sha == v.sha256 ? .unchanged : .changed(sha)
    }

    // MARK: tiles (built once per file, kept in Caches; they can always be rebuilt from the map)

    public static func tileDir(_ sha: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.framewright.lorewright/tiles/\(sha.prefix(32))", isDirectory: true)
    }

    public static func levels(width: Int, height: Int) -> Int {
        var l = 1
        while max(width, height) >> (l - 1) > tileSize { l += 1 }
        return l
    }

    public static func tileURL(_ sha: String, level: Int, x: Int, y: Int) -> URL {
        tileDir(sha).appendingPathComponent("\(level)/\(x)_\(y).jpg")
    }

    public static func hasTiles(_ v: MapVersion) -> Bool {
        FileManager.default.fileExists(atPath: tileDir(v.sha256).appendingPathComponent("done").path)
    }

    /// Hash-named tile pyramid: level 0 is full size, each next level half. Memory never holds two full-size copies.
    public static func buildTiles(_ v: MapVersion, world worldURL: URL) throws {
        if hasTiles(v) { return }
        let src = worldURL.appendingPathComponent(v.file)
        let w = v.width, h = v.height, n = levels(width: w, height: h)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        // Draw once into memory we own: cropping a lazily decoded image decodes it again for every tile (61 s against 3 s
        // for a 16K map). The decoder's own copy is released as soon as it is drawn.
        guard let base = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        try autoreleasepool {
            guard let isrc = CGImageSourceCreateWithURL(src as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let full = CGImageSourceCreateImageAtIndex(isrc, 0, nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            base.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let dir = tileDir(v.sha256)
        try? FileManager.default.removeItem(at: dir)
        guard var current = base.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        for level in 0..<n {
            let lw = max(1, w >> level), lh = max(1, h >> level)
            if level > 0 {
                guard let ctx = CGContext(data: nil, width: lw, height: lh, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
                ctx.interpolationQuality = .medium
                ctx.draw(current, in: CGRect(x: 0, y: 0, width: lw, height: lh))
                guard let next = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
                current = next
            }
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("\(level)"), withIntermediateDirectories: true)
            let cols = (lw + tileSize - 1) / tileSize, rows = (lh + tileSize - 1) / tileSize
            let img = current
            DispatchQueue.concurrentPerform(iterations: cols * rows) { i in
                let tx = i % cols, ty = i / cols
                let rect = CGRect(x: tx * tileSize, y: ty * tileSize, width: min(tileSize, lw - tx * tileSize), height: min(tileSize, lh - ty * tileSize))
                guard let tile = img.cropping(to: rect),
                      let d = CGImageDestinationCreateWithURL(tileURL(v.sha256, level: level, x: tx, y: ty) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
                else { return }
                CGImageDestinationAddImage(d, tile, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
                CGImageDestinationFinalize(d)
            }
        }
        FileManager.default.createFile(atPath: dir.appendingPathComponent("done").path, contents: Data())
    }

    // MARK: journeys and travel

    public struct Stop: Sendable, Equatable {
        public var scene: String, title: String, place: String, day: Int
    }

    /// Where a person is, scene by scene in world order, up to a day.
    public static func journey(of person: String, world: World, scenes: [Scene], until day: Int) -> [Stop] {
        let cal = world.calendar
        var stops: [Stop] = []
        for s in scenes {
            guard s.present.contains(person) || s.pov == person, let p = s.place, let d = cal.day(s.date), d <= day else { continue }
            stops.append(Stop(scene: s.id, title: s.title, place: p, day: d))
        }
        stops.sort { $0.day < $1.day }
        // one stop per stay: consecutive scenes in the same place collapse
        var out: [Stop] = []
        for s in stops where out.last?.place != s.place { out.append(s) }
        return out
    }

    public static func miles(_ a: (Double, Double), _ b: (Double, Double)) -> Double { hypot(b.0 - a.0, b.1 - a.1) }

    /// The checks lw-check runs (no app needed).
    public static func selftest() -> (passed: Int, total: Int, failures: [String]) {
        var fails: [String] = [], total = 0
        func ok(_ c: Bool, _ name: String) { total += 1; if !c { fails.append(name) } }
        let m = AtlasMap(id: "m", name: "M", versions: [], canonical: 1, locked: true, milesPerPixel: 0.5, origin: [1000, 800])
        let p = m.pixel((100, 50))!
        ok(p == CGPoint(x: 1200, y: 700), "pixel from coordinates")
        let c = m.coords(p)!
        ok(abs(c.0 - 100) < 1e-9 && abs(c.1 - 50) < 1e-9, "coordinates round trip")
        ok(AtlasMap(id: "x", name: "x", versions: [], canonical: 1, locked: true).pixel((1, 1)) == nil, "no scale, no pixel")
        ok(levels(width: 16384, height: 12288) == 6, "tile levels of a 16K map")
        ok(abs(miles((0, 0), (3, 4)) - 5) < 1e-9, "distance in miles")
        return (total - fails.count, total, fails)
    }
}
