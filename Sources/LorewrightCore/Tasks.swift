import Foundation

// MARK: - Tasks of a world (0.21)
//
// A writer's to-do items live with the world, in tasks.json next to comments.json, so they travel with backups and
// snapshots. A task can point at a place in the world (scene, chapter, Codex entry, Guardian finding, import batch,
// comment). Syncing with Reminders and Calendar is in TaskSync.swift and is off unless the writer turns it on.

public enum TaskKind: String, Codable, CaseIterable, Sendable {
    case write, revise, continuity, research
    case importReview = "import"
    case milestone

    public var title: String {
        switch self {
        case .write: return "Write"
        case .revise: return "Revise"
        case .continuity: return "Continuity"
        case .research: return "Research"
        case .importReview: return "Import"
        case .milestone: return "Milestone"
        }
    }
    public var symbol: String {
        switch self {
        case .write: return "pencil"
        case .revise: return "pencil.and.outline"
        case .continuity: return "checkmark.shield"
        case .research: return "magnifyingglass"
        case .importReview: return "tray.and.arrow.down"
        case .milestone: return "flag"
        }
    }
}

/// Where a task points. `kind` is scene, chapter, book, entry, issue, batch or comment; `id` is that object's id
/// (a chapter is "book:chapter", an issue is Issue.id).
public struct TaskLink: Codable, Equatable, Hashable, Sendable {
    public var kind: String
    public var id: String
    public var label: String
    public init(kind: String, id: String, label: String) { self.kind = kind; self.id = id; self.label = label }
}

/// The values both sides of a sync agree on; kept after every sync so the next one can tell which side changed a field.
public struct TaskFields: Codable, Equatable, Sendable {
    public var title: String
    public var notes: String
    public var due: Date?
    public var dueHasTime: Bool
    public var alert: Date?
    public var priority: Int
    public var done: Bool
    public init(title: String, notes: String, due: Date?, dueHasTime: Bool, alert: Date?, priority: Int, done: Bool) {
        self.title = title; self.notes = notes; self.due = due; self.dueHasTime = dueHasTime; self.alert = alert
        self.priority = priority; self.done = done
    }
}

