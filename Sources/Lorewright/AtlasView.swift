import SwiftUI
import AppKit
import QuartzCore
import ImageIO
import UniformTypeIdentifiers
import LorewrightCore

// MARK: - Map canvas (tiles as Core Animation layers, as measured in the stage 0 prototype: panning changes one transform)

struct MapPin: Equatable {
    var id: String, name: String, point: CGPoint, selected: Bool
    /// Cartographer: the place has a map of its own (drawn with a magnifier; a click opens it).
    var hasMap = false
}

/// A feature of a drawn layer, as the canvas draws it (image pixels).
struct DrawnFeature: Equatable {
    var id: String, name: String, kind: MapFeature.Kind, points: [CGPoint], label: CGPoint?, color: NSColor, selected: Bool
}

extension NSColor {
    convenience init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        let v = UInt32(h, radix: 16) ?? 0xD9A84E
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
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
    var features: [DrawnFeature] = [] { didSet { if features != oldValue { overlay.needsDisplay = true } } }
    var sketch: [CGPoint] = [] { didSet { if sketch != oldValue { overlay.needsDisplay = true } } }
    var sketchKind: MapFeature.Kind = .region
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
        // drawn layers, under everything else
        let textShadow = NSShadow(); textShadow.shadowColor = NSColor.black.withAlphaComponent(0.9); textShadow.shadowBlurRadius = 3.5; textShadow.shadowOffset = .zero
        for f in m.features {
            let pts = f.points.map(m.toView)
            guard !pts.isEmpty else { continue }
            switch f.kind {
            case .region where pts.count > 2:
                let p = NSBezierPath(); p.move(to: pts[0]); for q in pts.dropFirst() { p.line(to: q) }; p.close()
                f.color.withAlphaComponent(f.selected ? 0.34 : 0.2).setFill(); p.fill()
                p.lineWidth = f.selected ? 3.5 : 2.5; p.lineJoinStyle = .round
                p.setLineDash([12, 6], count: 2, phase: 0); f.color.setStroke(); p.stroke()
            case .line where pts.count > 1:
                let p = NSBezierPath(); p.move(to: pts[0]); for q in pts.dropFirst() { p.line(to: q) }
                p.lineCapStyle = .round; p.lineJoinStyle = .round
                p.lineWidth = f.selected ? 8 : 6.5; NSColor.black.withAlphaComponent(0.35).setStroke(); p.stroke()
                p.lineWidth = f.selected ? 4.5 : 3.5; f.color.setStroke(); p.stroke()
            default:
                let q = pts[0], r: CGFloat = f.selected ? 6 : 4.5
                let c = NSBezierPath(rect: NSRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
                f.color.setFill(); c.fill(); NSColor.white.setStroke(); c.lineWidth = 1.5; c.stroke()
            }
            guard var l = f.label.map(m.toView) else { continue }
            let region = f.kind == .region
            let font = NSFont(name: region ? "Iowan Old Style Bold" : "Iowan Old Style Bold Italic", size: region ? 15 : 12.5) ?? .boldSystemFont(ofSize: region ? 15 : 12.5)
            let text = (region ? f.name.uppercased() : f.name) as NSString
            // region names in the region's colour, darkened, with a pale halo: maps are mostly light; other names white on dark
            let halo = NSShadow(); halo.shadowColor = NSColor(white: 1, alpha: 0.95); halo.shadowBlurRadius = 4; halo.shadowOffset = .zero
            let ink = f.color.blended(withFraction: 0.55, of: .black) ?? .black
            let a: [NSAttributedString.Key: Any] = [.font: font, .kern: region ? 2.4 : 0.3, .foregroundColor: region ? ink : NSColor.white, .shadow: region ? halo : textShadow]
            let sz = text.size(withAttributes: a)
            let at: NSPoint
            switch f.kind {
            case .region:
                // along the top of the region, where pins rarely are
                l.y = (pts.map(\.y).min() ?? l.y) + sz.height + 4
                at = NSPoint(x: l.x - sz.width / 2, y: l.y - sz.height / 2)
            case .line:
                // halfway along the middle segment, to its left
                if pts.count > 1 { let i = max(1, pts.count / 2); l = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2) }
                at = NSPoint(x: l.x - sz.width - 12, y: l.y - sz.height / 2)
            case .label:
                at = NSPoint(x: l.x + 9, y: l.y - sz.height / 2)
            }
            text.draw(at: at, withAttributes: a)
        }
        // a feature being drawn
        let sk = m.sketch.map(m.toView)
        if !sk.isEmpty {
            let p = NSBezierPath(); p.move(to: sk[0]); for q in sk.dropFirst() { p.line(to: q) }
            if m.sketchKind == .region, sk.count > 2 { p.close(); lamp.withAlphaComponent(0.18).setFill(); p.fill() }
            p.lineWidth = 2.5; p.setLineDash([6, 4], count: 2, phase: 0); lamp.setStroke(); p.stroke()
            for q in sk {
                let c = NSBezierPath(ovalIn: NSRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10))
                lamp.setFill(); c.fill(); NSColor.black.withAlphaComponent(0.6).setStroke(); c.lineWidth = 1.2; c.stroke()
            }
        }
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
                if pin.hasMap, let glass = NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "Has a map") {
                    let wName = (pin.name as NSString).size(withAttributes: a).width
                    let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .bold).applying(.init(paletteColors: [NSColor.black, lamp]))
                    (glass.withSymbolConfiguration(cfg) ?? glass).draw(in: NSRect(x: p.x + r + 9 + wName, y: p.y - 8, width: 16, height: 16))
                }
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
    var features: [DrawnFeature] = []
    var sketch: [CGPoint] = []
    var sketchKind: MapFeature.Kind = .region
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
        v.features = features; v.sketch = sketch; v.sketchKind = sketchKind
        if context.coordinator.fit != fitToken { context.coordinator.fit = fitToken; v.fit() }
        if context.coordinator.focus != focusToken, let f = focus { context.coordinator.focus = focusToken; v.center(on: f) }
    }
}

