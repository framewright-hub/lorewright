import SwiftUI
import LorewrightCore

// World setup › Geography (0.15): continents, seas and oceans, and states, each a Codex entry. The card of a state
// holds its type, ruler, capital, terrain, borders (shown on both sides), relations (the Factions records) and what
// lies inside it on the world date.

struct GeographyView: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: String?
    @State private var error: String?

    var w: World { model.world }

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 290)
            Divider()
            ScrollView {
                if let id = selected, let e = w.entity(id), Geography.kinds.contains(e.kind) {
                    GeoCard(id: id, select: { selected = $0 }).id(id).padding(20)
                } else {
                    empty.padding(20)
                }
            }
        }
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--geo"), i + 1 < args.count { selected = args[i + 1] }
            if let f = model.geographyFocus { selected = f; model.geographyFocus = nil }
            if selected == nil { selected = Geography.entries("state", in: w).first?.id ?? Geography.entries("continent", in: w).first?.id }
        }
        .onChange(of: model.geographyFocus) { _, f in if let f { selected = f; model.geographyFocus = nil } }
    }

    var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Geography").font(LW.serif(22, .bold))
                Spacer()
                Menu {
                    Button("Continent") { add("continent", "New Continent") }
                    Button("Sea or Ocean") { add("sea", "New Sea") }
                    Button("State") { add("state", "New State") }
                } label: { Label("Add", systemImage: "plus") }.fixedSize()
            }.padding(14)
            List(selection: $selected) {
                group("Continents", "continent")
                group("Seas and oceans", "sea")
                group("States", "state")
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
        }
        .background(LW.side.opacity(0.5))
    }

    @ViewBuilder func group(_ title: String, _ kind: String) -> some View {
        let items = Geography.entries(kind, in: w)
        SwiftUI.Section("\(title) (\(items.count))") {
            ForEach(items) { e in
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.name).foregroundStyle(w.exists(e, on: model.worldDay) ? LW.text : LW.text3)
                    Text(subtitle(e)).font(.caption).foregroundStyle(LW.text3).lineLimit(1)
                }.tag(e.id)
            }
            if items.isEmpty { Text("None yet").font(.caption).foregroundStyle(LW.text3) }
        }
    }

    func subtitle(_ e: Record) -> String {
        switch e.kind {
        case "state":
            let ruler = Geography.ruler(of: e.id, on: model.worldDay, in: w).flatMap { w.entity($0["value"])?.name }
            let life = [e["founded"].map { "from \(model.calendar.yearText(model.calendar.year(model.calendar.day($0) ?? 0)))" }, e["ended"].map { "until \(model.calendar.yearText(model.calendar.year(model.calendar.day($0) ?? 0)))" }].compactMap { $0 }.joined(separator: " ")
            return [e["rank"], ruler.map { "ruled by \($0)" }, life.isEmpty ? nil : life].compactMap { $0 }.joined(separator: " · ")
        case "sea": return [e["waterType"], e["continent"].flatMap { w.entity($0)?.name }].compactMap { $0 }.joined(separator: " · ")
        default: return "\(Geography.on(continent: e.id, in: w).filter { $0.kind == "state" }.count) states" + (e["climate"].map { " · \($0)" } ?? "")
        }
    }

    var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The land and its powers").font(LW.serif(24, .bold))
            Text("Continents, seas and oceans, and states. A state is its own object: a house can rule it, but a house is not a state. Each one is also an entry in the Codex.")
                .foregroundStyle(LW.text2)
            HStack {
                Button("Add Continent") { add("continent", "New Continent") }
                Button("Add Sea or Ocean") { add("sea", "New Sea") }
                Button("Add State") { add("state", "New State") }
            }
        }.frame(maxWidth: 640, alignment: .leading)
    }

    func add(_ kind: String, _ name: String) {
        var copy = model.world
        let id = Geography.create(kind, name: name, in: &copy)
        model.world = copy; model.saveWorld(); model.rebuild()
        selected = id
    }
}

/// The card of one continent, sea or state.
struct GeoCard: View {
    @EnvironmentObject var model: AppModel
    let id: String
    var select: (String) -> Void
    @State private var error: String?
    @State private var borderKind: Geography.BorderKind?
    @State private var borderWith: String?
    @State private var borderFrom = ""
    @State private var borderUntil = ""
    @State private var relKind: RelationKind?
    @State private var relWith: String?
    @State private var relFrom = ""
    @State private var rulerPick: String?
    @State private var rulerFrom = ""
    @State private var customTerrain = ""
    @State private var customType = ""

