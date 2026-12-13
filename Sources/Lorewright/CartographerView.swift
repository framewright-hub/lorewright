import SwiftUI
import AppKit
import LorewrightCore

// World setup › Cartographer (0.17): the tree of places on the left (continent, state, region, town, building),
// and the map of the chosen place on the right: the same Atlas map, pinned to the entry. A pin with 🔍 has a map
// of its own; a click goes down into it, and the path on top goes back.

struct CartographerView: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: String?
    @State private var framing: String?      // child map being placed on its parent
    @State private var showProposals = true
    @State private var editingLand: String?  // map whose land for the globe is being corrected

    var w: World { model.world }

    var body: some View {
        HStack(spacing: 0) {
            tree.frame(width: 270)
            Divider()
            VStack(spacing: 0) {
                pathBar
                Divider()
                content
            }
        }
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--cartographer"), i + 1 < args.count { selected = args[i + 1] }
            if let f = model.cartographerFocus { selected = f; model.cartographerFocus = nil }
            if let i = args.firstIndex(of: "--land-for-globe"), i + 1 < args.count { editingLand = args[i + 1] }   // test hook
            if selected == nil { selected = "__world" }
        }
        .onChange(of: model.cartographerFocus) { _, f in if let f { selected = f; framing = nil; editingLand = nil; model.cartographerFocus = nil } }
    }

    // MARK: tree

    var tree: some View {
        let nodes = Cartography.tree(w, on: model.worldDay)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Cartographer").font(LW.serif(22, .bold))
                Spacer()
            }.padding(14)
            Text("Places by where they lie on \(model.calendar.format(model.worldDay)). A map icon marks the ones with a map.")
                .font(.caption).foregroundStyle(LW.text3).padding(.horizontal, 14).padding(.bottom, 6)
            List(selection: Binding(get: { selected }, set: { selected = $0; framing = nil; editingLand = nil })) {
                Label("World", systemImage: "globe").tag(Optional("__world"))
                ForEach(nodes) { n in
                    HStack(spacing: 6) {
                        Image(systemName: n.kind.kindSymbol).foregroundStyle(LW.text3).frame(width: 16)
                        Text(w.entity(n.id)?.name ?? n.id).lineLimit(1)
                        Spacer()
                        if n.hasMap { Image(systemName: "map.fill").font(.caption).foregroundStyle(LW.accent) }
                    }
                    .padding(.leading, CGFloat(n.depth) * 14)
                    .tag(Optional(n.id))
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
        }
        .background(LW.side.opacity(0.5))
    }

    // MARK: path

    var place: String? { selected == "__world" ? nil : selected }

    var pathBar: some View {
        let path = place.map { Cartography.path(to: $0, on: model.worldDay, in: w) } ?? []
        return HStack(spacing: 6) {
            Button("World") { selected = "__world"; framing = nil; editingLand = nil }.buttonStyle(.link)
            ForEach(path, id: \.self) { id in
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(LW.text3)
                Button(w.entity(id)?.name ?? id) { selected = id; framing = nil; editingLand = nil }
                    .buttonStyle(.link).fontWeight(id == place ? .bold : .regular)
                if Cartography.map(of: id, in: w) != nil { Image(systemName: "map").font(.caption2).foregroundStyle(LW.text3) }
            }
            Spacer()
            if let m = place.map({ Cartography.map(of: $0, in: w) }) ?? Globe.baseMap(w) {
                Button { framing = nil; editingLand = editingLand == m.id ? nil : m.id } label: { Label("Land for Globe", systemImage: "globe.europe.africa") }
                    .disabled(model.store == nil)
                    .help("What of this map lies on the globe: take out a frame, cartouche or compass, or give back land")
            }
            if let p = place {
                if let m = Cartography.map(of: p, in: w) {
                    Button { framing = m.id } label: { Label(m.parent == nil ? "Place on Parent Map" : "Move on Parent Map", systemImage: "rectangle.dashed") }
                        .disabled(parentMap(for: p) == nil)
                        .help(parentMap(for: p) == nil ? "There is no map above this place yet." : "Mark on the map above where this map lies; scale and coordinates follow.")
                    Button { newPlace(in: p, map: m) } label: { Label("New Place Here", systemImage: "mappin.and.ellipse") }
                        .help("A new place (Part of \(w.entity(p)?.name ?? "")), pinned on this map")
                }
                Button("Open in Codex") { model.show(entity: p) }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: content

    @ViewBuilder var content: some View {
        if let editingLand, w.maps.contains(where: { $0.id == editingLand }) {
            LandMaskEditor(mapID: editingLand) { self.editingLand = nil }.id("land-\(editingLand)")
        } else if let framing, let child = w.maps.first(where: { $0.id == framing }), let parent = child.place.flatMap(parentMap(for:)) {
            AtlasView(pinned: parent.id, frameChild: framing, framed: { self.framing = nil })
                .id("frame-\(framing)")
        } else if let p = place {
            if let m = Cartography.map(of: p, in: w) {
                if Globe.baseMap(w) == nil {
                    gridPrompt.frame(maxHeight: 180)
                } else if Globe.patches(w, n: 1).contains(where: { $0.id == m.id }) {
                    HStack {
                        Image(systemName: "globe")
                        Text("Placed on " + (w.maps.first { $0.id == m.parent }?.name ?? "World"))
                        Spacer()
                        Button("Show on Globe") { model.globeMapFocus = m.id; model.section = .globe }
                    }.font(.callout).padding(.horizontal, 14)
                } else {
                    Text("Place this map on a parent connected to the world to see it on Globe.").padding(.horizontal, 14)
                }
                AtlasView(pinned: m.id, drill: { selected = $0 }).id(m.id)
            } else {
                noMap(p)
            }
        } else if let m = Globe.baseMap(w) {
            VStack(spacing: 0) {
                proposals
                AtlasView(pinned: m.id, drill: { selected = $0 }).id(m.id)
            }
        } else {
            gridPrompt
        }
    }

    var gridPrompt: some View {
        VStack(spacing: 12) {
            Label("Build a world from separate maps", systemImage: "globe").font(.headline)
            Text("Start with an empty globe and position each map on a grid, or import a world image in Atlas. The grid spans the full planet and stays invisible on Globe.")
                .frame(maxWidth: 420).multilineTextAlignment(.center)
            Button("Create World Grid") {
                guard let folder = model.store?.url else { return }
                do {
                    let grid = try Cartography.placementGrid(in: w, folder: folder)
                    var maps = w.maps
                    maps.append(grid)
                    model.world.maps = maps
                    model.saveWorld()
                    if let p = place, let child = Cartography.map(of: p, in: w) { framing = child.id }
                } catch { model.message = error.localizedDescription }
            }.disabled(model.store == nil)
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The map a place's map lies on: the nearest map above the place.
    func parentMap(for place: String) -> AtlasMap? {
        let path = Cartography.path(to: place, on: model.worldDay, in: w).dropLast()
        for id in path.reversed() { if let m = Cartography.map(of: id, in: w) { return m } }
        return Globe.baseMap(w).flatMap { $0.place == nil && Cartography.map(of: place, in: w)?.id != $0.id ? $0 : nil }
    }

    func noMap(_ p: String) -> some View {
        let name = w.entity(p)?.name ?? p
        let above = Cartography.nearestMap(for: p, on: model.worldDay, in: w)
        return VStack(alignment: .leading, spacing: 14) {
            Text(name).font(LW.serif(28, .bold))
            Text("\(name) has no map of its own yet. A map of a place is an Atlas map pinned to it: versions, layers in time, scale and drawing all work the same.")
                .foregroundStyle(LW.text2).frame(maxWidth: 560, alignment: .leading)
            HStack {
                Button("Import Map Image…") { importMap(for: p, blank: false) }.buttonStyle(.borderedProminent)
                Button("Start a Blank Sheet") { importMap(for: p, blank: true) }
                    .help("A plain parchment sheet to draw districts and streets on")
            }.disabled(model.store == nil)
            if Globe.baseMap(w) == nil { gridPrompt.frame(maxHeight: 180) }
            if let above {
                Text("Until then it shows on “\(above.name)”.").font(.callout).foregroundStyle(LW.text3)
                Button("Show “\(above.name)”") { selected = above.place ?? "__world" }.buttonStyle(.link)
            }
            let inside = Cartography.tree(w, on: model.worldDay).filter { n in Cartography.parent(of: n.id, on: model.worldDay, in: w) == p }
            if !inside.isEmpty {
                Text("Inside \(name)").font(.headline).padding(.top, 8)
                WrapLayout {
                    ForEach(inside) { n in
                        Button { selected = n.id } label: { Label(w.entity(n.id)?.name ?? n.id, systemImage: n.hasMap ? "map.fill" : n.kind.kindSymbol) }
                            .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 3).background(LW.side, in: Capsule())
                    }
                }
            }
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Touching regions on the world map with no border in Geography yet.
    @ViewBuilder var proposals: some View {
        let ps = Cartography.borderProposals(w, on: model.worldDay)
        if !ps.isEmpty && showProposals {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "square.dashed").foregroundStyle(LW.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Regions that touch on the map, with no border in Geography").font(.callout.weight(.semibold))
                    ForEach(ps) { b in
                        HStack {
                            Text("\(w.entity(b.a)?.name ?? b.a) and \(w.entity(b.b)?.name ?? b.b)").font(.callout)
                            Text("(\(b.regions.joined(separator: ", ")))").font(.caption).foregroundStyle(LW.text3)
                            Spacer()
                            Button("Add Land Border") { addBorder(b) }.controlSize(.small)
                        }
                    }
                }
                Button { showProposals = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3)
            }
            .padding(10).background(LW.accentBg)
        }
    }

    func addBorder(_ b: Cartography.BorderProposal) {
        var copy = w
        do {
            try Geography.addBorder(b.a, b.b, kind: .land, note: "From touching regions on the map", in: &copy)
            model.world = copy; model.saveWorld()
        } catch { model.message = (error as? Geography.Refusal)?.description ?? error.localizedDescription }
    }

    // MARK: actions

    func importMap(for p: String, blank: Bool) {
        guard let root = model.store?.url else { return }
        let name = w.entity(p)?.name ?? p
        var src: URL
        if blank {
            do { src = try Cartography.blankSheet(named: name) } catch { model.message = "The sheet could not be made: \(error.localizedDescription)"; return }
        } else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = Atlas.imageTypes
            panel.message = "Choose a map of \(name)"
            guard panel.runModal() == .OK, let u = panel.url else { return }
            src = u
        }
        let newID = "map-" + w.newID(for: name)
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> Result<AtlasMap, Error> in
                Result { try Atlas.importImage(src, world: root, into: nil, name: name, note: blank ? "Blank sheet" : "First version", newID: newID) }
            }.value
            if blank { try? FileManager.default.removeItem(at: src.deletingLastPathComponent()) }
            switch r {
            case .success(var m):
                m.place = p
                var all = model.world.maps; all.append(m); model.world.maps = all; model.saveWorld()
                if parentMap(for: p) != nil { framing = m.id }   // straight on to placing it on the map above
                model.message = "A map of \(name) is ready. Mark on the map above where it lies, so its scale follows."
            case .failure(let e): model.message = "The map could not be imported: \(e.localizedDescription)"
            }
        }
    }

    func newPlace(in p: String, map m: AtlasMap) {
        let alert = NSAlert()
        alert.messageText = "New place in \(w.entity(p)?.name ?? p)"
        alert.informativeText = "A district, a street or a building. It becomes a Codex entry (Draft), Part of \(w.entity(p)?.name ?? p); then put its pin on the map in the Places list."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); field.placeholderString = "Name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let id = model.addEntry(name: name, kind: "place")
        var copy = model.world
        var rid = "r-\(id)-\(p)-partOf", n = 2
        while copy.relations.contains(where: { $0.id == rid }) { rid = "r-\(id)-\(p)-partOf-\(n)"; n += 1 }
        copy.relations = copy.relations + [Record(["id": .string(rid), "a": .string(id), "b": .string(p), "kind": .string("partOf"), "status": .string("canon")])]
        if let c = copy.entity(p)?["continent"], let i = copy.entities.firstIndex(where: { $0.id == id }) { copy.entities[i]["continent"] = c }
        model.world = copy; model.saveWorld(); model.rebuild()
        model.message = "\(name) is Part of \(w.entity(p)?.name ?? p). Find it under “Not on the map” and press Place."
    }
}
