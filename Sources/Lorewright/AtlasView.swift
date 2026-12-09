import SwiftUI
import AppKit
import QuartzCore
import ImageIO
import UniformTypeIdentifiers
import LorewrightCore

// MARK: - Map canvas (tiles as Core Animation layers, as measured in the stage 0 prototype: panning changes one transform)

struct MapPin: Equatable {
    var id: String, name: String, point: CGPoint, selected: Bool
}

final class MapNSView: NSView {
    var sha = ""
    var imgSize = CGSize.zero
    var levels = 1
    var scale: CGFloat = 0.1                 // view points per image pixel
    var offset = CGPoint.zero                // image pixel at the view's top-left
    var pins: [MapPin] = [] { didSet { if pins != oldValue { overlay.needsDisplay = true } } }
    var route: [CGPoint] = [] { didSet { if route != oldValue { overlay.needsDisplay = true } } }
    var badLegs: Set<Int> = [] { didSet { overlay.needsDisplay = true } }
    var marks: [CGPoint] = [] { didSet { if marks != oldValue { overlay.needsDisplay = true } } }
    var showLabels = true { didSet { overlay.needsDisplay = true } }
    var pinSelects = true                    // false while measuring or placing: a click on a pin snaps to it instead
    var onClick: ((CGPoint) -> Void)?
    var onPin: ((String) -> Void)?
    var onZoom: ((CGFloat) -> Void)?

    private let content = CALayer()
    private var tiles: [String: CALayer] = [:]
    private var loading = Set<String>()
    private let overlay = MapOverlay()
    private var fitted = false
    private var dragStart: NSPoint?
    private var dragged = false
    private static let decode = DispatchQueue(label: "lorewright.tiles", qos: .userInitiated, attributes: .concurrent)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.isGeometryFlipped = true
        content.anchorPoint = .zero
        layer?.addSublayer(content)
        overlay.map = self
        overlay.autoresizingMask = [.width, .height]
        overlay.frame = bounds
        addSubview(overlay)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func show(sha: String, size: CGSize) {
        guard sha != self.sha else { return }
        self.sha = sha; imgSize = size
        levels = Atlas.levels(width: Int(size.width), height: Int(size.height))
        for l in tiles.values { l.removeFromSuperlayer() }
        tiles = [:]; loading = []
        content.bounds = CGRect(origin: .zero, size: size)
        fitted = false
        needsLayout = true
        layoutSubtreeIfNeeded()
        refresh()
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
        if !fitted && bounds.width > 10 && imgSize.width > 0 { fit() } else { refresh() }
    }

    var fitScale: CGFloat { imgSize.width > 0 ? min(bounds.width / imgSize.width, bounds.height / imgSize.height) : 1 }

    func fit() {
        guard imgSize.width > 0, bounds.width > 0 else { return }
        fitted = true
        scale = fitScale
        offset = CGPoint(x: (imgSize.width - bounds.width / scale) / 2, y: (imgSize.height - bounds.height / scale) / 2)
        refresh()
    }

    func center(on p: CGPoint) {
        if scale < fitScale * 3 { scale = fitScale * 3 }
        offset = CGPoint(x: p.x - bounds.width / scale / 2, y: p.y - bounds.height / scale / 2)
        clamp(); refresh()
    }

