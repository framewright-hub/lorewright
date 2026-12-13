import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Tasks (0.21): the world's to-do list, grouped like Reminders, with quick add and a detail pane.

struct TasksView: View {
    @EnvironmentObject var model: AppModel
    @State private var quick = ""
    @State private var kindFilter: TaskKind?
    @FocusState private var quickFocus: Bool

    var parsed: QuickAdd { QuickAdd.parse(quick, scenes: model.scenes.map { ($0.id, $0.title) }) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("", selection: $kindFilter) {
                        Text("All").tag(TaskKind?.none)
                        ForEach(TaskKind.allCases, id: \.self) { k in Label(k.title, systemImage: k.symbol).tag(Optional(k)) }
                    }.labelsHidden().frame(width: 170)
                    Text("\(model.openTasks.count) open").foregroundStyle(LW.text2)
                    Spacer()
                    if model.remindersOn || model.calendarOn || TaskBridge.fake {
                        if model.taskSyncing { ProgressView().controlSize(.small) }
                        Button { model.syncTasks() } label: { Label("Sync Now", systemImage: "arrow.triangle.2.circlepath") }.disabled(model.taskSyncing)
                    } else {
                        Button("Sync with Reminders…") { SettingsNav.open(.privacy) }.buttonStyle(.link)
                            .help(model.confidential ? "This world is confidential: it never syncs." : "Off. Turn it on in Settings › Privacy.")
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "plus").foregroundStyle(LW.accent)
                    TextField("Add a task: Revise Sablemouth tomorrow 9am #revise", text: $quick)
                        .textFieldStyle(.plain).focused($quickFocus)
                        .onSubmit { addQuick() }
                    Text("⏎").foregroundStyle(LW.text3)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10).fill(LW.card))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(quickFocus ? LW.accent : LW.line))
                if !quick.trimmingCharacters(in: .whitespaces).isEmpty {
                    let p = parsed
                    Text([p.title, p.kind.title, p.due.map { $0.formatted(date: .abbreviated, time: p.dueHasTime ? .shortened : .omitted) } ?? "no date",
                          p.link.map { "Scene “\($0.label)”" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(LW.text2).padding(.leading, 4)
                }
                if let s = model.taskSyncStatus { Text(s).font(.caption2).foregroundStyle(LW.text3) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        let all = model.tasks.sorted.filter { kindFilter == nil || $0.kind == kindFilter }
                        if all.isEmpty {
                            Text("No tasks yet. Type one above, or use Add Task in the menu of a scene, a Codex entry, a Guardian finding or a comment.")
                                .foregroundStyle(LW.text3).padding(.vertical, 20)
                        }
                        ForEach(TaskGroup.allCases, id: \.self) { g in
                            let items = all.filter { TaskGroup.of($0) == g && (g != .done || recentDone($0)) }
                            if !items.isEmpty {
                                Text("\(g.rawValue.uppercased()) · \(items.count)").font(.system(size: 11, weight: .bold)).foregroundStyle(g == .overdue ? LW.danger : LW.text2)
                                    .padding(.top, 10)
                                ForEach(items) { t in TaskRow(task: t, compact: false) }
                            }
                        }
                    }.padding(12)
                }
                .background(RoundedRectangle(cornerRadius: 16).fill(LW.card))
            }
            .frame(maxWidth: .infinity)
            if let id = model.selectedTaskID, let t = model.tasks.tasks.first(where: { $0.id == id }) {
                TaskDetail(task: t).frame(width: 320).id(t.id)
            } else {
                Card { Text("Select a task to see and edit it.").foregroundStyle(LW.text3) }.frame(width: 320)
            }
        }
        .padding(16)
        .onAppear { model.autoCloseTasks() }
        .onChange(of: model.contentFocusRequest) { _, _ in DispatchQueue.main.async { quickFocus = true } }
    }

    func recentDone(_ t: WorldTask) -> Bool {
        (t.completed ?? t.modified) > Date().addingTimeInterval(-Double(TaskBook.doneKeptDays) * 86400)
    }

    func addQuick() {
        let q = quick.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        model.addTask(parsed.task())
        quick = ""
        quickFocus = true
    }
}

