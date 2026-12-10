// Prototype: land mask of a Cartographer map from its drawn land regions plus colour refinement.
// usage: swift landmask.swift <world.json> <world folder> <map id> <out prefix>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let a = CommandLine.arguments
let world = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[1]))) as! [String: Any]
let folder = URL(fileURLWithPath: a[2]), mapID = a[3], out = a[4]
let ents = world["entities"] as! [[String: Any]]
var kind: [String: String] = [:]
for e in ents { if let id = e["id"] as? String { kind[id] = e["kind"] as? String } }
let map = (world["maps"] as! [[String: Any]]).first { $0["id"] as? String == mapID }!
let canon = map["canonical"] as! Int
let ver = (map["versions"] as! [[String: Any]]).first { $0["version"] as? Int == canon }!
let srcW = Double(ver["width"] as! Int), srcH = Double(ver["height"] as! Int)
let landKinds: Set<String> = ["continent", "state", "place", "house", "region"]
var polys: [[CGPoint]] = []
for l in (map["layers"] as? [[String: Any]]) ?? [] {
    for f in (l["features"] as? [[String: Any]]) ?? [] where f["kind"] as? String == "region" {
        guard let e = f["entity"] as? String, landKinds.contains(kind[e] ?? "") else { continue }
        if let own = map["place"] as? String { if e != own { continue } } else if kind[e] != "continent" { continue }
        if f["until"] != nil { continue }
        let pts = (f["points"] as! [[Double]]).map { CGPoint(x: $0[0], y: $0[1]) }
        if pts.count >= 3 { polys.append(pts) }
    }
}

// image, downscaled
let src = CGImageSourceCreateWithURL(folder.appendingPathComponent(ver["file"] as! String) as CFURL, nil)!
let maxSide = 1200
let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary)!
let W = img.width, H = img.height, sc = Double(W) / srcW
let cs = CGColorSpaceCreateDeviceRGB()
var px = [UInt8](repeating: 0, count: W * H * 4)
let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
// px row 0 = top of image (CGBitmapContext memory is top-down)

// prior: union of land regions
var prior = [UInt8](repeating: 0, count: W * H)
let mctx = CGContext(data: &prior, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
mctx.translateBy(x: 0, y: CGFloat(H)); mctx.scaleBy(x: 1, y: -1)   // image coordinates, y down
mctx.setFillColor(gray: 1, alpha: 1)
for p in polys { mctx.addLines(between: p.map { CGPoint(x: $0.x * sc, y: $0.y * sc) }); mctx.closePath() }
mctx.fillPath()
// memory row 0 is the bottom in a flipped context? CG bitmap memory is top-down; with the flip, image y=0 lands in memory row 0.
let P = prior.map { $0 > 127 }

func morph(_ m: [Bool], _ r: Int, dilate: Bool) -> [Bool] {
    var t = m, o = m
    for y in 0..<H { for x in 0..<W {
        var v = !dilate
        for k in max(0, x - r)...min(W - 1, x + r) { if m[y * W + k] == dilate { v = dilate; break } }
        t[y * W + x] = v } }
    for y in 0..<H { for x in 0..<W {
        var v = !dilate
        for k in max(0, y - r)...min(H - 1, y + r) { if t[k * W + x] == dilate { v = dilate; break } }
        o[y * W + x] = v } }
    return o
}
let band = max(6, W / 30)
let inner = morph(P, band, dilate: false), outer = morph(P, band, dilate: true)
let margin = W / 60

func rgb(_ i: Int) -> (Double, Double, Double) { (Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])) }
func d(_ p: (Double, Double, Double), _ q: (Double, Double, Double)) -> Double { let a = p.0 - q.0, b = p.1 - q.1, c = p.2 - q.2; return a * a + b * b + c * c }
func kmeans(_ idx: [Int], k: Int) -> [(Double, Double, Double)] {
    let s = stride(from: 0, to: idx.count, by: max(1, idx.count / 4000)).map { rgb(idx[$0]) }
    guard s.count >= k else { return s }
    var c = (0..<k).map { s[$0 * s.count / k] }
    for _ in 0..<12 {
        var sum = Array(repeating: (0.0, 0.0, 0.0, 0.0), count: k)
        for p in s { let j = (0..<k).min { d(p, c[$0]) < d(p, c[$1]) }!; sum[j].0 += p.0; sum[j].1 += p.1; sum[j].2 += p.2; sum[j].3 += 1 }
        for j in 0..<k where sum[j].3 > 0 { c[j] = (sum[j].0 / sum[j].3, sum[j].1 / sum[j].3, sum[j].2 / sum[j].3) }
    }
    return c
}
// ink: pixels clearly darker than their neighbourhood (coastlines, frame lines, cartouche boxes)
var lum = [Double](repeating: 0, count: W * H)
for i in 0..<(W * H) { let p = rgb(i); lum[i] = 0.3 * p.0 + 0.59 * p.1 + 0.11 * p.2 }
let R = 6
var integ = [Double](repeating: 0, count: (W + 1) * (H + 1))
for y in 0..<H { var row = 0.0; for x in 0..<W { row += lum[y * W + x]; integ[(y + 1) * (W + 1) + x + 1] = integ[y * (W + 1) + x + 1] + row } }
func mean(_ x: Int, _ y: Int) -> Double {
    let x0 = max(0, x - R), y0 = max(0, y - R), x1 = min(W, x + R + 1), y1 = min(H, y + R + 1)
    return (integ[y1 * (W + 1) + x1] - integ[y0 * (W + 1) + x1] - integ[y1 * (W + 1) + x0] + integ[y0 * (W + 1) + x0]) / Double((x1 - x0) * (y1 - y0))
}
var ink = [Bool](repeating: false, count: W * H)
for y in 0..<H { for x in 0..<W { let i = y * W + x; ink[i] = lum[i] < mean(x, y) - 28 } }
let seeds = morph(P, max(4, W / 40), dilate: false)
let farOut = morph(P, max(4, W / 40), dilate: true)
let ring = max(8, W / 25)
var seaIdx: [Int] = []
for y in 0..<H { for x in 0..<W {
    let i = y * W + x, e = min(x, y, W - 1 - x, H - 1 - y)
    if e > margin && e < margin + ring && !farOut[i] && !ink[i] { seaIdx.append(i) } } }