    func toImage(_ p: NSPoint) -> CGPoint { CGPoint(x: offset.x + p.x / scale, y: offset.y + p.y / scale) }
    func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) * scale, y: (p.y - offset.y) * scale) }

    private func clamp() {
        let vw = bounds.width / scale, vh = bounds.height / scale
        let mx = max(0, (vw - imgSize.width) / 2) + vw * 0.4, my = max(0, (vh - imgSize.height) / 2) + vh * 0.4
        offset.x = min(max(offset.x, -mx), imgSize.width - vw + mx)
        offset.y = min(max(offset.y, -my), imgSize.height - vh + my)
    }

    func refresh() {
        guard !sha.isEmpty, imgSize.width > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -offset.x, y: -offset.y))
        let backing = window?.backingScaleFactor ?? 2
        var level = 0
        while level < levels - 1 && scale * backing * CGFloat(1 << (level + 1)) <= 1 { level += 1 }
        let f = CGFloat(1 << level), ts = CGFloat(Atlas.tileSize)
        let vis = CGRect(x: offset.x, y: offset.y, width: bounds.width / scale, height: bounds.height / scale)
        let cols = Int(ceil(imgSize.width / (ts * f))), rows = Int(ceil(imgSize.height / (ts * f)))
        let x0 = max(0, Int(floor(vis.minX / (ts * f)))), x1 = min(cols - 1, Int(floor(vis.maxX / (ts * f))))
        let y0 = max(0, Int(floor(vis.minY / (ts * f)))), y1 = min(rows - 1, Int(floor(vis.maxY / (ts * f))))
        var wanted = Set<String>()
        var missing = false
        if x0 <= x1 && y0 <= y1 {
            for ty in y0...y1 {
                for tx in x0...x1 {
                    let key = "\(level)/\(tx)/\(ty)"
                    wanted.insert(key)
                    if tiles[key] == nil { missing = true; load(level: level, x: tx, y: ty, key: key, f: f) }
                }
            }
        }
        // keep other levels' tiles until the wanted ones are in, so zooming never shows a blank
        if !missing { for (k, l) in tiles where !wanted.contains(k) { l.removeFromSuperlayer(); tiles[k] = nil } }
        CATransaction.commit()
        overlay.needsDisplay = true
    }

    private func load(level: Int, x: Int, y: Int, key: String, f: CGFloat) {
        guard !loading.contains(key) else { return }
        loading.insert(key)
        let sha = self.sha, url = Atlas.tileURL(sha, level: level, x: x, y: y), ts = CGFloat(Atlas.tileSize)
        MapNSView.decode.async { [weak self] in
            let img = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }
            DispatchQueue.main.async {
                guard let self, self.sha == sha else { return }
                self.loading.remove(key)
                guard let img else { return }
                CATransaction.begin(); CATransaction.setDisableActions(true)
                let l = CALayer()
                l.contents = img
                l.anchorPoint = .zero
                // half a tile pixel of overlap hides the hairline seams between layers at fractional zoom
                l.frame = CGRect(x: CGFloat(x) * ts * f, y: CGFloat(y) * ts * f, width: CGFloat(img.width) * f + f * 0.5, height: CGFloat(img.height) * f + f * 0.5)
                l.edgeAntialiasingMask = []
                l.zPosition = CGFloat(-level)          // finer levels on top
                l.minificationFilter = .trilinear
                self.content.addSublayer(l)
                self.tiles[key] = l
                CATransaction.commit()
                self.refresh()
            }
        }
    }

    func zoom(by f: CGFloat, at p: NSPoint) {
        let ip = toImage(p)
        let backing = window?.backingScaleFactor ?? 2
        scale = min(max(scale * f, fitScale * 0.5), 4 / backing * 2)
        offset = CGPoint(x: ip.x - p.x / scale, y: ip.y - p.y / scale)
        clamp(); refresh(); onZoom?(scale)
    }

    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas {
            let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 100 : e.scrollingDeltaY / 10
            zoom(by: pow(2, d), at: p)
        } else {
            offset.x -= e.scrollingDeltaX / scale; offset.y -= e.scrollingDeltaY / scale
            clamp(); refresh()
        }
    }

    override func magnify(with e: NSEvent) { zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }

    override func mouseDown(with e: NSEvent) { dragStart = convert(e.locationInWindow, from: nil); dragged = false }

    override func mouseDragged(with e: NSEvent) {
        guard let s = dragStart else { return }
        let p = convert(e.locationInWindow, from: nil)
        if !dragged && hypot(p.x - s.x, p.y - s.y) < 3 { return }
        if !dragged { NSCursor.closedHand.push() }
        dragged = true
        offset.x -= (p.x - s.x) / scale; offset.y -= (p.y - s.y) / scale
        dragStart = p
        clamp(); refresh()
    }

    override func mouseUp(with e: NSEvent) {
        if dragged { NSCursor.pop() }
        defer { dragStart = nil; dragged = false }
        guard !dragged else { return }
        let p = convert(e.locationInWindow, from: nil)
        if let hit = pins.min(by: { dist(toView($0.point), p) < dist(toView($1.point), p) }), dist(toView(hit.point), p) < 12 {
            if pinSelects { onPin?(hit.id) } else { onClick?(hit.point) }
            return
        }
        onClick?(toImage(p))
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    override func keyDown(with e: NSEvent) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        switch e.charactersIgnoringModifiers {
        case "+", "=": zoom(by: 1.4, at: c)
        case "-": zoom(by: 1 / 1.4, at: c)
        case "0": fit()
        default: super.keyDown(with: e)
        }
    }
}

