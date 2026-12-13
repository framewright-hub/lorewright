import Foundation
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import Vision
import CoreML

// Globe land (0.22): a map image holds more than land. Its frame, title cartouche, compass rose, scale bar and the
// parchment around the coast are drawing, not geography, and on the planet they lie over the sea and over other
// maps. A land mask is the part of a map version that is land; the globe draws a map only through its mask.
//
// The mask is worked out from the image itself, with the map's drawn regions only as a seed:
//   1. seed: the region of the map's own place (for a world map: its continents), shrunk well inside its border;
//   2. colours: the land is learnt from the seed, the sea from a ring just inside the image edge;
//   3. ink: pixels clearly darker than their neighbourhood (coastlines, frame lines, boxes) stop the fill;
//   4. fill from the seed over pixels nearer the land than the sea;
//   5. close: the coastline stroke and small things drawn on land (trees, towns, names) join the land, big holes
//      in parchment colour do not; only parts joined to the seed are kept, so a compass or cartouche at sea falls off;
//   6. a box Vision finds with the map's title or a scale in it is taken out (a cartouche that touches the coast);
//   7. the edge is softened.
// A map of a town or a building is nearly all land: its mask is a soft disc that leaves the corners (where the
// cartouche, compass and scale sit) and the frame out, less the boxes of step 6.
// An automatic mask is derived data: it is kept in Caches under the image's SHA-256, the seed and the algorithm
// version, and can always be made again. A mask corrected by hand lives in the world (`MapVersion.landMask`).

public struct LandMaskSource: Equatable, Sendable {
    public var mapID: String
    public var name: String
    /// The image, relative to the world folder, with its SHA-256 and size.
    public var file: String
    public var sha256: String
    public var width: Int
    public var height: Int
    /// Land regions of the map in its image pixels; empty for a map of a point (a town, a building).
    public var seeds: [[CGPoint]]
    /// A mask file in the world (corrected by hand); it wins over the automatic one.
    public var edited: String?

    public init(mapID: String, name: String, file: String, sha256: String, width: Int, height: Int, seeds: [[CGPoint]], edited: String? = nil) {
        self.mapID = mapID; self.name = name; self.file = file; self.sha256 = sha256; self.width = width; self.height = height
        self.seeds = seeds; self.edited = edited
    }

    /// A named island or an unoutlined regional map can supply land the base image lacks.
    public var outlineFromImage = false

    /// A map of a point: no region of its own to grow land from.
    public var point: Bool { seeds.isEmpty }
}

public enum LandMask {
    /// Raised when the way masks are worked out changes, so old automatic masks are made again.
    public static let algorithm = 7
    /// Long side of a computed mask in pixels; the globe stretches it over the image. The steps are tuned at this
    /// size (a coastline is a few pixels wide here), so a larger image is read at this size too.
    public static let maxSide = 1000

    // MARK: sources

    /// Kinds of Codex entries whose drawn regions are land.
    static let landKinds: Set<String> = ["continent", "state", "place", "house", "region"]

    /// What the mask of a map's canonical version is made from.
    public static func source(_ m: AtlasMap, in w: World) -> LandMaskSource? {
        guard let v = m.current, v.width > 0, v.height > 0 else { return nil }
        var regions: [MapFeature] = []
        for l in m.layers ?? [] { for f in l.features where f.kind == .region && f.cgPoints.count >= 3 { regions.append(f) } }
        let own: [MapFeature]
        if let place = m.place {
            // the place's own region; one still standing (no end) is the shape on the map, an older one only if there is no other
            let all = regions.filter { $0.entity == place }
            own = all.contains { $0.until == nil } ? all.filter { $0.until == nil } : all
        } else {
            // a world map: its continents, else every land region still standing
            let cont = regions.filter { w.entity($0.entity)?.kind == "continent" }
            own = cont.isEmpty ? regions.filter { $0.until == nil && landKinds.contains(w.entity($0.entity)?.kind ?? "") } : cont
        }
        var source = LandMaskSource(mapID: m.id, name: m.name, file: v.file, sha256: v.sha256, width: v.width, height: v.height,
                              seeds: own.map(\.cgPoints), edited: v.landMask)
        if let entity = w.entity(m.place), own.isEmpty {
            let type = entity.raw["fields"]?.object?["Type"]?.string?.lowercased() ?? ""
            source.outlineFromImage = ["continent", "state", "region"].contains(entity.kind)
                || ["island", "archipelago", "region", "province"].contains(type)
        }
        return source
    }