public struct WorldTask: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var notes: String = ""
    public var kind: TaskKind = .write
    public var link: TaskLink?
    public var due: Date?
    /// false: the task is due on that day, at no particular time.
    public var dueHasTime: Bool = false
    public var alert: Date?
    /// nil, "daily", "weekdays" or "weekly".
    public var repeatRule: String?
    /// As in Reminders: 0 none, 1 high, 5 medium, 9 low.
    public var priority: Int = 0
    public var done: Bool = false
    public var completed: Date?
    public var created: Date
    public var modified: Date
    /// Why the app closed it by itself: "guardian", "inbox", "goal", "comment".
    public var closedBy: String?
    /// For a Write task with a word goal: words of the linked chapter or book when the task was made, and the goal.
    public var wordGoal: Int?
    public var wordStart: Int?
    /// Close by itself when the word goal is reached.
    public var closeAtGoal: Bool = true
    /// The reminder this task is kept in step with, and the values both sides agreed on at the last sync.
    public var reminderID: String?
    public var synced: TaskFields?
    /// The calendar event of a milestone.
    public var eventID: String?
    /// The reminder was deleted in Reminders: the task stays, the writer decides.
    public var removedRemotely: Bool = false
    /// Made in Reminders (on an iPhone, say), not in Lorewright.
    public var fromReminders: Bool = false
    /// The writer chose to keep this task out of Reminders.
    public var localOnly: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, title, notes, kind, link, due, dueHasTime, alert, repeatRule, priority, done, completed, created, modified, closedBy
        case wordGoal, wordStart, closeAtGoal, reminderID, synced, eventID, removedRemotely, fromReminders, localOnly
    }

    /// Every field but id and title may be missing, so a tasks.json from an older or newer version still opens.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        kind = (try? c.decodeIfPresent(TaskKind.self, forKey: .kind)) ?? .write
        link = try? c.decodeIfPresent(TaskLink.self, forKey: .link)
        due = try c.decodeIfPresent(Date.self, forKey: .due)
        dueHasTime = try c.decodeIfPresent(Bool.self, forKey: .dueHasTime) ?? false
        alert = try c.decodeIfPresent(Date.self, forKey: .alert)
        repeatRule = try c.decodeIfPresent(String.self, forKey: .repeatRule)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        completed = try c.decodeIfPresent(Date.self, forKey: .completed)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? created
        closedBy = try c.decodeIfPresent(String.self, forKey: .closedBy)
        wordGoal = try c.decodeIfPresent(Int.self, forKey: .wordGoal)
        wordStart = try c.decodeIfPresent(Int.self, forKey: .wordStart)
        closeAtGoal = try c.decodeIfPresent(Bool.self, forKey: .closeAtGoal) ?? true
        reminderID = try c.decodeIfPresent(String.self, forKey: .reminderID)
        synced = try? c.decodeIfPresent(TaskFields.self, forKey: .synced)
        eventID = try c.decodeIfPresent(String.self, forKey: .eventID)
        removedRemotely = try c.decodeIfPresent(Bool.self, forKey: .removedRemotely) ?? false
        fromReminders = try c.decodeIfPresent(Bool.self, forKey: .fromReminders) ?? false
        localOnly = try c.decodeIfPresent(Bool.self, forKey: .localOnly) ?? false
    }

    public init(id: String = UUID().uuidString, title: String, kind: TaskKind = .write, link: TaskLink? = nil,
                due: Date? = nil, dueHasTime: Bool = false, notes: String = "", priority: Int = 0, now: Date = Date()) {
        self.id = id; self.title = title; self.kind = kind; self.link = link; self.due = due; self.dueHasTime = dueHasTime
        self.notes = notes; self.priority = priority; created = now; modified = now
    }

    public var fields: TaskFields {
        get { TaskFields(title: title, notes: notes, due: due, dueHasTime: dueHasTime, alert: alert, priority: priority, done: done) }
        set {
            title = newValue.title; notes = newValue.notes; due = newValue.due; dueHasTime = newValue.dueHasTime
            alert = newValue.alert; priority = newValue.priority
            if newValue.done != done { done = newValue.done; completed = done ? (completed ?? Date()) : nil }
        }
    }

    public mutating func setDone(_ d: Bool, by: String? = nil, now: Date = Date()) {
        guard d != done else { return }
        done = d; completed = d ? now : nil; closedBy = d ? by : nil; modified = now
    }

    public var url: URL { URL(string: "lorewright://task/\(id)")! }
}

/// tasks.json: the tasks, the Reminders list chosen for this world, and reminders deleted here that Reminders still has.
public struct TaskBook: Codable, Equatable, Sendable {
    public var tasks: [WorldTask] = []
    public var reminderListID: String?
    public var calendarID: String?
    public var pendingRemoteDeletes: [String] = []
    /// Only in the sample world's tasks.json: the day its dates were written for. A copy moves every date by the
    /// days between this and the day it is made, so the sample's tasks are due this week, not in December 2026.
    public var sampleAnchor: Date?
    public init(tasks: [WorldTask] = []) { self.tasks = tasks }

