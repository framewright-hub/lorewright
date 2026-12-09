import SwiftUI
import AppKit
import LorewrightCore

enum Section: String, CaseIterable, Identifiable {
    case search = "Search"
    case manuscript = "Manuscript", codex = "Codex", timeline = "Timeline", guardian = "Guardian", inbox = "Import Inbox", privacy = "Privacy Center"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .manuscript: return "book.closed"
        case .codex: return "square.grid.2x2"
        case .timeline: return "chart.bar.xaxis"
        case .guardian: return "checkmark.shield"
        case .inbox: return "tray.and.arrow.down"
        case .privacy: return "lock"
        }
    }
}

/// A finding waiting in the Import Inbox. Nothing reaches the Codex without the author (MVP C3).
typealias Proposal = Finding

final class AppModel: ObservableObject {
    @Published var store: ProjectStore?
    @Published var world = World.empty(name: "Untitled World", calendar: .standard)
    @Published var scenes: [Scene] = []
    @Published var issues: [Issue] = []
    @Published var section: Section = .manuscript
    @Published var selectedSceneID: String?
    @Published var selectedEntityID: String?
    @Published var inspectedEntityID: String?
    @Published var worldDay: Int = 0
    @Published var pinned = false
    @Published var proposals: [Proposal] = []
    @Published var importBatches: [ImportBatch] = []
    @Published var conflict: Finding?
    @Published var busy: String?
    @Published var aiBusy = false
    @Published var aiPreview: AIRequest?
    @Published var aiResult: AIResult?
    @Published var tourStep: Int?
    @Published var aiChecks: [AIContext.SentenceCheck]?
    @Published var aiProgress: String?
    @Published var aiFlags: FlagsResult?
    @Published var lastSaved: Date?
    @Published var message: String?
    @Published var showNewWorld = false
    @Published var showNewEntry = false
    @Published var newEntryName = ""
    @Published var editorScroll: NSRange?
    @Published var reloadToken = 0
    @Published var searchText = ""
    @Published var showBackups = false
    @Published var compareSnapshot: URL?

    var cursorLocation = 0
    private var dirty = false
    private var backupTimer: Timer?
    private var lastHistory: [String: Date] = [:]

    private(set) var mentions = MentionIndex(entities: [])
    private var pendingSave: [String: DispatchWorkItem] = [:]
    private var snapshotted: Set<String> = []

    var calendar: WorldCalendar { world.calendar }

    // MARK: opening

    func open(_ url: URL) {
        let s = ProjectStore(url: url)
        do {
            world = try s.loadWorld()
            scenes = try s.loadScenes()
            store = s
            snapshotted = []
            rebuild()
            selectedSceneID = sortedScenes.first?.id
            if let sc = selectedScene, let d = calendar.day(sc.date) { worldDay = d } else { worldDay = dateRange.upperBound }
            selectedEntityID = world.entities.first?.id
            section = scenes.isEmpty ? .manuscript : section
            importBatches = s.importBatches()
            autoBackup(reason: "on open", minAge: 3600)
            backupTimer?.invalidate()
            backupTimer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in
                guard let self, self.dirty else { return }
                self.autoBackup(reason: "auto", minAge: 0)
            }
            Recents.add(url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            message = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func openPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = "Open World"
        p.message = "Choose a Lorewright world folder (it holds world.json and manuscript)."
        if p.runModal() == .OK, let u = p.url {
            if FileManager.default.fileExists(atPath: u.appendingPathComponent("world.json").path) { open(u) }
            else { message = "\(u.lastPathComponent) is not a Lorewright world: world.json is missing." }
        }
    }

    static var worldsFolder: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Lorewright", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static var sampleSource: URL? {
        if let u = Bundle.main.url(forResource: "SampleWorld", withExtension: nil) { return u }
        if let env = ProcessInfo.processInfo.environment["LOREWRIGHT_SAMPLE"] { return URL(fileURLWithPath: env) }
        return nil
    }

    /// Copies the sample world into ~/Documents/Lorewright the first time, then opens the copy.
    func openSample(fresh: Bool = false) {
        guard let src = Self.sampleSource else { message = "The sample world is missing from this build."; return }
        let dst = Self.worldsFolder.appendingPathComponent("The Saltmarch Cycle.lorewright", isDirectory: true)
        let fm = FileManager.default
        if fresh { try? fm.removeItem(at: dst) }
        if !fm.fileExists(atPath: dst.path) {
            do { try fm.copyItem(at: src, to: dst) } catch { message = "Could not copy the sample world: \(error.localizedDescription)"; return }
        }
        open(dst)
        if fresh || !UserDefaults.standard.bool(forKey: "tourDone") { startTour() }
    }

