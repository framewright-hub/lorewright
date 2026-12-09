import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LorewrightCore

// MARK: - Families (plan M2): the tree of a house on the world date, parent links, partners, personal relations, GEDCOM

struct FamiliesView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("familiesHouse") private var house = ""
    @AppStorage("familiesAuthorView") private var authorView = true
    @State private var selected: String?
    @State private var addingRelation = false
    @AppStorage("familiesBondsLovers") private var showLovers = true
    @AppStorage("familiesBondsSworn") private var showSworn = true
    @AppStorage("familiesBondsMentors") private var showMentors = true
    @AppStorage("familiesBondsOther") private var showOtherBonds = true

    static let bondRowMark = "§bond-row"
    static let cardW: CGFloat = 176, cardH: CGFloat = 66, gapX: CGFloat = 26, gapY: CGFloat = 74

    var houses: [Record] { model.world.entities.filter { $0.kind == "family" }.sorted { $0.name < $1.name } }
    var houseID: String? { house.isEmpty ? nil : house }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Picker("", selection: $house) {
                        Text("Everyone with a family").tag("")
                        ForEach(houses) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(maxWidth: 260)
                    Toggle("Author view", isOn: $authorView).toggleStyle(.switch).controlSize(.small)
                        .help("Shows secret parents and secret bonds. Turn it off before you show the tree to someone.")
                    Menu("Bonds") {
                        Toggle("Lovers and betrothed", isOn: $showLovers)
                        Toggle("Sworn siblings", isOn: $showSworn)
                        Toggle("Mentors and apprentices", isOn: $showMentors)
                        Toggle("Guardians and foster families", isOn: $showOtherBonds)
                    }.fixedSize().help("Lines for bonds outside blood, on the world date")
                    Spacer()
                    Button("Import GEDCOM…") { importGEDCOM() }.disabled(model.store == nil)
                    Button("Export GEDCOM…") { exportGEDCOM() }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                Divider()
                tree
            }
            Divider()
            ScrollView { panel.padding(16) }.frame(width: 320).background(LW.side)
        }
        .onAppear {
            if !house.isEmpty && model.world.entity(house) == nil { house = "" }
            focus()
        }
        .onChange(of: model.familiesFocus) { _, _ in focus() }
        .sheet(isPresented: $addingRelation) {
            if let id = selected { RelationEditor(a: id, diplomatic: false) }
        }
    }

    // MARK: layout

    struct Placed { var id: String; var x: CGFloat; var y: CGFloat }

    /// Rows from FamilyTree, then each child is pulled under its parents and rows are spread so cards never overlap.
    var placed: [Placed] {
        let nodes = FamilyTree.layout(world: model.world, house: houseID)
        let pitch = Self.cardW + Self.gapX
        var x: [String: CGFloat] = [:]
        var out: [Placed] = []
        for g in Set(nodes.map(\.generation)).sorted() {
            let row = nodes.filter { $0.generation == g }.sorted { $0.column < $1.column }
            var want: [(String, CGFloat)] = row.enumerated().map { i, n in
                let ps = (model.world.entity(n.id)?.list("parents") ?? []).compactMap { x[$0] }
                return (n.id, ps.isEmpty ? CGFloat(i) * pitch : ps.reduce(0, +) / CGFloat(ps.count))
            }
            // keep order, push right where two would overlap
            for i in want.indices where i > 0 { want[i].1 = max(want[i].1, want[i - 1].1 + pitch) }
            for (id, v) in want { x[id] = v; out.append(Placed(id: id, x: v, y: CGFloat(g) * (Self.cardH + Self.gapY))) }
        }
        // people tied to the tree only by a bond (a lover, an apprentice) get a row of their own below it
        let inTree = Set(out.map(\.id))
        var extra: [String] = []
        for r in shownBonds {
            for p in [r["a"] ?? "", r["b"] ?? ""] where !inTree.contains(p) && !extra.contains(p) && model.world.entity(p) != nil {
                let other = r["a"] == p ? r["b"] ?? "" : r["a"] ?? ""
                if houseID == nil || inTree.contains(other) { extra.append(p) }
            }
        }
        if !extra.isEmpty {
            let y = CGFloat((nodes.map(\.generation).max() ?? -1) + 1) * (Self.cardH + Self.gapY) + 22
            let start = out.map(\.x).min() ?? 0
            for (i, id) in extra.sorted(by: { model.name($0) < model.name($1) }).enumerated() { out.append(Placed(id: id, x: start + CGFloat(i) * pitch, y: y)) }
            out.append(Placed(id: Self.bondRowMark, x: start, y: y - 24))
        }
        let minX = out.map(\.x).min() ?? 0
        return out.map { Placed(id: $0.id, x: $0.x - minX + 24, y: $0.y + 24) }
    }

    var tree: some View {
        let ps = placed
        let pos = Dictionary(uniqueKeysWithValues: ps.map { ($0.id, $0) })
        let w = (ps.map(\.x).max() ?? 0) + Self.cardW + 48, h = (ps.map(\.y).max() ?? 0) + Self.cardH + 48 + (pos[Self.bondRowMark] == nil ? 0 : 90)
        return ScrollView([.horizontal, .vertical]) {
            if ps.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "person.3").font(.system(size: 34)).foregroundStyle(LW.accent)
                    Text("No family yet").font(LW.serif(22, .bold))
                    Text("Give people their parents in the Codex (or import a GEDCOM file), and the tree draws itself. Marriages are Spouse facts with dates.")
                        .multilineTextAlignment(.center).foregroundStyle(LW.text2).frame(maxWidth: 420)
                }.padding(60)
            } else {
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, _ in lines(ctx, pos) }.frame(width: w, height: h)
                    ForEach(ps.filter { $0.id != Self.bondRowMark }, id: \.id) { p in card(p.id).offset(x: p.x, y: p.y) }
                    if let m = ps.first(where: { $0.id == Self.bondRowMark }) {
                        Text("TIED BY BONDS ONLY").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(LW.text3).offset(x: m.x, y: m.y)
                    }
                }
                .frame(width: w, height: h, alignment: .topLeading)
            }
        }
        .background(LW.canvas)
    }

    func visibleParents(_ id: String) -> [String] {
        (model.world.entity(id)?.list("parents") ?? []).filter { authorView || model.world.parentLink(child: id, parent: $0) != .secret }
    }

    func lines(_ ctx: GraphicsContext, _ pos: [String: Placed]) {
        let cw = Self.cardW, ch = Self.cardH
        var done = Set<String>()
        // couples
        for (id, p) in pos {
            for q in model.world.partners(of: id) {
                guard let o = pos[q], !done.contains([id, q].sorted().joined()) else { continue }
                done.insert([id, q].sorted().joined())
                let married = spouseFact(id, q)
                var path = Path()
                let (l, r) = p.x < o.x ? (p, o) : (o, p)
                path.move(to: CGPoint(x: l.x + cw, y: l.y + ch / 2)); path.addLine(to: CGPoint(x: r.x, y: r.y + ch / 2))
                ctx.stroke(path, with: .color(LW.lamp), style: StrokeStyle(lineWidth: 2, dash: married ? [] : [5, 4]))
            }
        }
        // parents to children
        for (id, c) in pos {
            let ps = visibleParents(id).compactMap { pid in pos[pid].map { (pid, $0) } }
            guard !ps.isEmpty else { continue }
            let top = CGPoint(x: c.x + cw / 2, y: c.y)
            let from = CGPoint(x: ps.map { $0.1.x + cw / 2 }.reduce(0, +) / CGFloat(ps.count), y: (ps.map(\.1.y).max() ?? 0) + (ps.count > 1 ? ch / 2 : ch))
            let midY = top.y - Self.gapY / 2
            var path = Path()
            path.move(to: from); path.addLine(to: CGPoint(x: from.x, y: midY)); path.addLine(to: CGPoint(x: top.x, y: midY)); path.addLine(to: top)
            let links = ps.map { model.world.parentLink(child: id, parent: $0.0) }
            let style: StrokeStyle
            var colour = LW.text3
            if links.contains(.secret) { style = StrokeStyle(lineWidth: 2, dash: [2, 4]); colour = LW.danger }
            else if links.contains(.uncertain) { style = StrokeStyle(lineWidth: 1.5, dash: [2, 4]) }
            else if links.contains(.adopted) || links.contains(.outOfWedlock) { style = StrokeStyle(lineWidth: 1.5, dash: [7, 4]) }
            else { style = StrokeStyle(lineWidth: 1.5) }
            ctx.stroke(path, with: .color(colour), style: style)
        }
        // bonds outside blood: curves between the two cards, coloured by kind
        var pairCount: [String: Int] = [:]
        for r in shownBonds {
            guard let k = RelationKind(rawValue: r["kind"] ?? ""), let a = pos[r["a"] ?? ""], let b = pos[r["b"] ?? ""] else { continue }
            let key = [a.id, b.id].sorted().joined(separator: "|"); let n = pairCount[key, default: 0]; pairCount[key] = n + 1
            let ca = CGPoint(x: a.x + cw / 2, y: a.y + ch / 2), cb = CGPoint(x: b.x + cw / 2, y: b.y + ch / 2)
            let start: CGPoint, end: CGPoint, control: CGPoint
            if abs(a.y - b.y) < 1, let mark = pos[Self.bondRowMark], abs(a.y - mark.y - 24) < 1 {
                // the bonds-only row at the bottom: arc under the cards, clear of the row's title
                start = CGPoint(x: ca.x, y: a.y + ch); end = CGPoint(x: cb.x, y: b.y + ch)
                control = CGPoint(x: (ca.x + cb.x) / 2, y: a.y + ch + 46 + CGFloat(n) * 16 + min(abs(ca.x - cb.x) / 8, 40))
            } else if abs(a.y - b.y) < 1 {
                // same row: an arc over the cards
                start = CGPoint(x: ca.x, y: a.y); end = CGPoint(x: cb.x, y: b.y)
                control = CGPoint(x: (ca.x + cb.x) / 2, y: a.y - 46 - CGFloat(n) * 16 - min(abs(ca.x - cb.x) / 8, 40))
            } else {
                let (top, bottom) = a.y < b.y ? (a, b) : (b, a)
                let s0 = CGPoint(x: top.x + cw / 2 + 30, y: top.y + ch), e0 = CGPoint(x: bottom.x + cw / 2 + 30, y: bottom.y)
                (start, end) = a.y < b.y ? (s0, e0) : (e0, s0)
                control = CGPoint(x: max(s0.x, e0.x) + 60 + CGFloat(n) * 18, y: (s0.y + e0.y) / 2)
            }
            var path = Path(); path.move(to: start); path.addQuadCurve(to: end, control: control)
            let colour = FactionsView.colour(k)
            ctx.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: Self.bondDash(k)))
            if k.directed {
                // an arrowhead at the apprentice, ward or foster child
                let ang = atan2(end.y - control.y, end.x - control.x)
                var head = Path()
                head.move(to: end)
                head.addLine(to: CGPoint(x: end.x - 9 * cos(ang - 0.45), y: end.y - 9 * sin(ang - 0.45)))
                head.move(to: end)
                head.addLine(to: CGPoint(x: end.x - 9 * cos(ang + 0.45), y: end.y - 9 * sin(ang + 0.45)))
                ctx.stroke(head, with: .color(colour), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            let mid = CGPoint(x: 0.25 * start.x + 0.5 * control.x + 0.25 * end.x, y: 0.25 * start.y + 0.5 * control.y + 0.25 * end.y)
            // the label sits on a patch of the background so the line does not run through it
            let label = ctx.resolve(Text(Self.bondLabel(k) + (r.raw["secret"]?.bool == true ? " (secret)" : "")).font(.caption2.weight(.semibold)).foregroundColor(colour))
            let sz = label.measure(in: CGSize(width: 300, height: 40))
            let at = CGPoint(x: mid.x, y: mid.y)
            ctx.fill(Path(roundedRect: CGRect(x: at.x - sz.width / 2 - 4, y: at.y - sz.height / 2 - 1, width: sz.width + 8, height: sz.height + 2), cornerRadius: 4), with: .color(LW.canvas))
            ctx.draw(label, at: at)
        }
    }

    /// Bonds on the world date that the toggles let through; secret ones only in the author view.
    var shownBonds: [Record] {
        FamilyEdit.bonds(on: model.worldDay, secret: authorView, in: model.world).filter { r in
            switch RelationKind(rawValue: r["kind"] ?? "") {
            case .lover, .betrothed: return showLovers
            case .sworn: return showSworn
            case .mentor: return showMentors
            case .guardian, .foster: return showOtherBonds
            default: return false
            }
        }
    }

    static func bondDash(_ k: RelationKind) -> [CGFloat] {
        switch k {
        case .lover: return [6, 4]
        case .betrothed: return [2, 3]
        case .sworn: return [9, 3, 2, 3]
        case .mentor: return [1, 4]
        default: return [10, 4]
        }
    }

    static func bondLabel(_ k: RelationKind) -> String {
        switch k {
        case .lover: return "lovers"
        case .betrothed: return "betrothed"
        case .sworn: return "sworn"
        case .mentor: return "mentor → apprentice"
        case .guardian: return "guardian → ward"
        case .foster: return "foster → child"
        default: return k.title.lowercased()
        }
    }

    func focus() {
        guard let id = model.familiesFocus, let e = model.world.entity(id) else { return }
        house = e["family"] ?? ""
        selected = id
        model.familiesFocus = nil
    }

    func spouseFact(_ a: String, _ b: String) -> Bool {
        model.world.facts.contains { $0["attribute"] == "spouse" && Set([$0["entity"] ?? "", $0["value"] ?? ""]) == Set([a, b]) }
    }

    func life(_ e: Record) -> (text: String, alive: Bool, born: Bool) {
        let cal = model.calendar, d = model.worldDay
        let b = cal.day(e["born"]), x = cal.day(e["died"])
        let years = "\(b.map { String(cal.year($0)) } ?? "?")–\(x.map { String(cal.year($0)) } ?? "")"
        if let b, d < b { return ("\(years) · not born yet", false, false) }
        if let x, d >= x { return ("\(years) · dead", false, true) }
        if let b { return ("\(years) · \(cal.years(from: b, to: d)) now", true, true) }
        return (years, true, true)
    }

    func card(_ id: String) -> some View {
        let e = model.world.entity(id)
        let l = e.map(life) ?? (text: "", alive: true, born: true)
        let sel = selected == id
        let other = houseID != nil && e?["family"] != houseID
        return Button { selected = id } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(e?.name ?? id).font(.callout.weight(.semibold)).lineLimit(1)
                    if e?["sex"] == "F" { Text("♀").foregroundStyle(LW.text3) } else if e?["sex"] == "M" { Text("♂").foregroundStyle(LW.text3) }
                }
                Text(l.text).font(.caption).foregroundStyle(LW.text2).lineLimit(1)
                if other, let f = e?["family"] { Text(model.world.entity(f)?.name ?? f).font(.caption2).foregroundStyle(LW.text3).lineLimit(1) }
            }
            .padding(.horizontal, 10)
            .frame(width: Self.cardW, height: Self.cardH, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(sel ? LW.accentBg : LW.card))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(sel ? LW.accent : LW.line, style: StrokeStyle(lineWidth: sel ? 2 : 1, dash: e?.isCanon == false ? [4, 3] : [])))
            .opacity(l.born ? (l.alive ? 1 : 0.62) : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: side panel

    @ViewBuilder var panel: some View {
        if let id = selected, let e = model.world.entity(id) {
            person(e)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Families").font(LW.serif(22, .bold))
                Text("The tree follows the world date: people not yet born are faint, the dead are dimmed, and ages are counted in the world's calendar.")
                    .font(.callout).foregroundStyle(LW.text2)
                legend
                Text("Click a person to see and change their parents, partners and relations.").font(.caption).foregroundStyle(LW.text3)
            }
        }
    }

    var legend: some View {
        VStack(alignment: .leading, spacing: 5) {
            legendRow(StrokeStyle(lineWidth: 2), LW.lamp, "Married (Spouse fact)")
            legendRow(StrokeStyle(lineWidth: 2, dash: [5, 4]), LW.lamp, "Children together, no marriage recorded")
            legendRow(StrokeStyle(lineWidth: 1.5, dash: [7, 4]), LW.text3, "Adopted or born out of wedlock")
            legendRow(StrokeStyle(lineWidth: 1.5, dash: [2, 4]), LW.text3, "Parent uncertain")
            if authorView { legendRow(StrokeStyle(lineWidth: 2, dash: [2, 4]), LW.danger, "Secret parent (author view only)") }
            Divider().padding(.vertical, 2)
            ForEach([RelationKind.lover, .betrothed, .sworn, .mentor, .guardian], id: \.self) { k in
                legendRow(StrokeStyle(lineWidth: 2, dash: Self.bondDash(k)), FactionsView.colour(k), k == .guardian ? "Guardian or foster parent → ward" : k == .mentor ? "Mentor → apprentice" : k.title)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 12))
    }

    func legendRow(_ s: StrokeStyle, _ c: Color, _ t: String) -> some View {
        HStack(spacing: 8) {
            Canvas { ctx, size in var p = Path(); p.move(to: CGPoint(x: 0, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width, y: size.height / 2)); ctx.stroke(p, with: .color(c), style: s) }
                .frame(width: 34, height: 10)
            Text(t).font(.caption)
        }
    }

    func setLink(_ child: String, _ parent: String, _ l: ParentLink) {
        model.updateEntity(child) { r in
            var o = r.raw["parentLinks"]?.object ?? [:]
            if l == .birth { o[parent] = nil } else { o[parent] = .string(l.rawValue) }
            r.raw["parentLinks"] = o.isEmpty ? nil : .object(o)
        }
    }

    func person(_ e: Record) -> some View {
        let id = e.id, w = model.world
        let people = w.entities.filter { $0.kind == "person" && $0.id != id }.sorted { $0.name < $1.name }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(e.name).font(LW.serif(22, .bold)).foregroundStyle(LW.text)
                Text(life(e).text).font(.callout).foregroundStyle(LW.text2)
                if let f = e["family"] { Text(w.entity(f)?.name ?? f).font(.caption).foregroundStyle(LW.text3) }
                HStack {
                    Button("Open in Codex") { model.show(entity: id) }
                    Button("Close") { selected = nil }
                }.controlSize(.small).padding(.top, 4)
            }
            group("Family and Bonds") {
                FamilyCard(id: id, open: { selected = $0 }, authorView: authorView).id(id)
            }
            group("Relations") {
                let rs = w.relations.filter { ($0["a"] == id || $0["b"] == id) && !(RelationKind(rawValue: $0["kind"] ?? "")?.isBond ?? false) }
                if rs.isEmpty { Text("None yet: allies, rivals, loyalties and enemies, each with dates.").font(.caption).foregroundStyle(LW.text3) }
                ForEach(rs) { r in RelationRow(r: r, from: id) }
                Button("Add Relation…") { addingRelation = true }.controlSize(.small)
            }
        }
    }

    func group<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(title).font(.headline); c() }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: GEDCOM

    func exportGEDCOM() {
        var w = model.world
        if !authorView {
            // a shared tree leaves secret parents out
            for i in w.entities.indices {
                let e = w.entities[i]
                let keep = e.list("parents").filter { w.parentLink(child: e.id, parent: $0) != .secret }
                if keep.count != e.list("parents").count { w.entities[i].setList("parents", keep) }
            }
        }
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "ged") ?? .plainText]
        p.nameFieldStringValue = "\(model.world.name).ged"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try GEDCOM.export(world: w).write(to: url, atomically: true, encoding: .utf8); model.message = "Exported \(w.entities.filter { $0.kind == "person" }.count) people to \(url.lastPathComponent)\(authorView ? "" : ", without secret parents")." }
        catch { model.message = "Export failed: \(error.localizedDescription)" }
    }

    func importGEDCOM() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "ged") ?? .plainText, .plainText]
        guard p.runModal() == .OK, let url = p.url, let data = try? Data(contentsOf: url) else { return }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let g = GEDCOM.parse(text)
        guard !g.people.isEmpty else { model.message = "No people found in \(url.lastPathComponent)."; return }
        var w = model.world
        let r = GEDCOM.merge(g, into: &w, house: houseID)
        model.world = w; model.saveWorld(); model.rebuild()
        model.message = "From \(url.lastPathComponent): \(r.added) new people as Draft, \(r.updated) updated. Dates without the world calendar are kept as notes."
    }
}

