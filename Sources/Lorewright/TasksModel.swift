import SwiftUI
import AppKit
import EventKit
import LorewrightCore

// Tasks of the open world and their sync with Reminders and Calendar (0.21 to 0.23).
// The rules are in LorewrightCore/Tasks.swift and TaskSync.swift; this file keeps the state, saves tasks.json and
// talks to EventKit. Sync is off unless the writer turns it on in the Privacy Center, and never for a confidential world.

/// What the Dashboard opens on. Decision 10.12.2026: the Dashboard, with "last section" as the other choice.
enum OpenOn: String, CaseIterable {
    case dashboard, lastSection
    static var current: OpenOn { OpenOn(rawValue: UserDefaults.standard.string(forKey: "openOn") ?? "") ?? .dashboard }
    var title: String { self == .dashboard ? "Dashboard" : "Last section" }
}

/// An event shown on the Dashboard's week: a writing session or milestone from the Lorewright calendar, or a busy
/// block from another calendar (no title kept).
struct CalendarItem: Identifiable, Equatable {
    enum Kind { case session, milestone, busy }
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var kind: Kind
}

/// Per-world sync switches, kept in world.json under "sync".
struct SyncSettings: Equatable {
    var reminders = false
    var calendar = false
    var busy = false
    /// Words written go into the notes of a past writing session (decision 10.12: only the number, no scene title).
    var logWords = true

    init(_ raw: JSONValue?) {
        let o = raw?.object ?? [:]
        reminders = o["reminders"]?.bool ?? false
        calendar = o["calendar"]?.bool ?? false
        busy = o["busy"]?.bool ?? false
        logWords = o["logWords"]?.bool ?? true
    }
    init() {}
    var json: JSONValue { .object(["reminders": .bool(reminders), "calendar": .bool(calendar), "busy": .bool(busy), "logWords": .bool(logWords)]) }
    var anyOn: Bool { reminders || calendar }
}

extension AppModel {
    // MARK: settings

    var syncSettings: SyncSettings {
        get { SyncSettings(world.raw["sync"]) }
        set { world.raw["sync"] = newValue.json; saveWorld() }
    }

    /// Sync that may run now: switched on, and the world is not confidential.
    var remindersOn: Bool { syncSettings.reminders && !confidential && !TaskBridge.fake }
    var calendarOn: Bool { syncSettings.calendar && !confidential && !TaskBridge.fake }

    /// The line at the foot of the sidebar.
    var leavesMacLine: String {
        let ai = aiSettings
        let aiOut = ai.enabled && ai.provider.company != nil && !confidential
        let s = syncSettings
        let rem = s.reminders && !confidential && TaskBridge.shared.reminderListIsCloud(tasks.reminderListID)
        let cal = s.calendar && !confidential && TaskBridge.shared.calendarIsCloud(tasks.calendarID)
        var parts: [String] = []
        if aiOut { parts.append("AI questions") }
        if rem && cal { parts.append("tasks and sessions") } else if rem { parts.append("tasks") } else if cal { parts.append("sessions") }
        if parts.isEmpty { return "Nothing leaves this Mac" }
        return parts.joined(separator: " and ").capitalizedFirst + " leave this Mac"
    }

    // MARK: tasks

    var openTasks: [WorldTask] { tasks.sorted.filter { !$0.done } }

    func saveTasks() {
        guard let store else { return }
        do { try store.save(tasks: tasks) } catch { message = "Tasks could not be saved: \(error.localizedDescription)" }
        scheduleTaskSync()
    }

    /// Adds a task and opens it in Tasks.
    @discardableResult
    func addTask(_ t: WorldTask, open: Bool = true) -> WorldTask {
        var t = t
        if t.kind == .milestone, t.link == nil, let b = currentBook { t.link = TaskLink(kind: "book", id: "\(b)", label: bookTitle(b)) }
        tasks.tasks.append(t)
        saveTasks()
        if open { selectedTaskID = t.id; section = .tasks }
        return t
    }

    func updateTask(_ id: String, _ change: (inout WorldTask) -> Void) {
        guard let i = tasks.tasks.firstIndex(where: { $0.id == id }) else { return }
        var t = tasks.tasks[i]
        change(&t)
        guard t != tasks.tasks[i] else { return }
        t.modified = Date()
        tasks.tasks[i] = t
        saveTasks()
    }