    var w: World { model.world }
    var e: Record { w.entity(id) ?? Record([:]) }
    var day: Int { model.worldDay }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    if e.kind == "state" { stateFields }
                    if e.kind == "sea" { seaFields }
                    if e.kind != "continent" { continentRow }
                    terrainRow
                    climateRow
                    text("Area", "area", "e.g. about 4,200 square miles")
                    if e.kind != "sea" { text("Population", "population", "e.g. about 38,000 (612)") }
                    if e.kind == "sea" { text("Depth", "depth", "e.g. shallow, deep in the west"); text("Currents", "currents", "e.g. cold, running south") }
                }
            }
            bordersCard
            if e.kind == "state" { relationsCard; containsCard }
            if e.kind == "continent" { onContinentCard }
            let problems = Geography.problems(of: id, in: w)
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(LW.danger) }
                }
            }
            if let error {
                HStack(alignment: .top) {
                    Text(error).font(.caption).foregroundStyle(LW.danger)
                    Spacer()
                    Button { self.error = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                }
            }
        }
        .frame(maxWidth: 820, alignment: .leading)
    }

    // MARK: header and simple fields

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Name", text: Binding(get: { e.name }, set: { v in model.updateEntity(id) { $0["name"] = v } }))
                    .textFieldStyle(.plain).font(LW.serif(28, .bold))
                Spacer()
                Picker("", selection: Binding(get: { e["status"] ?? "draft" }, set: { v in model.updateEntity(id) { $0["status"] = v } })) {
                    Text("Canon").tag("canon"); Text("Draft").tag("draft"); Text("To Decide").tag("decide")
                }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
            }
            HStack {
                let kind = e.kind == "state" ? (e["rank"] ?? "State") : e.kind == "sea" ? (e["waterType"] ?? "Sea") : "Continent"
                let rule = Geography.ruler(of: id, on: day, in: w).flatMap { w.entity($0["value"])?.name }.map { " · ruled by \($0) on \(model.calendar.format(day))" } ?? ""
                Text(kind + rule).foregroundStyle(LW.text2)
                Spacer()
                Button("Chronicle") { model.historyFocus = id; model.section = .history }.controlSize(.small)
                if e.kind != "sea" { Button("Map") { model.cartographerFocus = id; model.section = .cartographer }.controlSize(.small) }
                Button("Open in Codex") { model.show(entity: id) }.controlSize(.small)
                Button("Delete…", role: .destructive) { delete() }.controlSize(.small)
            }
            TextField("Note", text: Binding(get: { e["note"] ?? "" }, set: { v in model.updateEntity(id) { $0["note"] = v.isEmpty ? nil : v } }), prompt: Text("What it is like, in a sentence or two"), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4)
        }
    }

    var stateFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Type") {
                Menu(e["rank"] ?? "Choose") {
                    ForEach(Geography.stateTypes, id: \.self) { t in Button(t) { model.updateEntity(id) { $0["rank"] = t } } }
                }.fixedSize()
                TextField("", text: $customType, prompt: Text("or your own")).textFieldStyle(.roundedBorder).frame(width: 140)
                    .onSubmit { let t = customType.trimmingCharacters(in: .whitespaces); if !t.isEmpty { model.updateEntity(id) { $0["rank"] = t }; customType = "" } }
            }
            row("Founded") { dateField("founded") }
            row("Ended") { dateField("ended") }
            row("Ruled by") {
                if let r = Geography.ruler(of: id, on: day, in: w) {
                    Button(w.entity(r["value"])?.name ?? "?") { select(r["value"] ?? "") }.buttonStyle(.link)
                    Text(r["from"].map { "since \($0)" } ?? "").font(.caption).foregroundStyle(LW.text2)
                } else { Text("nobody on \(model.calendar.format(day))").font(.callout).foregroundStyle(LW.text3) }
                if rulerPick == nil {
                    EntryPicker(title: "New ruler…", kinds: ["family", "group", "state", "person"], exclude: [id]) { rulerPick = $0; rulerFrom = model.calendar.format(day) }
                }
            }
            if let r = rulerPick {
                HStack {
                    Text("\(w.entity(r)?.name ?? r) rules from").font(.caption)
                    TextField("", text: $rulerFrom, prompt: Text("date (empty: always)")).textFieldStyle(.roundedBorder).frame(width: 160)
                    Button("Set") { apply { try Geography.setRuler(id, to: r, from: rulerFrom, in: &$0) }; rulerPick = nil }.keyboardShortcut(.defaultAction)
                    Button("Cancel") { rulerPick = nil }
                }.controlSize(.small).padding(8).background(LW.accentBg, in: RoundedRectangle(cornerRadius: 10))
            }
            let past = w.facts.filter { $0["entity"] == id && $0["attribute"] == "ruledBy" }.sorted { (model.calendar.day($0["from"]) ?? Int.min) < (model.calendar.day($1["from"]) ?? Int.min) }
            if past.count > 1 {
                row("Rulers") {
                    ForEach(past) { f in
                        Text("\(w.entity(f["value"])?.name ?? "?") \(dates(f["from"], f["until"]))").font(.caption).foregroundStyle(LW.text2)
                            .padding(.horizontal, 8).padding(.vertical, 2).background(LW.side, in: Capsule())
                    }
                }
            }
            row("Capital") {
                if let c = e["capital"], let ec = w.entity(c) {
                    Button(ec.name) { model.show(entity: c) }.buttonStyle(.link)
                    Button { model.updateEntity(id) { $0["capital"] = nil } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                }
                EntryPicker(title: e["capital"] == nil ? "Choose a place…" : "Change…", kinds: ["place"], exclude: [], createKind: "place") { c in model.updateEntity(id) { $0["capital"] = c } }
            }
        }
    }

    var seaFields: some View {
        row("Kind") {
            Picker("", selection: Binding(get: { e["waterType"] ?? "Sea" }, set: { v in model.updateEntity(id) { $0["waterType"] = v } })) {
                ForEach(Geography.waterTypes, id: \.self) { Text($0).tag($0) }
            }.labelsHidden().fixedSize()
        }
    }

    var continentRow: some View {
        row(e.kind == "sea" ? "Off" : "Continent") {
            Picker("", selection: Binding(get: { e["continent"] ?? "" }, set: { v in model.updateEntity(id) { $0["continent"] = v.isEmpty ? nil : v } })) {
                Text("Not set").tag("")
                ForEach(Geography.entries("continent", in: w)) { Text($0.name).tag($0.id) }
            }.labelsHidden().fixedSize()
        }
    }

    var terrainRow: some View {
        let now = Geography.terrain(of: id, on: day, in: w)
        let own = e.list("terrain")
        let dated = now != own
        return VStack(alignment: .leading, spacing: 4) {
            row("Terrain") {
                ForEach(Array(Set(Geography.terrains + own)).sorted(), id: \.self) { t in
                    let on = own.contains(t)
                    Button(t) {
                        model.updateEntity(id) { r in var l = r.list("terrain"); if on { l.removeAll { $0 == t } } else { l.append(t) }; r.setList("terrain", l) }
                    }
                    .buttonStyle(.plain).font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(on ? LW.accentBg : LW.side, in: Capsule())
                    .overlay(Capsule().strokeBorder(on ? LW.accent : .clear))
                }
                TextField("", text: $customTerrain, prompt: Text("your own")).textFieldStyle(.roundedBorder).frame(width: 110).font(.caption)
                    .onSubmit { let t = customTerrain.trimmingCharacters(in: .whitespaces).lowercased(); if !t.isEmpty { model.updateEntity(id) { r in r.setList("terrain", r.list("terrain") + [t]) }; customTerrain = "" } }
            }
            if dated {
                row("") { Text("On \(model.calendar.format(day)): \(now.joined(separator: ", ")) (from a dated Terrain fact in the Codex)").font(.caption).foregroundStyle(LW.text2) }
            }
        }
    }

    var climateRow: some View {
        row("Climate") {
            Picker("", selection: Binding(get: { e["climate"] ?? "" }, set: { v in model.updateEntity(id) { $0["climate"] = v.isEmpty ? nil : v } })) {
                Text("Not set").tag("")
                ForEach(Array(Set(Geography.climates + [e["climate"]].compactMap { $0 })).sorted(), id: \.self) { Text($0).tag($0) }
            }.labelsHidden().fixedSize()
        }
    }

    func text(_ label: String, _ key: String, _ prompt: String) -> some View {
        row(label) {
            TextField("", text: Binding(get: { e[key] ?? "" }, set: { v in model.updateEntity(id) { $0[key] = v.isEmpty ? nil : v } }), prompt: Text(prompt))
                .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
        }
    }

    func dateField(_ key: String) -> some View {
        let v = e[key] ?? ""
        let bad = !v.isEmpty && model.calendar.day(v) == nil
        return HStack {
            TextField("", text: Binding(get: { e[key] ?? "" }, set: { nv in model.updateEntity(id) { $0[key] = nv.isEmpty ? nil : nv } }), prompt: Text("e.g. \(model.calendar.format(day))"))
                .textFieldStyle(.roundedBorder).frame(width: 180)
            if bad { Text("not a date in this calendar").font(.caption).foregroundStyle(LW.danger) }
        }
    }

    // MARK: borders, relations, contents

    var bordersCard: some View {
        let all = Geography.borders(of: id, in: w)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Borders").font(.headline)
                    Spacer()
                    if borderKind == nil {
                        Menu("Add Border") { ForEach(Geography.BorderKind.allCases) { k in Button(k.title) { borderKind = k; borderWith = nil; borderFrom = ""; borderUntil = "" } } }
                            .fixedSize().controlSize(.small)
                    }
                }
                Text("A border shows on both sides. Coast and sea borders are with seas and oceans.").font(.caption).foregroundStyle(LW.text3)
                if all.isEmpty { Text("None yet.").font(.callout).foregroundStyle(LW.text3) }
                ForEach(all) { r in
                    let o = Geography.other(r, than: id)
                    let active = Geography.borders(of: id, on: day, in: w).contains { $0.id == r.id }
                    HStack(spacing: 6) {
                        Circle().fill(active ? LW.accent : LW.line).frame(width: 7, height: 7)
                        Text(r["kind"] ?? "").font(.caption.weight(.semibold)).frame(width: 70, alignment: .leading)
                        Button(w.entity(o)?.name ?? o) { if Geography.kinds.contains(w.entity(o)?.kind ?? "") { select(o) } else { model.show(entity: o) } }.buttonStyle(.link)
                        Text(dates(r["from"], r["until"])).font(.caption).foregroundStyle(LW.text2)
                        Spacer()
                        Button { apply { Geography.removeBorder(r.id, in: &$0) } } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(LW.text3).help("Remove this border on both sides")
                    }
                }
                if let k = borderKind {
                    HStack {
                        Text("\(k.title) border with").font(.caption)
                        if let o = borderWith { Text(w.entity(o)?.name ?? o).font(.caption.weight(.semibold)) }
                        else {
                            EntryPicker(title: "Choose…", kinds: k == .coast || k == .sea ? ["sea", "state", "continent", "place"] : ["state", "family", "group", "place", "continent", "sea"], exclude: [id]) { borderWith = $0 }
                        }
                        TextField("", text: $borderFrom, prompt: Text("from (optional)")).frame(width: 130)
                        TextField("", text: $borderUntil, prompt: Text("until (optional)")).frame(width: 130)
                        Button("Add") {
                            if let o = borderWith { apply { try Geography.addBorder(id, o, kind: k, from: borderFrom, until: borderUntil, in: &$0) } }
                            borderKind = nil
                        }.disabled(borderWith == nil).keyboardShortcut(.defaultAction)
                        Button("Cancel") { borderKind = nil }
                    }
                    .textFieldStyle(.roundedBorder).controlSize(.small)
                    .padding(8).background(LW.accentBg, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    var relationsCard: some View {
        // what lies inside the state (Part of, with the state as the holder) is under Contains, not here
        let rs = w.relations.filter { ($0["a"] == id || $0["b"] == id) && (RelationKind(rawValue: $0["kind"] ?? "")?.diplomatic ?? false) && !($0["kind"] == "partOf" && $0["b"] == id) }
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Relations").font(.headline)
                    Spacer()
                    if relKind == nil {
                        Menu("Add Relation") {
                            ForEach(RelationKind.allCases.filter(\.diplomatic)) { k in Button(k.title) { relKind = k; relWith = nil; relFrom = model.calendar.format(day) } }
                        }.fixedSize().controlSize(.small)
                    }
                }
                Text("The same records as in Factions: alliances, wars, vassals.").font(.caption).foregroundStyle(LW.text3)
                if rs.isEmpty { Text("None yet.").font(.callout).foregroundStyle(LW.text3) }
                ForEach(rs) { r in
                    let k = RelationKind(rawValue: r["kind"] ?? "")!
                    let o = r["a"] == id ? r["b"] ?? "" : r["a"] ?? ""
                    let title = k.directed && r["b"] == id ? (k.reverseTitle ?? k.title) : k.title
                    let active = w.relations(on: day, involving: id).contains { $0.id == r.id }
                    HStack(spacing: 6) {
                        Circle().fill(active ? FactionsView.colour(k) : LW.line).frame(width: 7, height: 7)
                        Text(title).font(.caption.weight(.semibold)).frame(width: 90, alignment: .leading)
                        Button(w.entity(o)?.name ?? o) { if w.entity(o)?.kind == "state" { select(o) } else { model.show(entity: o) } }.buttonStyle(.link)
                        Text(dates(r["from"], r["until"])).font(.caption).foregroundStyle(LW.text2)
                        Spacer()
                        Button { apply { w in w.relations = w.relations.filter { $0.id != r.id } } } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                    }
                }
                if let k = relKind {
                    HStack {
                        Text(k.title).font(.caption.weight(.semibold))
                        if let o = relWith { Text(w.entity(o)?.name ?? o).font(.caption) }
                        else { EntryPicker(title: "Choose…", kinds: k == .partOf ? ["state", "continent", "family", "group"] : ["state", "family", "group", "realm", "country", "faction"], exclude: [id]) { relWith = $0 } }
                        TextField("", text: $relFrom, prompt: Text("from")).frame(width: 140)
                        Button("Add") {
                            if let o = relWith { apply { try GeoEdit.addRelation(k, id, o, from: relFrom, in: &$0) } }
                            relKind = nil
                        }.disabled(relWith == nil).keyboardShortcut(.defaultAction)
                        Button("Cancel") { relKind = nil }
                    }
                    .textFieldStyle(.roundedBorder).controlSize(.small)
                    .padding(8).background(LW.accentBg, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    var containsCard: some View {
        let inside = Geography.contents(of: id, on: day, in: w)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Contains on \(model.calendar.format(day))").font(.headline)
                    Spacer()
                    EntryPicker(title: "Add a place…", kinds: ["place", "state"], exclude: [id] + inside, createKind: "place") { p in
                        apply { try GeoEdit.addRelation(.partOf, p, id, from: nil, in: &$0) }
                    }
                }
                if inside.isEmpty { Text("Nothing yet: add places, or provinces that are states of their own.").font(.callout).foregroundStyle(LW.text3) }
                WrapLayout {
                    ForEach(inside, id: \.self) { c in
                        Button(w.entity(c)?.name ?? c) { if w.entity(c)?.kind == "state" { select(c) } else { model.show(entity: c) } }
                            .buttonStyle(.plain).font(.callout).padding(.horizontal, 8).padding(.vertical, 3).background(LW.side, in: Capsule())
                    }
                }
            }
        }
    }

    var onContinentCard: some View {
        let on = Geography.on(continent: id, in: w)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("On \(e.name)").font(.headline)
                if on.isEmpty { Text("Nothing yet: set the continent in the card of a state, a sea or a place.").font(.callout).foregroundStyle(LW.text3) }
                WrapLayout {
                    ForEach(on) { r in
                        Button { if Geography.kinds.contains(r.kind) { select(r.id) } else { model.show(entity: r.id) } } label: {
                            Label(r.name, systemImage: r.kind.kindSymbol)
                        }.buttonStyle(.plain).font(.callout).padding(.horizontal, 8).padding(.vertical, 3).background(LW.side, in: Capsule())
                    }
                }
            }
        }
    }

    // MARK: helpers

    func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption).foregroundStyle(LW.text3).frame(width: 84, alignment: .leading)
            WrapLayout { c() }
        }
    }

    func dates(_ from: String?, _ until: String?) -> String {
        switch (from, until) {
        case (nil, nil): return ""
        case let (f?, nil): return "from \(f)"
        case let (nil, u?): return "until \(u)"
        case let (f?, u?): return "\(f) to \(u)"
        }
    }

    func apply(_ change: (inout World) throws -> Void) {
        var copy = model.world
        do {
            try change(&copy)
            let created = copy.entities.count != model.world.entities.count
            model.world = copy; model.saveWorld()
            if created { model.rebuild() }
            error = nil
        } catch {
            self.error = (error as? Geography.Refusal)?.description ?? (error as? GeoEdit.Refusal)?.description ?? error.localizedDescription
        }
    }

    func delete() {
        let alert = NSAlert()
        alert.messageText = "Delete \(e.name)?"
        alert.informativeText = "The entry, its borders and its relations are removed. Places inside it stay. A backup is made first."
        alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.autoBackup(reason: "before deleting \(e.name)", minAge: 0)
        apply { w in
            w.entities.removeAll { $0.id == id }
            w.facts.removeAll { $0["entity"] == id || ($0["attribute"] == "ruledBy" && $0["value"] == id) }
            w.relations = w.relations.filter { $0["a"] != id && $0["b"] != id }
            for b in Geography.borders(of: id, in: w) { Geography.removeBorder(b.id, in: &w) }
            for i in w.entities.indices where w.entities[i]["continent"] == id { w.entities[i]["continent"] = nil }
            for i in w.entities.indices where w.entities[i]["capital"] == id { w.entities[i]["capital"] = nil }
        }
        model.rebuild()
        select("")
    }
}