let seaC = kmeans(seaIdx, k: 3)
let landC = kmeans((0..<(W * H)).filter { seeds[$0] && !ink[$0] }, k: 6).filter { c in seaC.allSatisfy { d(c, $0) > 18 * 18 } }
let tol = 60.0 * 60.0
func isLand(_ p: (Double, Double, Double)) -> Bool {
    let dl = landC.map { d(p, $0) }.min() ?? .infinity, ds = seaC.map { d(p, $0) }.min() ?? .infinity
    return dl < tol && dl < ds * 0.8
}
print("sea", seaC.map { "\(Int($0.0)),\(Int($0.1)),\(Int($0.2))" }, "land", landC.map { "\(Int($0.0)),\(Int($0.1)),\(Int($0.2))" })
var L = [Bool](repeating: false, count: W * H)
var q = (0..<(W * H)).filter { seeds[$0] }
for i in q { L[i] = true }
while let i = q.popLast() {
    let x = i % W, y = i / W
    for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < W && ny < H {
        let j = ny * W + nx
        if L[j] || ink[j] { continue }
        let p = rgb(j)
        if !isLand(p) { continue }
        L[j] = true; q.append(j)
    }
}
// take in the coastline stroke and the small things drawn on land (trees, towns, names); keep big parchment holes out
L = morph(L, 3, dilate: true); L = morph(L, 3, dilate: false)
func comps(_ m: [Bool]) -> [[Int]] {
    var seen = [Bool](repeating: false, count: W * H), out: [[Int]] = []
    for s in 0..<(W * H) where m[s] && !seen[s] {
        var st = [s], c: [Int] = []; seen[s] = true
        while let i = st.popLast() { c.append(i); let x = i % W, y = i / W
            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < W && ny < H {
                let j = ny * W + nx; if m[j] && !seen[j] { seen[j] = true; st.append(j) } } }
        out.append(c)
    }
    return out
}
for c in comps(L.map { !$0 }) {
    let touchesEdge = c.contains { let x = $0 % W, y = $0 / W; return x == 0 || y == 0 || x == W - 1 || y == H - 1 }
    if touchesEdge { continue }
    var m = (0.0, 0.0, 0.0); for i in c { let p = rgb(i); m.0 += p.0; m.1 += p.1; m.2 += p.2 }
    let n = Double(c.count); let avg = (m.0 / n, m.1 / n, m.2 / n)
    let landLike = isLand(avg)
    if c.count < W * H / 400 || landLike { for i in c { L[i] = true } }
}
// drop specks: keep components holding at least 0.2% of the image
var keep = [Bool](repeating: false, count: W * H)
for c in comps(L) where c.count > W * H / 500 { for i in c { keep[i] = true } }
L = keep

// outputs: mask, prior overlay, composite on a sea colour
func save(_ data: inout [UInt8], _ w: Int, _ h: Int, gray: Bool, _ path: String) {
    let c = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * (gray ? 1 : 4), space: gray ? CGColorSpaceCreateDeviceGray() : cs,
                      bitmapInfo: gray ? 0 : CGImageAlphaInfo.premultipliedLast.rawValue)!
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
}
var comp = [UInt8](repeating: 255, count: W * H * 4), side = [UInt8](repeating: 255, count: W * H * 4)
var landPx = 0
for i in 0..<(W * H) {
    if L[i] { landPx += 1; comp[i * 4] = px[i * 4]; comp[i * 4 + 1] = px[i * 4 + 1]; comp[i * 4 + 2] = px[i * 4 + 2] }
    else { comp[i * 4] = 40; comp[i * 4 + 1] = 92; comp[i * 4 + 2] = 110 }
    // prior outline view: original dimmed outside prior
    let f = P[i] ? 1.0 : 0.35
    side[i * 4] = UInt8(Double(px[i * 4]) * f); side[i * 4 + 1] = UInt8(Double(px[i * 4 + 1]) * f); side[i * 4 + 2] = UInt8(Double(px[i * 4 + 2]) * f)
}
save(&comp, W, H, gray: false, out + "-mask.png")
save(&side, W, H, gray: false, out + "-prior.png")
print(mapID, "polys", polys.count, "size", W, H, "land", String(format: "%.1f%%", Double(landPx) / Double(W * H) * 100))
