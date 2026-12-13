import SwiftUI
import AppKit
import LorewrightCore

/// The tabs of the Manuscript inspector.
enum InspectorTab: String, CaseIterable, Identifiable {
    case scene = "Scene", guardian = "Guardian", ai = "AI Helper"
    var id: String { rawValue }
}

/// The Workshop frame: a deep teal section bar, the section's own area, and the world date in the toolbar.
struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State private var columns: NavigationSplitViewVisibility = .all
    /// True while the section bar is hidden because the window is narrow, so a wider window brings it back.
    @State private var autoHidden = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: Workbench.sectionBarWidth, max: 260)
        } detail: {
            ZStack {
                LW.side.ignoresSafeArea()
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
                    Text(model.section.rawValue).font(LW.serif(20, .bold)).foregroundStyle(LW.text).fixedSize().padding(.leading, 6).frame(height: 40)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem { Spacer() }
                ToolbarItem(placement: .primaryAction) { WorldDateBar() }
            }
            // the window keeps the world's name (Window menu, Mission Control); the toolbar shows the section only
            .modifier(NoToolbarTitle())
        }
        .navigationTitle(model.world.name)
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.size.width, initial: true) { _, w in fit(w) }
        })
        // View › Go to Section Bar brings a hidden bar back before it takes the focus
        .onChange(of: model.sectionBarFocusRequest) { _, _ in if columns == .detailOnly { columns = .all } }
        .onChange(of: columns, initial: true) { _, c in model.sectionBarOnScreen = c != .detailOnly }
    }

    /// A narrow window gives up the section bar first; the text and its panels keep their room.
    func fit(_ width: CGFloat) {
        if Workbench.hidesSectionBar(window: width) {
            // a bar the writer already hid stays hidden when the window grows again
            if !autoHidden, columns != .detailOnly { autoHidden = true; columns = .detailOnly }
        } else if autoHidden {
            autoHidden = false; columns = .all
        }
    }
}

