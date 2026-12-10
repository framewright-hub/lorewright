import SwiftUI
import AppKit
import LorewrightCore

// Cartographer › Land for Globe (0.22): what of a map lies on the globe. The automatic mask (see LandMask) is shown
// over the map, the part the globe leaves out in red; a brush adds or takes away land, a box takes out a cartouche
// or a compass the automatic mask missed. A saved correction lives in the world with the map's version.

struct LandMaskEditor: View {
    @EnvironmentObject var model: AppModel
    let mapID: String
    let done: () -> Void

    enum Tool: String, CaseIterable, Identifiable { case add = "Add Land", remove = "Remove", box = "Remove Box"; var id: String { rawValue } }

    @State private var image: CGImage?
    @State private var canvas: LandMaskCanvas?
    @State private var overlay: CGImage?
    @State private var undo: [LandMaskCanvas] = []
    @State private var loading = true
    @State private var changed = false
    @State private var tool = Tool.remove
    @State private var brush = 16.0            // in mask pixels
    @State private var zoom = 1.0
    @State private var last: CGPoint?
    @State private var box: CGRect?
    @State private var hover: CGPoint?

    var map: AtlasMap? { model.world.maps.first { $0.id == mapID } }
    var edited: Bool { map?.current?.landMask != nil }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if loading {
                ProgressView("Working out the land…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let image, let canvas {
                editor(image, canvas)
            } else {
                ContentUnavailableView("No land mask", systemImage: "globe", description: Text("The map's image could not be read."))
            }
        }
        .task { await load(automatic: false) }
    }

    var toolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Land for Globe").font(LW.serif(18, .bold))
                Text(map?.name ?? "").foregroundStyle(LW.text2)
                if edited { Text("corrected by hand").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(LW.accentBg, in: Capsule()) }
                Spacer()
                Button("Cancel") { done() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.buttonStyle(.borderedProminent).disabled(!changed || canvas == nil)
            }
            HStack(spacing: 12) {
                Picker("Tool", selection: $tool) { ForEach(Tool.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 290)
                HStack(spacing: 4) {
                    Text("Brush").font(.caption).foregroundStyle(LW.text3).fixedSize()
                    Slider(value: $brush, in: 3...80).frame(width: 110).disabled(tool == .box)
                }
                HStack(spacing: 4) {
                    Text("Zoom").font(.caption).foregroundStyle(LW.text3).fixedSize()
                    Slider(value: $zoom, in: 1...6).frame(width: 110)
                }
                Button { stepBack() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(undo.isEmpty).keyboardShortcut("z", modifiers: .command)
                Spacer()
                Button("Automatic Again") { Task { await load(automatic: true) } }
                    .help("Work the land out from the image again; save to keep it")
                if edited {
                    Button("Use Automatic") { useAutomatic() }
                        .help("Drop the correction: the globe uses the automatic land again")
                }
            }
            .controlSize(.small)
            Text("The globe shows only the land of this map; red is left out (frame, title, compass, scale, sea). Paint with Add Land or Remove, or drag a box over a cartouche. Saved land shows on the globe as drawn, even over the sea of the map above. \(canvas.map { "Land: \(Int(($0.landShare * 100).rounded()))%." } ?? "")")
                .font(.caption).foregroundStyle(LW.text3)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    func editor(_ image: CGImage, _ c: LandMaskCanvas) -> some View {
        GeometryReader { geo in
            let aspect = Double(image.width) / Double(image.height)
            let fitW = min(geo.size.width - 24, (geo.size.height - 24) * aspect)
            let size = CGSize(width: fitW * zoom, height: fitW * zoom / aspect)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                    if let overlay { Image(decorative: overlay, scale: 1).resizable().interpolation(.medium) }
                    if let box { Rectangle().stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY) }
                    if let hover, tool != .box {
                        let r = brush / Double(c.width) * size.width
                        Circle().stroke(tool == .add ? Color.green : Color.red, lineWidth: 1.5).frame(width: r * 2, height: r * 2).offset(x: hover.x - r, y: hover.y - r)
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { g in drag(g, size: size) }
                    .onEnded { g in end(g, size: size) })
                .onContinuousHover { phase in if case .active(let p) = phase { hover = p } else { hover = nil } }
                .padding(12)
            }
            .background(Color.black.opacity(0.85))
        }
    }

    // MARK: painting

    func maskPoint(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        guard let c = canvas else { return p }
        return CGPoint(x: p.x / size.width * Double(c.width), y: p.y / size.height * Double(c.height))
    }

    func drag(_ g: DragGesture.Value, size: CGSize) {
        guard var c = canvas else { return }
        hover = g.location
        if tool == .box {
            box = CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y),
                         width: abs(g.location.x - g.startLocation.x), height: abs(g.location.y - g.startLocation.y))
            return
        }
        if last == nil { remember() }
        let p = maskPoint(g.location, size)
        c.stroke(from: last ?? p, to: p, radius: brush, land: tool == .add)
        last = p
        canvas = c; overlay = c.overlay(); changed = true
    }

    func end(_ g: DragGesture.Value, size: CGSize) {
        defer { last = nil; box = nil }
        guard tool == .box, var c = canvas, let b = box, b.width > 2, b.height > 2 else { return }
        remember()
        let a = maskPoint(b.origin, size), z = maskPoint(CGPoint(x: b.maxX, y: b.maxY), size)
        c.fill(CGRect(x: a.x, y: a.y, width: z.x - a.x, height: z.y - a.y), land: false)
        canvas = c; overlay = c.overlay(); changed = true
    }

    func remember() {
        guard let c = canvas else { return }
        undo.append(c)
        if undo.count > 30 { undo.removeFirst() }
    }

    func stepBack() {
        guard let c = undo.popLast() else { return }
        canvas = c; overlay = c.overlay(); changed = true
    }

    // MARK: loading and saving

    func load(automatic: Bool) async {
        guard let m = map, let folder = model.store?.url, let file = m.current?.file else { loading = false; return }
        loading = true
        let w = model.world
        if automatic { remember() }
        let (img, mask) = await Task.detached(priority: .userInitiated) { () -> (CGImage?, CGImage?) in
            let img = LandMask.loadImage(folder.appendingPathComponent(file), maxSide: 2400)
            let mask = automatic ? LandMask.automatic(m, in: w, world: folder) : LandMask.current(m, in: w, world: folder)
            return (img, mask)
        }.value
        image = img
        canvas = mask.flatMap(LandMaskCanvas.init)
        overlay = canvas?.overlay()
        if automatic { changed = true } else { undo = [] }
        loading = false
    }

    func save() {
        guard let c = canvas, let folder = model.store?.url else { return }
        var w = model.world
        do {
            try LandMask.saveEdited(c, map: mapID, in: &w, world: folder)
            model.world = w; model.saveWorld()
            changed = false
            done()
        } catch { model.message = error.localizedDescription }
    }

    func useAutomatic() {
        guard let folder = model.store?.url else { return }
        var w = model.world
        LandMask.dropEdited(map: mapID, in: &w, world: folder)
        model.world = w; model.saveWorld()
        Task { await load(automatic: false) }
        changed = false
    }
}
