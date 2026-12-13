import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Timeline (MVP B8)

/// One selection for the whole section: the world date, the row of the list, the point on the chart and the details
/// beside the list always show the same thing. Picking any of them moves the others.
struct TimelineView: View {
    @EnvironmentObject var model: AppModel
    @State private var order = 0
    /// nil lists everything (scenes and events); a number lists the scenes of that book.
    @State private var bookFilter: Int?
    @State private var selection: String?
    @State private var wholeStory = false
    @State private var allPeople = false
    @State private var keys: Any?

    struct Item: Identifiable { let id: String; let day: Int; let title: String; let detail: String; let kind: String; let status: String; let sceneID: String?; let place: String?; let book: Int? }

    var items: [Item] {
        let c = model.calendar
        var out: [Item] = model.world.events.compactMap { e in
            c.day(e["date"]).map { Item(id: e.id, day: $0, title: e.name, detail: e["note"] ?? "", kind: "event", status: e.status, sceneID: nil, place: e["place"], book: nil) }
        }
        out += model.scenes.compactMap { s in
            c.day(s.date).map { Item(id: "scene-" + s.id, day: $0, title: s.title, detail: "\(model.bookTitle(s.book)), ch. \(s.chapter)", kind: "scene", status: s["status"] ?? "draft", sceneID: s.id, place: s.place, book: s.book) }
        }
        return out.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
    }

    var bookOrder: [Item] {
        let s = model.sortedScenes.map(\.id)
        return items.filter { $0.kind == "scene" }.sorted { s.firstIndex(of: $0.sceneID!)! < s.firstIndex(of: $1.sceneID!)! }
    }

    /// The rows on screen: world order or book order, everything or one book.
    var list: [Item] {
        let l = order == 0 ? items : bookOrder
        return bookFilter.map { b in l.filter { $0.book == b } } ?? l
    }

    var books: [Int] { Array(Set(model.scenes.map(\.book))).sorted() }

    /// Everyone who is on stage in some scene, or only the points of view.
    var lanes: [Record] {
        let ids = Set(allPeople ? model.scenes.flatMap { $0.present + [$0.pov].compactMap { $0 } } : model.scenes.compactMap(\.pov))
        return model.world.entities.filter { ids.contains($0.id) && $0.kind == "person" }
            .sorted { (model.calendar.day($0["born"]) ?? 0) < (model.calendar.day($1["born"]) ?? 0) }
    }
    var castCount: Int { Set(model.scenes.flatMap { $0.present + [$0.pov].compactMap { $0 } }).filter { model.entity($0)?.kind == "person" }.count }

