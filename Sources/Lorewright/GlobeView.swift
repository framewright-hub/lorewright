import SwiftUI
import AppKit
import SceneKit
import ImageIO
import LorewrightCore

// World setup › Globe (0.18): the world as a planet you turn with the mouse and zoom from the whole planet down
// to a town. Everything on it comes from the world: the world map (the whole planet for a 2:1 map, otherwise a
// patch at a chosen latitude), the Cartographer maps placed on it, drawn layers on the world date, places.
// Lines and names are drawn over the planet, so they stay sharp at every zoom and follow the date.

struct GlobeLayers: Equatable {
    var borders = true, roads = true, names = true, places = true, grid = false, night = false
}

struct GlobeData: Equatable {
    var folder: URL?
    var whole: Bool
    var baseFile: String?
    var patches: [Globe.Patch]
    var lines: [Globe.Line]
    var pins: [Globe.Pin]
    var labels: [Globe.Label]
    var land: [[LatLon]]          // regions of continents and states, filled when there is no map image
    var extent: Double            // degrees the world map reaches
    var home: LatLon
    var masks: [String: LandMaskSource] = [:]
    var parents: [String: String] = [:]
    var baseID: String?
    var baseName: String?
    var gridOnly = false

}

/// Lets SwiftUI buttons move the camera of the AppKit view.
final class GlobeController: ObservableObject {
    weak var view: GlobeSCNView?
    func zoom(_ f: Double) { view?.zoom(by: f) }
    func home() { view?.goHome(animated: true) }
    func fitMap() { view?.fitMap(animated: true) }
    func fly(to ll: LatLon, alt: Double? = nil, animated: Bool = true) { view?.fly(to: ll, alt: alt, animated: animated) }
}