    func toggleDone(_ id: String) {
        updateTask(id) { $0.setDone(!$0.done) }
    }

    /// Deletes a task; its reminder goes too when `remote` (asked in the same alert).
    func deleteTask(_ id: String, remote: Bool) {
        guard let i = tasks.tasks.firstIndex(where: { $0.id == id }) else { return }
        let t = tasks.tasks.remove(at: i)
        if remote, let r = t.reminderID { tasks.pendingRemoteDeletes.append(r) }
        if let e = t.eventID { TaskBridge.shared.deleteEvent(e) }
        if selectedTaskID == id { selectedTaskID = nil }
        saveTasks()
    }

    func confirmDelete(_ t: WorldTask) {
        let a = NSAlert()
        a.messageText = "Delete “\(t.title)”?"
        a.informativeText = t.reminderID == nil ? "The task goes from this world. A backup of the world keeps it." :
            "The task goes from this world. Its reminder can stay in Reminders or go too."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        var box: NSButton?
        if t.reminderID != nil {
            let b = NSButton(checkboxWithTitle: "Also delete from Reminders", target: nil, action: nil); b.state = .on
            a.accessoryView = b; box = b
        }
        if a.runModal() == .alertFirstButtonReturn { deleteTask(t.id, remote: box?.state == .on) }
    }

    // MARK: making tasks from places in the world

    var currentBook: Int? { selectedScene?.book ?? sortedScenes.last?.book }

    func task(forScene id: String) {
        guard let sc = scenes.first(where: { $0.id == id }) else { return }
        addTask(WorldTask(title: "Revise “\(sc.title)”", kind: .revise, link: TaskLink(kind: "scene", id: sc.id, label: sc.title)))
    }

    func task(forIssue i: Issue) {
        let where_ = i.scene.flatMap { s in scenes.first { $0.id == s }?.title } ?? "world data"
        addTask(WorldTask(title: "Fix: \(i.message)", kind: .continuity, link: TaskLink(kind: "issue", id: i.id, label: "\(i.ruleTitle) · \(where_)")))
    }

    func task(forComment c: SceneComment) {
        let sc = scenes.first { $0.id == c.scene }?.title ?? "scene"
        addTask(WorldTask(title: c.text.count > 80 ? String(c.text.prefix(80)) + "…" : c.text, link: TaskLink(kind: "comment", id: c.id, label: "Comment in “\(sc)”")))
    }

    func task(forEntry id: String) {
        guard let e = entity(id) else { return }
        addTask(WorldTask(title: "Research: \(e.name)", kind: .research, link: TaskLink(kind: "entry", id: e.id, label: e.name)))
    }

    func taskReviewInbox() {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
        addTask(WorldTask(title: "Review \(openProposals.count) findings in the Import Inbox", kind: .importReview,
                          link: TaskLink(kind: "batch", id: "inbox", label: "Import Inbox"), due: tomorrow))
    }

    func task(forChapter book: Int, _ chapter: Int, goal: Int) {
        let words = chapterWords(book, chapter)
        var t = WorldTask(title: "Draft chapter \(chapter), \(goal.formatted()) words", link: TaskLink(kind: "chapter", id: "\(book):\(chapter)", label: "\(bookTitle(book)) · Ch. \(chapter)"))
        t.wordGoal = goal; t.wordStart = words
        addTask(t)
    }

    func chapterWords(_ book: Int, _ chapter: Int) -> Int {
        scenes.filter { $0.book == book && $0.chapter == chapter }.reduce(0) { $0 + $1.wordCount }
    }