    func createWorld(name: String, calendar: WorldCalendar, startYear: Int) {
        let clean = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled World" : name
        var url = Self.worldsFolder.appendingPathComponent("\(clean).lorewright", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = Self.worldsFolder.appendingPathComponent("\(clean) \(n).lorewright", isDirectory: true); n += 1
        }
        var w = World.empty(name: clean, calendar: calendar)
        w.raw["startYear"] = .number(Double(startYear))
        do {
            let s = try ProjectStore.create(at: url, world: w)
            let first = Scene(meta: [("id", "b1-c01-s1"), ("book", "1"), ("chapter", "1"), ("title", "Scene 1"),
                                     ("date", calendar.format(startYear * calendar.daysPerYear)), ("status", "draft")],
                              body: "", fileName: "b1-c01-s1.md")
            try s.save(scene: first)
            open(url)
            section = .manuscript
        } catch { message = "Could not create the world: \(error.localizedDescription)" }
    }

    func close() {
        flushSaves()
        if dirty { autoBackup(reason: "on close", minAge: 0) }
        backupTimer?.invalidate()
        store = nil; scenes = []; issues = []; proposals = []; importBatches = []
    }

    // MARK: derived

    func rebuild() {
        mentions = MentionIndex(entities: world.entities)
        issues = Guardian.run(world: world, scenes: scenes)
    }

    var sortedScenes: [Scene] {
        scenes.sorted { ($0.book, $0.chapter, $0.order ?? Int.max, $0.id) < ($1.book, $1.chapter, $1.order ?? Int.max, $1.id) }
    }
    var selectedScene: Scene? { scenes.first { $0.id == selectedSceneID } }
    var openIssues: [Issue] { issues.filter { !$0.onPurpose } }

    var bookTitles: [Int: String] {
        var out: [Int: String] = [:]
        for b in world.raw["books"]?.array ?? [] {
            if let o = b.object, let n = o["number"]?.number { out[Int(n)] = o["title"]?.string }
        }
        return out
    }
    func bookTitle(_ n: Int) -> String { bookTitles[n].map { "Book \(n) · \($0)" } ?? "Book \(n)" }

    var dateRange: ClosedRange<Int> {
        let c = calendar
        var days = scenes.compactMap { c.day($0.date) } + world.events.compactMap { c.day($0["date"]) }
        for e in world.entities { days += [c.day(e["born"]), c.day(e["died"])].compactMap { $0 } }
        let y = Int(world.raw["startYear"]?.number ?? 1)
        guard let lo = days.min(), let hi = days.max(), hi > lo else { return (y * c.daysPerYear)...(y * c.daysPerYear + c.daysPerYear * 10) }
        return lo...hi
    }

    func entity(_ id: String?) -> Record? { world.entity(id) }
    func name(_ id: String?) -> String { entity(id)?.name ?? id ?? "" }

    func scenesMentioning(_ id: String) -> [Scene] {
        sortedScenes.filter { sc in sc.present.contains(id) || sc.place == id || sc.pov == id || mentions.scan(sc.body).contains { $0.entity == id } }
    }

    /// Age on the world date if born and alive; nil otherwise.
    func ageText(_ e: Record, on day: Int) -> String? {
        guard let b = calendar.day(e["born"]) else { return nil }
        if day < b { return "not yet born (born \(e["born"]!))" }
        if let d = calendar.day(e["died"]), day >= d { return "died \(e["died"]!), aged \(calendar.years(from: b, to: d))" }
        return "\(calendar.years(from: b, to: day)) years old"
    }

    // MARK: selection and world date

    func select(scene id: String) {
        selectedSceneID = id
        if !pinned, let d = calendar.day(selectedScene?.date) { worldDay = d }
    }

    func show(entity id: String) {
        selectedEntityID = id
        section = .codex
    }

    func goTo(issue: Issue) {
        if let s = issue.scene {
            section = .manuscript
            select(scene: s)
            inspectedEntityID = issue.entity
            if let sc = selectedScene, let hit = mentions.scan(sc.body).first(where: { $0.entity == issue.entity }) { editorScroll = hit.range }
        } else if entity(issue.entity) != nil {
            show(entity: issue.entity)
        } else {
            section = .timeline
        }
    }

