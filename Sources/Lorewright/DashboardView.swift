import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Dashboard (0.21): one screen with what the world needs today. Every tile opens a section; only tasks are its own data.

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("dashboardHidden") private var hiddenRaw = ""
    @State private var showSessions = false

    static let tiles: [(key: String, title: String)] = [("story", "Where the Story Stands"), ("today", "Today"), ("needs", "Needs You"), ("next", "Up Next"), ("week", "This Week"), ("books", "Books"), ("recent", "Recently Changed")]

    var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    func hide(_ k: String) { hiddenRaw = (hidden.union([k])).sorted().joined(separator: ",") }
    func show(_ k: String) { hiddenRaw = hidden.subtracting([k]).sorted().joined(separator: ",") }
    func on(_ k: String) -> Bool { !hidden.contains(k) }

    var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : (h < 18 ? "Good afternoon" : "Good evening")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(greeting).font(LW.serif(30, .bold)).foregroundStyle(LW.text)
                    Text(Date().formatted(date: .complete, time: .omitted)).foregroundStyle(LW.text2)
                    Spacer()
                    Button { model.addTask(WorldTask(title: "New Task")) } label: { Label("New Task", systemImage: "plus") }
                        .controlSize(.large)
                    Menu {
                        ForEach(Self.tiles, id: \.key) { t in
                            Toggle(t.title, isOn: Binding(get: { on(t.key) }, set: { $0 ? show(t.key) : hide(t.key) }))
                        }
                        Divider()
                        Button("Show All Tiles") { hiddenRaw = "" }.disabled(hidden.isEmpty)
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Choose the tiles of the Dashboard").accessibilityLabel("Dashboard tiles")
                }
                // Continue Writing leads: the scene worked on last is the widest and the only dark tile.
                if on("story") || on("today") || on("needs") {
                    HStack(alignment: .top, spacing: 16) {
                        if on("story") { StoryTile(hide: { hide("story") }).contextMenu { Button("Hide Tile") { hide("story") } } }
                        if on("today") { tile("today") { TodayTile() }.frame(width: on("story") ? 270 : nil) }
                        if on("needs") { tile("needs") { NeedsTile() }.frame(width: on("story") ? 310 : nil) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 16) {
                    if on("next") || on("books") {
                        VStack(spacing: 16) {
                            if on("next") { tile("next") { UpNextTile() } }
                            if on("books") { tile("books") { BooksTile() } }
                        }
                    }
                    if on("week") || on("recent") {
                        VStack(spacing: 16) {
                            if on("week") { tile("week") { WeekTile(showSessions: $showSessions) } }
                            if on("recent") { tile("recent") { RecentTile() } }
                        }.frame(width: on("next") || on("books") ? 490 : nil)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 26).padding(.vertical, 20)
        }
        .sheet(isPresented: $showSessions) { SessionPlanSheet().environmentObject(model) }
        .onAppear { model.autoCloseTasks(); if model.calendarOn && model.calendarEvents.isEmpty { model.syncTasks() } }
    }

    func tile<C: View>(_ key: String, @ViewBuilder _ c: () -> C) -> some View {
        // the paper fills the whole cell, so the tiles of a row end on one line
        c().padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LW.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .topTrailing) { TileMenu { hide(key) }.padding(.top, 16).padding(.trailing, 14) }
            .contextMenu { Button("Hide Tile") { hide(key) } }
    }
}

/// The three dots of a tile.
struct TileMenu: View {
    var onHero = false
    let hide: () -> Void
    var body: some View {
        Menu { Button("Hide Tile", action: hide) } label: { Image(systemName: "ellipsis").foregroundStyle(onHero ? LW.onHero : LW.text) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Tile options")
    }
}

struct TileHeader: View {
    let title: String
    var go: String?
    var action: (() -> Void)?
    var body: some View {
        HStack(spacing: 4) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let go, let action {
                Button(action: action) {
                    HStack(spacing: 6) { Text(go); Image(systemName: "chevron.right").font(.caption2.weight(.bold)) }.foregroundStyle(LW.text2).contentShape(Rectangle())
                }.buttonStyle(.plain).font(.callout)
            }
        }
        // room for the tile's three dots
        .padding(.trailing, 26).padding(.bottom, 6)
    }
}

