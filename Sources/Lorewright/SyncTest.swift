import Foundation
import EventKit
import LorewrightCore

// `--sync-test <report>`: an end-to-end check against the real Reminders and Calendar of this Mac. It turns sync on for
// the open world (macOS asks for access the first time), syncs, edits on both sides, plans one writing session, then
// removes everything it made unless `--sync-keep` is given. Meant for a scratch copy of a world, never a real one.
// `--sync-status <report>` only writes whether access is granted (to see if a rebuild kept the grant).

extension AppModel {
    @MainActor
    func runSyncTest(report: String, keep: Bool) async {
        var out: [String] = []
        func line(_ s: String) { out.append(s); try? out.joined(separator: "\n").write(toFile: report, atomically: true, encoding: .utf8) }
        func check(_ ok: Bool, _ what: String) { line((ok ? "PASS " : "FAIL ") + what) }
        func waitSync() async {
            syncTasks()
            for _ in 0..<60 { try? await Task.sleep(nanoseconds: 500_000_000); if !taskSyncing { break } }
        }
        let b = TaskBridge.shared
        line("before: reminders \(EKEventStore.authorizationStatus(for: .reminder).rawValue), calendar \(EKEventStore.authorizationStatus(for: .event).rawValue)")
        let okR = await withCheckedContinuation { c in b.requestReminders { c.resume(returning: $0) } }
        let okC = await withCheckedContinuation { c in b.requestCalendar { c.resume(returning: $0) } }
        check(okR, "access to Reminders granted")
        check(okC, "access to Calendar granted")
        guard okR || okC else { line("stopped: no access"); return }
        var s = syncSettings; s.reminders = okR; s.calendar = okC; syncSettings = s

        // 1. first sync: every open task goes to the list, the milestone becomes an all-day event
        await waitSync()
        line("sync 1: \(taskSyncStatus ?? "no status")")
        if okR {
            check(tasks.reminderListID != nil && b.calendarExists(tasks.reminderListID), "Reminders list made: \(b.listTitle(tasks.reminderListID) ?? "?")")
            let remote = (try? b.list(tasks.reminderListID)?.fetch()) ?? []
            let open = tasks.tasks.filter { !$0.done }
            check(remote.count == open.count && open.allSatisfy { $0.reminderID != nil }, "\(remote.count) reminders for \(open.count) open tasks")
            check(remote.allSatisfy { $0.url?.scheme == "lorewright" }, "each reminder links back with lorewright://task/")
            if let t = tasks.tasks.first(where: { $0.dueHasTime }), let r = remote.first(where: { $0.id == t.reminderID }) {
                check(r.fields.due == t.due && r.fields.dueHasTime && r.fields.alert != nil, "due time and alert of “\(t.title)” arrive")
            }
            // 2. done in Reminders comes back
            if let t = tasks.tasks.first(where: { !$0.done && $0.reminderID != nil }), let l = b.list(tasks.reminderListID), let id = t.reminderID {
                var f = t.fields; f.done = true; f.notes = "edited in Reminders"
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                try? l.update(id: id, f)
                await waitSync()
                let now = tasks.tasks.first { $0.id == t.id }
                check(now?.done == true && now?.notes == "edited in Reminders", "done and notes from Reminders come back to “\(t.title)”")
            }
            // 3. a change here goes out
            if let t = tasks.tasks.first(where: { !$0.done && $0.reminderID != nil && $0.kind != .milestone }) {
                updateTask(t.id) { $0.title = t.title + " (edited in Lorewright)" }
                await waitSync()
                let r = ((try? b.list(tasks.reminderListID)?.fetch()) ?? []).first { $0.id == t.reminderID }
                check(r?.fields.title.hasSuffix("(edited in Lorewright)") == true, "a title changed here reaches Reminders")
            }
        }
        if okC {
            let m = tasks.tasks.first { $0.kind == .milestone && !$0.done && $0.due != nil }
            check(m != nil && b.eventExists(m?.eventID), "milestone “\(m?.title ?? "?")” is an all-day event in the Lorewright calendar")
            planSessions(weekdays: Set(1...7), hour: 7, minute: 0, minutes: 60, until: Calendar.current.date(byAdding: .day, value: 1, to: Date())!, focus: nil)
            await waitSync()
            check(calendarEvents.contains { $0.kind == .session }, "a planned writing session shows in This week (\(calendarEvents.count) events this week)")
        }
        line("tasks.json: \(tasks.tasks.count) tasks, \(tasks.tasks.filter { $0.reminderID != nil }.count) linked")

        // 4. clean up
        if keep { line("kept: list and events stay for a look"); return }
        var book = tasks
        let listID = book.reminderListID
        b.removeAll(&book)
        var s2 = syncSettings; s2.reminders = false; s2.calendar = false; syncSettings = s2
        tasks = book; try? store?.save(tasks: tasks)
        check(!b.calendarExists(listID), "Reminders list removed")
        let left = book.tasks.contains { b.eventExists($0.eventID) }
        check(!left, "milestone events removed")
        b.queue.sync {}
        calendarEvents = b.week(calendarID: book.calendarID, busy: false)
        check(!calendarEvents.contains { $0.kind == .session && $0.title.hasPrefix("Writing:") }, "test writing sessions removed")
        line("note: the empty calendar named Lorewright stays; it is shared by every world")
    }

    @MainActor
    func writeSyncStatus(_ report: String) {
        let s = "reminders \(EKEventStore.authorizationStatus(for: .reminder).rawValue), calendar \(EKEventStore.authorizationStatus(for: .event).rawValue) (3 = full access)"
        try? s.write(toFile: report, atomically: true, encoding: .utf8)
    }
}