    // MARK: editing and saving

    func updateBody(_ text: String, scene id: String) {
        guard let i = scenes.firstIndex(where: { $0.id == id }), scenes[i].body != text else { return }
        if !snapshotted.contains(id), let s = store {
            try? s.snapshot(scene: scenes[i], label: "before editing")
            snapshotted.insert(id)
        }
        scenes[i].body = text
        scheduleSave(sceneID: id)
    }

    func updateMeta(_ key: String, _ value: String?, scene id: String) {
        guard let i = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes[i][key] = value
        if key == "date", !pinned, let d = calendar.day(value) { worldDay = d }
        scheduleSave(sceneID: id)
    }

    private func scheduleSave(sceneID: String) {
        pendingSave[sceneID]?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveScene(sceneID) }
        pendingSave[sceneID] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }

    private func saveScene(_ id: String) {
        pendingSave[id] = nil
        guard let s = store, let sc = scenes.first(where: { $0.id == id }) else { return }
        do { try s.save(scene: sc); lastSaved = Date(); dirty = true } catch { message = "Could not save \(sc.title): \(error.localizedDescription)" }
        issues = Guardian.run(world: world, scenes: scenes)
    }

    func flushSaves() {
        for (id, w) in pendingSave { w.cancel(); saveScene(id) }
    }

    func saveWorld() {
        guard let s = store else { return }
        do { try s.save(world: world); lastSaved = Date(); dirty = true } catch { message = "Could not save the world: \(error.localizedDescription)" }
        rebuild()
    }

    // MARK: manuscript structure

    func addScene(book: Int? = nil, chapter: Int? = nil) {
        let cur = selectedScene
        let b = book ?? cur?.book ?? 1
        let c = chapter ?? cur?.chapter ?? 1
        let inChapter = scenes.filter { $0.book == b && $0.chapter == c }.count
        var id = String(format: "b%d-c%02d-s%d", b, c, inChapter + 1), n = inChapter + 2
        while scenes.contains(where: { $0.id == id }) { id = String(format: "b%d-c%02d-s%d", b, c, n); n += 1 }
        var meta: [(key: String, value: String)] = [("id", id), ("book", "\(b)"), ("chapter", "\(c)"), ("title", "New Scene")]
        if let d = cur?.date { meta.append(("date", d)) } else { meta.append(("date", calendar.format(worldDay))) }
        if let p = cur?.place { meta.append(("place", p)) }
        let sc = Scene(meta: meta, body: "", fileName: "\(id).md")
        scenes.append(sc)
        try? store?.save(scene: sc)
        select(scene: id)
    }

    func addChapter() {
        let b = selectedScene?.book ?? 1
        let c = (scenes.filter { $0.book == b }.map(\.chapter).max() ?? 0) + 1
        addScene(book: b, chapter: c)
    }

    func addBook() {
        let b = (scenes.map(\.book).max() ?? 0) + 1
        addScene(book: b, chapter: 1)
    }

    func deleteScene(_ id: String) {
        guard let s = store, let sc = scenes.first(where: { $0.id == id }) else { return }
        try? s.snapshot(scene: sc, label: "deleted")
        try? FileManager.default.trashItem(at: s.manuscriptURL.appendingPathComponent(sc.fileName), resultingItemURL: nil)
        scenes.removeAll { $0.id == id }
        selectedSceneID = sortedScenes.first?.id
        rebuild()
    }

    // MARK: codex

    @discardableResult
    func addEntry(name: String, kind: String, status: String = "draft", source: String? = nil) -> String {
        let id = world.newID(for: name)
        var r = Record(["id": .string(id), "name": .string(name), "kind": .string(kind), "status": .string(status), "aliases": .array([])])
        if let source { r["source"] = source }
        world.entities.append(r)
        saveWorld()
        return id
    }

    func updateEntity(_ id: String, _ change: (inout Record) -> Void) {
        guard let i = world.entities.firstIndex(where: { $0.id == id }) else { return }
        rememberEntry(id)
        change(&world.entities[i])
        saveWorld()
    }

    func rememberEntry(_ id: String) {
        // One history version per entry per minute, so typing a name does not flood the history.
        guard let s = store, let e = entity(id), Date().timeIntervalSince(lastHistory[id] ?? .distantPast) > 60 else { return }
        try? s.recordHistory(entry: e, facts: world.allFacts(for: id))
        lastHistory[id] = Date()
    }

    func restore(entry v: EntryVersion) {
        let id = v.entry.id
        rememberEntry(id); lastHistory[id] = nil; rememberEntry(id)
        if let i = world.entities.firstIndex(where: { $0.id == id }) { world.entities[i] = v.entry } else { world.entities.append(v.entry) }
        world.facts.removeAll { $0["entity"] == id }
        world.facts.append(contentsOf: v.facts)
        saveWorld()
    }

    func addFact(entity: String, attribute: String, value: String, from: String?, until: String?, status: String, source: String) {
        var r = Record(["id": .string(world.newID(for: "f-\(entity)-\(attribute)")), "entity": .string(entity),
                        "attribute": .string(attribute), "value": .string(value), "status": .string(status), "source": .string(source)])
        r.raw["from"] = from.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        r.raw["until"] = until.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        world.facts.append(r)
        saveWorld()
    }

    func removeFact(_ id: String) {
        if let e = world.facts.first(where: { $0.id == id })?["entity"] { rememberEntry(e) }
        world.facts.removeAll { $0.id == id }
        saveWorld()
    }

    func setFactStatus(_ id: String, _ status: String) {
        guard let i = world.facts.firstIndex(where: { $0.id == id }) else { return }
        world.facts[i]["status"] = status
        saveWorld()
    }

    // MARK: guardian

    func markOnPurpose(_ issue: Issue, _ on: Bool) {
        if on {
            var r = Record(["rule": .string(issue.rule), "entity": .string(issue.entity), "note": .string("Marked on purpose in Lorewright.")])
            if let s = issue.scene { r["scene"] = s }
            if let a = issue.attribute { r["attribute"] = a }
            world.onPurpose.append(r)
        } else {
            world.onPurpose.removeAll { $0["rule"] == issue.rule && $0["scene"] == issue.scene && $0["entity"] == issue.entity }
        }
        saveWorld()
    }

    // MARK: inbox

}