struct TodayTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let st = model.writingStats, goal = model.dailyGoal
        VStack(alignment: .leading, spacing: 8) {
            TileHeader(title: "Today")
            Button { model.section = .manuscript } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(st.today.formatted()).font(LW.serif(30, .bold)).foregroundStyle(LW.text)
                    Text(goal > 0 ? "/ \(goal.formatted()) words" : "words today").foregroundStyle(LW.text)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open the Manuscript")
            if goal > 0 {
                Meter(value: st.today, goal: goal)
                Text(st.today >= goal ? "Goal reached · \(st.streak) day streak · best \(st.best)" :
                        "\((goal - st.today).formatted()) to go · \(st.streak) day streak · best \(st.best)").font(.callout).foregroundStyle(LW.text2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button("Set a daily goal") { SettingsNav.open(.general) }.buttonStyle(.link).font(.caption)
            }
            if st.days.contains(where: { $0 > 0 }) {
                HStack(alignment: .bottom, spacing: 3) {
                    let mx = max(goal, st.days.max() ?? 1, 1)
                    ForEach(Array(st.days.enumerated()), id: \.offset) { i, w in
                        let last = i == st.days.count - 1
                        RoundedRectangle(cornerRadius: 2)
                            .fill(last ? LW.lamp : (goal > 0 && w >= goal ? LW.accent : LW.accentBg))
                            .frame(height: max(2, 30 * CGFloat(w) / CGFloat(mx)))
                            .help("\(w.formatted()) words")
                    }
                }.frame(height: 32, alignment: .bottom)
                    .accessibilityElement().accessibilityLabel("Words written on the last \(st.days.count) days")
            }
        }
    }
}

struct StoryTile: View {
    @EnvironmentObject var model: AppModel
    var hide: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("WHERE THE STORY STANDS").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(LW.onHero)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                TileMenu(onHero: true, hide: hide)
            }
            if let sc = model.storyScene {
                Text(sc.title).font(LW.serif(34, .bold)).foregroundStyle(LW.onHero).lineLimit(2).minimumScaleFactor(0.7)
                Text(([model.bookTitle(sc.book), "Ch. \(sc.chapter)"] + [sc.date.map { d in model.calendar.day(d).map { model.calendar.format($0, era: true) } ?? d }].compactMap { $0 }).joined(separator: " · "))
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(LW.onHero).lineLimit(1)
                Spacer(minLength: 10)
                HStack(alignment: .bottom, spacing: 12) {
                    Text([sc.pov.flatMap { model.entity($0)?.name }.map { "POV \($0)" }, sc.place.flatMap { model.entity($0)?.name }, "\(sc.wordCount.formatted()) words"]
                        .compactMap { $0 }.joined(separator: " · ")).font(.callout).foregroundStyle(LW.onHero2).lineLimit(2)
                    Spacer(minLength: 8)
                    // Return continues the scene; brass marks the one decision of this screen
                    Button { model.section = .manuscript; model.select(scene: sc.id) } label: {
                        HStack(spacing: 6) { Text("Continue Writing"); Image(systemName: "return").font(.system(size: 11, weight: .bold)) }
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(LW.onLamp)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(LW.lamp, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    .help("Open “\(sc.title)” in the Manuscript (Return)")
                }
            } else {
                Text("No scenes yet.").foregroundStyle(LW.onHero2)
                Spacer(minLength: 10)
                Button("New Scene") { model.section = .manuscript; model.addScene() }.buttonStyle(OnHeroButton())
            }
        }
        .padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LW.hero, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct NeedsTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let open = model.openIssues
        let byRule = Dictionary(grouping: open, by: \.ruleTitle).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: "Needs you")
            row("Guardian findings", open.count, detail: byRule.map { "\($0.0): \($0.1)" }.joined(separator: " · ")) { model.section = .guardian }
            Rectangle().fill(LW.line).frame(height: 1)
            row("Import Inbox", model.openProposals.count) { model.section = .inbox }
            Rectangle().fill(LW.line).frame(height: 1)
            row("Open comments", model.comments.filter { !$0.resolved }.count) {
                if let c = model.comments.first(where: { !$0.resolved }) { model.section = .manuscript; model.select(scene: c.scene); model.commentFocus = c.id }
            }
        }
    }
    func row(_ t: String, _ n: Int, detail: String = "", go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(t).foregroundStyle(LW.text2)
                    Spacer()
                    Text("\(n)").monospacedDigit().fontWeight(.bold).foregroundStyle(LW.text)
                }
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(LW.text2).lineLimit(1) }
            }.padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(.plain).font(.callout).help(detail.isEmpty ? t : detail)
    }
}

