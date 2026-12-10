import SwiftUI
import AppKit
import LorewrightCore

struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            ZStack {
                LW.canvas.ignoresSafeArea()
                switch model.section {
                case .dashboard: DashboardView()
                case .tasks: TasksView()
                case .search: SearchView()
                case .manuscript: ManuscriptView()
                case .codex: CodexView()
                case .timeline: TimelineView()
                case .atlas: AtlasView()
                case .families: FamiliesView()
                case .calendar: CalendarSetupView()
                case .geography: GeographyView()
                case .history: HistoryView()
                case .cartographer: CartographerView()
                case .globe: GlobeView()
                case .factions: FactionsView()
                case .guardian: GuardianView()
                case .inbox: InboxView()
                case .settings: SettingsPage()
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Text(model.section.rawValue).font(LW.serif(17, .bold)).foregroundStyle(LW.text)
                }
                ToolbarItem(placement: .primaryAction) { WorldDateBar() }
            }
        }
        .navigationTitle(model.world.name)
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                AppIcon().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.world.name).font(LW.serif(15, .bold)).foregroundStyle(LW.text).lineLimit(1)
                    Text(model.selectedScene.map { model.bookTitle($0.book) } ?? "No scenes yet").font(.caption).foregroundStyle(LW.text2).lineLimit(1)
                }
            }.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 12)

            WorldsSection()

            List(selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
                SwiftUI.Section("Write") {
                    row(.dashboard, badge: nil)
                    row(.tasks, badge: model.openTasks.filter { TaskGroup.of($0) == .overdue || TaskGroup.of($0) == .today }.count, lamp: model.openTasks.contains { TaskGroup.of($0) == .overdue })
                    if model.isVisible(.manuscript) { row(.manuscript, badge: model.scenes.count) }
                    if model.isVisible(.search) { row(.search, badge: nil) }
                }
                SwiftUI.Section("World setup") {
                    row(.calendar, badge: nil)
                    row(.geography, badge: model.world.entities.filter { Geography.kinds.contains($0.kind) }.count)
                    row(.history, badge: model.world.events.filter { $0["change"] != nil }.count)
                    row(.cartographer, badge: model.world.maps.filter { $0.place != nil }.count)
                    row(.globe, badge: nil)
                }
                SwiftUI.Section("World") {
                    if model.isVisible(.codex) { row(.codex, badge: model.world.entities.count) }
                    if model.isVisible(.timeline) { row(.timeline, badge: model.world.events.count) }
                    if model.isVisible(.atlas) { row(.atlas, badge: model.world.maps.count) }
                    if model.isVisible(.families) { row(.families, badge: model.world.entities.filter { $0.kind == "family" }.count) }
                    if model.isVisible(.factions) { row(.factions, badge: model.world.relations.filter { RelationKind(rawValue: $0["kind"] ?? "")?.diplomatic == true }.count) }
                }
                if model.isVisible(.guardian) || model.isVisible(.inbox) { SwiftUI.Section("Check") {
                    if model.isVisible(.guardian) { row(.guardian, badge: model.openIssues.count, lamp: !model.openIssues.isEmpty) }
                    if model.isVisible(.inbox) { row(.inbox, badge: model.openProposals.count, lamp: !model.openProposals.isEmpty) }
                } }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.lastSaved.map { "Saved on this Mac, \($0.formatted(date: .omitted, time: .shortened))" } ?? "Saved on this Mac").font(.caption)
                Text(model.leavesMacLine)
                    .font(.caption.weight(.semibold)).foregroundStyle(LW.accent)
            }
            .foregroundStyle(LW.text2)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(LW.card, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 10).padding(.top, 10)

            SettingsRow().padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 10)
        }
        .background(LW.side)
    }

    func row(_ s: Section, badge: Int?, lamp: Bool = false) -> some View {
        Label(s.rawValue, systemImage: s.symbol)
            .badge(badge ?? 0)
            .tag(s)
    }
}