private struct NoToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// The section bar. Its rows come from `SectionBar` in the core, and it behaves as a system list does: it is one
/// stop for the Tab key, Up and Down move through the rows on screen and open the section they land on, Home and End
/// go to the ends, and the row with the keyboard focus wears a ring. It takes keys only while it has the focus, so
/// arrows in the text stay in the text.
struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var updater = Updater.shared
    @FocusState private var focused: Bool

    /// The rows on screen, top to bottom: what the arrows walk.
    var rows: [Section] {
        SectionBar.visible { name in Section(rawValue: name).map(model.isVisible) ?? false }.compactMap(Section.init(rawValue:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorldsSection()
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(SectionBar.groups, id: \.title) { g in
                                let shown = g.sections.compactMap(Section.init(rawValue:)).filter(model.isVisible)
                                if !shown.isEmpty {
                                    Text(g.title.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.onNav2)
                                        .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 5)
                                        .accessibilityAddTraits(.isHeader)
                                    ForEach(shown) { s in row(s).id(s) }
                                }
                            }
                        }
                        .padding(.horizontal, 10).padding(.bottom, 8)
                    }
                    Label(model.leavesMacLine, systemImage: "internaldrive")
                        .font(.caption.weight(.semibold)).foregroundStyle(LW.onNav2).lineLimit(2)
                        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 4)
                        .help(model.lastSaved.map { "Saved on this Mac, \($0.formatted(date: .omitted, time: .shortened))" } ?? "Saved on this Mac")
                    HStack(spacing: 4) {
                        row(.settings)
                        AppearanceToggle().buttonStyle(.plain).foregroundStyle(LW.onNav).padding(.trailing, 10)
                    }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                }
                .contentShape(Rectangle())
                .focusable(interactions: .edit)
                .focused($focused)
                .focusEffectDisabled()
                .onMoveCommand { d in
                    switch d {
                    case .up: step(-1)
                    case .down: step(1)
                    default: break
                    }
                }
                // Tab and Shift-Tab leave the bar for the section; without this the keyboard has no way out of it
                .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { _ in focused = false; model.contentFocusRequest += 1; return .handled }
                .onKeyPress(.home) { step(-rows.count); return .handled }
                .onKeyPress(.end) { step(rows.count); return .handled }
                .onChange(of: model.section) { _, s in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(s) } }
                .onChange(of: focused) { _, f in model.sectionBarFocused = f; if f { proxy.scrollTo(model.section) } }
                .onChange(of: model.sectionBarFocusRequest) { _, _ in focused = true }
                .onChange(of: model.contentFocusRequest) { _, _ in focused = false }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Sections")
            }
        }
        .background(LW.nav)
    }

    func step(_ by: Int) {
        if let name = SectionBar.step(from: model.section.rawValue, by: by, visible: rows.map(\.rawValue)), let s = Section(rawValue: name) { model.section = s }
    }

    /// Work waiting for the author (shown as a number) and how much the section holds (read out and shown on hover).
    func info(_ s: Section) -> (badge: Int, count: Int?, what: String) {
        switch s {
        case .tasks: return (model.openTasks.filter { TaskGroup.of($0) == .overdue || TaskGroup.of($0) == .today }.count, nil, "due today or overdue")
        case .guardian: return (model.openIssues.count, nil, "findings to look at")
        case .inbox: return (model.openProposals.count, nil, "proposals waiting")
        case .manuscript: return (0, model.scenes.count, "scenes")
        case .geography: return (0, model.world.entities.filter { Geography.kinds.contains($0.kind) }.count, "continents, seas and states")
        case .history: return (0, model.world.events.filter { $0["change"] != nil }.count, "changes")
        case .cartographer: return (0, model.world.maps.filter { $0.place != nil }.count, "maps of places")
        case .codex: return (0, model.world.entities.count, "entries")
        case .timeline: return (0, model.world.events.count, "events")
        case .atlas: return (0, model.world.maps.count, "maps")
        case .families: return (0, model.world.entities.filter { $0.kind == "family" }.count, "families")
        case .factions: return (0, model.world.relations.filter { RelationKind(rawValue: $0["kind"] ?? "")?.diplomatic == true }.count, "relations")
        default: return (0, nil, "")
        }
    }

    func row(_ s: Section) -> some View {
        let on = model.section == s
        let i = info(s)
        var detail = i.badge > 0 ? "\(i.badge) \(i.what)" : (i.count.map { "\($0) \(i.what)" } ?? "")
        let update = s == .settings && updater.release != nil
        if update { detail = "Update available" }
        // a button, so one click selects; the bar itself is the only stop for Tab and the arrows
        return Button { model.section = s; focused = true } label: { HStack(spacing: 10) {
            Image(systemName: s.symbol).frame(width: 20)
            Text(s.rawValue).lineLimit(1)
            Spacer(minLength: 4)
            if i.badge > 0 { Text("\(i.badge)").monospacedDigit().fontWeight(.semibold) }
            if update {
                Text("Update").font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(LW.lamp)).foregroundStyle(LW.onLamp)
            }
        }
        .font(.system(size: 14, weight: on ? .semibold : .regular))
        .foregroundStyle(LW.onNav)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? LW.navSel : .clear))
        // the keyboard focus: a ring in the bar's text colour round the row the arrows are on
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LW.onNav, lineWidth: 2).opacity(on && focused ? 1 : 0))
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(detail.isEmpty ? s.rawValue : "\(s.rawValue): \(detail)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.rawValue)
        .accessibilityValue(detail)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.section = s; focused = true }
    }
}

/// One world date for the whole app (MVP B9). Brass: world time is the accent's only meaning.
/// The date is a button that opens the slider; the lock pins the date or lets it follow the scene.
struct WorldDateBar: View {
    @EnvironmentObject var model: AppModel
    @State private var showSlider = false

