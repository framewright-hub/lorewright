import SwiftUI
import AppKit
import LorewrightCore

/// Card of a codex entry as it stands on a given day (MVP A6, B2): age, rulers, seals of that date.
struct EntryCard: View {
    @EnvironmentObject var model: AppModel
    let entity: Record
    let day: Int
    var compact = false

    var body: some View {
        HeroCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: entity.kind.kindSymbol).foregroundStyle(LW.lamp)
                    Text(entity.name).font(LW.serif(18, .bold))
                    StatusPill(status: entity.status)
                }
                Text("On \(model.calendar.format(day, era: true))").font(.caption.weight(.semibold)).foregroundStyle(LW.lamp)
                if let a = model.ageText(entity, on: day) { line("Age", a) }
                if let fam = entity["family"] { line("Family", model.name(fam)) }
                let now = model.world.facts(for: entity.id, on: day)
                ForEach(now) { f in
                    line((f["attribute"] ?? "").humanized.capitalizedFirst, valueText(f) + (f.isCanon ? "" : f.status == "decide" ? (f["alternative"].map { " or \(model.entity($0)?.name ?? $0) (to decide)" } ?? " (to decide)") : " (draft)"))
                }
                ForEach(entity.customFields.filter { !$0.value.isEmpty }, id: \.key) { f in line(f.key.capitalizedFirst, f.value) }
                if let note = entity["note"] { Text(note).font(.caption).foregroundStyle(LW.onHero2) }
                if entity.status == "decide" {
                    ForEach(Array((entity.raw["versions"]?.array ?? []).enumerated()), id: \.offset) { i, v in
                        Text("Version \(i + 1): " + (v.object?.map { "\($0.key) \($0.value.string ?? "")" }.sorted().joined(separator: ", ") ?? ""))
                            .font(.caption).foregroundStyle(LW.onHero2)
                    }
                }
                if compact {
                    HStack {
                        Button("Open in Codex") { model.show(entity: entity.id) }
                        if entity.status != "canon" {
                            Button("Make Canon") { model.updateEntity(entity.id) { $0["status"] = "canon" } }
                        }
                    }.buttonStyle(OnHeroButton())
                }
            }
        }
    }

    func valueText(_ f: Record) -> String { model.entity(f["value"])?.name ?? f["value"] ?? "" }

    func line(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption).foregroundStyle(LW.onHero2).frame(width: 74, alignment: .leading)
            Text(v).font(.callout)
        }
    }
}

struct CodexView: View {
    @EnvironmentObject var model: AppModel
    @State private var kind: String? = nil
    @State private var search = ""

    var entries: [Record] {
        model.world.entities.filter { e in
            (kind == nil || e.kind == kind) &&
            (search.isEmpty || e.name.localizedCaseInsensitiveContains(search) || e.aliases.contains { $0.localizedCaseInsensitiveContains(search) })
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Codex").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                    Spacer()
                    Button { model.newEntryName = ""; model.showNewEntry = true } label: { Label("New Entry", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).tint(LW.accent)
                }
                Text("\(model.world.entities.count) entries · \(model.world.entities.filter(\.isCanon).count) canon · \(model.world.entities.filter { $0.status == "draft" }.count) draft · \(model.world.entities.filter { $0.status == "decide" }.count) to decide")
                    .font(.caption).foregroundStyle(LW.text2)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        chip("All", nil)
                        ForEach(["person", "family", "place", "state", "group", "item", "concept"], id: \.self) { chip($0.kindTitle, $0) }
                    }
                }
                TextField("Search names and aliases", text: $search).textFieldStyle(.roundedBorder)
                List(selection: Binding(get: { model.selectedEntityID }, set: { model.selectedEntityID = $0 })) {
                    ForEach(entries) { e in
                        HStack {
                            Image(systemName: e.kind.kindSymbol).foregroundStyle(LW.accent).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e.name).foregroundStyle(LW.text)
                                Text(e.kind.kindTitle + (e.aliases.isEmpty ? "" : " · " + e.aliases.prefix(2).joined(separator: ", "))).font(.caption2).foregroundStyle(LW.text3).lineLimit(1)
                            }
                            Spacer()
                            StatusPill(status: e.status)
                        }.tag(e.id)
                        .contextMenu { Button("Add Task for This Entry…") { model.task(forEntry: e.id) } }
                    }
                }.scrollContentBackground(.hidden)
            }
            .padding(16).frame(width: 340)
            .background(LW.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            if let e = model.entity(model.selectedEntityID) {
                EntryDetail(entity: e).id(e.id)
            } else {
                Text("Choose an entry").foregroundStyle(LW.text2).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(12)
    }

    func chip(_ title: String, _ k: String?) -> some View {
        Button(title) { kind = k }
            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(kind == k ? LW.onHero : LW.text2)
            .background(kind == k ? LW.hero : LW.accentBg.opacity(0.6), in: Capsule())
    }
}