/// Pins, the journey and measuring marks, drawn over the tiles. A few dozen shapes: cheap to redraw.
final class MapOverlay: NSView {
    weak var map: MapNSView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirty: NSRect) {
        guard let m = map, !m.sha.isEmpty, m.imgSize.width > 0 else { return }
        let lamp = LW.lampNS, accent = NSColor(red: 0.95, green: 0.97, blue: 0.97, alpha: 1)
        let danger = NSColor(red: 0.86, green: 0.25, blue: 0.2, alpha: 1)
        // journey
        let pts = m.route.map(m.toView)
        if pts.count > 1 {
            for i in 1..<pts.count {
                let p = NSBezierPath(); p.move(to: pts[i - 1]); p.line(to: pts[i])
                p.lineWidth = 3.5; p.lineCapStyle = .round
                if m.badLegs.contains(i) { danger.setStroke(); p.setLineDash([9, 6], count: 2, phase: 0) } else { lamp.setStroke() }
                NSColor.black.withAlphaComponent(0.35).setStroke()
                let shadow = p.copy() as! NSBezierPath; shadow.lineWidth = 6; shadow.stroke()
                (m.badLegs.contains(i) ? danger : lamp).setStroke(); p.stroke()
            }
            for (i, q) in pts.enumerated() {
                // the stop number sits above-left of the place pin, so both stay readable
                let p = NSPoint(x: q.x - 13, y: q.y - 13), r: CGFloat = 9
                let c = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                lamp.setFill(); c.fill()
                let s = "\(i + 1)" as NSString
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor(red: 0.05, green: 0.23, blue: 0.26, alpha: 1)]
                let sz = s.size(withAttributes: a)
                s.draw(at: NSPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2), withAttributes: a)
            }
        }
        // marks (measuring, setting the scale)
        let mk = m.marks.map(m.toView)
        if mk.count == 2 {
            let p = NSBezierPath(); p.move(to: mk[0]); p.line(to: mk[1]); p.lineWidth = 2.5; p.setLineDash([6, 4], count: 2, phase: 0)
            accent.setStroke(); p.stroke()
        }
        for p in mk {
            let c = NSBezierPath(ovalIn: NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
            accent.setFill(); c.fill(); NSColor.black.withAlphaComponent(0.6).setStroke(); c.lineWidth = 1.5; c.stroke()
        }
        // pins
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.85); shadow.shadowBlurRadius = 3; shadow.shadowOffset = .zero
        for pin in m.pins {
            let p = m.toView(pin.point)
            guard bounds.insetBy(dx: -40, dy: -40).contains(p) else { continue }
            let r: CGFloat = pin.selected ? 8 : 6
            let c = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            (pin.selected ? lamp : NSColor(red: 0.12, green: 0.39, blue: 0.44, alpha: 1)).setFill(); c.fill()
            NSColor.white.setStroke(); c.lineWidth = 2; c.stroke()
            if m.showLabels || pin.selected {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor.white, .shadow: shadow]
                (pin.name as NSString).draw(at: NSPoint(x: p.x + r + 5, y: p.y - 8), withAttributes: a)
            }
        }
    }
}

struct MapCanvas: NSViewRepresentable {
    var version: MapVersion
    var ready: Bool
    var pins: [MapPin]
    var route: [CGPoint]
    var badLegs: Set<Int>
    var marks: [CGPoint]
    var showLabels: Bool
    var fitToken: Int
    var focus: CGPoint?
    var focusToken: Int
    var pinSelects: Bool
    var onClick: (CGPoint) -> Void
    var onPin: (String) -> Void

    final class Coordinator { var fit = 0, focus = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MapNSView { MapNSView(frame: .zero) }

    func updateNSView(_ v: MapNSView, context: Context) {
        v.onClick = onClick; v.onPin = onPin; v.pinSelects = pinSelects
        if ready { v.show(sha: version.sha256, size: CGSize(width: version.width, height: version.height)) }
        v.pins = pins; v.route = route; v.badLegs = badLegs; v.marks = marks; v.showLabels = showLabels
        if context.coordinator.fit != fitToken { context.coordinator.fit = fitToken; v.fit() }
        if context.coordinator.focus != focusToken, let f = focus { context.coordinator.focus = focusToken; v.center(on: f) }
    }
}

// MARK: - Atlas page

struct AtlasView: View {
    @EnvironmentObject var model: AppModel