    var body: some View {
        let r = model.dateRange
        let cal = model.calendar
        let widestDates = cal.months.indices.map { m in
            cal.format(cal.yearStart(cal.year(r.upperBound)) + cal.monthStart(m + 1, year: cal.year(r.upperBound)) - 1, era: true)
        }
        let date = cal.format(model.worldDay, era: true)
        HStack(spacing: 8) {
            Image(systemName: "clock").foregroundStyle(LW.text2).accessibilityHidden(true)
            Text("World date").font(.callout).foregroundStyle(LW.text2)
            Button { showSlider.toggle() } label: {
                HStack(spacing: 6) {
                    // As wide as the longest date this world can show, so a new date never shifts the bar.
                    ZStack {
                        ForEach(widestDates, id: \.self) { Text($0).hidden() }
                        Text(date)
                    }
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                }
                .font(.system(size: 13, weight: .bold)).monospacedDigit()
                .padding(.horizontal, 12).padding(.vertical, 5)
                .foregroundStyle(LW.onLamp).background(LW.lamp, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Change the world date")
            .accessibilityLabel("World date")
            .accessibilityValue(date)
            .onChange(of: showSlider) { _, open in model.worldDateOpen = open }
            .popover(isPresented: $showSlider, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(date).font(LW.serif(18, .bold)).foregroundStyle(LW.text)
                    Slider(value: Binding(get: { Double(model.worldDay) },
                                          set: { model.worldDay = Int($0); model.pinned = true }),
                           in: Double(r.lowerBound)...Double(max(r.upperBound, r.lowerBound + 1)))
                        .tint(LW.lamp)
                        .accessibilityLabel("World date")
                        .accessibilityValue(date)
                    HStack {
                        Text(cal.format(r.lowerBound, era: true)); Spacer(); Text(cal.format(r.upperBound, era: true))
                    }.font(.caption).foregroundStyle(LW.text2)
                    Text(model.pinned ? "Pinned. Every section shows the world on this date." : "Follows the scene you are writing. Moving the slider pins it.")
                        .font(.caption).foregroundStyle(LW.text2)
                }
                .padding(16).frame(width: 360)
            }
            Button { model.pinned.toggle(); if !model.pinned, let d = model.calendar.day(model.selectedScene?.date) { model.worldDay = d } } label: {
                Image(systemName: model.pinned ? "lock.fill" : "lock.open").frame(width: 18)
            }
            .help(model.pinned ? "World date is pinned. Click to follow the scene you are writing." : "World date follows the scene you are writing. Click to pin it.")
            .accessibilityLabel(model.pinned ? "Unpin world date" : "Pin world date")
            Button { model.inspectorShown.toggle() } label: { Image(systemName: "sidebar.right").frame(width: 18) }
                .disabled(model.section != .manuscript && model.section != .timeline)
                .help(model.inspectorShown ? "Hide the inspector (⌥⌘I)" : "Show the inspector (⌥⌘I)")
                .accessibilityLabel(model.inspectorShown ? "Hide inspector" : "Show inspector")
        }
    }
}

// MARK: - Manuscript

struct ManuscriptView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("manuscriptMode") private var mode = ManuscriptMode.write.rawValue
    @State private var showComments = false

    var body: some View {
        GeometryReader { geo in
            let m = ManuscriptMode(rawValue: mode) ?? .write
            let fit = Workbench.manuscript(content: geo.size.width, wantsInspector: model.inspectorShown)
            let inspector = m == .write && fit.inspector && model.selectedScene != nil
            VStack(spacing: 0) {
                bar(m, binder: fit.binder, inspector: inspector)
                switch m {
                case .write: writer(binder: fit.binder, inspector: inspector)
                case .board: CorkBoard().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(12)
                case .outline: OutlineView().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(12)
                }
            }
            .onChange(of: inspector, initial: true) { _, on in model.inspectorOnScreen = on }
        }
        .onChange(of: model.commentFocus) { _, f in if f != nil { showComments = true } }
        .onAppear { if model.commentFocus != nil { showComments = true } }
        .onDisappear { model.inspectorOnScreen = false }
    }

    var books: [Int] { Array(Set(model.scenes.map(\.book))).sorted() }