    /// Opens the place a task points at.
    func open(link: TaskLink) {
        switch link.kind {
        case "scene": section = .manuscript; select(scene: link.id)
        case "chapter":
            let p = link.id.split(separator: ":").compactMap { Int($0) }
            if p.count == 2, let first = sortedScenes.first(where: { $0.book == p[0] && $0.chapter == p[1] }) { section = .manuscript; select(scene: first.id) }
        case "book":
            if let b = Int(link.id), let first = sortedScenes.first(where: { $0.book == b }) { section = .manuscript; select(scene: first.id) }
        case "entry": show(entity: link.id)
        case "issue":
            if let i = issues.first(where: { $0.id == link.id }) { goTo(issue: i) } else { section = .guardian }
        case "batch": section = .inbox
        case "comment":
            if let c = comments.first(where: { $0.id == link.id }) { section = .manuscript; select(scene: c.scene); commentFocus = c.id }
        default: break
        }
    }

    func linkExists(_ l: TaskLink) -> Bool {
        switch l.kind {
        case "scene": return scenes.contains { $0.id == l.id }
        case "entry": return entity(l.id) != nil
        case "comment": return comments.contains { $0.id == l.id }
        default: return true
        }
    }

    // MARK: closing by itself

    func autoCloseTasks() {
        guard store != nil, tasks.tasks.contains(where: { !$0.done && $0.link != nil }) else { return }
        var words: [String: Int] = [:]
        for t in tasks.tasks where !t.done && t.wordGoal != nil {
            guard let l = t.link else { continue }
            if l.kind == "chapter" {
                let p = l.id.split(separator: ":").compactMap { Int($0) }
                if p.count == 2 { words["chapter:\(l.id)"] = chapterWords(p[0], p[1]) }
            } else if l.kind == "book", let b = Int(l.id) {
                words["book:\(l.id)"] = scenes.filter { $0.book == b }.reduce(0) { $0 + $1.wordCount }
            } else if l.kind == "scene", let sc = scenes.first(where: { $0.id == l.id }) {
                words["scene:\(l.id)"] = sc.wordCount
            }
        }
        // the Guardian runs in the background on big worlds: a finding missing from an empty list is not proof of a fix
        let issueIDs = Set(openIssues.map(\.id))
        let checkIssues = !issues.isEmpty || scenes.isEmpty || !tasks.tasks.contains { $0.link?.kind == "issue" && !$0.done }
        var open = TaskAutoClose.Open(issues: checkIssues ? issueIDs : Set(tasks.tasks.compactMap { $0.link?.kind == "issue" ? $0.link?.id : nil }),
                                      batches: openProposals.isEmpty ? [] : ["inbox"],
                                      comments: Set(comments.filter { !$0.resolved }.map(\.id)), words: words)
        if proposals.isEmpty && importBatches.isEmpty { open.batches = Set(tasks.tasks.compactMap { $0.link?.kind == "batch" ? $0.link?.id : nil }) }
        var book = tasks
        if !TaskAutoClose.apply(&book, open: open).isEmpty { tasks = book; saveTasks() }
    }

    // MARK: sync

    func worldOpenedForTasks() {
        autoCloseTasks()
        // An ad hoc signed update is a new app to macOS: access granted to the old build is forgotten. Ask again
        // here, where the writer just opened a world with sync on, instead of failing quietly in the background.
        let b = TaskBridge.shared
        if !TaskBridge.fake, (remindersOn && EKEventStore.authorizationStatus(for: .reminder) == .notDetermined)
            || (calendarOn && EKEventStore.authorizationStatus(for: .event) == .notDetermined) {
            let askCal = calendarOn
            b.requestReminders { _ in
                if askCal { b.requestCalendar { _ in self.syncTasks() } } else { self.syncTasks() }
            }
        } else if remindersOn || calendarOn || TaskBridge.fake { syncTasks() }
        TaskBridge.shared.observeChanges(self)
    }

    func scheduleTaskSync() {
        guard remindersOn || calendarOn || TaskBridge.fake else { return }
        TaskBridge.shared.debounce { [weak self] in self?.syncTasks() }
    }