// MARK: - Atlas page

struct AtlasView: View {
    @EnvironmentObject var model: AppModel

    enum Mode: Equatable { case browse, pin(String), measure, scale, draw(MapFeature.Kind), frame(String) }

    /// Cartographer (0.17): show this map only, and open a place's own map when its pin is clicked.
    var pinned: String? = nil
    var drill: ((String) -> Void)? = nil
    /// Cartographer: frame this child map on the shown map; called when done.
    var frameChild: String? = nil
    var framed: (() -> Void)? = nil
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
    @State private var sketch: [CGPoint] = []
    @AppStorage("atlasLayer") private var activeLayer = ""
    @State private var selectedFeature: String?

    var maps: [AtlasMap] { model.world.maps }
    var map: AtlasMap? {
        let m = pinned.flatMap { p in maps.first { $0.id == p } } ?? maps.first { $0.id == mapID && $0.place == nil } ?? Cartography.worldMaps(model.world).first ?? maps.first
        return m.map { Cartography.effective($0, in: maps) }
    }
    var version: MapVersion? {
        guard let m = map else { return nil }
        if let n = shownVersion, let v = m.versions.first(where: { $0.version == n }) { return v }
        // dated versions follow the world date
        return m.dated ? m.version(on: model.worldDay, calendar: model.calendar) : m.current
    }
    var places: [Record] { model.world.entities.filter { $0.kind == "place" }.sorted { $0.name < $1.name } }