// MARK: - A relation row and its editor (shared by Families and Factions)

struct RelationRow: View {
    @EnvironmentObject var model: AppModel
    var r: Record
    var from: String?

    var body: some View {
        let w = model.world, cal = model.calendar
        let k = RelationKind(rawValue: r["kind"] ?? "")
        let other = r["a"] == from ? r["b"] : r["b"] == from ? r["a"] : nil
        let active: Bool = { let a = cal.day(r["from"]), b = cal.day(r["until"]); return (a == nil || a! <= model.worldDay) && (b == nil || model.worldDay < b!) }()
        let text: String = {
            let a = w.entity(r["a"])?.name ?? r["a"] ?? "?", b = w.entity(r["b"])?.name ?? r["b"] ?? "?"
            if let other, from != nil {
                let o = w.entity(other)?.name ?? other
                if let k, k.directed { return r["a"] == from ? "\(k.title) \(o)" : "\(o) is \(k.title.lowercased()) them" }
                return "\(k?.title ?? r["kind"] ?? "") · \(o)"
            }
            return k?.directed == true ? "\(a) is \(k!.title.lowercased()) \(b)" : "\(k?.title ?? r["kind"] ?? ""): \(a) and \(b)"
        }()
        return HStack(alignment: .top) {
            Circle().fill(active ? FactionsView.colour(k) : LW.line).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(text).font(.caption.weight(.semibold))
                Text("\(r["from"] ?? "always")\(r["until"].map { " until \($0)" } ?? ", still")\(r.isCanon ? "" : " · \(r.status)")")
                    .font(.caption).foregroundStyle(LW.text2)
                if let n = r["note"] { Text(n).font(.caption).foregroundStyle(LW.text3) }
            }
            Spacer()
            Button { var all = model.world.relations; all.removeAll { $0.id == r.id }; model.world.relations = all; model.saveWorld() } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).foregroundStyle(LW.text3).help("Delete this relation")
        }
    }
}