    // MARK: cache

    public static func key(_ s: LandMaskSource) -> String {
        var h = SHA256()
        if s.point && !s.outlineFromImage { h.update(data: Data("soft-point".utf8)) }
        h.update(data: Data("\(algorithm)|\(s.outlineFromImage)|\(s.sha256)|\(s.width)x\(s.height)|\(s.name)".utf8))
        for p in s.seeds { for q in p { h.update(data: Data(String(format: "%.1f,%.1f;", q.x, q.y).utf8)) }; h.update(data: Data("|".utf8)) }
        return h.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public static func cacheDir() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("com.framewright.lorewright/landmask", isDirectory: true)
    }

    public static func cacheURL(_ s: LandMaskSource) -> URL { cacheDir().appendingPathComponent(key(s) + ".png") }

    /// The mask file to use: the corrected one in the world, else the automatic one in Caches (made now if missing).
    /// Runs the whole computation when there is no mask yet, so call it off the main thread.
    public static func ensure(_ s: LandMaskSource, world folder: URL) -> URL? {
        if let e = s.edited {
            let u = folder.appendingPathComponent(e)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        let u = cacheURL(s)
        if FileManager.default.fileExists(atPath: u.path) { return u }
        guard let img = loadImage(folder.appendingPathComponent(s.file), maxSide: maxSide), let mask = compute(img, s) else { return nil }
        try? FileManager.default.createDirectory(at: cacheDir(), withIntermediateDirectories: true)
        let tmp = u.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).png")
        guard write(mask, to: tmp) else { return nil }
        _ = try? FileManager.default.replaceItemAt(u, withItemAt: tmp)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Every map's mask made ahead, off the main thread, so the globe opens with them ready. One run at a time;
    /// a run asked for while one is going starts again when it ends, with the world as it is then.
    public static func warm(_ w: World, world folder: URL) {
        let sources = w.maps.compactMap { source($0, in: w) }
        warmLock.lock(); defer { warmLock.unlock() }
        if warming { pending = (sources, folder); return }
        warming = true
        DispatchQueue.global(qos: .utility).async { runWarm(sources, folder) }
    }

    private static let warmLock = NSLock()
    nonisolated(unsafe) private static var warming = false
    nonisolated(unsafe) private static var pending: ([LandMaskSource], URL)?

    private static func runWarm(_ sources: [LandMaskSource], _ folder: URL) {
        for s in sources { autoreleasepool { _ = ensure(s, world: folder) } }
        warmLock.lock()
        let next = pending; pending = nil
        if next == nil { warming = false }
        warmLock.unlock()
        if let (s, f) = next { runWarm(s, f) }
    }

    /// A problem with a mask corrected by hand, for the world check: missing, outside the world's maps, unreadable,
    /// or not in the proportions of its image. Nil when the version has no such mask or it is fine.
    public static func problem(_ v: MapVersion, world folder: URL) -> String? {
        guard let f = v.landMask else { return nil }
        if !f.hasPrefix("maps/") || f.contains("..") { return "land mask \(f) must lie in the world's maps folder" }
        let u = folder.appendingPathComponent(f)
        guard FileManager.default.fileExists(atPath: u.path) else { return "land mask \(f) is missing" }
        guard let (mw, mh) = Atlas.imageSize(u), mw > 0, mh > 0 else { return "land mask \(f) is not an image" }
        let a = Double(mw) / Double(mh), b = Double(v.width) / Double(max(1, v.height))
        if abs(a - b) / b > 0.02 { return "land mask \(f) is \(mw)×\(mh), not in the proportions of the map (\(v.width)×\(v.height))" }
        return nil
    }

    // MARK: computing

    /// A grey mask (white is land) of the image's size. The seeds are in pixels of the full-size image (`s.width`).
    public static func compute(_ image: CGImage, _ s: LandMaskSource) -> CGImage? {
        var image = image
        if max(image.width, image.height) > maxSide {
            let k = Double(maxSide) / Double(max(image.width, image.height))
            let w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = c.makeImage() else { return nil }
            image = small
        }
        let W = image.width, H = image.height
        guard W > 8, H > 8, let px = rgba(image) else { return nil }
        let sc = Double(W) / Double(max(1, s.width))
        // a map whose land cannot be grown (no seed inside the image, no land colour) is treated as a map of a point
        // A cut-out already carries its own coastline. Keep even disconnected islands.
        if image.alphaInfo != .none, let original = rgba(image, background: false),
           stride(from: 3, to: original.count, by: 4).contains(where: { original[$0] < 16 }) {
            return gray(stride(from: 3, to: original.count, by: 4).map { original[$0] == 0 ? 0 : 255 }, W, H)
        }
        // A town plan has no coastline. Fade its margins into the surrounding
        // countryside without bringing the legend or the border onto the globe.
        if s.point && !s.outlineFromImage {
            let space = CGColorSpaceCreateDeviceGray()
            guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: 0),
                  let ramp = CGGradient(colorSpace: space, colorComponents: [1, 1, 0.5, 1, 0, 1],
                                        locations: [0, 0.45, 1], count: 3) else { return nil }
            c.scaleBy(x: CGFloat(W), y: CGFloat(H))
            let center = CGPoint(x: 0.5, y: 0.5)
            c.drawRadialGradient(ramp, startCenter: center, startRadius: 0.23,
                                 endCenter: center, endRadius: 0.365, options: [.drawsBeforeStartLocation])
            return c.makeImage()
        }
        var seeds = s.seeds.map { $0.map { CGPoint(x: Double($0.x) * sc, y: Double($0.y) * sc) } }
        if seeds.isEmpty && s.outlineFromImage {
            seeds = [[CGPoint(x: W*4/10, y: H*4/10), CGPoint(x: W*6/10, y: H*4/10),
                      CGPoint(x: W*6/10, y: H*6/10), CGPoint(x: W*4/10, y: H*6/10)]]
        }
        var m = seeds.isEmpty ? disc(W, H) : (grow(px, W, H, seeds: seeds) ?? disc(W, H))
        for r in decorations(image, title: s.name) { cut(&m, W, H, r) }
        var soft = blur(m.map { $0 ? UInt8(255) : 0 }, W, H, radius: max(1, W / 600))
        // land cut off by the edge of the image fades out over 3% of the width, so a cropped map melts into its parent
        let ramp = Double(max(4, W * 3 / 100)), inset = Double(max(2, W / 60))
        for y in 0..<H { for x in 0..<W {
            let e = Double(min(x, y, W - 1 - x, H - 1 - y)) - inset
            if e < ramp { soft[y * W + x] = UInt8(Double(soft[y * W + x]) * max(0, e / ramp)) }
        } }
        return gray(soft, W, H)
    }