struct GlobeView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var controller = GlobeController()
    @State private var selected: String?
    @State private var layers = GlobeLayers()
    @State private var circumference = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var setupError: String?

    var w: World { model.world }

    var data: GlobeData {
        let day = model.worldDay
        let base = Globe.baseMap(w)
        let lines = Globe.lines(w, on: day)
        let s = Globe.setup(w)
        let land = lines.filter { l in l.closed && ["continent", "state"].contains(w.entity(l.entity)?.kind ?? "") }.map(\.points)
        let patches = Globe.patches(w), maps = w.maps
        var masks: [String: LandMaskSource] = [:], parents: [String: String] = [:]
        for m in maps {
            masks[m.id] = LandMask.source(m, in: w)
            parents[m.id] = m.parent
        }
        return GlobeData(folder: model.store?.url, whole: Globe.isWholePlanet(base), baseFile: base?.current?.file,
                         patches: patches, lines: lines, pins: Globe.pins(w, on: day), labels: Globe.labels(w, on: day),
                         land: land, extent: Globe.extent(w), home: Globe.isWholePlanet(base) ? LatLon(20, 0) : LatLon(s.lat, s.lon),
                         masks: masks, parents: parents, baseID: base?.id, baseName: base?.name,
                         gridOnly: base?.current?.note == Cartography.gridNote && base?.current?.landMask == nil)
    }

    var body: some View {
        let d = data
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                GlobeCanvas(data: d, layers: layers, selected: selected, controller: controller) { selected = $0 }
                    .background(Color.black)
                VStack(spacing: 6) {
                    Button { controller.zoom(0.6) } label: { Image(systemName: "plus") }.help("Zoom in").accessibilityLabel("Zoom In")
                    Button { controller.zoom(1 / 0.6) } label: { Image(systemName: "minus") }.help("Zoom out").accessibilityLabel("Zoom Out")
                    Button { controller.fitMap() } label: { Image(systemName: "map") }.help("Show the world map").accessibilityLabel("Show the World Map")
                    Button { controller.home() } label: { Image(systemName: "globe") }.help("Show the whole planet").accessibilityLabel("Show the Whole Planet")
                }
                .buttonStyle(.bordered).controlSize(.small).padding(12)
                if d.baseID == nil || Globe.baseMap(w)?.calibrated == false {
                    Text(Globe.baseMap(w) == nil ? "Create a World Grid in Cartographer or import a world map in Atlas." : "The world map has no scale yet. Set it in the Atlas so places can lie on the planet.")
                        .font(.callout).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.top, 12).padding(.leading, 60)
                }
            }
            Divider()
            panel(d).frame(width: 290)
        }
        .onAppear {
            loadSetup()
            if let id = model.globeMapFocus {
                model.globeMapFocus = nil
                if let patch = d.patches.first(where: { $0.id == id }) {
                    selected = patch.place
                    DispatchQueue.main.async { controller.fly(to: patch.center, alt: patch.fitAltitude, animated: false) }
                }
            }
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--globe"), i + 1 < args.count {
                let id = args[i + 1]
                selected = id
                var alt = d.patches.first(where: { $0.place == id })?.fitAltitude ?? 0.02
                if let j = args.firstIndex(of: "--globe-alt"), j + 1 < args.count, let a = Double(args[j + 1]) { alt = a }
                if let p = data.pins.first(where: { $0.id == id }) { DispatchQueue.main.async { controller.fly(to: p.at, alt: alt, animated: false) } }
            }
        }
        .onChange(of: model.world.raw["globe"]) { _, _ in loadSetup() }
    }

    func loadSetup() {
        let s = Globe.setup(w)
        circumference = String(Int(s.circumference.rounded())); lat = String(format: "%.1f", s.lat); lon = String(format: "%.1f", s.lon)
    }

    // MARK: panel

    func panel(_ d: GlobeData) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Globe").font(LW.serif(22, .bold))
                Text("The world on \(model.calendar.format(model.worldDay)). Drag to turn, scroll or pinch to zoom, double click to go closer. Click a place or a realm.")
                    .font(.caption).foregroundStyle(LW.text3)
                if !d.patches.isEmpty {
                    Menu {
                        ForEach(d.patches.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { patch in
                            Button(patch.name) {
                                selected = patch.place
                                controller.fly(to: patch.center, alt: patch.fitAltitude)
                            }
                        }
                    } label: { Label("Zoom to Map", systemImage: "scope") }
                    .help("Go straight to any map placed in Cartographer")
                }
                if let id = selected, let e = w.entity(id) { card(e, d) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Layers").font(.headline)
                    Toggle("Realm borders", isOn: $layers.borders)
                    Toggle("Roads and rivers", isOn: $layers.roads)
                    Toggle("Names", isOn: $layers.names)
                    Toggle("Places", isOn: $layers.places)
                    Toggle("Grid", isOn: $layers.grid)
                    Toggle("Night side", isOn: $layers.night)
                    Text("Far away the globe names continents and seas, closer realms, close up towns.").font(.caption).foregroundStyle(LW.text3)
                }
                .toggleStyle(.switch).controlSize(.small)
                .padding(10).background(LW.card, in: RoundedRectangle(cornerRadius: 10))
                planetCard(d)
            }
            .padding(14)
        }
        .background(LW.side)
    }

    private func mapRoute(_ patch: Globe.Patch, _ d: GlobeData) -> [Globe.Patch] {
        var path = [patch], here = patch
        while let parent = d.parents[here.id], parent != d.baseID,
              let next = d.patches.first(where: { $0.id == parent }), path.count < d.patches.count {
            path.append(next)
            here = next
        }
        return path.reversed()
    }

    func card(_ e: Record, _ d: GlobeData) -> some View {
        let day = model.worldDay
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: e.kind.kindSymbol).foregroundStyle(LW.accent)
                Text(e.name).font(.headline)
                Spacer()
                Button { selected = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close")
            }
            if e.kind == "state" {
                let ruler = Geography.ruler(of: e.id, on: day, in: w).flatMap { w.entity($0["value"])?.name }
                Text([e["rank"], ruler.map { "ruled by \($0)" }].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(LW.text2)
            }
            if let patch = d.patches.first(where: { $0.place == e.id }) {
                let route = mapRoute(patch, d)
                VStack(alignment: .leading, spacing: 4) {
                    if let title = d.baseName {
                        Button(title) { controller.fitMap() }.buttonStyle(.link)
                    }
                    ForEach(route) { level in
                        Button { controller.fly(to: level.center, alt: level.fitAltitude) } label: {
                            Label(level.name, systemImage: "scope")
                        }.buttonStyle(.link).padding(.leading, CGFloat(min(6, level.depth)) * 8)
                    }
                }
            }
            let path = Cartography.path(to: e.id, on: day, in: w).dropLast().compactMap { w.entity($0)?.name }
            if !path.isEmpty { Text("In " + path.joined(separator: " › ")).font(.caption).foregroundStyle(LW.text2) }
            if let p = d.pins.first(where: { $0.id == e.id }) {
                Text(String(format: "%.2f° %@, %.2f° %@", abs(p.at.lat), p.at.lat >= 0 ? "N" : "S", abs(p.at.lon), p.at.lon >= 0 ? "E" : "W")).font(.caption.monospacedDigit()).foregroundStyle(LW.text3)
            }
            HStack {
                Button("Open in Codex") { model.show(entity: e.id) }
                if Cartography.map(of: e.id, in: w) != nil || ["place", "state", "continent"].contains(e.kind) {
                    Button("Open Map") { model.cartographerFocus = e.id; model.section = .cartographer }
                }
            }.controlSize(.small)
            HStack {
                Button("History") { model.historyFocus = e.id; model.section = .history }
                if let patch = d.patches.first(where: { $0.place == e.id }) {
                    Button("Go There") { controller.fly(to: patch.center, alt: patch.fitAltitude) }
                } else if let p = d.pins.first(where: { $0.id == e.id }) {
                    Button("Go There") { controller.fly(to: p.at, alt: 0.01) }
                }
            }.controlSize(.small)
        }
        .padding(10).background(LW.accentBg, in: RoundedRectangle(cornerRadius: 10))
    }

    func planetCard(_ d: GlobeData) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Planet").font(.headline)
            if d.whole {
                Text(d.gridOnly ? "World Grid positions your maps. Only the maps you place in Cartographer appear on the globe." : "The world map is twice as wide as it is high, so it covers the whole planet, pole to pole.").font(.caption).foregroundStyle(LW.text2)
            } else {
                Text("The world map lies on the planet as one region. Its size comes from its scale; here you say how big the planet is and where the map's middle lies.").font(.caption).foregroundStyle(LW.text2)
            }
            HStack { Text("Around the equator").font(.caption); Spacer(); TextField("miles", text: $circumference).frame(width: 80).multilineTextAlignment(.trailing); Text("mi").font(.caption) }
            if !d.whole {
                HStack { Text("Map middle, latitude").font(.caption); Spacer(); TextField("lat", text: $lat).frame(width: 60).multilineTextAlignment(.trailing) }
                HStack { Text("longitude").font(.caption); Spacer(); TextField("lon", text: $lon).frame(width: 60).multilineTextAlignment(.trailing) }
            }
            HStack {
                Button("Apply") { applySetup() }.controlSize(.small)
                Button("Earth Size") { circumference = "24900" }.controlSize(.small).help("24,900 miles around, like the Earth")
            }
            if let e = setupError { Text(e).font(.caption).foregroundStyle(LW.danger) }
        }
        .textFieldStyle(.roundedBorder).controlSize(.small)
        .padding(10).background(LW.card, in: RoundedRectangle(cornerRadius: 10))
    }

    func applySetup() {
        func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")) }
        guard let c = num(circumference), let la = num(lat), let lo = num(lon) else { setupError = "Numbers only, such as 24900 and 35.5."; return }
        var copy = model.world
        do {
            try Globe.setSetup(GlobeSetup(circumference: c, lat: la, lon: lo), in: &copy)
            setupError = nil
            model.world = copy; model.saveWorld()
            controller.home()
        } catch { setupError = error.localizedDescription }
    }
}