struct RelationEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var a: String
    var b: String? = nil
    var diplomatic: Bool
    @State private var other = ""
    @State private var kind = RelationKind.ally
    @State private var from = ""
    @State private var until = ""
    @State private var note = ""
    @State private var status = "canon"

    var candidates: [Record] {
        let kinds: Set<String> = diplomatic ? FactionsView.partyKinds : ["person"]
        return model.world.entities.filter { kinds.contains($0.kind) && $0.id != a }.sorted { $0.name < $1.name }
    }

    var valid: Bool {
        let cal = model.calendar
        return !other.isEmpty && (from.isEmpty || cal.day(from) != nil) && (until.isEmpty || cal.day(until) != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New relation for \(model.world.entity(a)?.name ?? a)").font(.headline)
            Form {
                Picker("Kind", selection: $kind) { ForEach(RelationKind.allCases.filter { diplomatic ? $0.diplomatic : $0.personal }) { Text($0.title).tag($0) } }
                Picker("With", selection: $other) {
                    Text("Choose…").tag("")
                    ForEach(candidates) { Text($0.name).tag($0.id) }
                }
                TextField("From", text: $from, prompt: Text(model.calendar.format(model.worldDay)))
                TextField("Until", text: $until, prompt: Text("leave empty if it still holds"))
                Picker("Status", selection: $status) { Text("Canon").tag("canon"); Text("Draft").tag("draft"); Text("To Decide").tag("decide") }
                TextField("Note", text: $note)
            }
            if !from.isEmpty && model.calendar.day(from) == nil || !until.isEmpty && model.calendar.day(until) == nil {
                Text("Write dates as in the world's calendar, for example \(model.calendar.format(model.worldDay)).").font(.caption).foregroundStyle(LW.danger)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add() }.keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }
        .padding(20).frame(width: 420)
        .onAppear { if let b { other = b }; kind = diplomatic ? .alliance : .ally; from = model.calendar.format(model.worldDay) }
    }

    func add() {
        var raw: [String: JSONValue] = ["id": .string(model.world.newID(for: "relation \(a) \(other)")), "a": .string(a), "b": .string(other),
                                        "kind": .string(kind.rawValue), "status": .string(status)]
        if !from.isEmpty { raw["from"] = .string(from) }
        if !until.isEmpty { raw["until"] = .string(until) }
        if !note.isEmpty { raw["note"] = .string(note) }
        var all = model.world.relations; all.append(Record(raw)); model.world.relations = all
        model.saveWorld(); dismiss()
    }
}