    /// Land grown from the seed regions (steps 1 to 5).
    static func grow(_ px: [UInt8], _ W: Int, _ H: Int, seeds polys: [[CGPoint]]) -> [Bool]? {
        let N = W * H
        let prior = fill(polys, W, H)
        let margin = max(2, W / 60), ring = max(8, W / 25), band = max(4, W / 40)
        let rough = morph(prior, W, H, band, dilate: false)
        // ink
        var lum = [Double](repeating: 0, count: N)
        for i in 0..<N { lum[i] = 0.3 * Double(px[i * 4]) + 0.59 * Double(px[i * 4 + 1]) + 0.11 * Double(px[i * 4 + 2]) }
        let local = boxMean(lum, W, H, radius: 6)
        var ink = [Bool](repeating: false, count: N)
        for i in 0..<N { ink[i] = lum[i] < local[i] - 28 }
        // Drawn regions are rough and can cross the coast into the sea or over a scale bar. The coastline splits the
        // seed into pieces; only the big ones are land (at least a fifth of the biggest), a sliver at sea is dropped.
        let pieces = components((0..<N).map { rough[$0] && !ink[$0] }, W, H)
        let biggest = pieces.map { $0.count }.max() ?? 0
        var seed = [Bool](repeating: false, count: N)
        for c in pieces where c.count * 5 >= biggest { for i in c { seed[i] = true } }
        // what is surely not sea: around the pieces kept, not around the regions as drawn (a dropped sliver at sea
        // must not hide that sea from the sea's colours)
        let farOut = morph(seed, W, H, band * 2, dilate: true)
        // colours
        func rgb(_ i: Int) -> SIMD3<Double> { SIMD3(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])) }
        var seaIdx: [Int] = [], landIdx: [Int] = []
        for y in 0..<H { for x in 0..<W {
            let i = y * W + x, e = min(x, y, W - 1 - x, H - 1 - y)
            if ink[i] { continue }
            if seed[i] { landIdx.append(i) } else if e > margin && e < margin + ring && !farOut[i] { seaIdx.append(i) }
        } }
        guard !landIdx.isEmpty else { return nil }
        let sea = kmeans(seaIdx.map(rgb), k: 3)
        let land = kmeans(landIdx.map(rgb), k: 6).filter { c in sea.allSatisfy { dist(c, $0) > 18 * 18 } }
        guard !land.isEmpty else { return nil }
        let tol = 60.0 * 60.0
        func isLand(_ p: SIMD3<Double>) -> Bool {
            let dl = land.map { dist(p, $0) }.min()!, ds = sea.map { dist(p, $0) }.min() ?? .infinity
            return dl < tol && dl < ds * 0.8
        }
        // fill, never into the frame
        var L = [Bool](repeating: false, count: N)
        var stack: [Int] = []
        for i in 0..<N where seed[i] { L[i] = true; stack.append(i) }
        while let i = stack.popLast() {
            let x = i % W, y = i / W
            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                guard nx >= margin, ny >= margin, nx < W - margin, ny < H - margin else { continue }
                let j = ny * W + nx
                if L[j] || ink[j] || !isLand(rgb(j)) { continue }
                L[j] = true; stack.append(j)
            }
        }
        // close, fill small holes and holes in land colour, keep what is joined to the seed
        L = morph(morph(L, W, H, 3, dilate: true), W, H, 3, dilate: false)
        for c in components(L.map { !$0 }, W, H) {
            if c.contains(where: { let x = $0 % W, y = $0 / W; return x == 0 || y == 0 || x == W - 1 || y == H - 1 }) { continue }
            var sum = SIMD3<Double>(0, 0, 0); for i in c { sum += rgb(i) }
            if c.count < N / 400 || isLand(sum / Double(c.count)) { for i in c { L[i] = true } }
        }
        var keep = [Bool](repeating: false, count: N)
        for c in components(L, W, H) where c.contains(where: { seed[$0] }) && c.count > N / 500 { for i in c { keep[i] = true } }
        return keep
    }

    /// A map of a point: an ellipse over the middle of the image, clear of the corners and the frame.
    static func disc(_ W: Int, _ H: Int) -> [Bool] {
        var m = [Bool](repeating: false, count: W * H)
        let cx = Double(W) / 2, cy = Double(H) / 2, rx = Double(W) * 0.42, ry = Double(H) * 0.42
        for y in 0..<H { for x in 0..<W {
            let dx = (Double(x) + 0.5 - cx) / rx, dy = (Double(y) + 0.5 - cy) / ry
            m[y * W + x] = dx * dx + dy * dy <= 1
        } }
        return m
    }

    /// Step 6: boxes holding the map's title or a scale (a cartouche, a scale bar), in image pixels with y down.
    public static func decorations(_ image: CGImage, title: String) -> [CGRect] {
        // boxes first; text is read only inside them (reading the whole map on the CPU takes about a second a map)
        let rects = VNDetectRectanglesRequest()
        rects.maximumObservations = 16; rects.minimumSize = 0.03; rects.minimumAspectRatio = 0.1; rects.quadratureTolerance = 10; rects.minimumConfidence = 0.5
        // On the CPU: on the Neural Engine the first request compiles the text model for about 45 s, and the globe
        // waits for its masks all that time.
        onCPU(rects)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([rects]) } catch { return [] }
        let W = Double(image.width), H = Double(image.height)
        let words = ["scale", "miles", "leagues", "legend", "kilometres", "kilometers"]
        let name = letters(title)
        var out: [CGRect] = []
        for o in rects.results ?? [] {
            let b = o.boundingBox
            guard b.width * b.height < 0.25 else { continue }    // most of the map: a frame, not a cartouche
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate; text.usesLanguageCorrection = false
            text.regionOfInterest = b.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            onCPU(text)
            guard (try? handler.perform([text])) != nil else { continue }
            let marked = (text.results ?? []).contains { t in
                let l = letters(t.topCandidates(1).first?.string ?? "")
                return (name.count >= 4 && l.count >= 4 && (l.contains(name) || name.contains(l))) || words.contains { l.contains($0) }
            }
            if marked { out.append(CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)) }
        }
        return out
    }

    static func onCPU(_ r: VNRequest) {
        guard let stages = try? r.supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) { try? r.setComputeDevice(cpu, for: stage) }
        }
    }

    static func letters(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter }) }

    static func cut(_ m: inout [Bool], _ W: Int, _ H: Int, _ r: CGRect) {
        let g = r.insetBy(dx: -Double(W) / 200, dy: -Double(W) / 200)
        let x0 = max(0, Int(g.minX)), x1 = min(W, Int(g.maxX.rounded(.up))), y0 = max(0, Int(g.minY)), y1 = min(H, Int(g.maxY.rounded(.up)))
        guard x0 < x1, y0 < y1 else { return }
        for y in y0..<y1 { for x in x0..<x1 { m[y * W + x] = false } }
    }

    // MARK: putting a mask to use

    /// The image with the mask as its alpha (land opaque, the rest clear). With `clip`, the mask is also cut by the
    /// parent's mask where the map lies on the parent: `rect` is x, y, width in the parent's image pixels and
    /// `parentSize` the parent's full image size, so a port does not paint over its parent's sea. `drawn` (see
    /// `drawnLand`) is land added by hand: it stays even where the parent shows sea.
    public static func apply(_ image: CGImage, mask: CGImage, clip: (mask: CGImage, rect: CGRect, parentSize: CGSize)? = nil, drawn: CGImage? = nil) -> CGImage? {
        let W = image.width, H = image.height
        guard let mctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        mctx.interpolationQuality = .high
        mctx.draw(mask, in: CGRect(x: 0, y: 0, width: W, height: H))
        if let c = clip, c.rect.width > 0, c.parentSize.width > 0 {
            // child pixels per parent pixel; the parent drawn so that `rect` covers the child exactly (CG y up)
            let k = Double(W) / Double(c.rect.width)
            let ph = Double(c.parentSize.height) * k, pw = Double(c.parentSize.width) * k
            let ox = -Double(c.rect.minX) * k, oyTop = -Double(c.rect.minY) * k
            mctx.setBlendMode(.multiply)
            mctx.draw(c.mask, in: CGRect(x: ox, y: Double(H) - oyTop - ph, width: pw, height: ph))
            if let drawn {
                mctx.setBlendMode(.lighten)
                mctx.draw(drawn, in: CGRect(x: 0, y: 0, width: W, height: H))
            }
        }
        guard let alpha = mctx.makeImage(),
              let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: W, height: H)
        ctx.clip(to: all, mask: alpha)
        ctx.draw(image, in: all)
        return ctx.makeImage()
    }

    /// Share of land in a mask (0...1), counting a pixel as land from half grey up.
    public static func landShare(_ mask: CGImage) -> Double {
        guard let g = grayBytes(mask) else { return 0 }
        return Double(g.filter { $0 >= 128 }.count) / Double(max(1, g.count))
    }

    /// Whether the pixel at a point of the full-size image (`size`) is land in the mask.
    public static func isLand(_ mask: CGImage, at p: CGPoint, imageSize size: CGSize) -> Bool {
        guard let g = grayBytes(mask), size.width > 0, size.height > 0 else { return false }
        let x = min(mask.width - 1, max(0, Int(Double(p.x) / Double(size.width) * Double(mask.width))))
        let y = min(mask.height - 1, max(0, Int(Double(p.y) / Double(size.height) * Double(mask.height))))
        return g[y * mask.width + x] >= 128
    }

    // MARK: pixels

    public static func loadImage(_ url: URL, maxSide: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                                          kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }

    /// Pixels row by row from the top, premultiplied RGBA. With `background`, drawn over white (alpha 255 everywhere).
    public static func rgba(_ img: CGImage, background: Bool = true) -> [UInt8]? {
        let W = img.width, H = img.height
        var px = [UInt8](repeating: 0, count: W * H * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            if background { c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H)) }
            c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
            return true
        }
        return ok ? px : nil     // row 0 is the top of the image
    }

    public static func grayBytes(_ img: CGImage) -> [UInt8]? {
        let W = img.width, H = img.height
        var g = [UInt8](repeating: 0, count: W * H)
        let ok = g.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H)); return true
        }
        return ok ? g : nil
    }

    public static func gray(_ g: [UInt8], _ W: Int, _ H: Int) -> CGImage? {
        var g = g
        return g.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.makeImage()
        }
    }

    public static func write(_ img: CGImage, to url: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, img, nil)
        return CGImageDestinationFinalize(d)
    }

    /// Polygons in image pixels (y down) filled into a mask.
    static func fill(_ polys: [[CGPoint]], _ W: Int, _ H: Int) -> [Bool] {
        var g = [UInt8](repeating: 0, count: W * H)
        g.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
            c.setFillColor(gray: 1, alpha: 1)
            for p in polys where p.count >= 3 { c.addLines(between: p); c.closePath() }
            c.fillPath()
        }
        return g.map { $0 > 127 }
    }

    /// Erosion or dilation by a square of side 2r+1, through an integral image.
    static func morph(_ m: [Bool], _ W: Int, _ H: Int, _ r: Int, dilate: Bool) -> [Bool] {
        var I = [Int32](repeating: 0, count: (W + 1) * (H + 1))
        for y in 0..<H { var row: Int32 = 0; for x in 0..<W { row += m[y * W + x] ? 1 : 0; I[(y + 1) * (W + 1) + x + 1] = I[y * (W + 1) + x + 1] + row } }
        var o = [Bool](repeating: false, count: W * H)
        for y in 0..<H { for x in 0..<W {
            let x0 = max(0, x - r), y0 = max(0, y - r), x1 = min(W, x + r + 1), y1 = min(H, y + r + 1)
            let s = I[y1 * (W + 1) + x1] - I[y0 * (W + 1) + x1] - I[y1 * (W + 1) + x0] + I[y0 * (W + 1) + x0]
            o[y * W + x] = dilate ? s > 0 : Int(s) == (x1 - x0) * (y1 - y0)
        } }
        return o
    }

    static func boxMean(_ v: [Double], _ W: Int, _ H: Int, radius r: Int) -> [Double] {
        var I = [Double](repeating: 0, count: (W + 1) * (H + 1))
        for y in 0..<H { var row = 0.0; for x in 0..<W { row += v[y * W + x]; I[(y + 1) * (W + 1) + x + 1] = I[y * (W + 1) + x + 1] + row } }
        var o = [Double](repeating: 0, count: W * H)
        for y in 0..<H { for x in 0..<W {
            let x0 = max(0, x - r), y0 = max(0, y - r), x1 = min(W, x + r + 1), y1 = min(H, y + r + 1)
            o[y * W + x] = (I[y1 * (W + 1) + x1] - I[y0 * (W + 1) + x1] - I[y1 * (W + 1) + x0] + I[y0 * (W + 1) + x0]) / Double((x1 - x0) * (y1 - y0))
        } }
        return o
    }

    static func blur(_ g: [UInt8], _ W: Int, _ H: Int, radius r: Int) -> [UInt8] {
        var v = g.map(Double.init)
        for _ in 0..<2 { v = boxMean(v, W, H, radius: r) }
        return v.map { UInt8(max(0, min(255, $0.rounded()))) }
    }

    static func components(_ m: [Bool], _ W: Int, _ H: Int) -> [[Int]] {
        var seen = [Bool](repeating: false, count: W * H), out: [[Int]] = []
        for s in 0..<(W * H) where m[s] && !seen[s] {
            var st = [s], c: [Int] = []; seen[s] = true
            while let i = st.popLast() {
                c.append(i)
                let x = i % W, y = i / W
                if x + 1 < W, m[i + 1], !seen[i + 1] { seen[i + 1] = true; st.append(i + 1) }
                if x > 0, m[i - 1], !seen[i - 1] { seen[i - 1] = true; st.append(i - 1) }
                if y + 1 < H, m[i + W], !seen[i + W] { seen[i + W] = true; st.append(i + W) }
                if y > 0, m[i - W], !seen[i - W] { seen[i - W] = true; st.append(i - W) }
            }
            out.append(c)
        }
        return out
    }

    static func dist(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { let d = a - b; return (d * d).sum() }

    static func kmeans(_ all: [SIMD3<Double>], k: Int) -> [SIMD3<Double>] {
        let s = stride(from: 0, to: all.count, by: max(1, all.count / 4000)).map { all[$0] }
        guard s.count >= k else { return s }
        var c = (0..<k).map { s[$0 * s.count / k] }
        for _ in 0..<12 {
            var sum = [SIMD3<Double>](repeating: .zero, count: k), n = [Double](repeating: 0, count: k)
            for p in s { let j = (0..<k).min { dist(p, c[$0]) < dist(p, c[$1]) }!; sum[j] += p; n[j] += 1 }
            for j in 0..<k where n[j] > 0 { c[j] = sum[j] / n[j] }
        }
        return c
    }
}

