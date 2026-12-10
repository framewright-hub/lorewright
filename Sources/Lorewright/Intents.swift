import AppIntents
import Foundation
import LorewrightCore

// Shortcuts and Siri actions (stage 4). They read the world the app has open, or the one opened last when the
// window is closed. The metadata the system reads (Metadata.appintents) is made by scripts/build-app.sh with
// Xcode's appintentsmetadataprocessor; a build without Xcode still works, only without these actions.

enum IntentWorld {
    @MainActor static var url: URL? {
        if let u = AppModel.current?.store?.url { return u }
        return (UserDefaults.standard.stringArray(forKey: "recentWorlds") ?? []).map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("world.json").path) }
    }
    @MainActor static func tools() throws -> WorldMCP {
        guard let u = url else { throw IntentProblem.message("Open a world in Lorewright first.") }
        return WorldMCP(version: "shortcuts", allowConfidential: true, worlds: { [u] })
    }
    @MainActor static func view() throws -> WorldView {
        guard let u = url else { throw IntentProblem.message("Open a world in Lorewright first.") }
        if let m = AppModel.current, m.store?.url == u { return WorldView(world: m.world, scenes: m.scenes, options: PublishOptions(includeDrafts: true)) }
        let s = ProjectStore(url: u)
        return WorldView(world: try s.loadWorld(), scenes: (try? s.loadScenes()) ?? [], options: PublishOptions(includeDrafts: true))
    }
    static func run(_ tool: String, _ args: [String: Any]) async throws -> String {
        do { return try await MainActor.run { try tools().call(tool, args) } }
        catch let e as WorldMCP.RPCError { throw IntentProblem.message(e.message) }
    }
}

enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case message(String)
    var localizedStringResource: LocalizedStringResource { switch self { case .message(let m): return "\(m)" } }
}

struct EntryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Codex Entry"
    static let defaultQuery = EntryQuery()
    let id: String
    let name: String
    let kind: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(kind.capitalized)") }
    init(_ r: Record) { id = r.id; name = r.name; kind = r["kind"] ?? "" }
}

struct EntryQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [EntryEntity] {
        try await MainActor.run { try IntentWorld.view().entries.filter { identifiers.contains($0.id) }.map(EntryEntity.init) }
    }
    /// Name or alias, every word in any order.
    func entities(matching string: String) async throws -> [EntryEntity] {
        let words = string.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return try await MainActor.run {
            try IntentWorld.view().entries.filter { e in
                let hay = ([e.name] + e.list("aliases")).joined(separator: " ").lowercased()
                return words.allSatisfy { hay.contains($0) }
            }.prefix(30).map(EntryEntity.init)
        }
    }
    func suggestedEntities() async throws -> [EntryEntity] {
        try await MainActor.run { try IntentWorld.view().entries.prefix(60).map(EntryEntity.init) }
    }
}

struct LookUpEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Look Up in Lorewright"
    static let description = IntentDescription("Returns a Codex entry as the canon has it: life dates, facts with their dates and sources, relations, where it first appears. With a world date, also the age and state on that date. Nothing leaves your Mac.")
    @Parameter(title: "Entry") var entry: EntryEntity
    @Parameter(title: "World Date", description: "For example 14 Thaw 612") var date: String?
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        var a: [String: Any] = ["entry": entry.id]
        if let d = date, !d.isEmpty { a["date"] = d }
        return .result(value: try await IntentWorld.run("get_entry", a))
    }
}

struct WorldOnDateIntent: AppIntent {
    static let title: LocalizedStringResource = "World on a Date"
    static let description = IntentDescription("Who is alive (with ages), what is true and which houses are allied or at war on one world date, canon only.")
    @Parameter(title: "World Date", requestValueDialog: "Which world date?") var date: String
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await IntentWorld.run("world_state_at", ["date": date]))
    }
}