// MARK: - Factions (plan M5): who is with whom on the world date, and the state of the world

struct FactionsView: View {
    @EnvironmentObject var model: AppModel
    @State private var pair: [String] = []
    @State private var adding = false

    static let partyKinds: Set<String> = ["family", "group", "realm", "state", "faction", "country", "organisation", "organization"]

    static func colour(_ k: RelationKind?) -> Color {
        switch k {
        case .alliance, .ally, .loyal: return Color(nsColor: .lw(0x2E7D5B, 0x6FCF9F))
        case .peace: return LW.accent
        case .mentor: return Color(nsColor: .lw(0x3D7A3A, 0x8FD08A))
        case .lover: return Color(nsColor: .lw(0xB0413E, 0xF0908A))
        case .betrothed: return Color(nsColor: .lw(0xB5672E, 0xF0B27A))
        case .sworn: return Color(nsColor: .lw(0x6B4A9A, 0xC2A6F0))
        case .guardian, .foster: return Color(nsColor: .lw(0x2F6F8F, 0x8EC6E0))
        case .tension, .rival: return LW.lamp
        case .war, .enemy: return LW.danger
        case .vassal, .partOf: return Color(nsColor: .lw(0x6B4FA0, 0xB9A3E8))
        case .succeededBy: return LW.text2
        case nil: return LW.line
        }
    }