// MARK: correcting a mask by hand (Cartographer › Land for Globe)

/// A land mask being corrected: grey pixels, row 0 at the top, 255 land and 0 sea.
public struct LandMaskCanvas: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init?(_ mask: CGImage) {
        guard let g = LandMask.grayBytes(mask) else { return nil }
        width = mask.width; height = mask.height; pixels = g
    }

    public init(width: Int, height: Int, pixels: [UInt8]) { self.width = width; self.height = height; self.pixels = pixels }

    /// A round brush of `radius` mask pixels with a soft rim, from `a` to `b`.
    public mutating func stroke(from a: CGPoint, to b: CGPoint, radius r: Double, land: Bool) {
        let len = hypot(Double(b.x - a.x), Double(b.y - a.y))
        let steps = max(1, Int(ceil(len / max(1, r / 3))))
        for k in 0...steps {
            let t = Double(k) / Double(steps)
            dab(Double(a.x) + (Double(b.x) - Double(a.x)) * t, Double(a.y) + (Double(b.y) - Double(a.y)) * t, r, land)
        }
    }

    mutating func dab(_ cx: Double, _ cy: Double, _ r: Double, _ land: Bool) {
        let rim = max(1, r * 0.25)
        let x0 = max(0, Int(cx - r - 1)), x1 = min(width - 1, Int(cx + r + 1)), y0 = max(0, Int(cy - r - 1)), y1 = min(height - 1, Int(cy + r + 1))
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 { for x in x0...x1 {
            let d = hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy)
            guard d <= r else { continue }
            let k = min(1, (r - d) / rim)                    // 1 inside, falling to 0 at the rim
            let i = y * width + x, v = Double(pixels[i])
            pixels[i] = UInt8((land ? max(v, 255 * k) : min(v, 255 * (1 - k))).rounded())
        } }
    }

    /// A box (in mask pixels) made all land or all sea.
    public mutating func fill(_ r: CGRect, land: Bool) {
        let x0 = max(0, Int(r.minX.rounded(.down))), x1 = min(width, Int(r.maxX.rounded(.up))), y0 = max(0, Int(r.minY.rounded(.down))), y1 = min(height, Int(r.maxY.rounded(.up)))
        guard x0 < x1, y0 < y1 else { return }
        for y in y0..<y1 { for x in x0..<x1 { pixels[y * width + x] = land ? 255 : 0 } }
    }

    public var landShare: Double { Double(pixels.filter { $0 >= 128 }.count) / Double(max(1, pixels.count)) }

    public func image() -> CGImage? { LandMask.gray(pixels, width, height) }

    /// What the editor lays over the map: clear on land, the tint where the globe leaves the map out.
    public func overlay(red: UInt8 = 150, green: UInt8 = 20, blue: UInt8 = 30, alpha: Double = 0.62) -> CGImage? {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            let a = (1 - Double(pixels[i]) / 255) * alpha
            px[i * 4] = UInt8(Double(red) * a); px[i * 4 + 1] = UInt8(Double(green) * a); px[i * 4 + 2] = UInt8(Double(blue) * a); px[i * 4 + 3] = UInt8(255 * a)
        }
        return px.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }
}