    var body: some View {
        GeometryReader { geo in
            let rows = list
            let details = model.inspectorShown && geo.size.width >= Workbench.detailsMinContent
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(model.calendar.name).font(LW.serif(28, .bold)).foregroundStyle(LW.text).lineLimit(1)
                    Text("\(model.calendar.months.count) months" + (model.calendar.sameLengthMonths ? " of \(model.calendar.daysPerMonth) days" : ", \(model.calendar.daysPerYear) days a year") + (model.calendar.weekdays.isEmpty ? "" : ", \(model.calendar.weekdays.count)-day week")).font(.callout).foregroundStyle(LW.text2).lineLimit(1)
                    Spacer()
                    Picker("Order", selection: $order) { Text("World order").tag(0); Text("Book order").tag(1) }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                        .help("World order lists scenes and events by their date. Book order lists the scenes as the reader meets them.")
                }
                Card(padding: 14) {
                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(spacing: 14) {
                            Spacer()
                            Button(allPeople ? "Points of view only" : "Everyone on stage (\(castCount))") { allPeople.toggle() }
                                .help("The chart shows the points of view, or everyone who is on stage in some scene.")
                            Button(wholeStory ? "Around the world date" : "Whole story") { wholeStory.toggle() }
                                .help("The chart shows the months around the world date, or every scene of the story.")
                        }.buttonStyle(.plain).font(.callout.weight(.semibold)).foregroundStyle(LW.accent)
                        // a large cast is taller than the window: the lanes scroll and leave room for the list
                        let h = CGFloat(lanes.count) * 30 + 34
                        ScrollView { lanesChart.frame(height: h) }.frame(height: min(h, 250))
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    listCard(rows)
                    if details { detailsCard(rows.first { $0.id == selection }).frame(width: min(400, geo.size.width * 0.36)) }
                }
            }
            .padding(.horizontal, 26).padding(.vertical, 18)
        }
        .onAppear {
            let args = CommandLine.arguments   // test hook: --timeline-book <n> lists one book
            if let i = args.firstIndex(of: "--timeline-book"), i + 1 < args.count, let b = Int(args[i + 1]), bookFilter == nil, selection == nil { bookFilter = b }
            if selection == nil { follow() }
        }
        .onChange(of: model.worldDay) { _, d in if list.first(where: { $0.id == selection })?.day != d { follow() } }
        .onChange(of: order) { _, _ in if !list.contains(where: { $0.id == selection }) { follow() } }
        .onChange(of: bookFilter) { _, _ in if !list.contains(where: { $0.id == selection }) { follow() } }
    }

    /// Selects the row that stands for the world date: the scene being written when it is on that date, else the nearest row.
    func follow() {
        let l = list
        let prefer = l.firstIndex { $0.sceneID != nil && $0.sceneID == model.selectedSceneID }
        selection = Workbench.nearest(days: l.map(\.day), to: model.worldDay, prefer: prefer).map { l[$0].id }
    }

    /// A row or a point was chosen: the world date goes there and stays (the lock in the toolbar lets it follow the scene again).
    func pick(_ it: Item) {
        if !list.contains(where: { $0.id == it.id }) { bookFilter = nil }
        selection = it.id
        if model.worldDay != it.day { model.worldDay = it.day }
        model.pinned = true
        // a click in the list or the chart takes the arrow keys from the section bar
        if model.sectionBarFocused { model.contentFocusRequest += 1 }
    }

    func open(_ it: Item) {
        if let s = it.sceneID { model.section = .manuscript; model.select(scene: s) }
    }

    func step(_ by: Int) {
        let l = list
        guard !l.isEmpty else { return }
        let i = l.firstIndex { $0.id == selection } ?? 0
        pick(l[min(max(i + by, 0), l.count - 1)])
    }

    // MARK: list

    func listCard(_ rows: [Item]) -> some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("WORLD DATE").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text)
                    Text("\(rows.count) \(bookFilter == nil && order == 0 ? "scenes and events" : "scenes")").font(.caption).foregroundStyle(LW.text2)
                    Spacer()
                    Menu {
                        Button("Everything") { bookFilter = nil }
                        Divider()
                        ForEach(books, id: \.self) { b in Button(model.bookTitle(b)) { bookFilter = b } }
                    } label: { Text(bookFilter.map(model.bookTitle) ?? "Everything").foregroundStyle(LW.text) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help("List everything, or the scenes of one book")
                        .accessibilityLabel("Show").accessibilityValue(bookFilter.map(model.bookTitle) ?? "Everything")
                }
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
                Rectangle().fill(LW.line).frame(height: 1).padding(.horizontal, 20)
                if rows.isEmpty {
                    Text("Nothing has a date yet. Give a scene a world date in the Manuscript, or add an event in History.")
                        .font(.callout).foregroundStyle(LW.text2).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { n, it in
                                if n > 0 { Rectangle().fill(LW.line).frame(height: 1).padding(.horizontal, 10) }
                                row(it).id(it.id)
                            }
                        }.padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    .onAppear { if let s = selection { DispatchQueue.main.async { proxy.scrollTo(s, anchor: .center) } } }
                    .onChange(of: selection) { _, s in if let s { withAnimation { proxy.scrollTo(s, anchor: .center) } } }
                    .onChange(of: order) { _, _ in if let s = selection { DispatchQueue.main.async { proxy.scrollTo(s, anchor: .center) } } }
                }
                // The arrows walk the list whenever the Timeline is in front and nobody else wants them: not while the
                // section bar has the keyboard, not in a text field, not in a popover. A focusable list would need
                // Full Keyboard Access to take the keyboard after a click.
                .onAppear {
                    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                        guard e.keyCode == 125 || e.keyCode == 126, model.section == .timeline, !model.sectionBarFocused,
                              !model.worldDateOpen, !model.showWorlds,
                              e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
                        let w = e.window ?? NSApp.keyWindow ?? NSApp.mainWindow
                        if let w, w is NSPanel || !w.styleMask.contains(.titled) || w.attachedSheet != nil || w.firstResponder is NSText { return e }
                        step(e.keyCode == 125 ? 1 : -1)
                        return nil
                    }
                }
                .onDisappear { if let k = keys { NSEvent.removeMonitor(k) }; keys = nil }
                .accessibilityLabel("Scenes and events by world date")
            }
        }
        .frame(minHeight: 200, maxHeight: .infinity)
    }

    func row(_ it: Item) -> some View {
        let on = it.id == selection
        return Button { pick(it) } label: {
            HStack(alignment: .center, spacing: 12) {
                Text(model.calendar.format(it.day)).monospacedDigit().fontWeight(on ? .bold : .regular)
                    .foregroundStyle(it.day <= model.worldDay ? LW.text : LW.text2).frame(width: 150, alignment: .leading)
                Image(systemName: it.kind == "scene" ? "book" : "sparkles").foregroundStyle(LW.text).frame(width: 18)
                    .accessibilityLabel(it.kind == "scene" ? "Scene" : "Event")
                VStack(alignment: .leading, spacing: 1) {
                    Text(it.title).fontWeight(.semibold).foregroundStyle(LW.text).lineLimit(1)
                    if !it.detail.isEmpty && (it.kind == "event" || bookFilter == nil) { Text(it.detail).font(.caption).foregroundStyle(LW.text2).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if it.kind == "event" { StatusPill(status: it.status) }
                Text(it.place.map { model.name($0) } ?? "").fontWeight(on ? .bold : .regular).foregroundStyle(LW.text).lineLimit(1).frame(width: 120, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(LW.text)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? LW.accentBg : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LW.accent, lineWidth: 2).opacity(on ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { open(it) })
        .contextMenu {
            Button("Set World Date to \(model.calendar.format(it.day))") { pick(it) }
            if it.sceneID != nil { Button("Open in Manuscript") { open(it) } }
        }
        .help(it.sceneID == nil ? "Select to move the world date here" : "Select to move the world date here. Double-click to open the scene.")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: details of the selection

    func detailsCard(_ it: Item?) -> some View {
        Card(padding: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let it, let id = it.sceneID, let sc = model.scenes.first(where: { $0.id == id }) {
                        Text("CHAPTER \(sc.chapter)").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text2)
                        Text(sc.title).font(LW.serif(26, .bold)).foregroundStyle(LW.text).fixedSize(horizontal: false, vertical: true)
                        Text(([model.bookTitle(sc.book)] + [sc.part.map { model.partTitle(book: sc.book, part: $0) }].compactMap { $0 }).joined(separator: " · ")).foregroundStyle(LW.text)
                        VStack(spacing: 0) {
                            fact("World date", model.calendar.format(it.day), entity: nil)
                            Rectangle().fill(LW.line).frame(height: 1)
                            fact("Point of view", sc.pov.map { model.name($0) } ?? "Not set", entity: sc.pov)
                            Rectangle().fill(LW.line).frame(height: 1)
                            fact("Place", sc.place.map { model.name($0) } ?? "Not set", entity: sc.place)
                            Rectangle().fill(LW.line).frame(height: 1)
                        }
                        let synopsis = sc["synopsis"].flatMap { $0.isEmpty ? nil : $0 } ?? CorkBoard.teaser(sc.proseBody)
                        if !synopsis.isEmpty { Text(synopsis).foregroundStyle(LW.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
                        if !sc.present.isEmpty {
                            Text("On stage: " + sc.present.map { model.name($0) }.joined(separator: ", ")).font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
                        }
                        let found = model.issues(in: sc.id).filter { !$0.onPurpose }.count
                        Text("\((sc["status"] ?? "draft").capitalizedFirst) · \(sc.wordCount.formatted()) words" + (found > 0 ? " · \(found) Guardian finding\(found == 1 ? "" : "s")" : "")).font(.callout).foregroundStyle(LW.text2)
                        Button { open(it) } label: {
                            HStack(spacing: 8) { Text("Open"); Image(systemName: "chevron.right").font(.caption.weight(.bold)) }
                                .fontWeight(.bold).foregroundStyle(LW.onHero).padding(.horizontal, 16).padding(.vertical, 8)
                                .background(LW.hero, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open this scene in the Manuscript").padding(.top, 2)
                    } else if let it, let e = model.world.events.first(where: { $0.id == it.id }) {
                        HStack(spacing: 8) {
                            Text("EVENT").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text2)
                            StatusPill(status: e.status)
                        }
                        Text(e.name).font(LW.serif(26, .bold)).foregroundStyle(LW.text).fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: 0) {
                            fact("World date", model.calendar.format(it.day), entity: nil)
                            Rectangle().fill(LW.line).frame(height: 1)
                            fact("Place", e["place"].map { model.name($0) } ?? "Not set", entity: e["place"])
                            Rectangle().fill(LW.line).frame(height: 1)
                        }
                        if let note = e["note"], !note.isEmpty { Text(note).foregroundStyle(LW.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
                        Button("Open History") { model.section = .history }.padding(.top, 2)
                    } else {
                        Text("Nothing selected").font(LW.serif(20, .bold)).foregroundStyle(LW.text)
                        Text("Pick a row of the list or a point on the chart. The world date follows.").foregroundStyle(LW.text2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    func fact(_ label: String, _ value: String, entity: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.callout).foregroundStyle(LW.text2)
            Spacer(minLength: 8)
            if let entity, model.entity(entity) != nil {
                Button(value) { model.show(entity: entity) }.buttonStyle(.plain).fontWeight(.bold).foregroundStyle(LW.text).help("Open \(value) in the Codex")
            } else {
                Text(value).fontWeight(.bold).foregroundStyle(LW.text)
            }
        }
        .lineLimit(1).padding(.vertical, 10)
    }

    // MARK: chart

    /// The first day of the month a day falls in, and that month's index.
    func monthStart(of day: Int) -> (day: Int, month: Int, year: Int) {
        let c = model.calendar, y = c.year(day)
        let md = c.monthAndDay(ofYearDay: c.dayOfYear(day), year: y)
        return (day - (md.day - 1), md.month, y)
    }

    /// The days the chart shows. Whole story: every scene and a year either side (a thousand years of history would
    /// press the scenes into the last pixels). Otherwise four months from the start of the world date's month.
    var chartRange: ClosedRange<Int> {
        let c = model.calendar
        let days = model.scenes.compactMap { c.day($0.date) }
        let whole: ClosedRange<Int> = days.isEmpty ? model.dateRange : (days.min()! - c.daysPerYear)...(days.max()! + c.daysPerYear)
        if wholeStory { return whole }
        let span = max(4 * c.daysPerYear / max(c.months.count, 1), 8)
        let before = model.worldDay - monthStart(of: model.worldDay).day
        return Workbench.window(around: model.worldDay, before: before, after: span - before, in: min(whole.lowerBound, model.worldDay)...max(whole.upperBound, model.worldDay))
    }

    /// Where the grid lines stand and what they are called: months when zoomed in, years for the whole story.
    func gridLines(_ r: ClosedRange<Int>) -> [(day: Int, label: String)] {
        let c = model.calendar
        if wholeStory {
            let y0 = c.year(r.lowerBound) + 1, y1 = c.year(r.upperBound)
            guard y1 >= y0 else { return [] }
            return stride(from: y0, through: y1, by: max(1, (y1 - c.year(r.lowerBound)) / 8)).map { (c.yearStart($0), c.yearText($0)) }
        }
        var out: [(Int, String)] = []
        var m = monthStart(of: r.lowerBound)
        var guardCount = 0
        while m.day <= r.upperBound && guardCount < 40 {
            if c.months.indices.contains(m.month) { out.append((m.day, "\(c.months[m.month]) \(c.yearText(m.year))".uppercased())) }
            let next = m.day + max(c.monthLength(m.month, year: m.year), 1)
            m = monthStart(of: next)
            guardCount += 1
        }
        return out
    }

    var lanesChart: some View {
        let c = model.calendar
        let r = chartRange
        let lo = Double(r.lowerBound), hi = Double(max(r.upperBound, r.lowerBound + 1))
        let picked = list.first { $0.id == selection }?.sceneID
        return GeometryReader { geo in
            let left: CGFloat = 170, w = max(geo.size.width - left - 12, 10)
            let x: (Int) -> CGFloat = { left + CGFloat((Double($0) - lo) / (hi - lo)) * w }
            ZStack(alignment: .topLeading) {
                // a click on the chart moves the world date to that day; the list follows
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .onTapGesture { p in
                        guard p.x >= left else { return }
                        model.worldDay = min(max(r.lowerBound + Int((Double((p.x - left) / w) * (hi - lo)).rounded()), r.lowerBound), r.upperBound)
                        model.pinned = true
                    }
                    .accessibilityHidden(true)
                ForEach(gridLines(r), id: \.day) { g in
                    let xx = x(max(g.day, r.lowerBound))
                    if g.day >= r.lowerBound {
                        Path { p in p.move(to: CGPoint(x: xx, y: 0)); p.addLine(to: CGPoint(x: xx, y: geo.size.height)) }.stroke(LW.line)
                    }
                    Text(g.label).font(.system(size: 11, weight: .bold)).tracking(wholeStory ? 0 : 1.4).foregroundStyle(LW.text2)
                        .fixedSize().offset(x: xx + 8, y: 2)
                }
                ForEach(Array(lanes.enumerated()), id: \.element.id) { i, e in
                    let y = CGFloat(i) * 30 + 38
                    Text(e.name).foregroundStyle(LW.text).lineLimit(1).frame(width: left - 12, alignment: .leading).position(x: (left - 12) / 2, y: y)
                    let b = max(c.day(e["born"]) ?? r.lowerBound, r.lowerBound), d = min(c.day(e["died"]) ?? r.upperBound, r.upperBound)
                    if d > b {
                        Capsule().fill(e.isCanon ? LW.accent : LW.draft)
                            .frame(width: max(4, x(d) - x(b)), height: 3)
                            .position(x: (x(d) + x(b)) / 2, y: y)
                            .allowsHitTesting(false)
                    }
                    ForEach(model.scenes.filter { $0.present.contains(e.id) || $0.pov == e.id }) { s in
                        if let sd = c.day(s.date), r.contains(sd) {
                            let on = s.id == picked
                            Button { if let it = items.first(where: { $0.sceneID == s.id }) { pick(it) } } label: {
                                Circle().fill(on ? LW.lamp : LW.card).overlay(Circle().stroke(LW.hero, lineWidth: 2))
                                    .frame(width: on ? 13 : 11, height: on ? 13 : 11).frame(width: 18, height: 18).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).position(x: x(sd), y: y)
                            .help("\(s.title), \(s.date ?? "")")
                            .accessibilityLabel("\(e.name) in \(s.title), \(s.date ?? "")")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                if r.contains(model.worldDay) {
                    Rectangle().fill(LW.lamp).frame(width: 2, height: geo.size.height - 22).position(x: x(model.worldDay), y: geo.size.height / 2 + 11)
                        .allowsHitTesting(false)
                        .accessibilityLabel("World date").accessibilityValue(c.format(model.worldDay, era: true))
                }
            }
        }
    }
}

// MARK: - Guardian (moved into the MVP 9.12.2026)

struct GuardianView: View {
    @EnvironmentObject var model: AppModel
    @State private var showPurpose = false
    @AppStorage("guardianScope") private var scopeKey = "all"

    var scope: ReportScope {
        let p = scopeKey.split(separator: ":").compactMap { Int($0) }
        return ReportScope(book: p.first, chapter: p.count > 1 ? p[1] : nil)
    }
    static func key(_ s: ReportScope) -> String { s.book.map { b in s.chapter.map { "\(b):\($0)" } ?? "\(b)" } ?? "all" }

    var body: some View {
        let report = GuardianReport(world: model.world, scenes: model.scenes, issues: model.issues, scope: scope)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Guardian").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                    Spacer()
                    Picker("Report for", selection: $scopeKey) {
                        ForEach(ReportScope.scopes(of: model.scenes), id: \.self) { s in
                            Text(s.title(bookTitles: model.bookTitles)).tag(Self.key(s))
                        }
                    }.frame(width: 320)
                    Toggle("Show “on purpose”", isOn: $showPurpose).toggleStyle(.switch).controlSize(.small)
                    Button { model.flushSaves(); model.rebuild() } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                    Button { model.exportGuardianReport(report) } label: { Label("Export Report…", systemImage: "square.and.arrow.up") }
                }
                Text("Checks the manuscript against canon facts and the world calendar. Rules only, no AI, nothing leaves this Mac. Draft and To Decide never raise a warning. The same findings show in the editor's margin while you write.")
                    .font(.callout).foregroundStyle(LW.text2)
                HStack(spacing: 8) {
                    Text("Manuscript language").font(.caption).foregroundStyle(LW.text3)
                    Picker("Manuscript language", selection: Binding(get: { model.world.language }, set: { model.world.language = $0; model.saveWorld(); model.rebuild() })) {
                        Text("English").tag("en")
                        Text("Polish, with inflected names").tag("pl")
                    }.labelsHidden().fixedSize().controlSize(.small)
                    Text(model.world.language == "pl" ? "Finds Ilvany, Heskiem, Calderze as Ilvane, Hesk, Calder." : "Finds names, aliases and ’s forms as written.")
                        .font(.caption).foregroundStyle(LW.text3)
                }
                HStack(spacing: 12) {
                    stat("\(report.open.count)", "to look at")
                    stat("\(report.onPurpose.count)", "on purpose")
                    stat("\(report.scenes.count)", "scenes checked")
                    stat("\(report.words.formatted())", "words")
                }
                if !report.byRule.isEmpty {
                    FlowRow(items: report.byRule.map { "\($0.title): \($0.count)" }) { t in
                        Text(t).font(.caption).foregroundStyle(LW.text2).padding(.horizontal, 8).padding(.vertical, 3).background(LW.card, in: Capsule())
                    }
                }
                if report.open.isEmpty {
                    HeroCard { Label("Nothing in \(scope.title(bookTitles: model.bookTitles).lowercased()) contradicts the canon.", systemImage: "checkmark.seal").font(.headline) }
                }
                ForEach(report.open + (showPurpose ? report.onPurpose : [])) { i in
                    Card {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(i.ruleTitle).font(.system(size: 11, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 2)
                                        .foregroundStyle(i.onPurpose ? LW.text2 : LW.onLamp)
                                        .background(i.onPurpose ? LW.draftBg : LW.lamp.opacity(0.8), in: Capsule())
                                    if let s = i.scene, let sc = model.scenes.first(where: { $0.id == s }) {
                                        Text("\(model.bookTitle(sc.book)), ch. \(sc.chapter), “\(sc.title)” · \(sc.date ?? "")").font(.caption).foregroundStyle(LW.text3)
                                    } else { Text("World data").font(.caption).foregroundStyle(LW.text3) }
                                }
                                Text(i.message).foregroundStyle(LW.text)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Button(i.scene == nil ? "Open" : "Go to Text") { model.goTo(issue: i) }
                                Button(i.onPurpose ? "Not on Purpose" : "It Is on Purpose") { model.markOnPurpose(i, !i.onPurpose) }
                                    .help("Keeps a deliberate contradiction (a lie, a forgery, a mistake of the character) out of the report.")
                                Button("Make a Task") { model.task(forIssue: i) }.help("A task in Tasks, linked to this finding. It closes by itself when the finding is gone.")
                                if i.rule == "ai" { Button("Dismiss") { model.setAINote(i, status: "dismissed") }.help("The model was wrong here.") }
                            }.controlSize(.small)
                        }
                    }.opacity(i.onPurpose ? 0.7 : 1)
                }
            }.padding(16)
        }
    }

    func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading) {
            Text(n).font(LW.serif(26, .bold)).foregroundStyle(LW.text)
            Text(label).font(.caption).foregroundStyle(LW.text2)
        }.padding(12).frame(width: 140, alignment: .leading).background(LW.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Import Inbox (MVP C, first version: names from notes and the manuscript)

// MARK: - Privacy Center (MVP D1)

struct PrivacyView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Privacy Center").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                Text("Your world stays on this Mac. Everything that could ever send data is listed here. In this version that is the AI Helper (on this Mac, your ChatGPT or Claude plan, or an API key), the update check, the connection to Claude and ChatGPT, and tasks in Reminders and Calendar, and all four are off until you turn them on.").foregroundStyle(LW.text2)
                HStack(alignment: .top, spacing: 12) {
                    HeroCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Saved on this Mac", systemImage: "internaldrive").font(.headline)
                            Text(model.store?.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "").font(.caption).foregroundStyle(LW.onHero2)
                            Text("Plain Markdown and JSON you can open without Lorewright.").font(.caption).foregroundStyle(LW.onHero2)
                            Button("Show in Finder") { if let u = model.store?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                                .buttonStyle(OnHeroButton())
                        }
                    }
                    SendLogCard()
                }
                AIPrivacyCard()
                UpdatesCard()
                ConnectPrivacyCard()
                TaskSyncCard()
            }.padding(16)
        }
    }
}

/// Privacy Center row for the read-only MCP connection (Settings › Claude & ChatGPT): says where Lorewright is added
/// and what those apps can read.
struct ConnectPrivacyCard: View {
    @EnvironmentObject var model: AppModel

    static func state(claude: Bool, codex: Bool) -> String {
        let apps = [claude ? "Claude Desktop" : nil, codex ? "the ChatGPT app and Codex" : nil].compactMap { $0 }
        if apps.isEmpty { return "Off. Lorewright is not added to Claude Desktop or the ChatGPT app, so they read nothing." }
        return "Added to \(apps.joined(separator: " and ")). Read-only tools: only what a tool returns goes to that app."
    }

    var body: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude and ChatGPT (MCP)").font(.callout.weight(.semibold))
                    Text(Self.state(claude: MCPInstall.claudeInstalled, codex: MCPInstall.codexInstalled))
                        .font(.caption).foregroundStyle(LW.text2)
                    if model.store != nil && model.confidential {
                        Text("This project is confidential: it answers nothing to those apps.").font(.caption).foregroundStyle(LW.accent)
                    }
                }
                Spacer()
                Button("Claude & ChatGPT Settings") { SettingsNav.open(.connect) }.controlSize(.small)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