    var parties: [Record] { model.world.entities.filter { Self.partyKinds.contains($0.kind) }.sorted { ($0.kind, $0.name) < ($1.kind, $1.name) } }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Factions").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                        Text("Houses and groups on \(model.calendar.format(model.worldDay, era: true)). Move the world date and the matrix follows; click a cell for its history.")
                            .foregroundStyle(LW.text2)
                    }
                    RealmTreeCard()
                    if parties.count < 2 {
                        Text("Add at least two houses or groups to the Codex (kind Family or Group) to see how they stand.").foregroundStyle(LW.text2)
                    } else {
                        // a world with dozens of houses and realms is wider than the window: the matrix scrolls sideways
                        ScrollView(.horizontal) { matrix.padding(.bottom, 10) }
                        legend
                    }
                    stateOfWorld
                }
                .padding(20)
            }
            Divider()
            ScrollView { side.padding(16) }.frame(width: 320).background(LW.side)
        }
        .background(LW.canvas)
        .sheet(isPresented: $adding) { if pair.count == 2 { RelationEditor(a: pair[0], b: pair[1], diplomatic: true) } }
    }

    var matrix: some View {
        let ps = parties, w = model.world, d = model.worldDay
        return Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Color.clear.frame(width: 150, height: 1)
                ForEach(ps) { p in
                    Text(p.name).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center).frame(width: 92)
                        .opacity(w.exists(p, on: d) ? 1 : 0.45)
                }
            }
            ForEach(ps) { r in
                GridRow {
                    Text(r.name).font(.callout.weight(.semibold)).lineLimit(1).frame(width: 150, alignment: .leading)
                        .opacity(w.exists(r, on: d) ? 1 : 0.45)
                    ForEach(ps) { c in
                        if r.id == c.id {
                            RoundedRectangle(cornerRadius: 8).fill(LW.line.opacity(0.35)).frame(width: 92, height: 40)
                        } else {
                            let rel = w.diplomacy(r.id, c.id, on: d)
                            let k = RelationKind(rawValue: rel?["kind"] ?? "")
                            let sel = Set(pair) == Set([r.id, c.id])
                            Button { pair = [r.id, c.id] } label: {
                                Text(k.map { $0 == .vassal ? (rel?["a"] == r.id ? "Vassal of" : "Overlord") : $0 == .partOf ? (rel?["a"] == r.id ? "Part of" : "Holds") : $0.title } ?? "")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(k == nil ? LW.text3 : LW.onLamp)
                                    .frame(width: 92, height: 40)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(k == nil ? LW.card : Self.colour(k).opacity(0.85)))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? LW.text : .clear, lineWidth: 2))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    var legend: some View {
        HStack(spacing: 14) {
            ForEach(RelationKind.allCases.filter(\.diplomatic)) { k in
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(Self.colour(k)).frame(width: 12, height: 12); Text(k.title).font(.caption) }
            }
        }
    }

    /// Who rules what, who is at war, which houses and groups exist on the world date.
    var stateOfWorld: some View {
        let w = model.world, d = model.worldDay
        let rules = w.facts.filter { $0["attribute"] == "ruledBy" }.filter { f in
            let a = model.calendar.day(f["from"]), b = model.calendar.day(f["until"]); return (a == nil || a! <= d) && (b == nil || d < b!)
        }
        // Part of is shown in the realm tree above
        let rels = w.relations(on: d).filter { let k = RelationKind(rawValue: $0["kind"] ?? ""); return k?.diplomatic == true && k != .partOf }
        return VStack(alignment: .leading, spacing: 8) {
            Text("State of the world on \(model.calendar.format(d))").font(.headline)
            if rules.isEmpty && rels.isEmpty { Text("Nothing recorded for this date.").font(.callout).foregroundStyle(LW.text2) }
            ForEach(rules) { f in
                Text("\(w.entity(f["entity"])?.name ?? f["entity"] ?? "?") is ruled by \(w.entity(f["value"])?.name ?? f["value"] ?? "?")\(f.isCanon ? "" : " (\(f.status))")")
                    .font(.callout)
            }
            ForEach(rels) { r in RelationRow(r: r, from: nil) }
            let gone = parties.filter { !w.exists($0, on: d) }
            if !gone.isEmpty {
                Text("Not in existence on this date: \(gone.map(\.name).joined(separator: ", ")).").font(.caption).foregroundStyle(LW.text3)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder var side: some View {
        if pair.count == 2 {
            let w = model.world
            let hist = w.relations.filter { Set([$0["a"] ?? "", $0["b"] ?? ""]) == Set(pair) }
                .sorted { (model.calendar.day($0["from"]) ?? Int.min) < (model.calendar.day($1["from"]) ?? Int.min) }
            VStack(alignment: .leading, spacing: 10) {
                Text("\(w.entity(pair[0])?.name ?? "") and \(w.entity(pair[1])?.name ?? "")").font(LW.serif(20, .bold))
                Text(hist.isEmpty ? "No relation recorded between them." : "\(hist.count) relation\(hist.count == 1 ? "" : "s") over time, oldest first.")
                    .font(.caption).foregroundStyle(LW.text2)
                ForEach(hist) { r in RelationRow(r: r, from: nil) }
                Button("Add Relation…") { adding = true }.controlSize(.small)
                Text("A relation runs from its date until the next one replaces it or its end date. Only Canon ones count for the Guardian.")
                    .font(.caption).foregroundStyle(LW.text3)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("All relations").font(.headline)
                let all = model.world.relations.filter { RelationKind(rawValue: $0["kind"] ?? "")?.diplomatic == true }
                if all.isEmpty { Text("Click a cell in the matrix to add the first one.").font(.caption).foregroundStyle(LW.text2) }
                ForEach(all) { r in RelationRow(r: r, from: nil) }
            }
        }
    }
}

// MARK: - Realm tree (plan M5): who sits under whom on the world date

struct RealmTreeCard: View {
    @EnvironmentObject var model: AppModel
    @State private var moving: String?
    @State private var collapsed = Set<String>()
    @State private var showPlaces = true

    var body: some View {
        let (nodes, problems) = Realms.tree(model.world, on: model.worldDay)
        let hasChildren = Set(nodes.compactMap { $0.link?.parent })
        let shown = visible(nodes)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Realms").font(.headline)
                Text("on \(model.calendar.format(model.worldDay))").font(.caption).foregroundStyle(LW.text2)
                Spacer()
                Toggle("Places", isOn: $showPlaces).toggleStyle(.switch).controlSize(.mini)
            }
            Text("Who sits under whom, from Part of and Vassal of relations and from who rules a place. Move the world date and the tree follows.")
                .font(.caption).foregroundStyle(LW.text2)
            ForEach(problems, id: \.text) { p in
                Label(p.text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(LW.danger)
            }
            if nodes.isEmpty {
                Text("No realms yet. Give houses and groups a place under each other with Move Under, or add Part of relations.").font(.callout).foregroundStyle(LW.text2)
            }
            ForEach(shown) { n in
                if showPlaces || n.kind != "place" {
                    row(n, hasChildren: hasChildren.contains(n.id))
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 14))
        .sheet(item: Binding(get: { moving.map { MovingID(id: $0) } }, set: { moving = $0?.id })) { m in RealmMoveSheet(child: m.id) }
    }

    struct MovingID: Identifiable { var id: String }

    /// Nodes whose ancestors are all expanded.
    func visible(_ nodes: [Realms.Node]) -> [Realms.Node] {
        var out: [Realms.Node] = [], hiddenBelow: Int?
        for n in nodes {
            if let h = hiddenBelow { if n.depth > h { continue } else { hiddenBelow = nil } }
            out.append(n)
            if collapsed.contains(n.id) { hiddenBelow = n.depth }
        }
        return out
    }

    func row(_ n: Realms.Node, hasChildren: Bool) -> some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: CGFloat(n.depth) * 18, height: 1)
            Button { if collapsed.contains(n.id) { collapsed.remove(n.id) } else { collapsed.insert(n.id) } } label: {
                Image(systemName: collapsed.contains(n.id) ? "chevron.right" : "chevron.down").font(.caption2.weight(.bold))
                    .frame(width: 12).opacity(hasChildren ? 1 : 0)
            }.buttonStyle(.plain).disabled(!hasChildren)
            Image(systemName: n.kind == "place" ? "mappin" : n.kind == "family" ? "shield.lefthalf.filled" : "crown")
                .font(.caption).foregroundStyle(n.kind == "place" ? LW.text3 : LW.accent).frame(width: 16)
            Text(n.name).font(n.depth == 0 ? .callout.weight(.semibold) : .callout)
            if let r = n.rank { Text(r).font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 1).background(LW.accentBg, in: Capsule()) }
            if let l = n.link {
                Text("\(l.title.lowercased())\(l.from.map { " since \($0)" } ?? "")\(l.canon ? "" : ", draft")")
                    .font(.caption).foregroundStyle(LW.text3)
            }
            if !n.exists { Text("not in existence").font(.caption).foregroundStyle(LW.text3) }
            Spacer()
            Menu {
                Button("Move Under…") { moving = n.id }
                Menu("Rank") {
                    ForEach(Realms.ranks, id: \.self) { r in Button(r) { setRank(n.id, r) } }
                    Divider()
                    Button("No Rank") { setRank(n.id, nil) }
                }
                Divider()
                Button("Open in Codex") { model.show(entity: n.id) }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
        }
        .opacity(n.exists ? 1 : 0.5)
        .padding(.vertical, 1)
    }

    func setRank(_ id: String, _ rank: String?) {
        model.updateEntity(id) { e in if let rank { e["rank"] = rank } else { e.raw["rank"] = nil } }
    }
}