    func save(_ m: AtlasMap) {
        let m = Cartography.stored(m, in: maps)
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
                                  marks: marks, showLabels: showLabels, features: drawn(m), sketch: sketch, sketchKind: sketchKind,
                                  fitToken: fitToken, focus: focus, focusToken: focusToken,
                                  pinSelects: mode == .browse, onClick: { click($0, m) }, onPin: { id in
                                      if let drill, Cartography.map(of: id, in: model.world) != nil { drill(id) } else { selectedPlace = id }
                                  })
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
        .onAppear { if let c = frameChild { mode = .frame(c); marks = [] } }
        .onChange(of: frameChild) { _, c in if let c { mode = .frame(c); marks = [] } }
        .onChange(of: mode) { old, new in if case .frame = old, new == .browse { framed?() } }
        .onAppear {
            // test hook: draws a region and opens the naming dialog, as clicks on the map would
            guard CommandLine.arguments.contains("--draw-test"), let m = map else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                mode = .draw(.region); sketch = [CGPoint(x: 600, y: 1200), CGPoint(x: 1100, y: 1150), CGPoint(x: 1000, y: 1500)]
                finishSketch(m)
            }
        }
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
            HStack {
                Button("Import a Map…") { importMap(into: nil) }.buttonStyle(.borderedProminent)
                Button("Import from Azgaar…") { importAzgaar(into: nil) }
            }.disabled(model.store == nil)
            Text("From Azgaar's Fantasy Map Generator, export the map image and the full JSON (Tools, Export). Towns become places with coordinates, realms become groups and names on the map, all through the Import Inbox.")
                .multilineTextAlignment(.center).font(.caption).foregroundStyle(LW.text3).frame(maxWidth: 520)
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
            case .frame(let child):
                let n = model.world.maps.first { $0.id == child }?.name ?? child
                return marks.isEmpty ? "Click the top left corner of where “\(n)” lies." : "Click the right edge. The height follows the image of “\(n)”."
            case .draw(let k):
                switch k {
                case .region: return sketch.count < 3 ? "Click around the region, point by point." : "\(sketch.count) points. Click on, or Finish."
                case .line: return sketch.count < 2 ? "Click along the road, river or border." : "\(sketch.count) points. Click on, or Finish."
                case .label: return "Click where the name goes."
                }
            }
        }()
        if let text {
            HStack(spacing: 10) {
                Text(text).font(.callout.weight(.medium))
                if case .draw(let k) = mode, k != .label {
                    Button("Undo Point") { _ = sketch.popLast() }.controlSize(.small).disabled(sketch.isEmpty)
                    Button("Finish") { finishSketch(m) }.controlSize(.small).buttonStyle(.borderedProminent)
                        .disabled(sketch.count < (k == .region ? 3 : 2))
                }
                Button("Cancel") { mode = .browse; marks = []; anchors = []; sketch = [] }.controlSize(.small)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
        }
    }

    // MARK: overlays

    var sketchKind: MapFeature.Kind { if case .draw(let k) = mode { return k }; return .region }

    /// The drawn layers on the world date.
    func drawn(_ m: AtlasMap) -> [DrawnFeature] {
        let own = m.features(on: model.worldDay, calendar: model.calendar).map { l, f in
            DrawnFeature(id: f.id, name: f.name, kind: f.kind, points: f.cgPoints, label: f.labelPoint, color: NSColor(hex: l.color), selected: f.id == selectedFeature)
        }
        // maps of places that lie on this map, as frames
        let frames = Cartography.children(of: m.id, in: model.world).compactMap { c -> DrawnFeature? in
            guard let r = Cartography.frame(of: c) else { return nil }
            let pts = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            return DrawnFeature(id: "frame-" + c.id, name: "", kind: .region, points: pts, label: nil, color: NSColor(hex: "#9FB3B5"), selected: false)
        }
        return own + frames
    }

    func pins(_ m: AtlasMap) -> [MapPin] {
        var out: [MapPin] = places.compactMap { p in
            // a place shows between its founding and its end
            guard Atlas.exists(p, on: model.worldDay, calendar: model.calendar) else { return nil }
            guard let c = model.world.coords(p.id), let pt = m.pixel(c) else { return nil }
            let hasMap = drill != nil && Cartography.map(of: p.id, in: model.world) != nil && Cartography.map(of: p.id, in: model.world)?.id != m.id
            return MapPin(id: p.id, name: p.name, point: pt, selected: p.id == selectedPlace, hasMap: hasMap)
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
        case .browse: selectedPlace = nil; selectedFeature = nil
        case .draw(let k):
            sketch.append(p)
            if k == .label { finishSketch(m) }
        case .measure, .scale:
            if marks.count >= 2 { marks = [] }
            marks.append(p)
        case .frame(let child):
            if marks.isEmpty { marks = [p]; return }
            var copy = model.world
            do {
                try Cartography.place(child, on: m.id, from: marks[0], to: p, in: &copy)
                model.world = copy; model.saveWorld()
                model.message = "“\(copy.maps.first { $0.id == child }?.name ?? child)” now lies on “\(m.name)”; its scale follows."
            } catch { model.message = (error as? Geography.Refusal)?.description ?? error.localizedDescription }
            marks = []; mode = .browse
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
                if pinned != nil {
                    Text(m.name).font(LW.serif(20, .bold)).foregroundStyle(LW.text).lineLimit(1)
                } else if Cartography.worldMaps(model.world).count > 1 {
                    Picker("", selection: Binding(get: { m.id }, set: { mapID = $0; shownVersion = nil; marks = []; anchors = [] })) {
                        ForEach(Cartography.worldMaps(model.world)) { Text($0.name).tag($0.id) }
                    }.labelsHidden()
                } else {
                    Text(m.name).font(LW.serif(20, .bold)).foregroundStyle(LW.text).lineLimit(1)
                }
                Spacer()
                Menu {
                    Button("New Version of \(m.name)…") { importMap(into: m) }
                    Button("Import Another Map…") { importMap(into: nil) }
                    Button("Import from Azgaar…") { importAzgaar(into: m) }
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
            drawnLayersCard(m)
            journeyCard(m)
            placesCard(m)
            versionsCard(m)
        }
    }

    func lockCard(_ m: AtlasMap, _ v: MapVersion) -> some View {
        let st = integrity[v.sha256]
        let canonical = v.version == m.canonical
        let followsDate = shownVersion == nil && m.dated
        let bad: Bool = { if case .changed = st { return true }; return st == .missing }()
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: bad ? "lock.trianglebadge.exclamationmark.fill" : canonical ? "lock.fill" : "clock.arrow.circlepath")
                .font(.title2).foregroundStyle(bad ? LW.danger : LW.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(bad ? (st == .missing ? "The map file is missing" : "The map file changed after it was locked")
                         : followsDate ? "Version \(v.version) for \(model.calendar.format(model.worldDay)), locked"
                         : canonical ? "Canonical map locked" : "Older version \(v.version)")
                    .font(.callout.weight(.semibold))
                Text("\((v.file as NSString).lastPathComponent) · \(v.width.formatted()) × \(v.height.formatted()) · SHA-256 \(String(v.sha256.prefix(8)))…")
                    .font(.caption).foregroundStyle(LW.text2).textSelection(.enabled)
                Text(st == nil ? "Checking the file…"
                     : st == .unchanged ? "Checked just now, unchanged."
                     : st == .missing ? "Lorewright cannot find it in the world folder. Import it again as a new version."
                     : "Someone or something edited it on disk. Lorewright shows it as it is now; import the map you want as a new version, with a note.")
                    .font(.caption).foregroundStyle(bad ? LW.danger : LW.text3)
                if !canonical && !followsDate {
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
        // a place counts as on this map only when its pin falls inside the picture
        let size = CGSize(width: m.current?.width ?? 0, height: m.current?.height ?? 0)
        let onMap = places.filter { p in
            guard let pt = model.world.coords(p.id).flatMap(m.pixel) else { return false }
            return size.width == 0 || (pt.x >= 0 && pt.y >= 0 && pt.x <= size.width && pt.y <= size.height)
        }
        // on the map of a place, only that place's own parts can be pinned (a pin moves the place's coordinates)
        let pinnedPlace = m.place
        let off = places.filter { p in
            guard !onMap.contains(where: { $0.id == p.id }) else { return false }
            guard let home = pinnedPlace else { return true }
            return p.id != home && Cartography.path(to: p.id, on: model.worldDay, in: model.world).contains(home)
        }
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

    // MARK: drawn layers

    func layerBinding(_ m: AtlasMap) -> MapLayer? { (m.layers ?? []).first { $0.id == activeLayer } ?? m.layers?.first }

    func updateLayers(_ m: AtlasMap, _ change: (inout [MapLayer]) -> Void) {
        var n = m; var l = n.layers ?? []; change(&l); n.layers = l; save(n)
    }

    func newLayer(_ m: AtlasMap) {
        guard let name = ask("New layer", "A layer holds regions, roads, rivers and names that you draw over the map, each for a span of world time. For example Borders, Roads or Battles.", "", placeholder: "Borders"), !name.isEmpty else { return }
        let id = model.world.newID(for: "layer-" + name)
        let color = MapLayer.palette[(m.layers?.count ?? 0) % MapLayer.palette.count]
        updateLayers(m) { $0.append(MapLayer(id: id, name: name, color: color)) }
        activeLayer = id
    }

    /// Name and world dates of a feature just drawn: one dialog with three fields.
    func askFeature(_ kind: MapFeature.Kind, name: String = "", from: String = "", until: String = "") -> (String, String?, String?)? {
        let a = NSAlert()
        a.messageText = kind == .region ? "Name the region" : kind == .line ? "Name the line" : "The name on the map"
        a.informativeText = "With world dates it appears on the first and is gone from the second, as the world date moves. Leave them empty to show it always."
        // fixed frames: an NSStackView in an alert accessory collapses its fields to nothing
        let width: CGFloat = 300, row: CGFloat = 46
        let box = NSView(frame: NSRect(x: 0, y: 0, width: width, height: row * 3))
        func field(_ title: String, _ v: String, _ ph: String, row i: Int) -> NSTextField {
            let top = row * CGFloat(2 - i)
            let l = NSTextField(labelWithString: title)
            l.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
            l.textColor = .secondaryLabelColor
            l.frame = NSRect(x: 0, y: top + 26, width: width, height: 16)
            let f = NSTextField(frame: NSRect(x: 0, y: top + 2, width: width, height: 22))
            f.stringValue = v; f.placeholderString = ph
            f.bezelStyle = .roundedBezel; f.isEditable = true; f.isSelectable = true
            box.addSubview(l); box.addSubview(f)
            return f
        }
        let n = field("Name", name, kind == .region ? "e.g. Free Council of Calder" : kind == .line ? "e.g. North road" : "e.g. Ruins of Dask Tower", row: 0)
        let f = field("From (world date, optional)", from, "e.g. 1 Harvest 608", row: 1)
        let u = field("Until (world date, optional)", until, "e.g. 2 Frost 611", row: 2)
        n.nextKeyView = f; f.nextKeyView = u; u.nextKeyView = n
        a.accessoryView = box
        a.layout()
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = n
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let t = { (x: NSTextField) -> String? in let v = x.stringValue.trimmingCharacters(in: .whitespacesAndNewlines); return v.isEmpty ? nil : v }
        guard let nm = t(n) else { return nil }
        for d in [t(f), t(u)].compactMap({ $0 }) where model.calendar.day(d) == nil {
            model.message = "Lorewright cannot read “\(d)” in this world's calendar, so that date does not hide anything yet."
        }
        return (nm, t(f), t(u))
    }

    func finishSketch(_ m: AtlasMap) {
        guard case .draw(let k) = mode else { return }
        let pts = sketch
        mode = .browse; sketch = []
        guard pts.count >= (k == .region ? 3 : k == .line ? 2 : 1), let (name, from, until) = askFeature(k) else { return }
        var layer = layerBinding(m)?.id
        if layer == nil {
            layer = "layer-notes"
            updateLayers(m) { $0.append(MapLayer(id: "layer-notes", name: "Notes", color: MapLayer.palette[0])) }
        }
        let f = MapFeature(id: model.world.newID(for: "feature-" + name), name: name, kind: k,
                           points: pts.map { [(Double($0.x) * 10).rounded() / 10, (Double($0.y) * 10).rounded() / 10] }, from: from, until: until)
        let current = maps.first { $0.id == m.id } ?? m
        updateLayers(current) { ls in if let i = ls.firstIndex(where: { $0.id == layer }) { ls[i].features.append(f) } }
        selectedFeature = f.id
        if !f.visible(on: model.worldDay, calendar: model.calendar) {
            model.message = "\(name) is drawn, but the world date \(model.calendar.format(model.worldDay)) is outside \(f.span(model.calendar)), so it is hidden now."
        }
    }

    func drawnLayersCard(_ m: AtlasMap) -> some View {
        let layers = m.layers ?? []
        let active = layerBinding(m)
        let day = model.worldDay, cal = model.calendar
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Drawn Layers").font(.headline)
                Spacer()
                Button("New Layer…") { newLayer(m) }.controlSize(.small)
            }
            if layers.isEmpty {
                Text("Draw borders, roads, rivers and names over the map, each for a span of world time. They change as the world date moves; the map file stays as it is.")
                    .font(.caption).foregroundStyle(LW.text2)
            }
            ForEach(layers) { l in
                let now = l.features.filter { $0.visible(on: day, calendar: cal) }.count
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { l.visible }, set: { v in updateLayers(m) { ls in if let i = ls.firstIndex(where: { $0.id == l.id }) { ls[i].visible = v } } }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    Circle().fill(Color(nsColor: NSColor(hex: l.color))).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(l.name).font(.callout.weight(l.id == active?.id ? .semibold : .regular))
                        Text("\(now) of \(l.features.count) on \(cal.format(day))\(l.source.map { " · from \($0)" } ?? "")").font(.caption2).foregroundStyle(LW.text3)
                    }
                    Spacer()
                    Menu {
                        Button("Draw Here") { activeLayer = l.id }
                        Button("Rename…") {
                            if let n = ask("Rename the layer", "", l.name, placeholder: "Name"), !n.isEmpty {
                                updateLayers(m) { ls in if let i = ls.firstIndex(where: { $0.id == l.id }) { ls[i].name = n } }
                            }
                        }
                        Divider()
                        Button("Delete Layer") {
                            updateLayers(m) { $0.removeAll { $0.id == l.id } }
                            if activeLayer == l.id { activeLayer = "" }
                        }
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                }
                .contentShape(Rectangle())
                .onTapGesture { activeLayer = l.id }
            }
            if let l = active {
                Divider()
                Text("Draw on \(l.name)").font(.caption.weight(.semibold)).foregroundStyle(LW.text2)
                HStack(spacing: 6) {
                    ForEach(MapFeature.Kind.allCases, id: \.self) { k in
                        Button { mode = .draw(k); sketch = []; marks = [] } label: {
                            Label(k == .region ? "Region" : k == .line ? "Line" : "Name", systemImage: k == .region ? "pentagon" : k == .line ? "point.topleft.down.to.point.bottomright.curvepath" : "character.textbox")
                        }
                        .tint(mode == .draw(k) ? LW.accent : nil)
                    }
                }.buttonStyle(.bordered).controlSize(.small)
                ForEach(l.features) { f in
                    let shown = f.visible(on: day, calendar: cal)
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: f.kind == .region ? "pentagon.fill" : f.kind == .line ? "line.diagonal" : "textformat")
                            .font(.caption).foregroundStyle(Color(nsColor: NSColor(hex: l.color))).frame(width: 14)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(f.name).font(.caption.weight(f.id == selectedFeature ? .bold : .medium))
                            Text(f.span(cal) + (shown ? "" : ", hidden on \(cal.format(day))")).font(.caption2).foregroundStyle(shown ? LW.text2 : LW.text3)
                        }
                        Spacer()
                        Button {
                            if let (n, from, until) = askFeature(f.kind, name: f.name, from: f.from ?? "", until: f.until ?? "") {
                                updateLayers(m) { ls in
                                    if let i = ls.firstIndex(where: { $0.id == l.id }), let j = ls[i].features.firstIndex(where: { $0.id == f.id }) {
                                        ls[i].features[j].name = n; ls[i].features[j].from = from; ls[i].features[j].until = until
                                    }
                                }
                            }
                        } label: { Image(systemName: "pencil") }.buttonStyle(.plain).help("Name and dates")
                        Button {
                            updateLayers(m) { ls in if let i = ls.firstIndex(where: { $0.id == l.id }) { ls[i].features.removeAll { $0.id == f.id } } }
                        } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Delete")
                    }
                    .opacity(shown ? 1 : 0.55)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedFeature = f.id; if let p = f.labelPoint { focus = p; focusToken += 1 } }
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    func dateVersion(_ m: AtlasMap, _ v: MapVersion) {
        guard let d = ask("World date of version \(v.version)", "From this date the Atlas shows this version as the world date moves. Leave it empty for a version without a date.", v.from ?? "", placeholder: "1 Harvest 608") else { return }
        if !d.isEmpty, model.calendar.day(d) == nil { model.message = "Lorewright cannot read “\(d)” in this world's calendar."; return }
        var n = m
        if let i = n.versions.firstIndex(where: { $0.version == v.version }) { n.versions[i].from = d.isEmpty ? nil : d }
        save(n); shownVersion = nil
    }

    func importAzgaar(into existing: AtlasMap?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = "Choose the full JSON export from Azgaar's Fantasy Map Generator (Tools, Export, Export to JSON, Full)."
        guard p.runModal() == .OK, let u = p.url else { return }
        if let id = AtlasActions.importAzgaar(model, json: u, image: nil, into: existing?.id) { mapID = id; shownVersion = nil; fitToken += 1 }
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
                        Text(v.from.map { "Shows the world from \($0)" } ?? "No world date").font(.caption).foregroundStyle(v.from == nil ? LW.text3 : LW.accent)
                    }
                    Spacer()
                    Button("Date…") { dateVersion(m, v) }.controlSize(.small)
                    if v.version != (version?.version ?? -1) { Button("View") { shownVersion = v.version }.controlSize(.small) }
                }
            }
            Button("New Version…") { importMap(into: m) }.controlSize(.small)
            Text(m.dated ? "With world dates, the Atlas shows the version for the world date; View pins one."
                         : "Give versions a world date and the Atlas changes map as the world date moves.")
                .font(.caption2).foregroundStyle(LW.text3)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Atlas work the menu, the Atlas and the test hooks share.