/// One world date for the whole app (MVP B9). Brass: world time is the accent's only meaning.
struct WorldDateBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let r = model.dateRange
        let cal = model.calendar
        let widestDates = cal.months.indices.map { m in
            cal.format(cal.yearStart(cal.year(r.upperBound)) + cal.monthStart(m + 1, year: cal.year(r.upperBound)) - 1, era: true)
        }
        HStack(spacing: 8) {
            Image(systemName: "clock").foregroundStyle(LW.text2)
            Text("World date").font(.caption).foregroundStyle(LW.text2)
            Slider(value: Binding(get: { Double(model.worldDay) },
                                  set: { model.worldDay = Int($0); model.pinned = true }),
                   in: Double(r.lowerBound)...Double(max(r.upperBound, r.lowerBound + 1)))
                .tint(LW.lamp).frame(width: 180)
            // As wide as the longest date this world can show, so moving the slider never shifts the bar.
            ZStack {
                ForEach(widestDates, id: \.self) { Text($0).hidden() }
                Text(model.calendar.format(model.worldDay, era: true))
            }
                .font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit()
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(LW.onLamp).background(LW.lamp, in: Capsule())
            Button { model.pinned.toggle(); if !model.pinned, let d = model.calendar.day(model.selectedScene?.date) { model.worldDay = d } } label: {
                Image(systemName: model.pinned ? "lock.fill" : "lock.open").frame(width: 18)
            }
            .help(model.pinned ? "World date is pinned. Click to follow the scene you are writing." : "World date follows the scene you are writing. Click to pin it.")
            AppearanceToggle()
        }
    }
}

// MARK: - Manuscript

struct ManuscriptView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("manuscriptMode") private var mode = ManuscriptMode.write.rawValue

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ManuscriptModeBar(mode: $mode)
                Spacer()
                if mode != ManuscriptMode.write.rawValue {
                    Text("\(model.scenes.count) scenes · \(model.totalWords) words").font(.caption).foregroundStyle(LW.text3)
                    Button("Export Book…") { model.bookExport = "pdf" }.controlSize(.small).disabled(model.scenes.isEmpty)
                }
            }
            .padding(.horizontal, 16).padding(.top, 10)
            switch ManuscriptMode(rawValue: mode) ?? .write {
            case .write: writer
            case .board: CorkBoard().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(12)
            case .outline: OutlineView().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(12)
            }
        }
    }

    var writer: some View {
        HStack(spacing: 12) {
            Binder().frame(width: 250)
            if let sc = model.selectedScene {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(model.bookTitle(sc.book))\(sc.part.map { " · " + model.partTitle(book: sc.book, part: $0) } ?? "") · Chapter \(sc.chapter)").font(.caption).foregroundStyle(LW.text3)
                        TextField("Scene title", text: Binding(get: { sc.title }, set: { model.updateMeta("title", $0, scene: sc.id) }))
                            .textFieldStyle(.plain).font(LW.serif(24, .bold)).foregroundStyle(LW.text)
                        HStack(spacing: 14) {
                            if let d = sc.date { Label(d, systemImage: "calendar").foregroundStyle(LW.text2) }
                            if let p = sc.place { Label(model.name(p), systemImage: "mappin").foregroundStyle(LW.text2) }
                            if let v = sc.pov { Label("POV \(model.name(v))", systemImage: "eye").foregroundStyle(LW.text2) }
                            Spacer()
                            if let g = sc["goal"].flatMap(Int.init), g > 0 { GoalBar(value: sc.wordCount, goal: g, label: "").foregroundStyle(LW.text3) }
                            else { Text("\(sc.wordCount) words").foregroundStyle(LW.text3) }
                        }.font(.caption).lineLimit(1).fixedSize(horizontal: false, vertical: true)
                    }.padding(.horizontal, 40).padding(.top, 22).padding(.bottom, 6)
                    SceneEditor(model: model, sceneID: sc.id)
                }
                .background(LW.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                SceneInspector(scene: sc).frame(width: 300)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "text.book.closed").font(.system(size: 34)).foregroundStyle(LW.accent)
                    Text("Write your first scene").font(LW.serif(22, .bold))
                    Text("Names you write become Draft suggestions for the Codex. Nothing is added until you say so.").foregroundStyle(LW.text2)
                    Button("New Scene") { model.addScene() }.buttonStyle(.borderedProminent).tint(LW.accent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(LW.card, in: RoundedRectangle(cornerRadius: 20))
            }
        }.padding(12)
    }
}