/// Relations made from Geography: the Factions records, refused with a reason when they cannot hold.
enum GeoEdit {
    struct Refusal: Error, CustomStringConvertible { let description: String }

    static func addRelation(_ k: RelationKind, _ a: String, _ b: String, from: String?, in w: inout World) throws {
        guard a != b else { throw Refusal(description: "A state cannot have a relation with itself.") }
        let f = from.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        if let f, w.calendar.day(f) == nil { throw Refusal(description: "“\(f)” is not a date in this world's calendar.") }
        if k.hierarchical, Realms.overlords(of: b, in: w, on: w.calendar.day(f) ?? Int.max / 4).contains(a) {
            throw Refusal(description: "\(w.entity(b)?.name ?? b) already sits under \(w.entity(a)?.name ?? a); this would go in a circle.")
        }
        var id = "r-\(a)-\(b)-\(k.rawValue)", n = 2
        while w.relations.contains(where: { $0.id == id }) { id = "r-\(a)-\(b)-\(k.rawValue)-\(n)"; n += 1 }
        var raw: [String: JSONValue] = ["id": .string(id), "a": .string(a), "b": .string(b), "kind": .string(k.rawValue), "status": .string("canon")]
        if let f { raw["from"] = .string(f) }
        w.relations = w.relations + [Record(raw)]
    }
}