    /// Moves due dates, alerts and history so `sampleAnchor` lands on `day`, then forgets the anchor.
    public mutating func rebaseSample(to day: Date, calendar: Calendar = .current) {
        guard let a = sampleAnchor else { return }
        let n = calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: day)).day ?? 0
        func move(_ d: Date?) -> Date? { d.flatMap { calendar.date(byAdding: .day, value: n, to: $0) } }
        for i in tasks.indices {
            tasks[i].due = move(tasks[i].due); tasks[i].alert = move(tasks[i].alert); tasks[i].completed = move(tasks[i].completed)
            tasks[i].created = move(tasks[i].created) ?? tasks[i].created; tasks[i].modified = move(tasks[i].modified) ?? tasks[i].modified
        }
        sampleAnchor = nil
    }

    enum CodingKeys: String, CodingKey { case tasks, reminderListID, calendarID, pendingRemoteDeletes, sampleAnchor }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        // one broken task does not take the others with it
        tasks = (try c.decodeIfPresent([Lenient<WorldTask>].self, forKey: .tasks) ?? []).compactMap(\.value)
        reminderListID = try c.decodeIfPresent(String.self, forKey: .reminderListID)
        calendarID = try c.decodeIfPresent(String.self, forKey: .calendarID)
        pendingRemoteDeletes = try c.decodeIfPresent([String].self, forKey: .pendingRemoteDeletes) ?? []
        sampleAnchor = try c.decodeIfPresent(Date.self, forKey: .sampleAnchor)
    }

    public static let doneKeptDays = 30

    /// Open tasks first by due date (no date last), then done ones, newest first.
    public var sorted: [WorldTask] {
        tasks.sorted { a, b in
            if a.done != b.done { return !a.done }
            if a.done { return (a.completed ?? a.modified) > (b.completed ?? b.modified) }
            switch (a.due, b.due) {
            case let (x?, y?): return x == y ? a.priority.ranked < b.priority.ranked : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.created < b.created
            }
        }
    }
}

private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws { value = try? T(from: d) }
}

private extension Int {
    /// 1 high first, then 5, 9, then none.
    var ranked: Int { self == 0 ? 10 : self }
}

public enum TaskGroup: String, CaseIterable, Sendable {
    case overdue = "Overdue", today = "Today", upcoming = "Upcoming", someday = "Someday", done = "Done"

    public static func of(_ t: WorldTask, now: Date = Date(), calendar: Calendar = .current) -> TaskGroup {
        if t.done { return .done }
        guard let d = t.due else { return .someday }
        // by day, as Reminders groups them: a task due at 09:00 is still Today at 10:00
        if d < calendar.startOfDay(for: now) { return .overdue }
        if calendar.isDate(d, inSameDayAs: now) { return .today }
        return .upcoming
    }
}

public extension ProjectStore {
    var tasksURL: URL { url.appendingPathComponent("tasks.json") }

    func loadTasks() -> TaskBook {
        guard let d = try? Data(contentsOf: tasksURL) else { return TaskBook() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(TaskBook.self, from: d)) ?? TaskBook()
    }

    func save(tasks: TaskBook) throws {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(tasks).write(to: tasksURL, options: .atomic)
    }
}

// MARK: - Quick add