// MARK: - SceneKit view

struct GlobeCanvas: NSViewRepresentable {
    var data: GlobeData
    var layers: GlobeLayers
    var selected: String?
    var controller: GlobeController
    var onSelect: (String?) -> Void

    func makeNSView(context: Context) -> GlobeContainer {
        let box = GlobeContainer(frame: .zero)
        let v = box.globe
        controller.view = v
        v.onSelect = onSelect
        v.apply(data: data, layers: layers, selected: selected)
        let args = ProcessInfo.processInfo.arguments
        var alt: Double?
        if let i = args.firstIndex(of: "--globe-alt"), i + 1 < args.count { alt = Double(args[i + 1]) }
        if let a = alt { v.fly(to: data.home, alt: a, animated: false) } else { v.fitMap(animated: false); v.settle() }
        return box
    }

    func updateNSView(_ box: GlobeContainer, context: Context) {
        let v = box.globe
        v.onSelect = onSelect
        controller.view = v
        v.apply(data: data, layers: layers, selected: selected)
    }
}

final class GlobeSCNView: SCNView, SCNSceneRendererDelegate {
    var onSelect: ((String?) -> Void)?
    private(set) var data: GlobeData?
    private var layers = GlobeLayers()
    private var selected: String?

    // camera: where it looks down from, and how high (planet radius 1)
    private var camLat = 20.0, camLon = 0.0, alt = 2.0
    private let cameraNode = SCNNode()
    private let planet = SCNNode()
    private let patchRoot = SCNNode(), lineRoot = SCNNode(), pinRoot = SCNNode(), gridRoot = SCNNode()
    private let ambient = SCNNode(), sun = SCNNode()
    private let labelsView = GlobeLabelsView()
    private var patchKey = ""
    private var pinNodes: [String: SCNNode] = [:]
    private var dragStart: NSPoint?, dragged = false, lastDrag: NSPoint?
    private var lastView = ""
    /// Until someone moves the camera, it follows the world map as the world loads.
    private var moved = false

    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        setup()
    }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        let s = SCNScene()
        scene = s
        backgroundColor = NSColor(red: 0.02, green: 0.05, blue: 0.07, alpha: 1)
        antialiasingMode = .multisampling4X
        allowsCameraControl = false
        let cam = SCNCamera(); cam.fieldOfView = 40; cam.zNear = 0.001; cam.zFar = 20
        cameraNode.camera = cam
        s.rootNode.addChildNode(cameraNode)
        planet.name = "planet"
        planet.geometry = Self.sphere(segments: 384)
        let m = SCNMaterial(); m.lightingModel = .lambert; m.diffuse.contents = Self.ocean(land: []); m.isDoubleSided = false
        planet.geometry?.firstMaterial = m
        for n in [planet, patchRoot, gridRoot, lineRoot, pinRoot] { s.rootNode.addChildNode(n) }
        ambient.light = SCNLight(); ambient.light?.type = .ambient
        sun.light = SCNLight(); sun.light?.type = .directional
        sun.eulerAngles = SCNVector3(-0.3, 0.9, 0)
        s.rootNode.addChildNode(ambient); s.rootNode.addChildNode(sun)
        delegate = self
        isPlaying = true
        labelsView.frame = bounds; labelsView.autoresizingMask = [.width, .height]
        addSubview(labelsView)
        placeCamera()
    }

    // MARK: data

    func apply(data d: GlobeData, layers l: GlobeLayers, selected sel: String?) {
        let old = data
        data = d; layers = l; selected = sel
        let key = ([d.whole ? "whole" : "patch", d.baseFile ?? "", d.folder?.path ?? ""] + d.patches.map { "\($0.id)|\($0.file)|\(String(describing: $0.grid.first))|\(String(describing: $0.grid.last))" } + d.land.map { "\($0.count)" } + d.masks.values.map { $0.mapID + LandMask.key($0) + ($0.edited ?? "") }.sorted()).joined(separator: ";")
        if key != patchKey { patchKey = key; rebuildSurface(d); if !moved { fitMap(animated: false); moved = false } }
        if old?.lines != d.lines || old == nil { rebuildLines(d) }
        if old?.pins != d.pins || old == nil { rebuildPins(d) }
        lineRoot.childNodes.forEach { n in n.isHidden = n.name == "border" ? !l.borders : !l.roads }
        pinRoot.isHidden = !l.places
        if l.grid && gridRoot.childNodes.isEmpty { gridRoot.addChildNode(Self.grid()) }
        gridRoot.isHidden = !l.grid
        ambient.light?.intensity = l.night ? 160 : 700
        sun.light?.intensity = l.night ? 1100 : 420
        for (id, n) in pinNodes { n.geometry?.firstMaterial?.diffuse.contents = id == sel ? LW.lampNS : (n.value(forKey: "hasMap") as? Bool == true ? NSColor(red: 0.85, green: 0.66, blue: 0.31, alpha: 1) : NSColor.white) }
        updateScale()
    }

    private func rebuildSurface(_ d: GlobeData) {
        patchRoot.childNodes.forEach { $0.removeFromParentNode() }
        let mat = planet.geometry?.firstMaterial
        // 0.22: the planet always has its own sea; a map gives only its land (see LandMask). The drawn regions are
        // filled in only when there is no map at all, so their rough outlines never show around a map's coast.
        let sea = Self.ocean(land: d.baseFile == nil ? d.land : [])
        mat?.diffuse.contents = sea
        let gen = surfaceGeneration &+ 1
        surfaceGeneration = gen
        if d.whole, !d.gridOnly, let f = d.baseFile, let folder = d.folder, let id = d.baseID, let src = d.masks[id] {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let img = LandMask.loadImage(folder.appendingPathComponent(f), maxSide: 8192) else { return }
                let masked = LandMask.ensure(src, world: folder).flatMap { LandMask.loadImage($0, maxSide: LandMask.maxSide) }.flatMap { LandMask.apply(img, mask: $0) }
                let out = masked.flatMap { Self.over(sea, $0) } ?? img
                DispatchQueue.main.async { if self?.surfaceGeneration == gen { mat?.diffuse.contents = out } }
            }
        }
        tiles.removeAll()
        for p in d.patches {
            let node = SCNNode(geometry: Self.patchGeometry(p, radius: 1.000002))
            node.name = "patch"
            node.renderingOrder = 10 + 2 * p.depth
            let m = SCNMaterial()
            m.lightingModel = .lambert
            m.diffuse.contents = NSColor.clear
            m.diffuse.mipFilter = .linear
            m.diffuse.minificationFilter = .linear
            m.diffuse.magnificationFilter = .linear
            // Render front faces in placement order. Comparing the depth of independently
            // triangulated meshes cuts holes in patches where chords dip below the globe.
            m.isDoubleSided = false
            m.transparencyMode = .aOne; m.blendMode = .alpha
            m.writesToDepthBuffer = false; m.readsFromDepthBuffer = false
            node.geometry?.firstMaterial = m
            node.opacity = 0
            patchRoot.addChildNode(node)
            if let src = d.masks[p.id] { tiles.append(Tile(node, p, src)) }
        }
    }

    private final class Tile {
        let node: SCNNode
        let patch: Globe.Patch
        let source: LandMaskSource
        let span: Double
        var loaded = 0, requested = 0
        var backdrop: SCNNode?
        var priority = 0.0
        init(_ node: SCNNode, _ patch: Globe.Patch, _ source: LandMaskSource) {
            self.node = node; self.patch = patch; self.source = source
            span = max(0.0000001, patch.spanDegrees * .pi / 180)
        }
    }
    private var tiles: [Tile] = []
    private var loading = false

    /// Only one image is in flight. Re-evaluate the next request after every completion
    /// so a quick zoom does not wait for dozens of now invisible town maps.
    private func loadNext() {
        guard !loading, let folder = data?.folder,
              let tile = tiles.filter({ $0.requested > 0 && $0.loaded != $0.requested })
                .max(by: { $0.priority < $1.priority }) else { return }
        loading = true
        let size = tile.requested, src = tile.source, gen = surfaceGeneration
        Self.work.async { [weak self] in
            // A tiny copy supplies the local ground colour when the printed symbols
            // on a parent map grow larger than the town plan itself.
            let backdrop = size >= 512 && (!src.point || src.outlineFromImage)
                ? LandMask.loadImage(folder.appendingPathComponent(src.file), maxSide: 32) : nil
            let texture: CGImage? = autoreleasepool {
                guard let img = LandMask.loadImage(folder.appendingPathComponent(src.file), maxSide: size),
                      let url = LandMask.ensure(src, world: folder),
                      let mask = LandMask.loadImage(url, maxSide: LandMask.maxSide) else { return nil }
                // A placed map contributes its own geography. Multiplying its alpha by
                // the parent's coastline erased entire islands, ports and offshore ruins.
                return LandMask.apply(img, mask: mask)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                if self.surfaceGeneration == gen, tile.requested > 0 {
                    tile.loaded = size
                    if let texture {
                        tile.node.geometry?.firstMaterial?.diffuse.contents = texture
                        tile.backdrop?.removeFromParentNode()
                        tile.backdrop = nil
                        if let backdrop,
                           let geometry = tile.node.geometry?.copy() as? SCNGeometry,
                           let material = geometry.firstMaterial?.copy() as? SCNMaterial {
                            material.diffuse.contents = backdrop
                            // Keep the coastline and any user edits at full resolution.
                            material.transparent.contents = texture
                            geometry.firstMaterial = material
                            let overlay = SCNNode(geometry: geometry)
                            overlay.renderingOrder = tile.node.renderingOrder + 1
                            tile.node.addChildNode(overlay)
                            tile.backdrop = overlay
                        }
                    }
                }
                self.updateScale()
            }
        }
    }

    /// Masks and images are worked out one after another, off the main thread.
    static let work = DispatchQueue(label: "globe.land", qos: .userInitiated)
    private var surfaceGeneration = 0

    /// A masked map (transparent outside its land) laid over the sea, at the map's size.
    static func over(_ sea: CGImage?, _ map: CGImage) -> CGImage? {
        let W = map.width, H = map.height
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: W, height: H)
        ctx.interpolationQuality = .high
        if let sea { ctx.draw(sea, in: all) }
        ctx.draw(map, in: all)
        return ctx.makeImage()
    }

    private func rebuildLines(_ d: GlobeData) {
        lineRoot.childNodes.forEach { $0.removeFromParentNode() }
        for kind in [Globe.Line.Kind.border, .road] {
            for (color, group) in Dictionary(grouping: d.lines.filter { $0.kind == kind }, by: \.color) {
                var v: [SCNVector3] = [], idx: [Int32] = []
                for l in group {
                    let start = Int32(v.count)
                    // A two-degree chord dips through the surface between its endpoints.
                    let points = Globe.densify(l.points, closed: l.closed, step: 0.45)
                    for p in points { let q = Globe.vector(p, radius: 1.00001); v.append(SCNVector3(q.x, q.y, q.z)) }
                    let n = Int32(points.count)
                    guard n >= 2 else { continue }
                    for i in 0..<(n - 1) { idx += [start + i, start + i + 1] }
                    if l.closed { idx += [start + n - 1, start] }
                }
                let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
                let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = NSColor(hex: color)
                g.firstMaterial = m
                let node = SCNNode(geometry: g); node.renderingOrder = 500; node.name = kind == .border ? "border" : "road"
                lineRoot.addChildNode(node)
            }
        }
    }

    private func rebuildPins(_ d: GlobeData) {
        pinRoot.childNodes.forEach { $0.removeFromParentNode() }
        pinNodes = [:]
        let sphere = SCNSphere(radius: 1); sphere.segmentCount = 16
        for p in d.pins {
            let g = sphere.copy() as! SCNGeometry
            let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = NSColor.white
            g.firstMaterial = m
            let n = SCNNode(geometry: g)
            n.renderingOrder = 510
            let q = Globe.vector(p.at, radius: 1.000004)
            n.position = SCNVector3(q.x, q.y, q.z)
            n.setValue(p.hasMap, forKey: "hasMap")
            pinRoot.addChildNode(n); pinNodes[p.id] = n
        }
    }

    // MARK: camera

    private func placeCamera() {
        let p = Globe.vector(LatLon(camLat, camLon), radius: 1 + alt)
        cameraNode.position = SCNVector3(p.x, p.y, p.z)
        cameraNode.look(at: SCNVector3(0, 0, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        cameraNode.camera?.zNear = max(0.000001, alt * 0.2)
        cameraNode.camera?.zFar = 1 + alt + 2
        updateScale()
    }

    private func updateScale() {
        let fov = Double(cameraNode.camera?.fieldOfView ?? 40) * .pi / 180
        let seen = 2 * alt * tan(fov / 2)
        let center = LatLon(camLat, camLon)
        let halfDiagonal = hypot(Double(bounds.width), Double(bounds.height)) / max(1, Double(bounds.height)) / 2
        let visibleRadius = min(acos(1 / (1 + alt)), seen * halfDiagonal * 2)
        var pinScale: [String: Double] = [:]
        var localDetail = 0.0
        var planSpan = 0.0
        for tile in tiles {
            let p = tile.patch
            let distance = Globe.angle(center, p.center) * .pi / 180
            let points = tile.span / seen * Double(bounds.height)
            let visible = distance <= visibleRadius + tile.span && points >= 0.75
            if !visible {
                tile.node.isHidden = true
                tile.requested = 0
                if tile.loaded > 0 {
                    tile.node.geometry?.firstMaterial?.diffuse.contents = NSColor.clear
                    tile.backdrop?.removeFromParentNode()
                    tile.backdrop = nil
                    tile.loaded = 0
                }
                continue
            }
            let limit = max(tile.source.width, tile.source.height)
            let pixels = points * Double(window?.backingScaleFactor ?? 2)
            let resolution = pixels < 180 ? 256 : pixels < 720 ? 1024 : pixels < 1500 ? 2048 : 4096
            tile.requested = min(limit, resolution)
            // Prefer detail at the gaze point over an enormous off-centre parent.
            let coverage = min(points, Double(bounds.height))
            tile.priority = coverage / (1 + distance / max(seen, 0.000001)) + (p.place == selected && selected != nil ? 2000 : 0)
            tile.node.isHidden = tile.loaded == 0
            // Small islands need their silhouette even at overview scale. Bring the
            // larger regional illustrations in gradually over the parent map.
            let geographic = tile.source.outlineFromImage || !tile.source.point
            let t = min(1, max(0, (points - 120) / 420))
            let floor = p.depth == 0 || tile.source.point ? 1.0 : 0.38
            tile.node.opacity = CGFloat(floor + (1 - floor) * t*t*(3 - 2*t))
            if let id = p.place, tile.loaded > 0 {
                pinScale[id] = min(1, max(0.23, points / 45), max(0.2, 150 / points))
                if !geographic && distance < tile.span * 0.35 {
                    planSpan = max(planSpan, tile.span)
                    localDetail = max(localDetail, min(1, max(0, (points - 35) / 150)))
                }
            }
        }
        for tile in tiles where tile.backdrop != nil {
            let fade = min(1, max(0, (tile.span / seen - 6) / 14))
            tile.backdrop?.opacity = tile.span > planSpan * 8 ? CGFloat(localDetail * fade) : 0
        }
        // World-scale routes should not obscure the streets on a town plan.
        lineRoot.opacity = CGFloat(1 - 0.92 * localDetail)
        // Coalesce initial layout, saved camera position and Go There in the same run loop.
        if !loading { DispatchQueue.main.async { [weak self] in self?.loadNext() } }
        let s = max(0.0000001, alt * 0.0035)
        for (id, n) in pinNodes {
            let k = CGFloat(s * (id == selected ? 1.3 : 1) * (pinScale[id] ?? 1))
            n.scale = SCNVector3(k, k, k)
        }
        refreshLabels()
    }

    func zoom(by f: Double) {
        moved = true
        alt = max(0.00004, min(4, alt * f))
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0.25; placeCamera(); SCNTransaction.commit()
    }

    /// The whole planet, turned to the world map.
    func goHome(animated: Bool) {
        guard let d = data else { placeCamera(); return }
        fly(to: d.home, alt: 2.6, animated: animated)
    }

    /// The camera has not been moved by anyone yet.
    func settle() { moved = false }

    /// Close enough that the world map fills the view.
    func fitMap(animated: Bool) {
        guard let d = data else { placeCamera(); return }
        fly(to: d.home, alt: d.whole ? 1.8 : max(0.01, min(1.8, d.extent * .pi / 180 * 1.25)), animated: animated)
    }

    func fly(to ll: LatLon, alt a: Double? = nil, animated: Bool = true) {
        moved = true
        camLat = max(-89.99, min(89.99, ll.lat)); camLon = ll.lon
        if let a { alt = max(0.00004, min(4, a)) }
        if animated { SCNTransaction.begin(); SCNTransaction.animationDuration = 0.45; SCNTransaction.completionBlock = { [weak self] in self?.refreshLabels() } }
        placeCamera()
        if animated { SCNTransaction.commit() }
    }

    // MARK: mouse

    func down(_ e: NSEvent) { moved = true; dragStart = convert(e.locationInWindow, from: nil); lastDrag = dragStart; dragged = false }

    func drag(_ e: NSEvent) {
        guard let s = dragStart, bounds.contains(s) else { return }
        // a click that wobbles a point or two is still a click
        let p = convert(e.locationInWindow, from: nil)
        if !dragged { guard hypot(p.x - s.x, p.y - s.y) > 3 else { return } }
        // by the pointer's own path, so the ground follows the hand
        let last = lastDrag ?? s
        let dx = Double(p.x - last.x), dy = Double(last.y - p.y)
        lastDrag = p
        let k = min(0.4, alt * 40 / max(200, Double(bounds.height)))
        camLon -= dx * k / max(0.2, cos(camLat * .pi / 180))
        camLat = max(-89.99, min(89.99, camLat + dy * k))
        camLon = Globe.wrap(camLon)
        dragged = true
        placeCamera()
    }

    func up(_ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        defer { dragStart = nil }
        // only a click that went down and up on the globe counts
        guard !dragged, let start = dragStart, bounds.contains(start), bounds.contains(p) else { return }
        if e.clickCount == 2 {
            if let ll = latLon(at: p) { fly(to: ll, alt: alt / 3) }
            return
        }
        onSelect?(pick(at: p))
    }

    private func raySlope(at p: CGPoint) -> CGPoint {
        let k = 2 * tan(Double(cameraNode.camera?.fieldOfView ?? 40) * .pi / 360) / max(1, bounds.height)
        return CGPoint(x: (p.x - bounds.midX) * k, y: (p.y - bounds.midY) * k)
    }

    private func zoom(at event: NSEvent, factor: Double) {
        moved = true
        let new = max(0.00004, min(4, alt * factor))
        let p = convert(event.locationInWindow, from: nil)
        let c = Globe.zoomCenter(LatLon(camLat, camLon), from: alt, to: new, slope: raySlope(at: p))
        camLat = c.lat; camLon = c.lon; alt = new
        placeCamera()
    }

    func scroll(_ e: NSEvent) {
        let dy = Double(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 1 : 8)
        zoom(at: e, factor: exp(-dy * 0.01))
    }

    func pinch(_ e: NSEvent) {
        zoom(at: e, factor: 1 / max(0.1, 1 + Double(e.magnification)))
    }

    func latLon(at p: CGPoint) -> LatLon? {
        Globe.ground(center: LatLon(camLat, camLon), altitude: alt, slope: raySlope(at: p))
    }

    /// A pin within a few points of the click, or the realm whose region holds the clicked spot.
    private func pick(at p: CGPoint) -> String? {
        guard let d = data else { return nil }
        if layers.places {
            var best: (String, CGFloat)?
            for pin in d.pins {
                guard let s = screen(pin.at) else { continue }
                let dist = hypot(s.x - p.x, s.y - p.y)
                if dist < 12, best == nil || dist < best!.1 { best = (pin.id, dist) }
            }
            if let b = best { return b.0 }
        }
        guard let ll = latLon(at: p) else { return nil }
        return d.lines.filter(\.closed).filter { $0.entity != nil && Globe.contains($0.points, ll) }
            .min { span($0.points) < span($1.points) }?.entity
    }

    private func span(_ p: [LatLon]) -> Double { (p.map(\.lat).max() ?? 0) - (p.map(\.lat).min() ?? 0) }

    /// Where a point of the planet shows in the view, or nil when it is behind the planet or off the view.
    func screen(_ ll: LatLon, radius r: Double = 1.000004) -> CGPoint? {
        let q = Globe.vector(ll, radius: r)
        let c = Globe.vector(LatLon(camLat, camLon), radius: 1 + alt)
        // facing the camera: the point is on the near side of the horizon
        guard q.x * c.x + q.y * c.y + q.z * c.z > 1.0 else { return nil }
        let s = projectPoint(SCNVector3(q.x, q.y, q.z))
        guard s.z > 0, s.z < 1, bounds.insetBy(dx: -20, dy: -20).contains(CGPoint(x: s.x, y: s.y)) else { return nil }
        return CGPoint(x: s.x, y: s.y)
    }

    override func layout() { super.layout(); updateScale() }

    /// Names follow the frame actually drawn: after a resize or a camera move (also an animated one).
    nonisolated func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let p = self.cameraNode.presentation.position
            let key = "\(self.bounds.size)|\(p.x)|\(p.y)|\(p.z)"
            if key != self.lastView { self.lastView = key; self.refreshLabels() }
        }
    }

    private func refreshLabels() {
        guard let d = data else { return }
        var out: [GlobeLabelsView.Item] = []
        if layers.names {
            let ext = min(max(d.extent, 1), 70) * .pi / 180
            let show = [alt > ext * 0.5, alt < ext * 5, alt < ext * 1.6]
            for l in d.labels where show[min(2, max(0, l.tier))] {
                if let s = screen(l.at) { out.append(.init(text: l.text, at: s, tier: l.tier, selected: l.id == selected, pinned: l.tier == 2)) }
            }
        }
        labelsView.items = out
    }

    // MARK: geometry

    /// A sphere with latitude and longitude texture coordinates (u from -180°, v from the north pole).
    static func sphere(segments n: Int) -> SCNGeometry {
        var v: [SCNVector3] = [], t: [CGPoint] = [], nrm: [SCNVector3] = [], idx: [Int32] = []
        let rows = n / 2
        for j in 0...rows {
            let lat = 90 - 180 * Double(j) / Double(rows)
            for i in 0...n {
                let lon = -180 + 360 * Double(i) / Double(n)
                let q = Globe.vector(LatLon(lat, lon))
                v.append(SCNVector3(q.x, q.y, q.z)); nrm.append(SCNVector3(q.x, q.y, q.z))
                t.append(CGPoint(x: Double(i) / Double(n), y: Double(j) / Double(rows)))
            }
        }
        let cols = Int32(n + 1)
        for j in 0..<Int32(rows) {
            for i in 0..<Int32(n) {
                let a = j * cols + i, b = a + cols
                idx += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: nrm), SCNGeometrySource(textureCoordinates: t)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    static func patchGeometry(_ p: Globe.Patch, radius r: Double) -> SCNGeometry {
        var v: [SCNVector3] = [], t: [CGPoint] = [], nrm: [SCNVector3] = [], idx: [Int32] = []
        let n = p.n
        for j in 0...n {
            for i in 0...n {
                let ll = p.grid[j * (n + 1) + i]
                let q = Globe.vector(ll, radius: r)
                v.append(SCNVector3(q.x, q.y, q.z)); nrm.append(SCNVector3(q.x / r, q.y / r, q.z / r))
                t.append(CGPoint(x: Double(i) / Double(n), y: Double(j) / Double(n)))
            }
        }
        let cols = Int32(n + 1)
        for j in 0..<Int32(n) {
            for i in 0..<Int32(n) {
                let a = j * cols + i, b = a + cols
                idx += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: nrm), SCNGeometrySource(textureCoordinates: t)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    static func grid() -> SCNNode {
        var v: [SCNVector3] = [], idx: [Int32] = []
        func line(_ pts: [LatLon]) {
            let s = Int32(v.count)
            for p in pts { let q = Globe.vector(p, radius: 1.000008); v.append(SCNVector3(q.x, q.y, q.z)) }
            for i in 0..<Int32(pts.count - 1) { idx += [s + i, s + i + 1] }
        }
        for lat in stride(from: -75.0, through: 75, by: 15) { line(stride(from: -180.0, through: 180, by: 3).map { LatLon(lat, $0) }) }
        for lon in stride(from: -180.0, to: 180, by: 15) { line(stride(from: -88.0, through: 88, by: 2).map { LatLon($0, lon) }) }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = NSColor(white: 1, alpha: 0.28)
        g.firstMaterial = m
        return SCNNode(geometry: g)
    }

    /// The planet without a map image: sea by latitude, ice at the poles, and the drawn land of continents and states.
    static func ocean(land: [[LatLon]]) -> CGImage? {
        let W = 2048, H = 1024
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colors = [CGColor(red: 0.40, green: 0.55, blue: 0.60, alpha: 1), CGColor(red: 0.16, green: 0.36, blue: 0.43, alpha: 1),
                      CGColor(red: 0.12, green: 0.30, blue: 0.38, alpha: 1), CGColor(red: 0.16, green: 0.36, blue: 0.43, alpha: 1),
                      CGColor(red: 0.40, green: 0.55, blue: 0.60, alpha: 1)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.12, 0.5, 0.88, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])
        }
        // ice caps
        ctx.setFillColor(CGColor(red: 0.82, green: 0.87, blue: 0.89, alpha: 1))
        ctx.fill(CGRect(x: 0, y: H - H / 40, width: W, height: H / 40)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H / 40))
        ctx.setFillColor(CGColor(red: 0.80, green: 0.74, blue: 0.58, alpha: 1))
        for poly in land where poly.count >= 3 {
            let pts = poly.map { CGPoint(x: (Globe.wrap($0.lon) + 180) / 360 * Double(W), y: (90 + $0.lat) / 180 * Double(H)) }
            ctx.addLines(between: pts); ctx.closePath(); ctx.fillPath()
        }
        return ctx.makeImage()
    }

    /// Reads an image no larger than `max` pixels on its long side, off the main thread.
    static func loadImage(_ url: URL, max: Int, done: @escaping (CGImage?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var img: CGImage?
            if let s = CGImageSourceCreateWithURL(url as CFURL, nil) {
                img = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max,
                                                                 kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
            }
            DispatchQueue.main.async { done(img) }
        }
    }
}