struct UpNextTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let list = Array(model.openTasks.filter { $0.due != nil }.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: "Up next", go: "All tasks") { model.section = .tasks }
            if list.isEmpty {
                Text(model.openTasks.isEmpty ? "No tasks. Add one with New Task, or from a scene, a Guardian finding or a comment." : "Nothing with a date. \(model.openTasks.count) open in Tasks.")
                    .font(.callout).foregroundStyle(LW.text2).padding(.top, 4)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { n, t in
                if n > 0 { Rectangle().fill(LW.line).frame(height: 1) }
                row(t)
            }
            if let s = model.taskSyncStatus { Text(s).font(.caption).foregroundStyle(LW.text2).padding(.top, 6) }
        }
    }

    func row(_ t: WorldTask) -> some View {
        let late = TaskGroup.of(t) == .overdue
        return HStack(spacing: 10) {
            Button { model.toggleDone(t.id) } label: { Image(systemName: t.done ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).foregroundStyle(LW.text) }
                .buttonStyle(.plain).help("Mark as done").accessibilityLabel("Mark “\(t.title)” as done")
            Button { model.selectedTaskID = t.id; model.section = .tasks } label: {
                HStack(spacing: 8) {
                    Text(t.title).fontWeight(.semibold).foregroundStyle(LW.text).lineLimit(1)
                    if t.priority == 1 { Image(systemName: "exclamationmark").font(.caption.weight(.heavy)).foregroundStyle(LW.danger).accessibilityLabel("High priority") }
                    Spacer(minLength: 8)
                    if let d = t.due {
                        if late { Image(systemName: "exclamationmark.circle").foregroundStyle(LW.danger).accessibilityLabel("Overdue") }
                        Text(TaskRow.dueText(d, hasTime: t.dueHasTime)).foregroundStyle(late ? LW.danger : LW.text2)
                    }
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(LW.text)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(.vertical, 11)
        .contextMenu {
            Button("Mark as Done") { model.toggleDone(t.id) }
            Button("Open in Tasks") { model.selectedTaskID = t.id; model.section = .tasks }
            if let l = t.link { Button("Open \(l.label)") { model.open(link: l) } }
        }
    }
}

struct WeekTile: View {
    @EnvironmentObject var model: AppModel
    @Binding var showSessions: Bool
    @State private var picked: Date?

    var days: [Date] {
        var c = Calendar.current; c.firstWeekday = 2
        let start = c.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        return (0..<7).compactMap { c.date(byAdding: .day, value: $0, to: start) }
    }

    func events(_ d: Date) -> [CalendarItem] { model.calendarEvents.filter { Calendar.current.isDate($0.start, inSameDayAs: d) }.sorted { $0.start < $1.start } }
    func tasks(_ d: Date) -> [WorldTask] { model.openTasks.filter { $0.due.map { Calendar.current.isDate($0, inSameDayAs: d) } ?? false && $0.eventID == nil } }

    var body: some View {
        let cal = Calendar.current
        let sel = picked ?? days.first(where: cal.isDateInToday) ?? Date()
        VStack(alignment: .leading, spacing: 10) {
            TileHeader(title: "This week", go: model.calendarOn ? "Plan Sessions…" : "Turn On Calendar…") {
                if model.calendarOn { showSessions = true } else { SettingsNav.open(.privacy) }
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(days, id: \.self) { d in day(d, on: cal.isDate(d, inSameDayAs: sel)) }
            }
            // the day's short list: tasks open their task, sessions and milestones are read from the calendar
            let ev = events(sel), ts = tasks(sel)
            if ev.isEmpty && ts.isEmpty {
                Text(cal.isDateInToday(sel) ? "Nothing planned for today." : "Nothing planned for \(sel.formatted(.dateTime.weekday(.wide))).").font(.callout).foregroundStyle(LW.text2)
            }
            ForEach(ev) { e in
                Label(e.kind == .session ? "\(e.start.formatted(date: .omitted, time: .shortened)) Writing" : (e.kind == .busy ? "Busy in another calendar" : e.title),
                      systemImage: e.kind == .session ? "pencil.line" : (e.kind == .milestone ? "flag" : "calendar"))
                    .font(.callout).foregroundStyle(LW.text2).lineLimit(1)
            }
            ForEach(ts) { t in
                Button { model.selectedTaskID = t.id; model.section = .tasks } label: {
                    Text("\(t.title) · \(TaskRow.dueText(t.due ?? sel, hasTime: t.dueHasTime))").font(.callout).foregroundStyle(LW.text2).lineLimit(1).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open this task")
            }
            Text(model.calendarOn ? "Sessions and milestones from the Lorewright calendar\(model.syncSettings.busy ? ", other calendars as Busy" : "")." :
                    "Tasks with a date. Writing sessions appear here when Calendar is on (Settings › Privacy).")
                .font(.caption).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
        }
    }

    func day(_ d: Date, on: Bool) -> some View {
        let n = events(d).count + tasks(d).count
        return Button { picked = d } label: {
            VStack(spacing: 4) {
                Text(d.formatted(.dateTime.weekday(.abbreviated)))
                Text(d.formatted(.dateTime.day())).fontWeight(.bold)
                Circle().fill(n > 0 ? (on ? LW.onHero : LW.text) : .clear).frame(width: 7, height: 7)
            }
            .font(.callout).foregroundStyle(on ? LW.onHero : LW.text)
            .padding(.vertical, 10).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? LW.hero : LW.accentBg.opacity(0.45)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(date: .complete, time: .omitted))
        .accessibilityValue(n == 0 ? "Nothing planned" : "\(n) planned")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct BooksTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TileHeader(title: "Books", go: "Outline") { model.section = .manuscript; UserDefaults.standard.set(ManuscriptMode.outline.rawValue, forKey: "manuscriptMode") }
            ForEach(model.bookProgress) { b in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(roman(b.id)) · \(b.title)").fontWeight(.semibold).foregroundStyle(LW.text)
                        Text("\(b.parts > 0 ? "\(b.parts) parts, " : "")\(b.chapters.count) chapters").font(.caption).foregroundStyle(LW.text2)
                        Spacer()
                        Text(b.goal.map { "\(b.words.formatted()) / \($0.formatted())" } ?? "\(b.words.formatted()) words").monospacedDigit().foregroundStyle(LW.text)
                    }
                    HStack(spacing: 2) {
                        ForEach(Array(b.chapters.enumerated()), id: \.offset) { i, c in
                            let f = c.goal.map { min(1, Double(c.words) / Double(max($0, 1))) } ?? (c.words > 0 ? 1 : 0)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2).fill(LW.line)
                                    RoundedRectangle(cornerRadius: 2).fill(LW.accent).frame(width: geo.size.width * f)
                                }
                            }.frame(height: 5).help("Chapter \(i + 1): \(c.words.formatted())\(c.goal.map { " / \($0.formatted())" } ?? "") words")
                        }
                    }
                    .accessibilityElement().accessibilityLabel("\(b.title): \(b.words.formatted()) words in \(b.chapters.count) chapters")
                }
            }
            Text("Each square is a chapter, full when it reaches its word goal.").font(.caption).foregroundStyle(LW.text2)
        }
    }
    func roman(_ n: Int) -> String { ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"].indices.contains(n) ? ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"][n] : "\(n)" }
}