/// "Revise The Iron Maw tomorrow 9am #revise" → title, kind, due date and a link to the scene it names.
/// Plain English rules only, no model: words for days, a time, a #kind and a scene title found in the text.
public struct QuickAdd: Equatable, Sendable {
    public var title: String
    public var kind: TaskKind
    public var due: Date?
    public var dueHasTime: Bool
    public var link: TaskLink?
    public var priority: Int

    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current,
                             scenes: [(id: String, title: String)] = []) -> QuickAdd {
        var s = " " + text + " "
        var kind = TaskKind.write
        for k in TaskKind.allCases {
            let tag = "#" + k.rawValue
            if let r = s.range(of: tag, options: .caseInsensitive) { kind = k; s.removeSubrange(r) }
        }
        var priority = 0
        if let r = s.range(of: #"\s!(high|1)\b"#, options: [.regularExpression, .caseInsensitive]) { priority = 1; s.replaceSubrange(r, with: " ") }
        else if let r = s.range(of: #"\s!(medium|med|2)\b"#, options: [.regularExpression, .caseInsensitive]) { priority = 5; s.replaceSubrange(r, with: " ") }
        else if let r = s.range(of: #"\s!(low|3)\b"#, options: [.regularExpression, .caseInsensitive]) { priority = 9; s.replaceSubrange(r, with: " ") }

        let today = calendar.startOfDay(for: now)
        var day: Date?
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        if let r = s.range(of: #"\s(on\s)?(today|tonight)\b"#, options: [.regularExpression, .caseInsensitive]) {
            day = today; s.replaceSubrange(r, with: " ")
        } else if let r = s.range(of: #"\s(on\s)?tomorrow\b"#, options: [.regularExpression, .caseInsensitive]) {
            day = calendar.date(byAdding: .day, value: 1, to: today); s.replaceSubrange(r, with: " ")
        } else if let r = s.range(of: #"\snext week\b"#, options: [.regularExpression, .caseInsensitive]) {
            // the next Monday
            let wd = calendar.component(.weekday, from: today)
            day = calendar.date(byAdding: .day, value: (9 - wd) % 7 == 0 ? 7 : (9 - wd) % 7, to: today); s.replaceSubrange(r, with: " ")
        } else if let r = s.range(of: #"\s(on\s)?(next\s)?(sunday|monday|tuesday|wednesday|thursday|friday|saturday|sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)\b"#,
                                  options: [.regularExpression, .caseInsensitive]) {
            let word = s[r].lowercased().replacingOccurrences(of: "on ", with: "").replacingOccurrences(of: "next ", with: "")
                .trimmingCharacters(in: .whitespaces)
            if let idx = weekdays.firstIndex(where: { $0.hasPrefix(String(word.prefix(3))) }) {
                let wd = calendar.component(.weekday, from: today) - 1
                var ahead = (idx - wd + 7) % 7
                if ahead == 0 { ahead = 7 }
                day = calendar.date(byAdding: .day, value: ahead, to: today)
            }
            s.replaceSubrange(r, with: " ")
        } else if let r = s.range(of: #"\s(on\s)?(\d{1,2})\s(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b"#, options: [.regularExpression, .caseInsensitive]) {
            let parts = s[r].lowercased().replacingOccurrences(of: "on ", with: "").split(separator: " ")
            let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            if parts.count == 2, let d = Int(parts[0]), let m = months.firstIndex(of: String(parts[1].prefix(3))) {
                var c = calendar.dateComponents([.year], from: today); c.month = m + 1; c.day = d
                if var date = calendar.date(from: c) {
                    if date < today { c.year! += 1; date = calendar.date(from: c) ?? date }
                    day = date
                }
            }
            s.replaceSubrange(r, with: " ")
        }

        var hour: Int?, minute = 0
        if let r = s.range(of: #"\s(at\s)?(\d{1,2})(:(\d{2}))?\s?(am|pm)\b"#, options: [.regularExpression, .caseInsensitive]) {
            let t = s[r].lowercased().replacingOccurrences(of: "at ", with: "").replacingOccurrences(of: " ", with: "")
            let pm = t.hasSuffix("pm")
            let digits = t.dropLast(2).split(separator: ":")
            if var h = Int(digits.first ?? "") {
                if pm && h < 12 { h += 12 }
                if !pm && h == 12 { h = 0 }
                hour = h; minute = digits.count > 1 ? Int(digits[1]) ?? 0 : 0
            }
            s.replaceSubrange(r, with: " ")
        } else if let r = s.range(of: #"\s(at\s)?([01]?\d|2[0-3]):([0-5]\d)\b"#, options: [.regularExpression, .caseInsensitive]) {
            let t = s[r].lowercased().replacingOccurrences(of: "at ", with: "").trimmingCharacters(in: .whitespaces)
            let p = t.split(separator: ":")
            hour = Int(p[0]); minute = Int(p[1]) ?? 0
            s.replaceSubrange(r, with: " ")
        }
        if hour != nil && day == nil {
            day = today
            if let h = hour, let at = calendar.date(bySettingHour: h, minute: minute, second: 0, of: today), at < now {
                day = calendar.date(byAdding: .day, value: 1, to: today)
            }
        }
        var due = day
        if let d = day, let h = hour { due = calendar.date(bySettingHour: h, minute: minute, second: 0, of: d) }

        let title = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var link: TaskLink?
        let lower = title.lowercased()
        if let sc = scenes.filter({ !$0.title.isEmpty && lower.contains($0.title.lowercased()) }).max(by: { $0.title.count < $1.title.count }) {
            link = TaskLink(kind: "scene", id: sc.id, label: sc.title)
        }
        return QuickAdd(title: title, kind: kind, due: due, dueHasTime: hour != nil, link: link, priority: priority)
    }

    public func task(now: Date = Date()) -> WorldTask {
        var t = WorldTask(title: title.isEmpty ? "New Task" : title, kind: kind, link: link, due: due, dueHasTime: dueHasTime, priority: priority, now: now)
        if dueHasTime { t.alert = due }
        return t
    }
}

// MARK: - Closing by itself

public enum TaskAutoClose {
    /// What is still open in the world. A task linked to something that is no longer open closes by itself.
    public struct Open: Sendable {
        public var issues: Set<String>
        public var batches: Set<String>
        public var comments: Set<String>
        /// Words now in the object a word goal counts (key is the link's kind + ":" + id).
        public var words: [String: Int]
        public init(issues: Set<String>, batches: Set<String>, comments: Set<String>, words: [String: Int]) {
            self.issues = issues; self.batches = batches; self.comments = comments; self.words = words
        }
    }

    /// Closes the tasks whose finding was fixed, whose batch was reviewed, whose comment was resolved or whose word goal
    /// was reached. Returns the ids it closed.
    @discardableResult
    public static func apply(_ book: inout TaskBook, open: Open, now: Date = Date()) -> [String] {
        var closed: [String] = []
        for i in book.tasks.indices where !book.tasks[i].done {
            let t = book.tasks[i]
            var by: String?
            if let l = t.link {
                switch l.kind {
                case "issue" where !open.issues.contains(l.id): by = "guardian"
                case "batch" where !open.batches.contains(l.id): by = "inbox"
                case "comment" where !open.comments.contains(l.id): by = "comment"
                default: break
                }
                if by == nil, let goal = t.wordGoal, t.closeAtGoal, let w = open.words["\(l.kind):\(l.id)"], w - (t.wordStart ?? 0) >= goal {
                    by = "goal"
                }
            }
            if let by { book.tasks[i].setDone(true, by: by, now: now); closed.append(t.id) }
        }
        return closed
    }

    public static func closedByText(_ by: String?) -> String? {
        switch by {
        case "guardian": return "Closed by Guardian: the finding is gone"
        case "inbox": return "Closed: the import batch was reviewed"
        case "comment": return "Closed: the comment was resolved"
        case "goal": return "Closed: word goal reached"
        default: return nil
        }
    }
}

// MARK: - Dashboard numbers

public struct WritingStats: Equatable, Sendable {
    /// Words written on each of the last `days` days, oldest first, today last.
    public var days: [Int]
    public var today: Int
    public var streak: Int
    public var best: Int

    /// From history/progress.json (words in the manuscript when each day started) and today's total.
    public static func make(baselines: [String: Int], total: Int, goal: Int, now: Date = Date(), days n: Int = 14,
                            calendar: Calendar = .current) -> WritingStats {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar
        f.timeZone = calendar.timeZone
        let today = calendar.startOfDay(for: now)
        let keys = baselines.keys.sorted()
        // words on a day: next recorded start minus this day's start (or today's total for today)
        func written(_ d: Date) -> Int {
            let k = f.string(from: d)
            guard let start = baselines[k] else { return 0 }
            if calendar.isDate(d, inSameDayAs: today) { return max(0, total - start) }
            guard let next = keys.first(where: { $0 > k }), let end = baselines[next] else { return max(0, total - start) }
            return max(0, end - start)
        }
        var series: [Int] = []
        for i in stride(from: n - 1, through: 0, by: -1) {
            series.append(written(calendar.date(byAdding: .day, value: -i, to: today)!))
        }
        let t = series.last ?? 0
        var streak = 0, best = 0, run = 0
        if goal > 0 {
            // streak: days in a row up to yesterday, plus today once today's goal is met
            var d = calendar.date(byAdding: .day, value: -1, to: today)!
            while written(d) >= goal { streak += 1; d = calendar.date(byAdding: .day, value: -1, to: d)! }
            if t >= goal { streak += 1 }
            // best run over every recorded day
            if let first = keys.first, var d0 = f.date(from: first) {
                while d0 <= today {
                    if written(d0) >= goal { run += 1; best = max(best, run) } else { run = 0 }
                    d0 = calendar.date(byAdding: .day, value: 1, to: d0)!
                }
            }
        }
        return WritingStats(days: series, today: t, streak: streak, best: max(best, streak))
    }
}
