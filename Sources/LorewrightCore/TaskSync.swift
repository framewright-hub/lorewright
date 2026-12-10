import Foundation

// MARK: - Keeping tasks in step with Reminders (0.22)
//
// The rules live here, without EventKit, so lw-check can test them against a store in memory. The app gives a real
// store (EventKitBridge.swift) that reads and writes only the Reminders list chosen for the world.
//
// Rules (docs: rnd/lorewright-plan-2026-12-10-dashboard, section 5):
// - each field on its own: the side that changed it since the last sync wins; when both did, the newer change wins;
// - a reminder deleted in Reminders never deletes the task: the task is marked removedRemotely and stops syncing;
// - a task deleted in Lorewright deletes its reminder only when the writer said so (pendingRemoteDeletes);
// - a reminder added in Reminders becomes a task without a link.

public struct RemoteReminder: Equatable, Sendable {
    public var id: String
    public var fields: TaskFields
    /// lorewright://task/<id> when Lorewright made it.
    public var url: URL?
    public var modified: Date?
    public init(id: String, fields: TaskFields, url: URL? = nil, modified: Date? = nil) {
        self.id = id; self.fields = fields; self.url = url; self.modified = modified
    }
}

public protocol ReminderStore: AnyObject {
    func fetch() throws -> [RemoteReminder]
    /// Returns the new reminder's id.
    func create(_ fields: TaskFields, url: URL) throws -> String
    func update(id: String, _ fields: TaskFields) throws
    func delete(id: String) throws
}

public struct SyncReport: Equatable, Sendable {
    public var created = 0, pushed = 0, pulled = 0, imported = 0, removedRemotely = 0, deleted = 0
    public var errors: [String] = []
    public init() {}
    public var summary: String {
        var p: [String] = []
        if created > 0 { p.append("\(created) added to Reminders") }
        if pushed > 0 { p.append("\(pushed) updated in Reminders") }
        if pulled > 0 { p.append("\(pulled) changed in Reminders") }
        if imported > 0 { p.append("\(imported) new from Reminders") }
        if removedRemotely > 0 { p.append("\(removedRemotely) removed in Reminders") }
        if deleted > 0 { p.append("\(deleted) deleted from Reminders") }
        if !errors.isEmpty { p.append("\(errors.count) failed") }
        return p.isEmpty ? "Up to date" : p.joined(separator: ", ")
    }
}

public enum TaskSync {
    /// Two-way sync of `book` with `store`. Never throws: problems go into the report and the task keeps its state.
    public static func run(_ book: inout TaskBook, store: ReminderStore, now: Date = Date()) -> SyncReport {
        var report = SyncReport()
        let remote: [RemoteReminder]
        do { remote = try store.fetch() } catch { report.errors.append("Reminders could not be read: \(error.localizedDescription)"); return report }
        // An empty list while several tasks point at it is far more likely a list not synced yet (a new Mac, iCloud
        // still loading) than a writer who deleted every reminder: nothing is marked removed, and the next sync tries again.
        let linked = book.tasks.filter { $0.reminderID != nil && !$0.removedRemotely && !$0.localOnly }.count
        if remote.isEmpty && linked >= 2 {
            report.errors.append("The Reminders list is empty on this Mac, so nothing was changed. If you emptied it on purpose, turn sync off and on again")
            return report
        }
        var byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // deletes the writer asked for
        for rid in book.pendingRemoteDeletes {
            if byID[rid] != nil {
                do { try store.delete(id: rid); byID[rid] = nil; report.deleted += 1 } catch { report.errors.append(error.localizedDescription); continue }
            }
        }
        book.pendingRemoteDeletes = []

        // a reminder made by Lorewright whose id we lost (a restored backup): match it by its lorewright:// link
        for i in book.tasks.indices where book.tasks[i].reminderID == nil && !book.tasks[i].removedRemotely && !book.tasks[i].localOnly {
            if let r = byID.values.first(where: { $0.url == book.tasks[i].url }) {
                book.tasks[i].reminderID = r.id; book.tasks[i].synced = r.fields
            }
        }

        var seen = Set<String>()
        for i in book.tasks.indices {
            var t = book.tasks[i]
            if t.removedRemotely || t.localOnly { continue }
            guard let rid = t.reminderID else {
                do {
                    let id = try store.create(t.fields, url: t.url)
                    t.reminderID = id; t.synced = t.fields; report.created += 1; seen.insert(id)
                } catch { report.errors.append("“\(t.title)”: \(error.localizedDescription)") }
                book.tasks[i] = t; continue
            }
            seen.insert(rid)
            guard let r = byID[rid] else {
                t.removedRemotely = true; t.reminderID = nil; t.synced = nil; report.removedRemotely += 1
                book.tasks[i] = t; continue
            }
            let base = t.synced ?? r.fields
            let localNewer = t.modified >= (r.modified ?? .distantPast)
            let merged = merge(base: base, local: t.fields, remote: r.fields, localNewer: localNewer)
            if merged != t.fields {
                let wasDone = t.done
                t.fields = merged; t.modified = now; report.pulled += 1
                if !wasDone && t.done { t.closedBy = nil }
            }
            if merged != r.fields {
                do { try store.update(id: rid, merged); report.pushed += 1 } catch { report.errors.append("“\(t.title)”: \(error.localizedDescription)"); book.tasks[i] = t; continue }
            }
            t.synced = merged
            book.tasks[i] = t
        }

        // new in Reminders
        let known = Set(book.tasks.compactMap(\.reminderID))
        for r in remote where !seen.contains(r.id) && !known.contains(r.id) && byID[r.id] != nil {
            if let u = r.url, u.scheme == "lorewright" { continue } // a task of ours deleted here before the delete reached Reminders
            var t = WorldTask(title: r.fields.title, now: now)
            t.fields = r.fields
            t.reminderID = r.id; t.synced = r.fields; t.fromReminders = true
            book.tasks.append(t); report.imported += 1
        }
        return report
    }