    func bar(_ m: ManuscriptMode, binder: Bool, inspector: Bool) -> some View {
        HStack(spacing: 12) {
            if m == .write, let sc = model.selectedScene {
                HStack(spacing: 4) {
                    Menu {
                        ForEach(books, id: \.self) { b in
                            Button(model.bookTitle(b)) { if let first = model.sortedScenes.first(where: { $0.book == b }) { model.select(scene: first.id) } }
                        }
                    } label: { Text(model.bookTitle(sc.book)).foregroundStyle(LW.text).lineLimit(1) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help("Show the scenes of another book")
                        .accessibilityLabel("Book")
                        .accessibilityValue(model.bookTitle(sc.book))
                    Spacer(minLength: 4)
                    Button { model.addScene() } label: { Image(systemName: "plus") }.buttonStyle(.borderless)
                        .help("New Scene (⌘N)").accessibilityLabel("New Scene")
                }
                .padding(.leading, 12).padding(.trailing, 6)
                .frame(width: binder ? 250 : nil)
            }
            ManuscriptModeBar(mode: $mode)
            Spacer(minLength: 8)
            if m == .write {
                if let sc = model.selectedScene {
                    let n = model.comments(of: sc.id).count
                    Button { showComments.toggle() } label: { Label(n > 0 ? "Comments \(n)" : "Comments", systemImage: "bubble.left") }
                        .buttonStyle(.borderless)
                        .help("Comments on this scene. Select words and press ⌥⌘M to add one.")
                        .popover(isPresented: $showComments, arrowEdge: .bottom) {
                            ScrollView { CommentsCard(scene: sc).environmentObject(model) }.frame(width: 340).frame(maxHeight: 460)
                        }
                    Menu {
                        Button("Take Scene Snapshot") { model.takeSnapshot() }
                        Button("Add Task for This Scene…") { model.task(forScene: sc.id) }
                        Button("Split Scene at Cursor") { model.splitSelectedScene() }
                        Divider()
                        Toggle("Typewriter Mode", isOn: Binding(get: { UserDefaults.standard.bool(forKey: "typewriter") }, set: { UserDefaults.standard.set($0, forKey: "typewriter"); model.objectWillChange.send() }))
                        Button("Export Book…") { model.bookExport = "pdf" }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("More for this scene").accessibilityLabel("More for this scene")
                }
                if inspector {
                    Picker("Inspector", selection: $model.inspectorTab) {
                        ForEach(InspectorTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                    .help("What the inspector shows: the scene's details, the Guardian's findings, or the AI Helper.")
                }
            } else {
                Text("\(model.scenes.count) scenes · \(model.totalWords) words").font(.caption).foregroundStyle(LW.text3)
                Button("Export Book…") { model.bookExport = "pdf" }.controlSize(.small).disabled(model.scenes.isEmpty)
            }
        }
        .padding(.horizontal, 12).padding(.top, 10)
    }

    func writer(binder: Bool, inspector: Bool) -> some View {
        HStack(spacing: 12) {
            if binder { Binder().frame(width: 250) }
            if let sc = model.selectedScene {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(([sc.part.map { model.partTitle(book: sc.book, part: $0) }, "Chapter \(sc.chapter)"].compactMap { $0 }).joined(separator: " · ").uppercased())
                            .font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text2)
                        TextField("Scene title", text: Binding(get: { sc.title }, set: { model.updateMeta("title", $0, scene: sc.id) }))
                            .textFieldStyle(.plain).font(LW.serif(30, .bold)).foregroundStyle(LW.text)
                        HStack(spacing: 14) {
                            Text((sc["status"] ?? "draft").capitalizedFirst).foregroundStyle(LW.text)
                            // without the inspector the scene's date, place and point of view stay in sight here
                            if !inspector {
                                if let d = sc.date { Label(d, systemImage: "calendar").foregroundStyle(LW.text2) }
                                if let p = sc.place { Label(model.name(p), systemImage: "mappin").foregroundStyle(LW.text2) }
                                if let v = sc.pov { Label("POV \(model.name(v))", systemImage: "eye").foregroundStyle(LW.text2) }
                            }
                            Spacer()
                            if let g = sc["goal"].flatMap(Int.init), g > 0 {
                                Text("\(sc.wordCount.formatted()) / \(g.formatted()) words").monospacedDigit().foregroundStyle(LW.text)
                                    .help(sc.wordCount >= g ? "Goal reached" : "\((g - sc.wordCount).formatted()) words to go")
                            } else { Text("\(sc.wordCount.formatted()) words").monospacedDigit().foregroundStyle(LW.text) }
                        }.font(.callout).lineLimit(1)
                        Rectangle().fill(LW.line).frame(height: 1).padding(.top, 4)
                    }.padding(.horizontal, 44).padding(.top, 26)
                    SceneEditor(model: model, sceneID: sc.id)
                }
                .background(LW.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                if inspector { SceneInspector(scene: sc).frame(width: 300) }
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

/// The scenes of one book by chapter. The book is the one of the scene being written; the menu above the list changes it.
struct Binder: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let b = model.selectedScene?.book ?? model.sortedScenes.first?.book ?? 1
        let inBook = model.sortedScenes.filter { $0.book == b }
        let byCh = Dictionary(grouping: inBook, by: \.chapter)
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
            List(selection: Binding(get: { model.selectedSceneID }, set: { if let id = $0 { model.select(scene: id) } })) {
                ForEach(byCh.keys.sorted(), id: \.self) { c in
                    if let p = model.partStarting(book: b, chapter: c) { PartHeader(book: b, part: p) }
                    Text("CHAPTER \(c)").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text2).padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(model.chapterIDs(book: b, chapter: c).compactMap { id in byCh[c]!.first { $0.id == id } }) { sc in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sc.title).fontWeight(.semibold).lineLimit(1)
                            Text([sc.date, "\(sc.wordCount) words"].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(LW.text2).lineLimit(1)
                        }
                        .padding(.vertical, 3)
                        .tag(sc.id)
                        .id(sc.id)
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
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            .accessibilityLabel("Scenes of \(model.bookTitle(b))")
            // the scene being written stays in sight: opening the section or picking a scene elsewhere scrolls the list to it
            .onAppear { if let id = model.selectedSceneID { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } } }
            .onChange(of: model.selectedSceneID) { _, id in if let id { withAnimation { proxy.scrollTo(id) } } }
            }
            Rectangle().fill(LW.line).frame(height: 1).padding(.horizontal, 14)
            HStack {
                Menu {
                    Button("New Scene") { model.addScene() }
                    Button("New Chapter") { model.addChapter() }
                    Button("New Part") { model.addPart() }
                    Button("New Book") { model.addBook() }
                } label: { Label("Add", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Text("\(model.scenes.count) scenes").font(.callout).foregroundStyle(LW.text2)
                    .help(model.dailyGoal > 0 ? "\(model.totalWords.formatted()) words. Today \(model.wordsToday.formatted()) of \(model.dailyGoal.formatted())." :
                            "\(model.totalWords.formatted()) words, \(model.wordsToday.formatted()) written today. Set a daily goal in Settings.")
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }
        .background(LW.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// The right column of Manuscript. Scene edits the scene's details, Guardian shows what the rules found next to the
/// scene's date, place and cast, AI Helper asks a model. A Codex card opened from the text sits on top of any tab.
struct SceneInspector: View {
    @EnvironmentObject var model: AppModel
    let scene: Scene

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let id = model.inspectedEntityID, let e = model.entity(id) {
                        EntryCard(entity: e, day: model.calendar.day(scene.date) ?? model.worldDay, compact: true)
                            .overlay(alignment: .topTrailing) {
                                Button { model.inspectedEntityID = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(LW.onHero2) }
                                    .buttonStyle(.plain).padding(10).accessibilityLabel("Close the Codex card")
                            }
                            .id("entry")
                    }
                    switch model.inspectorTab {
                    case .scene:
                        sceneCard
                        stageCard
                        SnapshotsCard(scene: scene)
                    case .guardian:
                        GuardianPane(scene: scene)
                    case .ai:
                        Card { SceneContext(scene: scene) }
                        AIHelperCard()
                    }
                }
            }
            .onChange(of: model.focusedIssueID) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
            .onChange(of: model.inspectedEntityID) { _, id in if id != nil { withAnimation { proxy.scrollTo("entry", anchor: .top) } } }
        }
    }

    var sceneCard: some View {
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
    }

    var stageCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("On stage").font(.headline).foregroundStyle(LW.text)
                Text("Who is present in this scene. The Guardian checks them against the world date.").font(.caption).foregroundStyle(LW.text3)
                ForEach(scene.present, id: \.self) { p in
                    HStack {
                        Button(model.name(p)) { model.inspectedEntityID = p }.buttonStyle(.link)
                        Spacer()
                        Button { var a = scene.present; a.removeAll { $0 == p }; model.updateMeta("present", a.joined(separator: ", "), scene: scene.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                            .accessibilityLabel("Take \(model.name(p)) off stage")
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

/// When, where and through whose eyes a scene happens: what a finding is read against.
struct SceneContext: View {
    @EnvironmentObject var model: AppModel
    let scene: Scene

    var body: some View {
        VStack(spacing: 0) {
            line("World date", scene.date ?? "No date", entity: nil)
            Rectangle().fill(LW.line).frame(height: 1)
            line("Place", scene.place.map { model.name($0) } ?? "Not set", entity: scene.place)
            Rectangle().fill(LW.line).frame(height: 1)
            line("Point of view", scene.pov.map { model.name($0) } ?? "Not set", entity: scene.pov)
        }
    }

    func line(_ label: String, _ value: String, entity: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.callout).foregroundStyle(LW.text2)
            Spacer(minLength: 8)
            if let entity, model.entity(entity) != nil {
                Button(value) { model.inspectedEntityID = entity }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(LW.text)
                    .help("Show \(value) on this scene's date")
            } else {
                Text(value).fontWeight(.semibold).foregroundStyle(LW.text)
            }
        }
        .lineLimit(1).padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// The Guardian tab: the scene's date, place and point of view, the findings of this scene, and who is on stage.
/// A finding and its mark in the text's margin are one thing: the mark selects the finding, the finding shows its words.
struct GuardianPane: View {
    @EnvironmentObject var model: AppModel
    let scene: Scene
    @State private var showPurpose = false

    var body: some View {
        let all = model.issues(in: scene.id)
        let open = all.filter { !$0.onPurpose }, purpose = all.filter(\.onPurpose)
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SceneContext(scene: scene)
                if open.isEmpty {
                    Label(model.isVisible(.guardian) ? "Nothing in this scene contradicts the canon." : "The Guardian starts when the Codex has entries and the scene has text.", systemImage: "checkmark.shield")
                        .font(.callout).foregroundStyle(LW.text2)
                }
                ForEach(open) { i in finding(i) }
                if !purpose.isEmpty {
                    Button(showPurpose ? "Hide \(purpose.count) on purpose" : "Show \(purpose.count) on purpose") { showPurpose.toggle() }.buttonStyle(.link).font(.caption)
                    if showPurpose { ForEach(purpose) { i in finding(i) } }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("ON STAGE").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text2).padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    if scene.present.isEmpty {
                        Text("Nobody yet. Add the cast in the Scene tab.").font(.caption).foregroundStyle(LW.text2).padding(.vertical, 6)
                    }
                    ForEach(Array(scene.present.enumerated()), id: \.element) { n, p in
                        if n > 0 { Rectangle().fill(LW.line).frame(height: 1) }
                        Button { model.inspectedEntityID = p } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "person").frame(width: 18)
                                Text(model.name(p)).lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(LW.text).padding(.vertical, 9).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show \(model.name(p)) on this scene's date")
                    }
                }
            }
        }
    }

    func finding(_ i: Issue) -> some View {
        let on = model.focusedIssueID == i.id
        let mark = i.onPurpose ? LW.text2 : LW.danger
        return HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(mark).frame(width: 3)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: i.onPurpose ? "checkmark.shield" : "exclamationmark.shield").foregroundStyle(LW.text)
                    Text(i.rule == "ai" ? "AI Helper" : "Guardian").fontWeight(.semibold).foregroundStyle(LW.text)
                    if i.onPurpose { Text("on purpose").font(.caption).foregroundStyle(LW.text2) }
                    Spacer()
                    Menu {
                        Button("Show in the Text") { show(i) }
                        Button("Make a Task") { model.task(forIssue: i) }
                        if i.rule == "ai" { Button("Dismiss") { model.setAINote(i, status: "dismissed") } }
                        Divider()
                        Button("Open Guardian") { model.section = .guardian }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("More for this finding")
                }
                // a button, so a click, VoiceOver and the keyboard all get from the finding to its words in the text
                Button { show(i) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(i.ruleTitle).fontWeight(.semibold).foregroundStyle(mark)
                        Text(i.message).font(.callout).foregroundStyle(LW.text).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(i.ruleTitle). \(i.message)")
                .accessibilityHint("Shows the words in the text")
                .help("Show the words in the text")
                if model.entity(i.entity) != nil {
                    Button("Open \(model.name(i.entity))") { model.inspectedEntityID = i.entity }
                }
                Button(i.onPurpose ? "Not on Purpose" : "It Is on Purpose") { model.markOnPurpose(i, !i.onPurpose) }
                    .help("Keeps a deliberate contradiction (a lie, a forgery, a mistake of the character) out of the report.")
            }
            .padding(.leading, 12).padding(.vertical, 6).padding(.trailing, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? LW.accentBg : .clear))
        .contentShape(Rectangle())
        .onTapGesture { show(i) }
        .id(i.id)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(i.onPurpose ? "Finding, on purpose" : "Finding")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Selects the finding and shows its words in the text; its mark in the margin fills in.
    func show(_ i: Issue) {
        model.focusedIssueID = i.id
        if let r = i.range(in: scene.body) { model.editorScroll = r }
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