public extension LandMask {
    enum EditError: LocalizedError {
        case noMap, noVersion, write
        public var errorDescription: String? {
            switch self {
            case .noMap: return "There is no such map."
            case .noVersion: return "The map has no image yet."
            case .write: return "The land mask could not be written."
            }
        }
    }

    /// Land a correction adds to the automatic mask: grey where the corrected mask is above the automatic one. The
    /// globe cuts a map by its parent's land so a rough guess never spills into the parent's sea; this land, drawn by
    /// the writer, is kept even there. Nil when nothing was added.
    static func drawnLand(_ edited: CGImage, automatic: CGImage) -> CGImage? {
        let W = edited.width, H = edited.height
        guard let e = grayBytes(edited), let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(automatic, in: CGRect(x: 0, y: 0, width: W, height: H))
        guard let raw = ctx.data else { return nil }
        let a = raw.bindMemory(to: UInt8.self, capacity: W * H)
        var out = [UInt8](repeating: 0, count: W * H), any = false
        for i in 0..<(W * H) where e[i] > a[i] &+ 8 && e[i] > a[i] { out[i] = e[i] - a[i]; any = true }
        return any ? gray(out, W, H) : nil
    }

    /// The mask the globe uses for a map now (corrected or automatic), worked out if needed. Off the main thread.
    static func current(_ m: AtlasMap, in w: World, world folder: URL) -> CGImage? {
        guard let s = source(m, in: w), let u = ensure(s, world: folder) else { return nil }
        return loadImage(u, maxSide: 4096)
    }