/// A button that opens a search over entries of some kinds, with "Create" when nothing matches and a kind is given.
struct EntryPicker: View {
    @EnvironmentObject var model: AppModel
    var title: String
    var kinds: Set<String>
    var exclude: [String] = []
    var createKind: String? = nil
    var pick: (String) -> Void
    @State private var open = false
    @State private var query = ""

    var matches: [Record] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.world.entities.filter { e in
            kinds.contains(e.kind) && !exclude.contains(e.id) && (q.isEmpty || e.name.lowercased().contains(q) || e.aliases.contains { $0.lowercased().contains(q) })
        }.sorted { ($0.kind, $0.name) < ($1.kind, $1.name) }
    }

    var body: some View {
        Button(title) { query = ""; open = true }
            .buttonStyle(.borderless).foregroundStyle(LW.accent).font(.caption)
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Name", text: $query).textFieldStyle(.roundedBorder).onSubmit {
                        if let m = matches.first(where: { $0.name.lowercased() == query.lowercased() }) ?? (matches.count == 1 ? matches.first : nil) { choose(m.id) }
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(matches.prefix(60)) { e in
                                Button { choose(e.id) } label: {
                                    HStack { Label(e.name, systemImage: e.kind.kindSymbol); Spacer(); Text(e.kind.kindTitle).font(.caption).foregroundStyle(LW.text3) }.contentShape(Rectangle())
                                }.buttonStyle(.plain).padding(.vertical, 3)
                            }
                        }
                    }.frame(height: min(CGFloat(max(matches.count, 1)) * 24, 260))
                    let name = query.trimmingCharacters(in: .whitespaces)
                    if let k = createKind, !name.isEmpty, !matches.contains(where: { $0.name.lowercased() == name.lowercased() }) {
                        Divider()
                        Button { create(name, k) } label: { Label("Create “\(name)” as a \(k.kindTitle.lowercased()) (Draft)", systemImage: "plus.circle") }.buttonStyle(.borderless)
                    }
                }.padding(10).frame(width: 300)
            }
    }

    func choose(_ id: String) { open = false; pick(id) }

    func create(_ name: String, _ kind: String) {
        let id = model.addEntry(name: name, kind: kind)
        choose(id)
    }
}
