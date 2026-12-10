import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Dashboard (0.21): one screen with what the world needs today. Every tile opens a section; only tasks are its own data.

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("dashboardHidden") private var hiddenRaw = ""
    @State private var showSessions = false

    var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    func hide(_ k: String) { hiddenRaw = (hidden.union([k])).sorted().joined(separator: ",") }

    var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : (h < 18 ? "Good afternoon" : "Good evening")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(greeting).font(LW.serif(28, .bold)).foregroundStyle(LW.text)
                    Text(Date().formatted(date: .complete, time: .omitted)).foregroundStyle(LW.text2)
                    Spacer()
                    if !hidden.isEmpty { Button("Show All Tiles") { hiddenRaw = "" }.buttonStyle(.link) }
                    Button { model.addTask(WorldTask(title: "New Task")) } label: { Label("New Task", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).tint(LW.accent)
                }
                HStack(alignment: .top, spacing: 12) {
                    if !hidden.contains("today") { tile("today") { TodayTile() } }
                    if !hidden.contains("story") { StoryTile().contextMenu { Button("Hide Tile") { hide("story") } } }
                    if !hidden.contains("needs") { tile("needs") { NeedsTile() } }
                }
                HStack(alignment: .top, spacing: 12) {
                    if !hidden.contains("next") { tile("next") { UpNextTile() } }
                    if !hidden.contains("week") { tile("week") { WeekTile(showSessions: $showSessions) } }
                }
                HStack(alignment: .top, spacing: 12) {
                    if !hidden.contains("books") { tile("books") { BooksTile() }.layoutPriority(2) }
                    if !hidden.contains("recent") { tile("recent") { RecentTile() }.frame(width: 300) }
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showSessions) { SessionPlanSheet().environmentObject(model) }
        .onAppear { model.autoCloseTasks(); if model.calendarOn && model.calendarEvents.isEmpty { model.syncTasks() } }
    }

    func tile<C: View>(_ key: String, @ViewBuilder _ c: () -> C) -> some View {
        Card(padding: 14) { c() }.frame(maxHeight: .infinity, alignment: .top)
            .contextMenu { Button("Hide Tile") { hide(key) } }
    }
}

struct TileHeader: View {
    let title: String
    var go: String?
    var action: (() -> Void)?
    var body: some View {
        HStack {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.4).foregroundStyle(LW.text2)
            Spacer()
            if let go, let action { Button(go, action: action).buttonStyle(.link).font(.caption) }
        }
    }
}

struct TodayTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let st = model.writingStats, goal = model.dailyGoal
        VStack(alignment: .leading, spacing: 6) {
            TileHeader(title: "Today", go: "Manuscript →") { model.section = .manuscript }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(st.today.formatted()).font(LW.serif(28, .bold)).foregroundStyle(LW.text)
                Text(goal > 0 ? "/ \(goal.formatted()) words" : "words today").foregroundStyle(LW.text2)
            }
            if goal > 0 {
                Meter(value: st.today, goal: goal)
                Text(st.today >= goal ? "Goal reached · \(st.streak) day streak · best \(st.best)" :
                        "\((goal - st.today).formatted()) to go · \(st.streak) day streak · best \(st.best)").font(.caption).foregroundStyle(LW.text2)
            } else {
                Button("Set a daily goal") { SettingsNav.open(.general) }.buttonStyle(.link).font(.caption)
            }
            HStack(alignment: .bottom, spacing: 3) {
                let mx = max(goal, st.days.max() ?? 1, 1)
                ForEach(Array(st.days.enumerated()), id: \.offset) { i, w in
                    let last = i == st.days.count - 1
                    RoundedRectangle(cornerRadius: 2)
                        .fill(last ? LW.lamp : (goal > 0 && w >= goal ? LW.accent : LW.accentBg))
                        .frame(height: max(2, 44 * CGFloat(w) / CGFloat(mx)))
                        .help("\(w.formatted()) words")
                }
            }.frame(height: 46, alignment: .bottom)
        }
    }
}