struct EntryDetail: View {
    @EnvironmentObject var model: AppModel
    let entity: Record
    @State private var aliasText = ""
    @State private var newAttr = ""
    @State private var newValue = ""
    @State private var newFrom = ""
    @State private var newUntil = ""
    @State private var newStatus = "canon"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    TextField("Name", text: Binding(get: { entity.name }, set: { v in model.updateEntity(entity.id) { $0["name"] = v } }))
                        .textFieldStyle(.plain).font(LW.serif(28, .bold)).foregroundStyle(LW.text)
                    Picker("", selection: Binding(get: { entity.status }, set: { v in model.updateEntity(entity.id) { $0["status"] = v } })) {
                        Text("Canon").tag("canon"); Text("Draft").tag("draft"); Text("To Decide").tag("decide")
                    }.pickerStyle(.segmented).frame(width: 240)
                }
                Text("\(entity.kind.kindTitle) · aliases are found in the text as mentions").font(.caption).foregroundStyle(LW.text3)

                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Basics").font(.headline)
                                if entity.kind == "person" {
                                    dateField("Born", "born"); dateField("Died", "died")
                                    HStack {
                                        Text("Sex").font(.caption).foregroundStyle(LW.text3).frame(width: 90, alignment: .leading)
                                        Picker("", selection: Binding(get: { entity["sex"] ?? "" }, set: { v in model.updateEntity(entity.id) { $0["sex"] = v.isEmpty ? nil : v } })) {
                                            Text("Not set").tag(""); Text("Female").tag("F"); Text("Male").tag("M")
                                        }.labelsHidden().fixedSize()
                                    }
                                    HStack {
                                        Text("House").font(.caption).foregroundStyle(LW.text3).frame(width: 90, alignment: .leading)
                                        Picker("", selection: Binding(get: { entity["family"] ?? "" }, set: { v in model.updateEntity(entity.id) { $0["family"] = v.isEmpty ? nil : v } })) {
                                            Text("None").tag("")
                                            ForEach(model.world.entities.filter { $0.kind == "family" }.sorted { $0.name < $1.name }) { Text($0.name).tag($0.id) }
                                        }.labelsHidden().fixedSize()
                                    }
                                }
                                if entity.kind == "group" { dateField("Founded", "founded"); dateField("Ended", "ended") }
                                HStack {
                                    Text("Aliases").font(.caption).foregroundStyle(LW.text3).frame(width: 90, alignment: .leading)
                                    TextField("Torvak, the Northman", text: Binding(get: { entity.aliases.joined(separator: ", ") },
                                        set: { v in model.updateEntity(entity.id) { $0.setList("aliases", v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }) } }))
                                }
                                HStack(alignment: .top) {
                                    Text("Note").font(.caption).foregroundStyle(LW.text3).frame(width: 90, alignment: .leading)
                                    TextField("", text: Binding(get: { entity["note"] ?? "" }, set: { v in model.updateEntity(entity.id) { $0["note"] = v.isEmpty ? nil : v } }), axis: .vertical).lineLimit(1...5)
                                }
                            }
                        }
                        if Cartography.placeKinds.contains(entity.kind) && entity.kind == "place" {
                            Card {
                                HStack {
                                    Text(Cartography.map(of: entity.id, in: model.world) != nil ? "\(entity.name) has a map of its own." : "Give \(entity.name) a map of its own in World setup › Cartographer.").font(.callout).foregroundStyle(LW.text2)
                                    Spacer()
                                    Button("Open Map") { model.cartographerFocus = entity.id; model.section = .cartographer }.controlSize(.small)
                                }
                            }
                        }
                        if Geography.kinds.contains(entity.kind) {
                            Card {
                                HStack {
                                    Text("Type, terrain, borders, rulers and relations are in World setup › Geography.").font(.callout).foregroundStyle(LW.text2)
                                    Spacer()
                                    Button("Open in Geography") { model.geographyFocus = entity.id; model.section = .geography }.controlSize(.small)
                                }
                            }
                        }
                        if entity.kind == "person" {
                            Card {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("Family and Bonds").font(.headline)
                                        Spacer()
                                        Button("Show in Families") { model.familiesFocus = entity.id; model.section = .families }.controlSize(.small)
                                    }
                                    Text("Parents, spouses and children here are the tree in Families: change either, both follow. Bonds outside blood have dates.")
                                        .font(.caption).foregroundStyle(LW.text3).fixedSize(horizontal: false, vertical: true)
                                    FamilyCard(id: entity.id, open: { model.show(entity: $0) })
                                }
                            }
                        }
                        CustomFieldsCard(entity: entity)
                        factsCard
                    }
                    VStack(spacing: 12) {
                        EntryCard(entity: entity, day: model.worldDay)
                        mentionsCard
                        BacklinksCard(entity: entity)
                        EntryHistoryCard(entity: entity)
                    }.frame(width: 300)
                }
            }.padding(16)
        }
    }

    func dateField(_ label: String, _ key: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(LW.text3).frame(width: 90, alignment: .leading)
            TextField("e.g. 3 \(model.calendar.months.first ?? "") 584", text: Binding(get: { entity[key] ?? "" }, set: { v in model.updateEntity(entity.id) { $0[key] = v.isEmpty ? nil : v } }))
        }
    }

    var factsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Facts in time").font(.headline)
                Text("A fact holds from a date until a date. The card on the right shows what is true on the world date.").font(.caption).foregroundStyle(LW.text3)
                let facts = model.world.allFacts(for: entity.id).sorted { (model.calendar.day($0["from"]) ?? Int.min) < (model.calendar.day($1["from"]) ?? Int.min) }
                ForEach(facts) { f in
                    let valid = model.world.facts(for: entity.id, on: model.worldDay).contains { $0.id == f.id }
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(f["attribute"] ?? ""): \(model.entity(f["value"])?.name ?? f["value"] ?? "")").font(.callout.weight(valid ? .semibold : .regular))
                            Text("\(f["from"] ?? "always") → \(f["until"] ?? "now")\(f["source"].map { " · \($0)" } ?? "")").font(.caption2).foregroundStyle(LW.text3)
                        }
                        Spacer()
                        Menu {
                            Button("Canon") { model.setFactStatus(f.id, "canon") }
                            Button("Draft") { model.setFactStatus(f.id, "draft") }
                            Button("To Decide") { model.setFactStatus(f.id, "decide") }
                            Divider()
                            Button("Delete Fact", role: .destructive) { model.removeFact(f.id) }
                        } label: { StatusPill(status: f.status) }.menuStyle(.borderlessButton).fixedSize()
                    }
                    .padding(8)
                    .background(valid ? LW.accentBg.opacity(0.5) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .opacity(valid ? 1 : 0.8)
                }
                Divider()
                Text("Add a fact").font(.caption.weight(.semibold)).foregroundStyle(LW.text2)
                HStack {
                    TextField("attribute (eyes, ruledBy…)", text: $newAttr)
                    TextField("value", text: $newValue)
                }
                HStack {
                    TextField("from (date)", text: $newFrom)
                    TextField("until (date)", text: $newUntil)
                    Picker("", selection: $newStatus) { Text("Canon").tag("canon"); Text("Draft").tag("draft") }.labelsHidden().frame(width: 90)
                    Button("Add") {
                        let v = model.world.entities.first { $0.name == newValue }?.id ?? newValue
                        model.addFact(entity: entity.id, attribute: newAttr, value: v, from: newFrom, until: newUntil, status: newStatus, source: "Added by hand")
                        newAttr = ""; newValue = ""; newFrom = ""; newUntil = ""
                    }.disabled(newAttr.isEmpty || newValue.isEmpty)
                }
            }
        }
    }

    var mentionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text("In the manuscript").font(.headline)
                let scenes = model.scenesMentioning(entity.id)
                if scenes.isEmpty { Text("Not mentioned yet.").font(.caption).foregroundStyle(LW.text3) }
                ForEach(scenes) { sc in
                    Button {
                        model.section = .manuscript; model.select(scene: sc.id); model.inspectedEntityID = entity.id
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(sc.title).font(.callout)
                            Text("\(model.bookTitle(sc.book)), ch. \(sc.chapter) · \(sc.date ?? "")").font(.caption2).foregroundStyle(LW.text3)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

/// Small capsule button that stays readable on the hero card in light and dark.
struct OnHeroButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(LW.onHero)
            .background(LW.onHero.opacity(configuration.isPressed ? 0.22 : 0.1), in: Capsule())
            .overlay(Capsule().stroke(LW.onHero.opacity(0.25)))
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