struct Binder: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let byBook = Dictionary(grouping: model.sortedScenes, by: \.book)
        VStack(spacing: 0) {
            List(selection: Binding(get: { model.selectedSceneID }, set: { if let id = $0 { model.select(scene: id) } })) {
                ForEach(byBook.keys.sorted(), id: \.self) { b in
                    SwiftUI.Section(model.bookTitle(b)) {
                        let byCh = Dictionary(grouping: byBook[b]!, by: \.chapter)
                        ForEach(byCh.keys.sorted(), id: \.self) { c in
                            if let p = model.partStarting(book: b, chapter: c) { PartHeader(book: b, part: p) }
                            Text("Chapter \(c)").font(.system(size: 11, weight: .semibold)).foregroundStyle(LW.text3).padding(.top, 4)
                                ForEach(model.chapterIDs(book: b, chapter: c).compactMap { id in byCh[c]!.first { $0.id == id } }) { sc in
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(sc.title).lineLimit(1)
                                        Text([sc.date, "\(sc.wordCount) words"].compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(LW.text3)
                                    }
                                    .tag(sc.id)
                                    .contextMenu {
                                        Button("New Scene After") { model.select(scene: sc.id); model.addScene() }
                                        Button("Add Task for This Scene…") { model.task(forScene: sc.id) }
                                        Divider()
                                        Button("Move Up") { model.move(scene: sc.id, by: -1) }
                                        Button("Move Down") { model.move(scene: sc.id, by: 1) }
                                        Button("Merge with Next Scene") { model.mergeWithNext(sc.id) }
                                        let parts = Array(Set(model.scenes.filter { $0.book == b }.compactMap(\.part))).sorted()
                                        if !parts.isEmpty {
                                            Menu("Move Chapter to Part") {
                                                ForEach(parts, id: \.self) { p in Button(model.partTitle(book: b, part: p)) { model.setPart(p, book: b, chapter: c) } }
                                            }
                                        }
                                        Divider()
                                        Button("Move to Trash", role: .destructive) { model.deleteScene(sc.id) }
                                    }
                                }
                                .onMove { from, to in model.moveScenes(book: b, chapter: c, from: from, to: to) }
                        }
                    }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            HStack {
                Menu {
                    Button("New Scene") { model.addScene() }
                    Button("New Chapter") { model.addChapter() }
                    Button("New Part") { model.addPart() }
                    Button("New Book") { model.addBook() }
                } label: { Label("Add", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer()
                if model.dailyGoal > 0 { GoalBar(value: model.wordsToday, goal: model.dailyGoal, label: "Today ").font(.caption).foregroundStyle(LW.text3) }
                else { Text("\(model.totalWords) words").font(.caption).foregroundStyle(LW.text3).help("\(model.wordsToday) written today. Set a daily goal in Settings.") }
            }.padding(10)
        }
        .background(LW.side, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SceneInspector: View {
    @EnvironmentObject var model: AppModel
    let scene: Scene

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let id = model.inspectedEntityID, let e = model.entity(id) {
                    EntryCard(entity: e, day: model.calendar.day(scene.date) ?? model.worldDay, compact: true)
                        .overlay(alignment: .topTrailing) {
                            Button { model.inspectedEntityID = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(LW.onHero2) }
                                .buttonStyle(.plain).padding(10)
                        }
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scene").font(.headline).foregroundStyle(LW.text)
                        field("World date") {
                            TextField("12 Bloodbloom 1009", text: Binding(get: { scene.date ?? "" }, set: { model.updateMeta("date", $0.isEmpty ? nil : $0, scene: scene.id) }))
                            if let d = scene.date, model.calendar.day(d) == nil {
                                Text("Write it as day, month, year: 14 \(model.calendar.months.first ?? "Month") 612").font(.caption2).foregroundStyle(LW.danger)
                            }
                        }
                        if let d = model.calendar.day(scene.date), let w = model.calendar.weekday(d), !model.calendar.isApproximate(scene.date) {
                            Text(w).font(.caption2).foregroundStyle(LW.text3).padding(.top, -6)
                        }
                        field("Word goal") {
                            TextField("none", value: Binding(get: { scene["goal"].flatMap(Int.init) }, set: { model.updateMeta("goal", ($0 ?? 0) > 0 ? String($0!) : nil, scene: scene.id) }), format: .number.grouping(.never))
                        }
                        field("Place") { entityPicker(kind: "place", key: "place") }
                        field("Point of view") { entityPicker(kind: "person", key: "pov") }
                        field("Status") {
                            Picker("", selection: Binding(get: { scene["status"] ?? "draft" }, set: { model.updateMeta("status", $0, scene: scene.id) })) {
                                Text("Draft").tag("draft"); Text("Revised").tag("revised"); Text("Final").tag("final")
                            }.labelsHidden().pickerStyle(.segmented)
                        }
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("On stage").font(.headline).foregroundStyle(LW.text)
                        Text("Who is present in this scene. The Guardian checks them against the world date.").font(.caption).foregroundStyle(LW.text3)
                        ForEach(scene.present, id: \.self) { p in
                            HStack {
                                Button(model.name(p)) { model.inspectedEntityID = p }.buttonStyle(.link)
                                Spacer()
                                Button { var a = scene.present; a.removeAll { $0 == p }; model.updateMeta("present", a.joined(separator: ", "), scene: scene.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                            }
                        }
                        let suggested = mentionedPeople.filter { !scene.present.contains($0) }
                        if !suggested.isEmpty {
                            Text("Mentioned in the text").font(.caption).foregroundStyle(LW.text3).padding(.top, 4)
                            FlowRow(items: suggested) { id in
                                Button { var a = scene.present; a.append(id); model.updateMeta("present", a.joined(separator: ", "), scene: scene.id) } label: {
                                    Label(model.name(id), systemImage: "plus").font(.caption)
                                }.buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                }
                CommentsCard(scene: scene)
                AIHelperCard()
                SnapshotsCard(scene: scene)
                let sceneIssues = model.issues.filter { $0.scene == scene.id && !$0.onPurpose }
                if !sceneIssues.isEmpty {
                    HeroCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Guardian: \(sceneIssues.count) in this scene", systemImage: "checkmark.shield").font(.headline)
                            ForEach(sceneIssues) { i in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(i.ruleTitle).font(.caption.weight(.semibold)).foregroundStyle(LW.lamp)
                                    Text(i.message).font(.caption).foregroundStyle(LW.onHero2)
                                }
                            }
                            Button("Open Guardian") { model.section = .guardian }.buttonStyle(OnHeroButton())
                        }
                    }
                }
            }
        }
    }

    var mentionedPeople: [String] {
        var seen: [String] = []
        for h in model.mentions.scan(scene.body) where model.entity(h.entity)?.kind == "person" && !seen.contains(h.entity) { seen.append(h.entity) }
        return seen
    }

    func field<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(LW.text3)
            c()
        }
    }

    func entityPicker(kind: String, key: String) -> some View {
        EntityChooser(kind: kind, selection: scene[key]) { model.updateMeta(key, $0, scene: scene.id) }
    }
}

/// Simple wrapping row of small views.
struct FlowRow<Item: Hashable, V: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> V
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { i in
                HStack(spacing: 6) {
                    content(items[i])
                    if i + 1 < items.count { content(items[i + 1]) }
                }
            }
        }
    }
}