    /// Runs the two-way sync in the background, then takes the result on the main thread. Changes made here while it
    /// ran win: only fields the sync touched are taken.
    func syncTasks() {
        guard let store, !taskSyncing else { return }
        let rem = remindersOn || TaskBridge.fake, cal = calendarOn
        guard rem || cal else { return }
        taskSyncing = true
        let name = world.name, before = tasks, url = store.url
        let s = syncSettings
        let stats = (words: wordsToday, goal: dailyGoal)
        TaskBridge.shared.queue.async {
            var book = before
            var lines: [String] = []
            if rem {
                switch TaskBridge.shared.reminderStore(for: &book, worldName: name) {
                case .success(let st): lines.append(TaskSync.run(&book, store: st).summary)
                case .failure(let e): lines.append(e.localizedDescription)
                }
            }
            var events: [CalendarItem] = []
            if cal {
                do {
                    try TaskBridge.shared.syncMilestones(&book, worldName: name)
                    if s.logWords { TaskBridge.shared.logWords(stats.words, goal: stats.goal, calendarID: book.calendarID) }
                    events = TaskBridge.shared.week(calendarID: book.calendarID, busy: s.busy)
                } catch { lines.append(error.localizedDescription) }
            }
            DispatchQueue.main.async {
                self.taskSyncing = false
                guard self.store?.url == url else { return }
                // keep what the writer changed while the sync ran
                if self.tasks == before { self.tasks = book } else { self.tasks = Self.mergeAfterSync(current: self.tasks, before: before, synced: book) }
                try? store.save(tasks: self.tasks)
                self.calendarEvents = events
                self.taskSyncStatus = "Synced \(Date().formatted(date: .omitted, time: .shortened)) · " + lines.joined(separator: "; ")
            }
        }
    }