    /// Field by field: unchanged on one side takes the other side; changed on both takes the newer side.
    public static func merge(base: TaskFields, local: TaskFields, remote: TaskFields, localNewer: Bool) -> TaskFields {
        func pick<T: Equatable>(_ b: T, _ l: T, _ r: T) -> T {
            if l == r { return l }
            if l == b { return r }
            if r == b { return l }
            return localNewer ? l : r
        }
        var m = local
        m.title = pick(base.title, local.title, remote.title)
        m.notes = pick(base.notes, local.notes, remote.notes)
        // the due day and whether it has a time go together
        let due = pick(DueValue(base), DueValue(local), DueValue(remote))
        m.due = due.date; m.dueHasTime = due.hasTime
        m.alert = pick(base.alert, local.alert, remote.alert)
        m.priority = pick(base.priority, local.priority, remote.priority)
        m.done = pick(base.done, local.done, remote.done)
        return m
    }

    private struct DueValue: Equatable {
        var date: Date?; var hasTime: Bool
        init(_ f: TaskFields) { date = f.due; hasTime = f.due == nil ? false : f.dueHasTime }
    }
}

/// A Reminders list in memory, for lw-check and for testing the app without touching the writer's Reminders.
public final class MemoryReminderStore: ReminderStore {
    public var items: [String: RemoteReminder] = [:]
    private var next = 1
    public var failNext = false
    public init() {}
    public func fetch() throws -> [RemoteReminder] { items.values.sorted { $0.id < $1.id } }
    public func create(_ fields: TaskFields, url: URL) throws -> String {
        if failNext { failNext = false; throw NSError(domain: "MemoryReminderStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "test failure"]) }
        let id = "r\(next)"; next += 1
        items[id] = RemoteReminder(id: id, fields: fields, url: url, modified: Date())
        return id
    }
    public func update(id: String, _ fields: TaskFields) throws { items[id]?.fields = fields; items[id]?.modified = Date() }
    public func delete(id: String) throws { items[id] = nil }
    /// A change made "on the iPhone".
    public func edit(_ id: String, at: Date = Date(), _ change: (inout TaskFields) -> Void) {
        guard var r = items[id] else { return }
        change(&r.fields); r.modified = at; items[id] = r
    }
    public func add(title: String, at: Date = Date()) -> String {
        let id = "r\(next)"; next += 1
        items[id] = RemoteReminder(id: id, fields: TaskFields(title: title, notes: "", due: nil, dueHasTime: false, alert: nil, priority: 0, done: false), modified: at)
        return id
    }
}

// MARK: - Calendar (0.23): writing sessions and milestones

public struct WritingSession: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var notes: String
    public var url: URL?
    public init(id: String, title: String, start: Date, end: Date, notes: String = "", url: URL? = nil) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.notes = notes; self.url = url
    }
}

public enum SessionPlan {
    /// Starts of sessions on the given weekdays (1 Sunday … 7 Saturday) at hour:minute, from `from` to `until` inclusive.
    public static func starts(weekdays: Set<Int>, hour: Int, minute: Int, from: Date, until: Date, calendar: Calendar = .current) -> [Date] {
        var out: [Date] = []
        var d = calendar.startOfDay(for: from)
        let last = calendar.startOfDay(for: until)
        while d <= last {
            if weekdays.contains(calendar.component(.weekday, from: d)),
               let s = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: d), s >= from {
                out.append(s)
            }
            d = calendar.date(byAdding: .day, value: 1, to: d)!
        }
        return out
    }
}