/// Takes the mouse for the SceneKit view: SceneKit's own view does not get clicks reliably inside SwiftUI.
final class GlobeContainer: NSView {
    let globe = GlobeSCNView(frame: .zero)
    override init(frame: NSRect) {
        super.init(frame: frame)
        globe.frame = bounds; globe.autoresizingMask = [.width, .height]
        addSubview(globe)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { globe.down(e) }
    override func mouseDragged(with e: NSEvent) { globe.drag(e) }
    override func mouseUp(with e: NSEvent) { globe.up(e) }
    override func scrollWheel(with e: NSEvent) { globe.scroll(e) }
    override func magnify(with e: NSEvent) { globe.pinch(e) }
}

/// Names over the globe, drawn flat so they stay sharp; a name that would cover another is left out.
final class GlobeLabelsView: NSView {
    struct Item { var text: String; var at: CGPoint; var tier: Int; var selected: Bool; var pinned: Bool }
    var items: [Item] = [] { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.9); shadow.shadowBlurRadius = 3; shadow.shadowOffset = .zero
        var taken: [CGRect] = []
        let close = items.contains { $0.tier == 2 }
        func rank(_ i: Item) -> Int { i.selected ? -1 : (close ? 2 - i.tier : i.tier) }
        for it in items.sorted(by: { rank($0) < rank($1) }) {
            let font: NSFont
            var text = it.text
            switch it.tier {
            case 0: font = NSFont(name: "Georgia-Bold", size: 17) ?? .boldSystemFont(ofSize: 17); text = text.uppercased()
            case 1: font = NSFont(name: "Georgia", size: 14) ?? .systemFont(ofSize: 14); text = text.uppercased()
            default: font = .systemFont(ofSize: 12, weight: it.selected ? .bold : .semibold)
            }
            let color: NSColor = it.selected ? LW.lampNS : (it.tier == 1 ? NSColor(red: 0.98, green: 0.92, blue: 0.80, alpha: 1) : .white)
            let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .shadow: shadow, .kern: it.tier < 2 ? 1.5 : 0]
            let size = (text as NSString).size(withAttributes: a)
            let origin = it.pinned ? CGPoint(x: it.at.x + 7, y: it.at.y - size.height / 2) : CGPoint(x: it.at.x - size.width / 2, y: it.at.y - size.height / 2)
            let r = CGRect(origin: origin, size: size).insetBy(dx: -3, dy: -1)
            if !it.selected, taken.contains(where: { $0.intersects(r) }) { continue }
            taken.append(r)
            (text as NSString).draw(at: origin, withAttributes: a)
        }
    }
}