    enum Mode: Equatable { case browse, pin(String), measure, scale }
    struct Anchor: Equatable { var place: String; var point: CGPoint }

    @AppStorage("atlasMap") private var mapID = ""
    @State private var shownVersion: Int?
    @State private var mode = Mode.browse
    @State private var marks: [CGPoint] = []
    @State private var anchors: [Anchor] = []
    @State private var scaleMiles = ""
    @AppStorage("atlasPerson") private var person = ""
    @AppStorage("atlasPlaces") private var showPlaces = true
    @AppStorage("atlasJourney") private var showJourney = true
    @AppStorage("atlasLabels") private var showLabels = true
    @State private var integrity: [String: Atlas.Integrity] = [:]
    @State private var building: String?
    @State private var ready = Set<String>()
    @State private var selectedPlace: String?
    @State private var fitToken = 0
    @State private var focus: CGPoint?
    @State private var focusToken = 0
    @State private var note = ""

    var maps: [AtlasMap] { model.world.maps }
    var map: AtlasMap? { maps.first { $0.id == mapID } ?? maps.first }
    var version: MapVersion? {
        guard let m = map else { return nil }
        return m.versions.first { $0.version == shownVersion } ?? m.current
    }
    var places: [Record] { model.world.entities.filter { $0.kind == "place" }.sorted { $0.name < $1.name } }

    func save(_ m: AtlasMap) {
        var all = maps
        if let i = all.firstIndex(where: { $0.id == m.id }) { all[i] = m } else { all.append(m) }
        model.world.maps = all
        model.saveWorld()
    }