struct StoryTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HeroCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("WHERE THE STORY STANDS").font(.system(size: 11, weight: .bold)).tracking(0.4).foregroundStyle(LW.onHero2)
                if let sc = model.storyScene {
                    if let d = sc.date {
                        Text(model.calendar.day(d).map { model.calendar.format($0, era: true) } ?? d)
                            .font(LW.serif(22, .bold)).foregroundStyle(LW.onLamp)
                            .padding(.horizontal, 10).padding(.vertical, 3).background(LW.lamp, in: RoundedRectangle(cornerRadius: 9))
                    }
                    Text("\(model.bookTitle(sc.book)) · Ch. \(sc.chapter) · \(sc.title)").font(.callout.weight(.semibold)).lineLimit(2)
                    Text([sc.pov.flatMap { model.entity($0)?.name }.map { "POV \($0)" }, sc.place.flatMap { model.entity($0)?.name }, "\(sc.wordCount.formatted()) words"]
                        .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(LW.onHero2)
                    Button("Continue Writing ⏎") { model.section = .manuscript; model.select(scene: sc.id) }.buttonStyle(OnHeroButton()).padding(.top, 4)
                } else {
                    Text("No scenes yet.").foregroundStyle(LW.onHero2)
                }
            }
        }.frame(maxHeight: .infinity, alignment: .top)
    }
}

struct NeedsTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let open = model.openIssues
        let byRule = Dictionary(grouping: open, by: \.ruleTitle).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
        VStack(alignment: .leading, spacing: 4) {
            TileHeader(title: "Needs you", go: "Guardian →") { model.section = .guardian }
            row("Guardian findings", open.count, bold: true) { model.section = .guardian }
            ForEach(byRule.prefix(4), id: \.0) { r in row(r.0, r.1, indent: true) { model.section = .guardian } }
            if byRule.count > 4 { row("Other", byRule.dropFirst(4).reduce(0) { $0 + $1.1 }, indent: true) { model.section = .guardian } }
            row("Import Inbox", model.openProposals.count, bold: true) { model.section = .inbox }
            row("Open comments", model.comments.filter { !$0.resolved }.count, bold: true) {
                if let c = model.comments.first(where: { !$0.resolved }) { model.section = .manuscript; model.select(scene: c.scene); model.commentFocus = c.id }
            }
        }
    }
    func row(_ t: String, _ n: Int, bold: Bool = false, indent: Bool = false, go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack {
                Text(t).foregroundStyle(indent ? LW.text2 : LW.text).padding(.leading, indent ? 10 : 0)
                Spacer()
                Text("\(n)").monospacedDigit().fontWeight(bold ? .bold : .regular).foregroundStyle(bold && n > 0 ? LW.text : LW.text2)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).font(indent ? .caption : .callout)
    }
}

struct UpNextTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let list = model.openTasks.filter { $0.due != nil }.prefix(5)
        VStack(alignment: .leading, spacing: 2) {
            TileHeader(title: "Up next", go: "All tasks →") { model.section = .tasks }
            if list.isEmpty {
                Text(model.openTasks.isEmpty ? "No tasks. Add one with New Task, or from a scene, a Guardian finding or a comment." : "Nothing with a date. \(model.openTasks.count) open in Tasks.")
                    .font(.caption).foregroundStyle(LW.text3).padding(.top, 4)
            }
            ForEach(Array(list)) { t in TaskRow(task: t, compact: true) }
            if let s = model.taskSyncStatus { Text(s).font(.caption2).foregroundStyle(LW.text3).padding(.top, 4) }
        }
    }
}

struct WeekTile: View {
    @EnvironmentObject var model: AppModel
    @Binding var showSessions: Bool

    var days: [Date] {
        var c = Calendar.current; c.firstWeekday = 2
        let start = c.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        return (0..<7).compactMap { c.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TileHeader(title: "This week", go: model.calendarOn ? "Plan Sessions…" : "Turn On Calendar…") {
                if model.calendarOn { showSessions = true } else { SettingsNav.open(.privacy) }
            }
            HStack(alignment: .top, spacing: 5) {
                ForEach(days, id: \.self) { d in day(d) }
            }
            Text(model.calendarOn ? "Sessions and milestones from the Lorewright calendar\(model.syncSettings.busy ? ", other calendars as Busy" : "")." :
                    "Tasks with a date. Writing sessions appear here when Calendar is on (Settings › Privacy).")
                .font(.caption2).foregroundStyle(LW.text3)
        }
    }