    /// The automatic mask, whatever correction there is.
    static func automatic(_ m: AtlasMap, in w: World, world folder: URL) -> CGImage? {
        guard var s = source(m, in: w) else { return nil }
        s.edited = nil
        guard let u = ensure(s, world: folder) else { return nil }
        return loadImage(u, maxSide: 4096)
    }

    /// Keeps a corrected mask with the map's canonical version: `maps/<map id>/v<n>-landmask-<stamp>.png`, a new name
    /// on every save so everything that shows it sees the change. The previous correction's file is removed.
    @discardableResult
    static func saveEdited(_ c: LandMaskCanvas, map id: String, in w: inout World, world folder: URL) throws -> String {
        var maps = w.maps
        guard let mi = maps.firstIndex(where: { $0.id == id }) else { throw EditError.noMap }
        guard let vi = maps[mi].versions.firstIndex(where: { $0.version == maps[mi].canonical }) ?? maps[mi].versions.indices.last else { throw EditError.noVersion }
        let v = maps[mi].versions[vi]
        let stamp = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
        let rel = "maps/\(id)/v\(v.version)-landmask-\(stamp).png"
        let dir = folder.appendingPathComponent("maps/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let img = c.image(), write(img, to: folder.appendingPathComponent(rel)) else { throw EditError.write }
        if let old = v.landMask, old != rel, old.hasPrefix("maps/"), !old.contains("..") { try? FileManager.default.removeItem(at: folder.appendingPathComponent(old)) }
        maps[mi].versions[vi].landMask = rel
        w.maps = maps
        return rel
    }

    /// Back to the automatic mask: the correction's file is removed.
    static func dropEdited(map id: String, in w: inout World, world folder: URL) {
        var maps = w.maps
        guard let mi = maps.firstIndex(where: { $0.id == id }), let vi = maps[mi].versions.firstIndex(where: { $0.version == maps[mi].canonical }) ?? maps[mi].versions.indices.last,
              let old = maps[mi].versions[vi].landMask else { return }
        if old.hasPrefix("maps/"), !old.contains("..") { try? FileManager.default.removeItem(at: folder.appendingPathComponent(old)) }
        maps[mi].versions[vi].landMask = nil
        w.maps = maps
    }
}