/// Recently opened worlds for the welcome screen.
enum Recents {
    static let key = "recentWorlds"
    static var urls: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("world.json").path) }
    }
    static func add(_ u: URL) {
        var a = UserDefaults.standard.stringArray(forKey: key) ?? []
        a.removeAll { $0 == u.path }
        a.insert(u.path, at: 0)
        UserDefaults.standard.set(Array(a.prefix(8)), forKey: key)
    }
}

// MARK: - Backups, snapshots, search, scene order

extension AppModel {
    func autoBackup(reason: String, minAge: TimeInterval) {
        guard let s = store else { return }
        if let last = s.backups().first, Date().timeIntervalSince(last.date) < minAge { return }
        do { try s.backup(reason: reason); dirty = false } catch { message = "Backup failed: \(error.localizedDescription)" }
    }

    func backupNow() {
        flushSaves()
        autoBackup(reason: "by hand", minAge: 0)
    }

    func restore(_ b: Backup) {
        guard let s = store else { return }
        flushSaves()
        do {
            try s.restore(b)
            let keep = selectedSceneID
            world = try s.loadWorld(); scenes = try s.loadScenes(); rebuild()
            selectedSceneID = scenes.contains { $0.id == keep } ? keep : sortedScenes.first?.id
            reloadToken += 1
            message = "Restored the backup from \(b.date.formatted(date: .abbreviated, time: .shortened)). The state before it is kept as a backup too."
        } catch { message = "Could not restore: \(error.localizedDescription)" }
    }

    func takeSnapshot(_ label: String = "by hand") {
        flushSaves()
        guard let s = store, let sc = selectedScene else { return }
        try? s.snapshot(scene: sc, label: label)
        objectWillChange.send()
    }

    func snapshots(of id: String) -> [URL] { store?.snapshots(of: id) ?? [] }

    func snapshotScene(_ url: URL) -> Scene? {
        (try? String(contentsOf: url, encoding: .utf8)).map { Scene.parse($0, fileName: url.lastPathComponent) }
    }