struct AddEntryNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Note to Entry"
    static let description = IntentDescription("Adds a dated line to the note of a Codex entry, for an idea on the go. The canon facts are not changed.")
    @Parameter(title: "Entry") var entry: EntryEntity
    @Parameter(title: "Note", requestValueDialog: "What should the note say?") var text: String
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let u = IntentWorld.url else { throw IntentProblem.message("Open a world in Lorewright first.") }
        let line = "(\(Date().formatted(date: .abbreviated, time: .omitted)), Shortcuts) " + text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = AppModel.current, m.store?.url == u {
            guard let i = m.world.entities.firstIndex(where: { $0.id == entry.id }) else { throw IntentProblem.message("No entry \(entry.name) in this world.") }
            m.world.entities[i]["note"] = [m.world.entities[i]["note"], line].compactMap { $0 }.joined(separator: "\n")
            m.saveWorld(); m.rebuild()
        } else {
            let s = ProjectStore(url: u)
            var w = try s.loadWorld()
            guard let i = w.entities.firstIndex(where: { $0.id == entry.id }) else { throw IntentProblem.message("No entry \(entry.name) in this world.") }
            w.entities[i]["note"] = [w.entities[i]["note"], line].compactMap { $0 }.joined(separator: "\n")
            try s.save(world: w)
        }
        return .result(value: "Added to \(entry.name): \(text)")
    }
}

struct OpenEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Entry in Lorewright"
    static let description = IntentDescription("Opens Lorewright on a Codex entry.")
    static let openAppWhenRun = true
    @Parameter(title: "Entry") var entry: EntryEntity
    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.current?.show(entity: entry.id)
        return .result()
    }
}

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Lorewright Task"
    static let description = IntentDescription("Adds a task to the world open in Lorewright. The text is read like quick add in Tasks: “Revise Sablemouth tomorrow 9am #revise !high”. It goes to Reminders at the next sync if sync is on.")
    @Parameter(title: "Task", requestValueDialog: "What is the task?") var text: String
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let u = IntentWorld.url else { throw IntentProblem.message("Open a world in Lorewright first.") }
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw IntentProblem.message("The task is empty.") }
        let t: WorldTask
        if let m = AppModel.current, m.store?.url == u {
            t = QuickAdd.parse(q, scenes: m.scenes.map { ($0.id, $0.title) }).task()
            m.addTask(t, open: false)
        } else {
            let s = ProjectStore(url: u)
            let scenes = (try? s.loadScenes()) ?? []
            t = QuickAdd.parse(q, scenes: scenes.map { ($0.id, $0.title) }).task()
            var book = s.loadTasks()
            book.tasks.append(t)
            try s.save(tasks: book)
        }
        let when = t.due.map { ", " + $0.formatted(date: .abbreviated, time: t.dueHasTime ? .shortened : .omitted) } ?? ""
        return .result(value: "Added: \(t.title)\(when)")
    }
}

struct LorewrightShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LookUpEntryIntent(), phrases: ["Look up \(\.$entry) in \(.applicationName)", "Look up in \(.applicationName)"],
                    shortTitle: "Look Up Entry", systemImageName: "book.closed")
        AppShortcut(intent: WorldOnDateIntent(), phrases: ["What is true in \(.applicationName) on a date", "World on a date in \(.applicationName)"],
                    shortTitle: "World on a Date", systemImageName: "calendar")
        AppShortcut(intent: AddEntryNoteIntent(), phrases: ["Add a note to \(\.$entry) in \(.applicationName)", "Add a note in \(.applicationName)"],
                    shortTitle: "Add Note to Entry", systemImageName: "note.text.badge.plus")
        AppShortcut(intent: OpenEntryIntent(), phrases: ["Open \(\.$entry) in \(.applicationName)"],
                    shortTitle: "Open Entry", systemImageName: "arrow.up.forward.app")
        AppShortcut(intent: AddTaskIntent(), phrases: ["Add a task in \(.applicationName)", "New \(.applicationName) task"],
                    shortTitle: "Add Task", systemImageName: "checklist")
    }
}