    static func mergeAfterSync(current: TaskBook, before: TaskBook, synced: TaskBook) -> TaskBook {
        var out = synced
        let old = Dictionary(before.tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let syncedIDs = Set(synced.tasks.map(\.id))
        for t in current.tasks {
            if let o = old[t.id], o == t { continue } // untouched here: the synced version stands
            if let i = out.tasks.firstIndex(where: { $0.id == t.id }) {
                var m = t; m.reminderID = out.tasks[i].reminderID; m.synced = out.tasks[i].synced; m.eventID = out.tasks[i].eventID
                m.removedRemotely = out.tasks[i].removedRemotely
                out.tasks[i] = m
            } else if !syncedIDs.contains(t.id) && old[t.id] == nil { out.tasks.append(t) } // new while syncing
        }
        // deleted here while syncing
        let now = Set(current.tasks.map(\.id))
        out.tasks.removeAll { old[$0.id] != nil && !now.contains($0.id) }
        out.pendingRemoteDeletes += current.pendingRemoteDeletes.filter { !before.pendingRemoteDeletes.contains($0) }
        return out
    }

    /// Turns a sync switch on, asking macOS for access first.
    func setSync(reminders: Bool? = nil, calendar: Bool? = nil, busy: Bool? = nil) {
        var s = syncSettings
        if let busy { s.busy = busy; syncSettings = s; syncTasks(); return }
        if let r = reminders {
            if !r { s.reminders = false; syncSettings = s; return }
            TaskBridge.shared.requestReminders { ok in
                if ok { var t = self.syncSettings; t.reminders = true; self.syncSettings = t; self.syncTasks() }
                else { self.message = "Lorewright has no access to Reminders. Allow it in System Settings › Privacy & Security › Reminders." }
            }
        }
        if let c = calendar {
            if !c { s.calendar = false; syncSettings = s; calendarEvents = []; return }
            TaskBridge.shared.requestCalendar { ok in
                if ok { var t = self.syncSettings; t.calendar = true; self.syncSettings = t; self.syncTasks() }
                else { self.message = "Lorewright has no access to Calendar. Allow it in System Settings › Privacy & Security › Calendars." }
            }
        }
    }

    /// Writing sessions in the Lorewright calendar.
    func planSessions(weekdays: Set<Int>, hour: Int, minute: Int, minutes: Int, until: Date, focus: String?) {
        let starts = SessionPlan.starts(weekdays: weekdays, hour: hour, minute: minute, from: Date(), until: until)
        var book = tasks
        do {
            let n = try TaskBridge.shared.addSessions(starts, minutes: minutes, title: "Writing: \(world.name)", focusScene: focus, book: &book, worldName: world.name)
            tasks = book; saveTasks()
            message = "\(n) writing session\(n == 1 ? "" : "s") added to the Lorewright calendar."
            syncTasks()
        } catch { message = "Writing sessions could not be added: \(error.localizedDescription)" }
    }

    /// Takes away the Reminders list and the Lorewright calendar made for this world. Tasks stay in tasks.json.
    func removeSyncedItems() {
        let a = NSAlert()
        a.messageText = "Remove Lorewright items from Reminders and Calendar?"
        a.informativeText = "The Reminders list of \(world.name) and its writing sessions and milestones in the Lorewright calendar are deleted on this Mac and, with iCloud, on your other devices. Your tasks stay in Lorewright. This cannot be undone in Reminders or Calendar."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var s = syncSettings; s.reminders = false; s.calendar = false; syncSettings = s
        var book = tasks
        TaskBridge.shared.removeAll(&book)
        for i in book.tasks.indices { book.tasks[i].reminderID = nil; book.tasks[i].synced = nil; book.tasks[i].eventID = nil; book.tasks[i].removedRemotely = false }
        tasks = book; calendarEvents = []
        try? store?.save(tasks: tasks)
        taskSyncStatus = nil
    }

    // MARK: Dashboard numbers

    var writingStats: WritingStats {
        let url = store?.url.appendingPathComponent("history/progress.json")
        let map = url.flatMap { try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: $0)) } ?? [:]
        _ = todayBaseline
        return WritingStats.make(baselines: map, total: totalWords, goal: dailyGoal)
    }

    struct BookProgress: Identifiable {
        var id: Int
        var title: String
        var words: Int
        var goal: Int?
        var chapters: [(words: Int, goal: Int?)]
        var parts: Int
    }

    var bookProgress: [BookProgress] {
        let raw = world.raw["books"]?.array ?? []
        let books = Set(scenes.map(\.book)).sorted()
        return books.map { b in
            let o = raw.first { Int($0.object?["number"]?.number ?? -1) == b }?.object
            let chGoals: [Int: Int] = Dictionary((o?["parts"]?.array ?? []).flatMap { $0.object?["chapters"]?.array ?? [] }.compactMap { c -> (Int, Int)? in
                guard let n = c.object?["number"]?.number, let g = c.object?["goal"]?.number else { return nil }
                return (Int(n), Int(g))
            }, uniquingKeysWith: { a, _ in a })
            let chs = Set(scenes.filter { $0.book == b }.map(\.chapter)).sorted()
            return BookProgress(id: b, title: bookTitles[b] ?? "Book \(b)", words: scenes.filter { $0.book == b }.reduce(0) { $0 + $1.wordCount },
                                goal: (o?["goal"]?.number).map { Int($0) },
                                chapters: chs.map { (chapterWords(b, $0), chGoals[$0]) }, parts: o?["parts"]?.array?.count ?? 0)
        }
    }

    /// Scenes by the time their file last changed, newest first.
    var recentScenes: [(scene: Scene, date: Date)] {
        guard let s = store else { return [] }
        return scenes.compactMap { sc -> (Scene, Date)? in
            let u = s.manuscriptURL.appendingPathComponent(sc.fileName)
            guard let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
            return (sc, d)
        }.sorted { $0.1 > $1.1 }.prefix(5).map { ($0.0, $0.1) }
    }

    /// The scene the writer worked on last: the selected one in this session, otherwise the last changed file.
    var storyScene: Scene? { recentScenes.first?.scene ?? selectedScene }

    // MARK: lorewright:// links from Reminders and Calendar

    func handle(url: URL) {
        guard url.scheme == "lorewright" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host {
        case "task":
            if let id = parts.first, tasks.tasks.contains(where: { $0.id == id }) { selectedTaskID = id; section = .tasks }
        case "scene":
            if let id = parts.first, scenes.contains(where: { $0.id == id }) { section = .manuscript; select(scene: id) }
        case "dashboard": section = .dashboard
        default: break
        }
    }
}

// MARK: - EventKit