struct TaskRow: View {
    @EnvironmentObject var model: AppModel
    let task: WorldTask
    var compact: Bool

    var body: some View {
        let sel = !compact && model.selectedTaskID == task.id
        HStack(alignment: .top, spacing: 8) {
            Button { model.toggleDone(task.id) } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle").foregroundStyle(task.done ? LW.accent : LW.text2).font(.system(size: 15))
            }.buttonStyle(.plain).help(task.done ? "Mark as not done" : "Mark as done")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: task.kind.symbol).font(.caption).foregroundStyle(LW.text3)
                    Text(task.title).fontWeight(.medium).strikethrough(task.done).foregroundStyle(task.done ? LW.text2 : LW.text).lineLimit(2)
                    if task.priority == 1 { Text("!").fontWeight(.heavy).foregroundStyle(LW.danger) }
                }
                HStack(spacing: 6) {
                    if let d = task.due {
                        let g = TaskGroup.of(task)
                        Text(Self.dueText(d, hasTime: task.dueHasTime)).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .foregroundStyle(g == .overdue ? LW.danger : LW.text)
                            .background(Capsule().fill(g == .overdue ? LW.danger.opacity(0.15) : LW.accentBg))
                    }
                    if let l = task.link {
                        Button(l.label) { model.open(link: l) }.buttonStyle(.link).font(.caption2).lineLimit(1)
                        if !model.linkExists(l) { Text("missing").font(.caption2).foregroundStyle(LW.danger) }
                    }
                    if let g = task.wordGoal, let l = task.link, l.kind == "chapter" {
                        let p = l.id.split(separator: ":").compactMap { Int($0) }
                        if p.count == 2 { Text("\(max(0, model.chapterWords(p[0], p[1]) - (task.wordStart ?? 0)).formatted()) / \(g.formatted())").font(.caption2).foregroundStyle(LW.text2) }
                    }
                    syncMark
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(sel ? LW.accentBg : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { model.selectedTaskID = task.id; if compact { model.section = .tasks } }
        .contextMenu {
            Button(task.done ? "Mark as Not Done" : "Mark as Done") { model.toggleDone(task.id) }
            if let l = task.link { Button("Open \(l.label)") { model.open(link: l) } }
            Menu("Due") {
                Button("Today") { setDue(0) }
                Button("Tomorrow") { setDue(1) }
                Button("Next Week") { setDue(7) }
                Button("No Date") { model.updateTask(task.id) { $0.due = nil; $0.dueHasTime = false; $0.alert = nil } }
            }
            Divider()
            Button("Delete…", role: .destructive) { model.confirmDelete(task) }
        }
    }

    @ViewBuilder var syncMark: some View {
        if task.removedRemotely {
            Label("Removed from Reminders", systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(LW.danger)
        } else if task.reminderID != nil {
            Label(task.fromReminders ? "From Reminders" : (task.eventID != nil ? "Reminders · Calendar" : "Reminders"), systemImage: "arrow.triangle.2.circlepath")
                .font(.caption2).foregroundStyle(LW.text3).labelStyle(.titleAndIcon)
        }
    }

    func setDue(_ days: Int) {
        let d = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: Date()))
        model.updateTask(task.id) { $0.due = d; $0.dueHasTime = false; $0.alert = nil }
    }

    static func dueText(_ d: Date, hasTime: Bool) -> String {
        let c = Calendar.current
        let day: String
        if c.isDateInToday(d) { day = "Today" } else if c.isDateInTomorrow(d) { day = "Tomorrow" } else if c.isDateInYesterday(d) { day = "Yesterday" }
        else { day = d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        return hasTime ? "\(day) \(d.formatted(date: .omitted, time: .shortened))" : day
    }
}