struct RecentTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let list = model.recentScenes
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: "Recently changed")
            if list.isEmpty { Text("No scenes yet.").font(.callout).foregroundStyle(LW.text2) }
            ForEach(Array(list.enumerated()), id: \.element.scene.id) { n, r in
                if n > 0 { Rectangle().fill(LW.line).frame(height: 1) }
                Button { model.section = .manuscript; model.select(scene: r.scene.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "pencil").foregroundStyle(LW.text).frame(width: 16)
                        Text(r.scene.title).lineLimit(1).foregroundStyle(LW.text)
                        Spacer()
                        Text(r.date.formatted(.relative(presentation: .named))).font(.callout).foregroundStyle(LW.text2)
                    }.padding(.vertical, 9).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Writing sessions

struct SessionPlanSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var days: Set<Int> = [2, 4, 6]
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date())!
    @State private var minutes = 90
    @State private var until = Calendar.current.date(byAdding: .day, value: 21, to: Date())!
    @State private var focus: String?

    var count: Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return SessionPlan.starts(weekdays: days, hour: c.hour ?? 7, minute: c.minute ?? 0, from: Date(), until: until).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plan Writing Sessions").font(LW.serif(20, .bold))
            Text("\(model.world.name) · calendar “Lorewright”").font(.caption).foregroundStyle(LW.text2)
            HStack(spacing: 4) {
                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                    let name = Calendar.current.shortWeekdaySymbols[d - 1]
                    Toggle(name, isOn: Binding(get: { days.contains(d) }, set: { if $0 { days.insert(d) } else { days.remove(d) } })).toggleStyle(.button)
                }
            }
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            Stepper("Length: \(minutes) minutes", value: $minutes, in: 15...240, step: 15)
            DatePicker("Until", selection: $until, in: Date()..., displayedComponents: .date)
            Picker("Focus", selection: $focus) {
                Text("Dashboard").tag(String?.none)
                ForEach(model.sortedScenes.suffix(40)) { sc in Text("\(model.bookTitle(sc.book)) · \(sc.title)").tag(Optional(sc.id)) }
            }
            Text("Adds \(count) event\(count == 1 ? "" : "s"). Each one links to \(focus == nil ? "the Dashboard" : "the focus scene") of this world.").font(.caption).foregroundStyle(LW.text2)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Calendar") {
                    let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                    model.planSessions(weekdays: days, hour: c.hour ?? 7, minute: c.minute ?? 0, minutes: minutes, until: until, focus: focus)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(count == 0)
            }
        }.padding(20).frame(width: 460)
    }
}

/// A goal bar in the theme colours: teal while under the goal, brass once it is met.
struct Meter: View {
    let value: Int
    let goal: Int
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(LW.line)
                Capsule().fill(value >= goal ? LW.lamp : LW.accent).frame(width: g.size.width * min(1, CGFloat(value) / CGFloat(max(goal, 1))))
            }
        }.frame(height: 6)
    }
}