    var body: some View {
        Group {
            if let m = map, let v = version {
                HStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        MapCanvas(version: v, ready: ready.contains(v.sha256), pins: showPlaces ? pins(m) : [],
                                  route: showJourney ? journeyPoints(m) : [], badLegs: showJourney ? badLegs(m) : [],
                                  marks: marks, showLabels: showLabels, fitToken: fitToken, focus: focus, focusToken: focusToken,
                                  pinSelects: mode == .browse, onClick: { click($0, m) }, onPin: { selectedPlace = $0 })
                            .background(LW.canvas)
                        if !ready.contains(v.sha256) {
                            VStack(spacing: 10) {
                                ProgressView()
                                Text(building == v.sha256 ? "Preparing the map for fast zooming. This happens once for each version." : "Opening the map…")
                                    .foregroundStyle(LW.text2)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        banner(m)
                    }
                    Divider()
                    ScrollView { panel(m, v).padding(16) }.frame(width: 340).background(LW.side)
                }
                .task(id: v.sha256) { await prepare(v) }
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: empty state

    var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "map").font(.system(size: 40)).foregroundStyle(LW.accent)
            Text("Atlas").font(LW.serif(28, .bold)).foregroundStyle(LW.text)
            Text("Import a map you drew or generated (PNG, JPEG, TIFF, HEIC, WebP or PDF, from Wonderdraft, Inkarnate, Dungeondraft, Azgaar or a scan). Lorewright locks it: the file is checked every time the Atlas opens, and a change is a new version with a note.")
                .multilineTextAlignment(.center).foregroundStyle(LW.text2).frame(maxWidth: 520)
            Text("Then put the places from the Codex on it. Their position gives the Guardian real distances, and each person's journey shows on the map up to the world date.")
                .multilineTextAlignment(.center).font(.callout).foregroundStyle(LW.text3).frame(maxWidth: 520)
            Button("Import a Map…") { importMap(into: nil) }.buttonStyle(.borderedProminent).disabled(model.store == nil)
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: mode banner over the map

    @ViewBuilder func banner(_ m: AtlasMap) -> some View {
        let text: String? = {
            switch mode {
            case .browse: return nil
            case .pin(let id):
                let n = model.world.entity(id)?.name ?? id
                if m.calibrated { return "Click the map where \(n) lies." }
                if model.world.coords(id) != nil { return "Click where \(n) lies. With two places that already have coordinates, Lorewright works out the scale." }
                return "Set the scale first: \(n) has no coordinates yet."
            case .measure: return marks.count < 2 ? "Click two points to measure the distance." : nil
            case .scale: return marks.count < 2 ? "Click two points whose distance you know." : "Type the distance in miles in the panel."
            }
        }()
        if let text {
            HStack(spacing: 10) {
                Text(text).font(.callout.weight(.medium))
                Button("Cancel") { mode = .browse; marks = []; anchors = [] }.controlSize(.small)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
        }
    }

    // MARK: overlays

    func pins(_ m: AtlasMap) -> [MapPin] {
        var out: [MapPin] = places.compactMap { p in
            guard let c = model.world.coords(p.id), let pt = m.pixel(c) else { return nil }
            return MapPin(id: p.id, name: p.name, point: pt, selected: p.id == selectedPlace)
        }
        if !m.calibrated {
            out += anchors.map { MapPin(id: $0.place, name: model.world.entity($0.place)?.name ?? $0.place, point: $0.point, selected: true) }
        }
        return out
    }

    var people: [Record] {
        let present = Set(model.scenes.flatMap { $0.present + ($0.pov.map { [$0] } ?? []) })
        return model.world.entities.filter { $0.kind == "person" && present.contains($0.id) }.sorted { $0.name < $1.name }
    }

    var stops: [Atlas.Stop] {
        guard !person.isEmpty else { return [] }
        return Atlas.journey(of: person, world: model.world, scenes: model.scenes, until: model.worldDay)
    }

    func journeyPoints(_ m: AtlasMap) -> [CGPoint] { stops.compactMap { model.world.coords($0.place).flatMap(m.pixel) } }

    struct Leg: Identifiable { var id: Int; var from: Atlas.Stop; var to: Atlas.Stop; var miles: Double?; var days: Int; var need: Double? }

    var legs: [Leg] {
        let s = stops, speed = model.world.travelSpeed
        guard s.count > 1 else { return [] }
        return (1..<s.count).map { i in
            let a = model.world.coords(s[i - 1].place), b = model.world.coords(s[i].place)
            let mi = (a != nil && b != nil) ? Atlas.miles(a!, b!) : nil
            return Leg(id: i, from: s[i - 1], to: s[i], miles: mi, days: s[i].day - s[i - 1].day, need: mi.map { $0 / speed })
        }
    }

    func badLegs(_ m: AtlasMap) -> Set<Int> {
        // indices are into the drawn points, which skip stops without coordinates
        var out = Set<Int>(), drawn = 0
        let s = stops
        for (i, st) in s.enumerated() {
            guard model.world.coords(st.place) != nil else { continue }
            if drawn > 0, let l = legs.first(where: { $0.id == i }), let n = l.need, n > Double(l.days) { out.insert(drawn) }
            drawn += 1
        }
        return out
    }

    // MARK: clicks

    func click(_ p: CGPoint, _ m: AtlasMap) {
        guard let v = version, p.x >= 0, p.y >= 0, p.x <= CGFloat(v.width), p.y <= CGFloat(v.height) || mode == .browse else { return }
        switch mode {
        case .browse: selectedPlace = nil
        case .measure, .scale:
            if marks.count >= 2 { marks = [] }
            marks.append(p)
        case .pin(let id):
            if m.calibrated, let c = m.coords(p) {
                model.updateEntity(id) { $0.raw["coords"] = .array([.number((c.0 * 10).rounded() / 10), .number((c.1 * 10).rounded() / 10)]) }
                model.rebuild()
                selectedPlace = id; mode = .browse
            } else if model.world.coords(id) != nil {
                anchors.removeAll { $0.place == id }
                anchors.append(Anchor(place: id, point: p))
                mode = .browse
                if anchors.count >= 2 { calibrate(m) }
            }
        }
    }

    /// Two places with known coordinates, put where they lie: scale and origin follow (no rotation).
    func calibrate(_ m: AtlasMap) {
        let a = anchors[anchors.count - 2], b = anchors[anchors.count - 1]
        guard let ca = model.world.coords(a.place), let cb = model.world.coords(b.place) else { return }
        let px = hypot(b.point.x - a.point.x, b.point.y - a.point.y), mi = Atlas.miles(ca, cb)
        guard px > 1, mi > 0 else { model.message = "Those two places are too close together to set the scale."; return }
        var n = m
        let s = mi / Double(px)
        n.milesPerPixel = s
        let ox = (Double(a.point.x) - ca.0 / s + Double(b.point.x) - cb.0 / s) / 2
        let oy = (Double(a.point.y) + ca.1 / s + Double(b.point.y) + cb.1 / s) / 2
        n.origin = [ox, oy]
        save(n); anchors = []
        model.message = "Scale set from \(model.world.entity(a.place)?.name ?? "") and \(model.world.entity(b.place)?.name ?? ""): 1 mile is \(String(format: "%.1f", 1 / s)) pixels."
    }

    func setScale(_ m: AtlasMap) {
        guard marks.count == 2, let mi = Double(scaleMiles.replacingOccurrences(of: ",", with: ".")), mi > 0, let v = version else { return }
        let px = hypot(marks[1].x - marks[0].x, marks[1].y - marks[0].y)
        guard px > 1 else { return }
        var n = m
        n.milesPerPixel = mi / Double(px)
        if n.origin == nil { n.origin = [Double(v.width) / 2, Double(v.height) / 2] }
        save(n); marks = []; scaleMiles = ""; mode = .browse
    }

    // MARK: files

    func prepare(_ v: MapVersion) async {
        guard let url = model.store?.url else { return }
        let r = await Task.detached(priority: .userInitiated) { Atlas.check(v, world: url) }.value
        integrity[v.sha256] = r
        if Atlas.hasTiles(v) { ready.insert(v.sha256); return }
        guard r != .missing else { return }
        building = v.sha256
        let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
            do { try Atlas.buildTiles(v, world: url); return true } catch { return false }
        }.value
        building = nil
        if ok { ready.insert(v.sha256) } else { model.message = "Lorewright could not read this map image." }
    }

    func ask(_ title: String, _ info: String, _ value: String, placeholder: String) -> String? {
        let a = NSAlert()
        a.messageText = title; a.informativeText = info
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        f.stringValue = value; f.placeholderString = placeholder
        a.accessoryView = f
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let t = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return t
    }

    func importMap(into existing: AtlasMap?) {
        guard let root = model.store?.url else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = Atlas.imageTypes
        p.message = existing == nil ? "Choose a map image" : "Choose the new version of \(existing!.name)"
        guard p.runModal() == .OK, let src = p.url else { return }
        var name = src.deletingPathExtension().lastPathComponent
        var note = "First version"
        if let existing {
            guard let n = ask("Why does \(existing.name) change?", "The canonical map is locked. A new version keeps the old ones, so write what changed and why.", "", placeholder: "Borders after the war of 611"),
                  !n.isEmpty else { return }
            note = n; name = existing.name
        } else {
            guard let n = ask("Name this map", "For example the continent, a region or a city.", name, placeholder: "Map name"), !n.isEmpty else { return }
            name = n
        }
        let newID = model.world.newID(for: name)
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> Result<AtlasMap, Error> in
                Result { try Atlas.importImage(src, world: root, into: existing, name: name, note: note, newID: newID) }
            }.value
            switch r {
            case .success(let m): save(m); mapID = m.id; shownVersion = nil; fitToken += 1
            case .failure(let e): model.message = "The map could not be imported: \(e.localizedDescription)"
            }
        }
    }