struct TaskDetail: View {
    @EnvironmentObject var model: AppModel
    let task: WorldTask
    @State private var title = ""
    @State private var notes = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Title", text: $title, axis: .vertical).font(LW.serif(17, .bold)).textFieldStyle(.plain)
                    .onSubmit { commit() }
                Divider()
                row("Kind") {
                    Picker("", selection: Binding(get: { task.kind }, set: { k in model.updateTask(task.id) { $0.kind = k } })) {
                        ForEach(TaskKind.allCases, id: \.self) { k in Label(k.title, systemImage: k.symbol).tag(k) }
                    }.labelsHidden()
                }
                if let l = task.link {
                    row("Link") {
                        HStack {
                            Button(l.label) { model.open(link: l) }.buttonStyle(.link).lineLimit(2)
                            Spacer()
                            Button { model.updateTask(task.id) { $0.link = nil } } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(LW.text3).help("Remove the link")
                        }
                    }
                }
                row("Due") {
                    HStack {
                        Toggle("", isOn: Binding(get: { task.due != nil }, set: { on in
                            model.updateTask(task.id) { $0.due = on ? Calendar.current.startOfDay(for: Date()) : nil; if !on { $0.dueHasTime = false; $0.alert = nil } }
                        })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        if let d = task.due {
                            DatePicker("", selection: Binding(get: { d }, set: { v in model.updateTask(task.id) { $0.due = v; if $0.alert != nil { $0.alert = v } } }),
                                       displayedComponents: task.dueHasTime ? [.date, .hourAndMinute] : [.date]).labelsHidden()
                        }
                    }
                }
                if task.due != nil {
                    row("Time") {
                        Toggle("At a time, with an alert", isOn: Binding(get: { task.dueHasTime }, set: { on in
                            model.updateTask(task.id) { t in
                                t.dueHasTime = on
                                if on, let d = t.due { t.due = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: d); t.alert = t.due } else { t.alert = nil; t.due = t.due.map { Calendar.current.startOfDay(for: $0) } }
                            }
                        })).toggleStyle(.checkbox).font(.caption)
                    }
                }
                row("Priority") {
                    Picker("", selection: Binding(get: { task.priority }, set: { p in model.updateTask(task.id) { $0.priority = p } })) {
                        Text("None").tag(0); Text("Low").tag(9); Text("Medium").tag(5); Text("High").tag(1)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                if task.kind == .write || task.wordGoal != nil, let l = task.link, ["chapter", "book", "scene"].contains(l.kind) {
                    row("Word goal") {
                        HStack {
                            TextField("none", value: Binding(get: { task.wordGoal }, set: { g in model.updateTask(task.id) { t in
                                t.wordGoal = (g ?? 0) > 0 ? g : nil
                                if t.wordStart == nil { t.wordStart = currentWords(l) }
                            } }), format: .number).frame(width: 70)
                            Toggle("Close when reached", isOn: Binding(get: { task.closeAtGoal }, set: { v in model.updateTask(task.id) { $0.closeAtGoal = v } })).toggleStyle(.checkbox).font(.caption)
                        }
                    }
                }
                Text("Notes").font(.caption).foregroundStyle(LW.text2)
                TextEditor(text: $notes).font(.callout).frame(minHeight: 90).scrollContentBackground(.hidden)
                    .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(LW.canvas.opacity(0.4)))
                    .onChange(of: notes) { _, _ in model.updateTask(task.id) { $0.notes = notes } }
                if let why = TaskAutoClose.closedByText(task.closedBy), task.done {
                    Label(why, systemImage: "checkmark.seal").font(.caption).foregroundStyle(LW.accent)
                }
                Divider()
                syncBox
                HStack {
                    Text("Added \(task.created.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(LW.text3)
                    Spacer()
                    Button("Delete…", role: .destructive) { model.confirmDelete(task) }.controlSize(.small)
                }
            }.padding(14)
        }
        .background(RoundedRectangle(cornerRadius: 16).fill(LW.card))
        .onAppear { title = task.title; notes = task.notes }
        .onChange(of: title) { _, _ in commit() }
    }

    func commit() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t != task.title { model.updateTask(task.id) { $0.title = t } }
    }

    func currentWords(_ l: TaskLink) -> Int {
        switch l.kind {
        case "chapter":
            let p = l.id.split(separator: ":").compactMap { Int($0) }
            return p.count == 2 ? model.chapterWords(p[0], p[1]) : 0
        case "book": return model.scenes.filter { "\($0.book)" == l.id }.reduce(0) { $0 + $1.wordCount }
        default: return model.scenes.first { $0.id == l.id }?.wordCount ?? 0
        }
    }

    @ViewBuilder var syncBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.confidential {
                Label("Confidential world: tasks stay in Lorewright.", systemImage: "lock").font(.caption).foregroundStyle(LW.text2)
            } else if task.removedRemotely {
                Label("Deleted in Reminders. The task stays here.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(LW.danger)
                HStack {
                    Button("Put Back in Reminders") { model.updateTask(task.id) { $0.removedRemotely = false } }
                    Button("Keep Only Here") { model.updateTask(task.id) { $0.removedRemotely = false; $0.localOnly = true } }
                }.controlSize(.small)
            } else if task.localOnly {
                Label("Kept only in Lorewright", systemImage: "internaldrive").font(.caption).foregroundStyle(LW.text3)
                Button("Send to Reminders") { model.updateTask(task.id) { $0.localOnly = false } }.controlSize(.small)
            } else if task.reminderID != nil {
                Label(TaskBridge.shared.listTitle(model.tasks.reminderListID).map { "Reminders · \($0)" } ?? "In Reminders", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(LW.text2)
                if task.eventID != nil { Label("Calendar · Lorewright · all day", systemImage: "calendar").font(.caption).foregroundStyle(LW.text2) }
                if task.fromReminders { Text("Made in Reminders").font(.caption2).foregroundStyle(LW.text3) }
            } else if model.remindersOn {
                Label("Goes to Reminders at the next sync", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(LW.text2)
            } else {
                Label("Only in Lorewright. Reminders sync is off.", systemImage: "internaldrive").font(.caption).foregroundStyle(LW.text3)
            }
        }
    }

    func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption).foregroundStyle(LW.text2).frame(width: 66, alignment: .leading)
            c()
        }
    }
}