/// The only code that talks to Reminders and Calendar. Reads and writes the Reminders list made for each world and the
/// one calendar named Lorewright; other calendars are read only for busy times, and only when the writer allows it.
final class TaskBridge {
    static let shared = TaskBridge()
    /// `--tasks-fake-store`: sync against a list in memory, so tests never touch the writer's Reminders.
    static let fake = CommandLine.arguments.contains("--tasks-fake-store")
    let queue = DispatchQueue(label: "lorewright.tasks.sync")
    private lazy var store = EKEventStore()
    private let memory = MemoryReminderStore()
    private var pending: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    func debounce(_ f: @escaping () -> Void) {
        pending?.cancel()
        let w = DispatchWorkItem(block: f)
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    func observeChanges(_ model: AppModel) {
        guard observer == nil, !Self.fake else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak model] _ in
            guard let model, model.remindersOn || model.calendarOn else { return }
            self.debounce { model.syncTasks() }
        }
    }

    // access

    func requestReminders(_ done: @escaping (Bool) -> Void) {
        if Self.fake { done(true); return }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess { done(true); return }
        store.requestFullAccessToReminders { ok, _ in DispatchQueue.main.async { done(ok) } }
    }

    func requestCalendar(_ done: @escaping (Bool) -> Void) {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { done(true); return }
        store.requestFullAccessToEvents { ok, _ in DispatchQueue.main.async { done(ok) } }
    }

    /// For `--sync-test`: the Reminders list of a world, read and written the way sync does.
    func list(_ id: String?) -> EKReminderList? {
        guard remindersAllowed, let id, let c = store.calendar(withIdentifier: id) else { return nil }
        return EKReminderList(store: store, list: c)
    }
    func eventExists(_ id: String?) -> Bool { id.flatMap { store.event(withIdentifier: $0) } != nil }
    func calendarExists(_ id: String?) -> Bool { id.flatMap { store.calendar(withIdentifier: $0) } != nil }

    var remindersAllowed: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    var calendarAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func reminderListIsCloud(_ id: String?) -> Bool {
        guard remindersAllowed, let id, let c = store.calendar(withIdentifier: id) else { return remindersAllowed }
        return c.source.sourceType != .local
    }
    func calendarIsCloud(_ id: String?) -> Bool {
        guard calendarAllowed, let id, let c = store.calendar(withIdentifier: id) else { return calendarAllowed }
        return c.source.sourceType != .local
    }
    func listTitle(_ id: String?) -> String? {
        guard let id, let c = store.calendar(withIdentifier: id) else { return nil }
        return "\(c.title) (\(c.source.title))"
    }

    // Reminders

    enum BridgeError: LocalizedError {
        case noAccess(String), noSource
        var errorDescription: String? {
            switch self {
            case .noAccess(let what): return "Lorewright has no access to \(what). Allow it in System Settings › Privacy & Security."
            case .noSource: return "There is no account for a new list on this Mac (iCloud or On My Mac)."
            }
        }
    }

    func reminderStore(for book: inout TaskBook, worldName: String) -> Result<ReminderStore, Error> {
        if Self.fake { return .success(memory) }
        guard remindersAllowed else { return .failure(BridgeError.noAccess("Reminders")) }
        if let id = book.reminderListID, let c = store.calendar(withIdentifier: id) { return .success(EKReminderList(store: store, list: c)) }
        // the list was deleted or never made: a new one, in the account new reminders go to
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = "Lorewright · \(worldName)"
        c.cgColor = NSColor(hex: 0x1F6470).cgColor
        guard let src = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else { return .failure(BridgeError.noSource) }
        c.source = src
        do { try store.saveCalendar(c, commit: true) } catch { return .failure(error) }
        book.reminderListID = c.calendarIdentifier
        // tasks of a deleted list start again
        for i in book.tasks.indices { book.tasks[i].reminderID = nil; book.tasks[i].synced = nil }
        return .success(EKReminderList(store: store, list: c))
    }

    // Calendar

    private func lorewrightCalendar(_ book: inout TaskBook) throws -> EKCalendar {
        guard calendarAllowed else { throw BridgeError.noAccess("Calendar") }
        if let id = book.calendarID, let c = store.calendar(withIdentifier: id) { return c }
        if let c = store.calendars(for: .event).first(where: { $0.title == "Lorewright" && $0.allowsContentModifications }) { book.calendarID = c.calendarIdentifier; return c }
        let c = EKCalendar(for: .event, eventStore: store)
        c.title = "Lorewright"
        c.cgColor = NSColor(hex: 0x1F6470).cgColor
        guard let src = store.defaultCalendarForNewEvents?.source ?? store.sources.first(where: { $0.sourceType == .local }) else { throw BridgeError.noSource }
        c.source = src
        try store.saveCalendar(c, commit: true)
        book.calendarID = c.calendarIdentifier
        return c
    }

    /// Milestones with a due day become all-day events; a done or undated milestone loses its event.
    func syncMilestones(_ book: inout TaskBook, worldName: String) throws {
        let cal = try lorewrightCalendar(&book)
        for i in book.tasks.indices where book.tasks[i].kind == .milestone || book.tasks[i].eventID != nil {
            let t = book.tasks[i]
            let existing = t.eventID.flatMap { store.event(withIdentifier: $0) }
            guard t.kind == .milestone, let due = t.due, !t.done else {
                if let e = existing { try? store.remove(e, span: .thisEvent, commit: false) }
                book.tasks[i].eventID = nil; continue
            }
            let e = existing ?? EKEvent(eventStore: store)
            if existing == nil { e.calendar = cal }
            let day = Calendar.current.startOfDay(for: due)
            // moved in Calendar: the new day comes back to the task
            if existing != nil, let s = e.startDate, !Calendar.current.isDate(s, inSameDayAs: day), let lm = e.lastModifiedDate, lm > t.modified {
                book.tasks[i].due = Calendar.current.startOfDay(for: s); book.tasks[i].modified = lm
                continue
            }
            e.title = t.title; e.isAllDay = true; e.startDate = day; e.endDate = day
            e.url = t.url; e.notes = "\(worldName) · milestone in Lorewright"
            if existing == nil { e.alarms = [EKAlarm(relativeOffset: -7 * 86400), EKAlarm(relativeOffset: -86400)] }
            try store.save(e, span: .thisEvent, commit: false)
            book.tasks[i].eventID = e.eventIdentifier
        }
        try store.commit()
    }

    func addSessions(_ starts: [Date], minutes: Int, title: String, focusScene: String?, book: inout TaskBook, worldName: String) throws -> Int {
        let cal = try lorewrightCalendar(&book)
        for s in starts {
            let e = EKEvent(eventStore: store)
            e.calendar = cal; e.title = title; e.startDate = s; e.endDate = s.addingTimeInterval(TimeInterval(minutes * 60))
            e.url = URL(string: focusScene.map { "lorewright://scene/\($0)" } ?? "lorewright://dashboard")
            e.notes = "Writing session planned in Lorewright for \(worldName)."
            e.alarms = [EKAlarm(relativeOffset: -300)]
            try store.save(e, span: .thisEvent, commit: false)
        }
        try store.commit()
        return starts.count
    }

    /// The words written today go into today's finished session, once (decision 10.12: number only).
    func logWords(_ words: Int, goal: Int, calendarID: String?) {
        guard words > 0, let id = calendarID, let cal = store.calendar(withIdentifier: id) else { return }
        let now = Date(), start = Calendar.current.startOfDay(for: now)
        let p = store.predicateForEvents(withStart: start, end: now, calendars: [cal])
        guard let e = store.events(matching: p).filter({ !$0.isAllDay && $0.endDate <= now && $0.title.hasPrefix("Writing:") }).last else { return }
        let line = "Written today: \(words.formatted()) words" + (goal > 0 ? " of \(goal.formatted())" : "")
        var notes = (e.notes ?? "").components(separatedBy: "\n").filter { !$0.hasPrefix("Written today:") }
        notes.append(line)
        let joined = notes.joined(separator: "\n")
        guard joined != e.notes else { return }
        e.notes = joined
        try? store.save(e, span: .thisEvent, commit: true)
    }

    /// Seven days from Monday of this week: sessions and milestones from the Lorewright calendar, busy blocks from others.
    func week(calendarID: String?, busy: Bool) -> [CalendarItem] {
        guard calendarAllowed else { return [] }
        var c = Calendar.current; c.firstWeekday = 2
        guard let start = c.dateInterval(of: .weekOfYear, for: Date())?.start, let end = c.date(byAdding: .day, value: 7, to: start) else { return [] }
        var cals: [EKCalendar] = []
        if let id = calendarID, let lw = store.calendar(withIdentifier: id) { cals.append(lw) }
        if busy { cals += store.calendars(for: .event).filter { $0.calendarIdentifier != calendarID } }
        guard !cals.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: cals)).map { e in
            let mine = e.calendar.calendarIdentifier == calendarID
            let kind: CalendarItem.Kind = !mine ? .busy : (e.isAllDay ? .milestone : .session)
            return CalendarItem(id: e.eventIdentifier ?? UUID().uuidString, title: mine ? e.title : "Busy", start: e.startDate, end: e.endDate, allDay: e.isAllDay, kind: kind)
        }.filter { !($0.kind == .busy && $0.allDay) }
    }

    func deleteEvent(_ id: String) {
        guard calendarAllowed, let e = store.event(withIdentifier: id) else { return }
        try? store.remove(e, span: .thisEvent, commit: true)
    }

    func removeAll(_ book: inout TaskBook) {
        if Self.fake { memory.items = [:]; return }
        if remindersAllowed, let id = book.reminderListID, let c = store.calendar(withIdentifier: id) { try? store.removeCalendar(c, commit: true) }
        if calendarAllowed {
            for t in book.tasks { if let e = t.eventID.flatMap({ store.event(withIdentifier: $0) }) { try? store.remove(e, span: .thisEvent, commit: false) } }
            if let id = book.calendarID, let cal = store.calendar(withIdentifier: id) {
                // only this world's sessions: the calendar is shared by every world
                let p = store.predicateForEvents(withStart: Date().addingTimeInterval(-365 * 86400), end: Date().addingTimeInterval(2 * 365 * 86400), calendars: [cal])
                for e in store.events(matching: p) where e.notes?.contains("in Lorewright for") == true && e.title.hasPrefix("Writing:") { try? store.remove(e, span: .thisEvent, commit: false) }
            }
            try? store.commit()
        }
        book.reminderListID = nil
    }
}