    // MARK: side panel

    @ViewBuilder func panel(_ m: AtlasMap, _ v: MapVersion) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if maps.count > 1 {
                    Picker("", selection: Binding(get: { m.id }, set: { mapID = $0; shownVersion = nil; marks = []; anchors = [] })) {
                        ForEach(maps) { Text($0.name).tag($0.id) }
                    }.labelsHidden()
                } else {
                    Text(m.name).font(LW.serif(20, .bold)).foregroundStyle(LW.text).lineLimit(1)
                }
                Spacer()
                Menu {
                    Button("New Version of \(m.name)…") { importMap(into: m) }
                    Button("Import Another Map…") { importMap(into: nil) }
                    Divider()
                    Button("Show in Finder") {
                        if let u = model.store?.url.appendingPathComponent(v.file) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            lockCard(m, v)
            HStack(spacing: 8) {
                Button { mode = mode == .measure ? .browse : .measure; marks = [] } label: { Label("Measure", systemImage: "ruler") }
                    .tint(mode == .measure ? LW.accent : nil).buttonStyle(.bordered)
                Button { fitToken += 1 } label: { Label("Fit", systemImage: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.bordered)
            }.controlSize(.small)
            if mode == .measure, marks.count == 2 { measureCard(m) }
            scaleCard(m)
            layersCard
            journeyCard(m)
            placesCard(m)
            versionsCard(m)
        }
    }

    func lockCard(_ m: AtlasMap, _ v: MapVersion) -> some View {
        let st = integrity[v.sha256]
        let canonical = v.version == m.canonical
        let bad: Bool = { if case .changed = st { return true }; return st == .missing }()
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: bad ? "lock.trianglebadge.exclamationmark.fill" : canonical ? "lock.fill" : "clock.arrow.circlepath")
                .font(.title2).foregroundStyle(bad ? LW.danger : LW.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(bad ? (st == .missing ? "The map file is missing" : "The map file changed after it was locked")
                         : canonical ? "Canonical map locked" : "Older version \(v.version)")
                    .font(.callout.weight(.semibold))
                Text("\((v.file as NSString).lastPathComponent) · \(v.width.formatted()) × \(v.height.formatted()) · SHA-256 \(String(v.sha256.prefix(8)))…")
                    .font(.caption).foregroundStyle(LW.text2).textSelection(.enabled)
                Text(st == nil ? "Checking the file…"
                     : st == .unchanged ? "Checked just now, unchanged."
                     : st == .missing ? "Lorewright cannot find it in the world folder. Import it again as a new version."
                     : "Someone or something edited it on disk. Lorewright shows it as it is now; import the map you want as a new version, with a note.")
                    .font(.caption).foregroundStyle(bad ? LW.danger : LW.text3)
                if !canonical {
                    HStack {
                        Button("Back to Canonical") { shownVersion = nil }
                        Button("Make This Canonical") {
                            var n = m
                            if let c = m.current, c.width != v.width || c.height != v.height { n.milesPerPixel = nil; n.origin = nil }
                            n.canonical = v.version; save(n); shownVersion = nil
                        }
                    }.controlSize(.small).padding(.top, 2)
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    func measureCard(_ m: AtlasMap) -> some View {
        let px = Double(hypot(marks[1].x - marks[0].x, marks[1].y - marks[0].y))
        return VStack(alignment: .leading, spacing: 4) {
            Text("Distance").font(.callout.weight(.semibold))
            if let s = m.milesPerPixel {
                let mi = px * s
                Text("\(Int(mi.rounded())) miles in a straight line").font(.callout)
                ForEach(model.world.travelSpeeds, id: \.name) { sp in
                    Text("\(sp.name.capitalized): about \(String(format: "%.1f", mi / sp.milesPerDay)) days at \(Int(sp.milesPerDay)) miles a day")
                        .font(.caption).foregroundStyle(LW.text2)
                }
            } else {
                Text("\(Int(px)) pixels. Set the scale to measure in miles.").font(.caption).foregroundStyle(LW.text2)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    func scaleCard(_ m: AtlasMap) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Scale").font(.headline)
            if let s = m.milesPerPixel, let v = m.current {
                Text("1 mile is \(String(format: "%.1f", 1 / s)) pixels. The map is \(Int((Double(v.width) * s).rounded()).formatted()) × \(Int((Double(v.height) * s).rounded()).formatted()) miles.")
                    .font(.caption).foregroundStyle(LW.text2)
            } else {
                Text("Not set. Click two points and type the miles between them, or put two places that already have coordinates where they lie.")
                    .font(.caption).foregroundStyle(LW.text2)
            }
            if mode == .scale {
                if marks.count == 2 {
                    HStack {
                        TextField("Miles", text: $scaleMiles).textFieldStyle(.roundedBorder).frame(width: 90).onSubmit { setScale(m) }
                        Text("miles apart").font(.caption)
                        Button("Set") { setScale(m) }.disabled(Double(scaleMiles.replacingOccurrences(of: ",", with: ".")) == nil)
                    }.controlSize(.small)
                }
            } else {
                Button(m.calibrated ? "Change the Scale" : "Set the Scale") { mode = .scale; marks = [] }.controlSize(.small)
            }
            if m.calibrated {
                Text("Moving the scale moves every pin, because pins are the places' coordinates.").font(.caption2).foregroundStyle(LW.text3)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    var layersCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Layers").font(.headline)
            Toggle("Places", isOn: $showPlaces)
            Toggle("Names", isOn: $showLabels).disabled(!showPlaces)
            Toggle("Journey", isOn: $showJourney)
        }
        .toggleStyle(.switch).controlSize(.small)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    func journeyCard(_ m: AtlasMap) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Journey").font(.headline)
            Picker("Person", selection: $person) {
                Text("Nobody").tag("")
                ForEach(people) { Text($0.name).tag($0.id) }
            }
            if !person.isEmpty {
                let s = stops
                Text(s.isEmpty ? "No scene places them before \(model.calendar.format(model.worldDay))."
                               : "\(s.count) stop\(s.count == 1 ? "" : "s") up to \(model.calendar.format(model.worldDay)), at \(Int(model.world.travelSpeed)) miles a day.")
                    .font(.caption).foregroundStyle(LW.text2)
                ForEach(legs) { l in
                    let fast = l.need.map { $0 > Double(l.days) } ?? false
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(l.id). \(name(l.from.place)) to \(name(l.to.place))").font(.caption.weight(.semibold))
                        Text(l.miles.map { "\(Int($0.rounded())) miles in \(String(l.days)) day\(l.days == 1 ? "" : "s"); needs \(String(format: "%.1f", l.need!))" }
                             ?? "\(l.days) days; a place has no coordinates")
                            .font(.caption).foregroundStyle(fast ? LW.danger : LW.text2)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if let c = model.world.coords(l.to.place), let p = m.pixel(c) { focus = p; focusToken += 1 } }
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    func name(_ id: String) -> String { model.world.entity(id)?.name ?? id }

    func placesCard(_ m: AtlasMap) -> some View {
        let onMap = places.filter { p in model.world.coords(p.id).flatMap(m.pixel) != nil }
        let off = places.filter { p in !onMap.contains { $0.id == p.id } }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Places").font(.headline)
            if let id = selectedPlace, let p = model.world.entity(id) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(.callout.weight(.semibold))
                    let n = model.scenes.filter { $0.place == id }.count
                    Text("\(n) scene\(n == 1 ? "" : "s") here\(model.world.coords(id).map { String(format: ". Coordinates %.0f, %.0f miles", $0.0, $0.1) } ?? "").")
                        .font(.caption).foregroundStyle(LW.text2)
                    HStack {
                        Button("Move Pin") { mode = .pin(id) }
                        Button("Open in Codex") { model.show(entity: id) }
                    }.controlSize(.small)
                }
                .padding(8).background(LW.accentBg, in: RoundedRectangle(cornerRadius: 10))
            }
            Text("\(onMap.count) of \(places.count) on this map.").font(.caption).foregroundStyle(LW.text2)
            ForEach(onMap) { p in
                Button { selectedPlace = p.id; if let c = model.world.coords(p.id), let pt = m.pixel(c) { focus = pt; focusToken += 1 } } label: {
                    HStack { Image(systemName: "mappin").foregroundStyle(LW.accent); Text(p.name); Spacer() }.contentShape(Rectangle())
                }.buttonStyle(.plain).font(.callout)
            }
            if !off.isEmpty {
                Text("Not on the map").font(.caption.weight(.semibold)).foregroundStyle(LW.text3).padding(.top, 4)
                ForEach(off) { p in
                    HStack {
                        Text(p.name).font(.callout)
                        if anchors.contains(where: { $0.place == p.id }) { Text("placed").font(.caption).foregroundStyle(LW.accent) }
                        Spacer()
                        Button("Place") { mode = .pin(p.id) }.controlSize(.small)
                            .disabled(!m.calibrated && model.world.coords(p.id) == nil)
                    }
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    func versionsCard(_ m: AtlasMap) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Versions").font(.headline)
            ForEach(m.versions.reversed()) { v in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Version \(v.version)\(v.version == m.canonical ? ", canonical" : "")").font(.caption.weight(.semibold))
                        Text("\(v.note) · \(ByteCountFormatter.string(fromByteCount: v.bytes, countStyle: .file)) · \(String(v.added.prefix(10)))")
                            .font(.caption).foregroundStyle(LW.text2)
                    }
                    Spacer()
                    if v.version != (version?.version ?? -1) { Button("View") { shownVersion = v.version }.controlSize(.small) }
                }
            }
            Button("New Version…") { importMap(into: m) }.controlSize(.small)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }
}