    func day(_ d: Date) -> some View {
        let cal = Calendar.current
        let today = cal.isDateInToday(d)
        let ev = model.calendarEvents.filter { cal.isDate($0.start, inSameDayAs: d) }.sorted { $0.start < $1.start }
        let ts = model.openTasks.filter { $0.due.map { cal.isDate($0, inSameDayAs: d) } ?? false && $0.eventID == nil }
        return VStack(alignment: .leading, spacing: 3) {
            Text(d.formatted(.dateTime.weekday(.abbreviated).day())).font(.caption2.weight(.bold)).foregroundStyle(today ? LW.accent : LW.text2)
            ForEach(ev) { e in
                Text(e.kind == .session ? "\(e.start.formatted(date: .omitted, time: .shortened)) Writing" : e.title)
                    .font(.system(size: 10)).lineLimit(2).padding(.horizontal, 4).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(e.kind == .session ? LW.card : (e.kind == .milestone ? LW.danger : LW.text2))
                    .background(RoundedRectangle(cornerRadius: 4).fill(e.kind == .session ? LW.accent : (e.kind == .busy ? LW.line : Color.clear)))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(e.kind == .milestone ? LW.danger : Color.clear))
                    .help(e.kind == .busy ? "Busy in another calendar" : e.title)
            }
            ForEach(ts) { t in
                Button { model.selectedTaskID = t.id; model.section = .tasks } label: {
                    Text(t.title).font(.system(size: 10)).lineLimit(2).padding(.horizontal, 4).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 4).fill(LW.accentBg))
                }.buttonStyle(.plain).foregroundStyle(LW.text)
            }
            Spacer(minLength: 0)
        }
        .padding(5).frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(LW.canvas.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(today ? LW.accent : LW.line))
    }
}

struct BooksTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TileHeader(title: "Books", go: "Outline →") { model.section = .manuscript; UserDefaults.standard.set(ManuscriptMode.outline.rawValue, forKey: "manuscriptMode") }
            ForEach(model.bookProgress) { b in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(roman(b.id)) · \(b.title)").fontWeight(.semibold).foregroundStyle(LW.text)
                        Text("\(b.parts > 0 ? "\(b.parts) parts, " : "")\(b.chapters.count) chapters").font(.caption).foregroundStyle(LW.text3)
                        Spacer()
                        Text(b.goal.map { "\(b.words.formatted()) / \($0.formatted())" } ?? "\(b.words.formatted()) words").font(.caption).monospacedDigit().foregroundStyle(LW.text2)
                    }
                    if let g = b.goal, g > 0 {
                        Meter(value: b.words, goal: g)
                    }
                    HStack(spacing: 2) {
                        ForEach(Array(b.chapters.enumerated()), id: \.offset) { i, c in
                            let f = c.goal.map { min(1, Double(c.words) / Double(max($0, 1))) } ?? (c.words > 0 ? 1 : 0)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2).fill(LW.line)
                                    RoundedRectangle(cornerRadius: 2).fill(LW.accent).frame(width: geo.size.width * f)
                                }
                            }.frame(height: 12).help("Chapter \(i + 1): \(c.words.formatted())\(c.goal.map { " / \($0.formatted())" } ?? "") words")
                        }
                    }
                }
            }
            Text("Each square is a chapter, full when it reaches its word goal. A book bar is brass when its goal is met.").font(.caption2).foregroundStyle(LW.text3)
        }
    }
    func roman(_ n: Int) -> String { ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"].indices.contains(n) ? ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"][n] : "\(n)" }
}

struct RecentTile: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TileHeader(title: "Recently changed")
            ForEach(model.recentScenes, id: \.scene.id) { r in
                Button { model.section = .manuscript; model.select(scene: r.scene.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "pencil").foregroundStyle(LW.text3).frame(width: 14)
                        Text(r.scene.title).lineLimit(1).foregroundStyle(LW.text)
                        Spacer()
                        Text(r.date.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(LW.text3)
                    }.contentShape(Rectangle())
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