/// A Reminders list as a ReminderStore. Called on the sync queue.
final class EKReminderList: ReminderStore {
    let store: EKEventStore
    let list: EKCalendar
    init(store: EKEventStore, list: EKCalendar) { self.store = store; self.list = list }

    func fetch() throws -> [RemoteReminder] {
        let sem = DispatchSemaphore(value: 0)
        var out: [EKReminder] = []
        store.fetchReminders(matching: store.predicateForReminders(in: [list])) { r in out = r ?? []; sem.signal() }
        sem.wait()
        return out.map { r in
            RemoteReminder(id: r.calendarItemIdentifier, fields: Self.fields(r), url: r.url, modified: r.lastModifiedDate)
        }
    }

    static func fields(_ r: EKReminder) -> TaskFields {
        let dc = r.dueDateComponents
        let hasTime = dc?.hour != nil
        var due: Date?
        if var dc { dc.calendar = dc.calendar ?? Calendar.current; due = dc.date }
        return TaskFields(title: r.title ?? "", notes: r.notes ?? "", due: due, dueHasTime: hasTime,
                          alert: r.alarms?.first?.absoluteDate, priority: r.priority, done: r.isCompleted)
    }

    private func apply(_ f: TaskFields, to r: EKReminder) {
        r.title = f.title
        r.notes = f.notes.isEmpty ? nil : f.notes
        if let d = f.due {
            r.dueDateComponents = Calendar.current.dateComponents(f.dueHasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: d)
        } else { r.dueDateComponents = nil }
        r.alarms?.forEach { r.removeAlarm($0) }
        if let a = f.alert { r.addAlarm(EKAlarm(absoluteDate: a)) }
        r.priority = f.priority
        r.isCompleted = f.done
    }

    func create(_ fields: TaskFields, url: URL) throws -> String {
        let r = EKReminder(eventStore: store)
        r.calendar = list
        apply(fields, to: r)
        r.url = url
        try store.save(r, commit: true)
        return r.calendarItemIdentifier
    }

    func update(id: String, _ fields: TaskFields) throws {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        apply(fields, to: r)
        try store.save(r, commit: true)
    }

    func delete(id: String) throws {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        try store.remove(r, commit: true)
    }
}