struct RealmMoveSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var child: String
    @State private var parent = ""
    @State private var kind = RelationKind.partOf
    @State private var from = ""
    @State private var status = "canon"

    var candidates: [Record] {
        // not the entry itself nor anything under it: that would make a circle
        let day = model.calendar.day(from) ?? model.worldDay
        let below = Set(model.world.entities.map(\.id).filter { Realms.overlords(of: $0, in: model.world, on: day).contains(child) })
        return model.world.entities.filter { e in
            e.id != child && !below.contains(e.id) && (FactionsView.partyKinds.contains(e.kind) || e["rank"] != nil)
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        let name = model.world.entity(child)?.name ?? child
        let now = Realms.links(model.world, on: model.calendar.day(from) ?? model.worldDay).links[child]
        VStack(alignment: .leading, spacing: 12) {
            Text("Move \(name)").font(.headline)
            Text(now.map { "Now \($0.title.lowercased()) \(model.world.entity($0.parent)?.name ?? $0.parent)\($0.from.map { " since \($0)" } ?? ""). That ends on the date below; the past stays as it was." }
                 ?? "\(name) is at the top on that date.")
                .font(.caption).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker("Under", selection: $parent) {
                    Text("Nobody (top level)").tag("")
                    ForEach(candidates) { Text($0.name).tag($0.id) }
                }
                Picker("As", selection: $kind) { Text("Part of").tag(RelationKind.partOf); Text("Vassal of").tag(RelationKind.vassal) }.disabled(parent.isEmpty)
                TextField("From", text: $from)
                Picker("Status", selection: $status) { Text("Canon").tag("canon"); Text("Draft").tag("draft") }
            }
            if model.calendar.day(from) == nil {
                Text("Write the date as in the world's calendar, for example \(model.calendar.format(model.worldDay)).").font(.caption).foregroundStyle(LW.danger)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Move") {
                    var w = model.world
                    Realms.move(child, under: parent.isEmpty ? nil : parent, kind: kind, from: from, status: status, in: &w)
                    model.world = w
                    model.saveWorld(); model.rebuild(); dismiss()
                }.keyboardShortcut(.defaultAction).disabled(model.calendar.day(from) == nil || (now?.parent ?? "") == parent)
            }
        }
        .padding(20).frame(width: 440)
        .onAppear { from = model.calendar.format(model.worldDay) }
    }
}