enum AtlasActions {
    /// Reads an Azgaar export onto a map (a new one from `image`, or asks for the image), sets the scale if the map
    /// has none, adds the realm and marker layers, and puts burgs and realms into the Import Inbox. Returns the map id.
    @MainActor @discardableResult
    static func importAzgaar(_ model: AppModel, json: URL, image: URL?, into mapID: String?) -> String? {
        guard let root = model.store?.url else { return nil }
        let a: Azgaar.Map
        do { a = try Azgaar.read(try Data(contentsOf: json)) } catch {
            model.message = (error as? LocalizedError)?.errorDescription ?? "Lorewright could not read \(json.lastPathComponent)."
            return nil
        }
        var target = model.world.maps.first { $0.id == mapID }
        if target == nil {
            var img = image
            if img == nil {
                let q = NSOpenPanel()
                q.allowedContentTypes = Atlas.imageTypes
                q.message = "Now choose the map image exported from Azgaar (PNG or JPEG) for \(a.name)."
                guard q.runModal() == .OK else { return nil }
                img = q.url
            }
            guard let img else { return nil }
            do { target = try Atlas.importImage(img, world: root, into: nil, name: a.name, note: "From Azgaar's Fantasy Map Generator", newID: model.world.newID(for: a.name)) }
            catch { model.message = "The map could not be imported: \(error.localizedDescription)"; return nil }
        }
        guard var m = target, let v = m.current else { return nil }
        let plan = Azgaar.plan(a, image: CGSize(width: v.width, height: v.height), map: m.calibrated ? m : nil)
        if !m.calibrated { m.milesPerPixel = plan.milesPerPixel; m.origin = plan.origin }
        m.layers = (m.layers ?? []).filter { $0.source != "Azgaar" } + [plan.realms, plan.markers].compactMap { $0 }
        var all = model.world.maps
        if let i = all.firstIndex(where: { $0.id == m.id }) { all[i] = m } else { all.append(m) }
        model.world.maps = all
        model.saveWorld()
        let b = model.startImport(file: "Azgaar: \(json.lastPathComponent)")
        var new = 0
        for var f in Azgaar.findings(a, plan: plan, world: model.world) {
            if model.proposals.contains(where: { $0.key == f.key }) { continue }
            f.batch = b; model.proposals.append(f)
            if f.kind != .known { new += 1 }
        }
        model.message = "Read \(a.burgs.count) towns and \(a.states.count) realms from \(a.name). \(new) wait in the Import Inbox; realm names and markers are drawn layers on the map."
        return m.id
    }
}