    func restoreSnapshot(_ url: URL) {
        guard let old = snapshotScene(url), let id = selectedSceneID, let i = scenes.firstIndex(where: { $0.id == id }) else { return }
        try? store?.snapshot(scene: scenes[i], label: "before restore")
        scenes[i].body = old.body
        try? store?.save(scene: scenes[i])
        dirty = true
        reloadToken += 1
        issues = Guardian.run(world: world, scenes: scenes)
    }

    // MARK: search (MVP B5, full text; semantic search is stage 2)

    struct Hit: Identifiable {
        let id = UUID()
        let sceneID: String?
        let entityID: String?
        let title: String
        let detail: String
        let snippet: String
        let range: NSRange?
    }

    func search(_ q: String) -> [Hit] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        var out: [Hit] = []
        for e in world.entities.sorted(by: { $0.name < $1.name }) {
            let fields = [e.name] + e.aliases + [e["note"] ?? ""] + world.allFacts(for: e.id).map { "\($0["attribute"] ?? "") \(name($0["value"]))" }
            if let f = fields.first(where: { $0.localizedCaseInsensitiveContains(q) }) {
                out.append(Hit(sceneID: nil, entityID: e.id, title: e.name, detail: e.kind.kindTitle, snippet: f, range: nil))
            }
        }
        for sc in sortedScenes {
            let ns = sc.body as NSString
            var r = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
            var n = 0
            while r.location != NSNotFound && n < 20 {
                let lo = max(0, r.location - 60), hi = min(ns.length, NSMaxRange(r) + 60)
                let snip = (lo > 0 ? "…" : "") + ns.substring(with: NSRange(location: lo, length: hi - lo)).replacingOccurrences(of: "\n", with: " ") + (hi < ns.length ? "…" : "")
                out.append(Hit(sceneID: sc.id, entityID: nil, title: sc.title, detail: "\(bookTitle(sc.book)), ch. \(sc.chapter)", snippet: snip, range: r))
                n += 1
                let next = NSMaxRange(r)
                r = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: next, length: ns.length - next))
            }
            if sc.title.localizedCaseInsensitiveContains(q) && n == 0 {
                out.append(Hit(sceneID: sc.id, entityID: nil, title: sc.title, detail: "Scene title", snippet: sc.title, range: nil))
            }
        }
        return out
    }

    func open(_ hit: Hit) {
        if let s = hit.sceneID { section = .manuscript; select(scene: s); editorScroll = hit.range }
        else if let e = hit.entityID { show(entity: e) }
    }

    /// Entries that point to this one: as a fact value, a parent, a family or in a note.
    func backlinks(to id: String) -> [Record] {
        let target = entity(id)
        return world.entities.filter { e in
            guard e.id != id else { return false }
            if e["family"] == id || e.list("parents").contains(id) { return true }
            if world.allFacts(for: e.id).contains(where: { $0["value"] == id }) { return true }
            if let t = target, let note = e["note"], note.contains(t.name) { return true }
            return false
        }.sorted { $0.name < $1.name }
    }

    // MARK: scene order (MVP A1)

    private func renumber(book: Int, chapter: Int, ids: [String]) {
        for (n, id) in ids.enumerated() {
            guard let i = scenes.firstIndex(where: { $0.id == id }) else { continue }
            scenes[i].order = n + 1
            scenes[i]["book"] = "\(book)"; scenes[i]["chapter"] = "\(chapter)"
            try? store?.save(scene: scenes[i])
        }
        dirty = true
    }

    func chapterIDs(book: Int, chapter: Int) -> [String] {
        sortedScenes.filter { $0.book == book && $0.chapter == chapter }.map(\.id)
    }

    func moveScenes(book: Int, chapter: Int, from: IndexSet, to: Int) {
        var ids = chapterIDs(book: book, chapter: chapter)
        ids.move(fromOffsets: from, toOffset: to)
        renumber(book: book, chapter: chapter, ids: ids)
    }

    func move(scene id: String, by delta: Int) {
        guard let sc = scenes.first(where: { $0.id == id }) else { return }
        var ids = chapterIDs(book: sc.book, chapter: sc.chapter)
        guard let i = ids.firstIndex(of: id) else { return }
        let j = i + delta
        if j < 0 || j >= ids.count {
            // Past the edge of the chapter: into the previous or next chapter of the same book.
            let chs = Set(scenes.filter { $0.book == sc.book }.map(\.chapter)).sorted()
            guard let ci = chs.firstIndex(of: sc.chapter), ci + delta >= 0, ci + delta < chs.count else { return }
            let target = chs[ci + delta]
            ids.remove(at: i)
            renumber(book: sc.book, chapter: sc.chapter, ids: ids)
            var t = chapterIDs(book: sc.book, chapter: target)
            if delta < 0 { t.append(id) } else { t.insert(id, at: 0) }
            renumber(book: sc.book, chapter: target, ids: t)
        } else {
            ids.swapAt(i, j)
            renumber(book: sc.book, chapter: sc.chapter, ids: ids)
        }
        objectWillChange.send()
    }

    /// Joins a scene with the one after it in the same chapter. Both are snapshotted first.
    func mergeWithNext(_ id: String) {
        guard let sc = scenes.first(where: { $0.id == id }) else { return }
        let ids = chapterIDs(book: sc.book, chapter: sc.chapter)
        guard let i = ids.firstIndex(of: id), i + 1 < ids.count, let a = scenes.firstIndex(where: { $0.id == id }),
              let next = scenes.first(where: { $0.id == ids[i + 1] }), let s = store else {
            message = "There is no scene after this one in the chapter."; return
        }
        flushSaves()
        try? s.snapshot(scene: scenes[a], label: "before merge")
        try? s.snapshot(scene: next, label: "merged into \(id)")
        scenes[a].body = scenes[a].body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + next.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        scenes[a].present = Array(NSOrderedSet(array: scenes[a].present + next.present)) as? [String] ?? scenes[a].present
        try? s.save(scene: scenes[a])
        try? FileManager.default.trashItem(at: s.manuscriptURL.appendingPathComponent(next.fileName), resultingItemURL: nil)
        scenes.removeAll { $0.id == next.id }
        selectedSceneID = id
        reloadToken += 1; dirty = true
        rebuild()
    }

    /// Cuts the selected scene at the cursor; the text after the cursor becomes a new scene right after it.
    func splitSelectedScene() {
        guard let id = selectedSceneID, let a = scenes.firstIndex(where: { $0.id == id }), let s = store else { return }
        flushSaves()
        let ns = scenes[a].body as NSString
        let at = min(max(0, cursorLocation), ns.length)
        let head = ns.substring(to: at).trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = ns.substring(from: at).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty, !tail.isEmpty else { message = "Put the cursor inside the text where the new scene should start."; return }
        try? s.snapshot(scene: scenes[a], label: "before split")
        let b = scenes[a].book, c = scenes[a].chapter
        var newID = id + "b", n = 2
        while scenes.contains(where: { $0.id == newID }) { newID = id + "b\(n)"; n += 1 }
        var meta = scenes[a].meta.filter { !["id", "title", "order"].contains($0.key) }
        meta.insert(("id", newID), at: 0); meta.insert(("title", scenes[a].title + " (continued)"), at: 1)
        scenes[a].body = head + "\n"
        let new = Scene(meta: meta, body: tail + "\n", fileName: "\(newID).md")
        scenes.append(new)
        try? s.save(scene: scenes[a]); try? s.save(scene: new)
        var ids = chapterIDs(book: b, chapter: c).filter { $0 != newID }
        ids.insert(newID, at: (ids.firstIndex(of: id) ?? ids.count - 1) + 1)
        renumber(book: b, chapter: c, ids: ids)
        selectedSceneID = newID
        reloadToken += 1
        rebuild()
    }
}

extension AppModel {
    /// What "[[" offers: Codex names and capitalised aliases matching the typed text, names starting with it first,
    /// then "New Draft entry" when the text names nothing yet (MVP A7).
    func linkSuggestions(_ typedRaw: String) -> [String] {
        let typed = typedRaw.trimmingCharacters(in: .whitespaces)
        let names = world.entities.flatMap { e in [e.name] + e.aliases.filter { $0.first?.isUppercase == true } }
        let low = typed.lowercased()
        let found = Array(Set(names)).filter { typed.isEmpty || $0.localizedCaseInsensitiveContains(typed) }
            .sorted { ($0.lowercased().hasPrefix(low) ? 0 : 1, $0) < ($1.lowercased().hasPrefix(low) ? 0 : 1, $1) }
        var out = Array(found.prefix(30))
        if typed.count >= 2 && !names.contains(where: { $0.caseInsensitiveCompare(typed) == .orderedSame }) {
            out.append(LoreTextView.newEntryPrefix + "“\(typed)”")
        }
        return out
    }
}