// MARK: - Privacy Center card

struct TaskSyncCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.syncSettings
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reminders and Calendar").font(.callout.weight(.semibold))
                if model.confidential {
                    Text("This world is confidential: its tasks never go to Reminders or Calendar. Items already there stay until you remove them.")
                        .font(.caption).foregroundStyle(LW.text2)
                }
                Toggle(isOn: Binding(get: { s.reminders }, set: { model.setSync(reminders: $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sync tasks with Reminders")
                        Text(TaskBridge.shared.listTitle(model.tasks.reminderListID).map { "List: \($0)" } ?? "A list named “Lorewright · \(model.world.name)” in the account new reminders go to.")
                            .font(.caption).foregroundStyle(LW.text2)
                    }
                }.disabled(model.confidential)
                Toggle(isOn: Binding(get: { s.calendar }, set: { model.setSync(calendar: $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Writing sessions and milestones in Calendar")
                        Text("A calendar named “Lorewright”, shared by your worlds.").font(.caption).foregroundStyle(LW.text2)
                    }
                }.disabled(model.confidential)
                Toggle("Show other calendars as Busy on the Dashboard", isOn: Binding(get: { s.busy }, set: { model.setSync(busy: $0) }))
                    .disabled(model.confidential || !s.calendar)
                Toggle("Write today's word count into finished writing sessions", isOn: Binding(get: { s.logWords }, set: { v in var t = model.syncSettings; t.logWords = v; model.syncSettings = t }))
                    .disabled(model.confidential || !s.calendar)
                Text("What leaves this Mac with iCloud: the titles, notes and dates of tasks you write, session times, milestones and, if the last switch is on, a word count. Never scene text, Codex entries or maps. With an On My Mac account nothing leaves.")
                    .font(.caption).foregroundStyle(LW.text3)
                if model.tasks.reminderListID != nil || model.tasks.calendarID != nil {
                    Button("Remove Lorewright Items from Reminders and Calendar…") { model.removeSyncedItems() }.controlSize(.small)
                }
            }
        }
    }
}
