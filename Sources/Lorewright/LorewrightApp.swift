import SwiftUI
import AppKit
import LorewrightCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    #if DEBUG
    static var awake: NSObjectProtocol?
    #endif
    func applicationDidFinishLaunching(_ notification: Notification) {
        var background = false
        #if DEBUG
        // Test hook, debug builds only: --background keeps the app out of the Dock and never takes the keyboard
        // from the app in front.
        if CommandLine.arguments.contains("--background") {
            background = true
            NSApp.setActivationPolicy(.accessory)
            // a hidden window naps: timers and redraws slow down and a test reads stale state
            Self.awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "background test run")
        }
        #endif
        if !background {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        Appearance.apply()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct LorewrightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some SwiftUI.Scene {
        WindowGroup("Lorewright") {
            RootView()
                .environmentObject(model)
                .onAppear { AppModel.current = model }
                .frame(minWidth: 1100, minHeight: 680)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.flushSaves() }
                .onOpenURL { model.handle(url: $0) }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .task { if !CommandLine.arguments.contains("--shot") { Updater.shared.checkAutomaticallyIfDue() } }
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsNav.open(.general) }.keyboardShortcut(",", modifiers: .command).disabled(model.store == nil)
            }
            CommandGroup(replacing: .newItem) {
                Button("New World…") { model.close(); model.showNewWorld = true }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Scene") { model.addScene() }.keyboardShortcut("n").disabled(model.store == nil)
                Button("New Chapter") { model.addChapter() }.disabled(model.store == nil)
                Button("New Part") { model.addPart() }.disabled(model.store == nil)
                Button("New Book") { model.addBook() }.disabled(model.store == nil)
                Button("New Codex Entry…") { model.newEntryName = ""; model.showNewEntry = true }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(model.store == nil)
                Button("New Task") { model.addTask(WorldTask(title: "New Task", link: model.section == .manuscript ? model.selectedScene.map { TaskLink(kind: "scene", id: $0.id, label: $0.title) } : nil)) }
                    .keyboardShortcut("t", modifiers: [.command, .control]).disabled(model.store == nil)
                Divider()
                Button("Open World…") { model.openPanel() }.keyboardShortcut("o")
                Button("Open Sample World") { model.openSample() }
                Button("Reset Sample World…") {
                    let a = NSAlert()
                    a.messageText = "Reset \(AppModel.sampleName)?"
                    a.informativeText = "Your copy of the sample world, with any changes you made to it, goes to the Trash, and a fresh copy opens."
                    a.addButton(withTitle: "Reset"); a.addButton(withTitle: "Cancel")
                    if a.runModal() == .alertFirstButtonReturn { model.openSample(fresh: true) }
                }
                Divider()
                Button("Import Manuscript…") { Importer.importManuscript(model) }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(model.store == nil)
                Button("Import Notes into Inbox…") { Importer.importNotes(model) }.disabled(model.store == nil)
                Button("Import from World Anvil, Campfire or Kanka…") { Importer.importFromTool(model) }.disabled(model.store == nil)
                Divider()
                Button("Close World") { model.close() }.keyboardShortcut("w", modifiers: [.command, .shift]).disabled(model.store == nil)
            }
            CommandGroup(after: .saveItem) {
                Button("Save Now") { model.flushSaves(); model.saveWorld() }.keyboardShortcut("s").disabled(model.store == nil)
                Menu("Export") {
                    Button("Manuscript as Word (.docx)…") { Exporter.manuscript(model, format: .docx) }
                    Button("Manuscript as Markdown…") { Exporter.manuscript(model, format: .markdown) }
                    Button("Whole Project (Markdown and JSON)…") { Exporter.project(model) }
                    Divider()
                    Button("Book as PDF…") { model.bookExport = "pdf" }.disabled(model.scenes.isEmpty)
                    Button("Book as EPUB…") { model.bookExport = "epub" }.disabled(model.scenes.isEmpty)
                }.disabled(model.store == nil)
                Menu("Publish World") {
                    Button("Series Bible as PDF…") { model.publishFormat = "bible-pdf" }
                    Button("Series Bible as EPUB…") { model.publishFormat = "bible-epub" }
                    Button("Wiki (Web Pages)…") { model.publishFormat = "wiki" }
                    Button("Game Engine JSON…") { model.publishFormat = "game" }
                }.disabled(model.store == nil)
                Divider()
                Button("Back Up Now") { model.backupNow() }.disabled(model.store == nil)
                Button("Backups…") { model.showBackups = true }.disabled(model.store == nil)
                Button("Take Scene Snapshot") { model.takeSnapshot() }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(model.selectedScene == nil)
                Button("Show World in Finder") { if let u = model.store?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }.disabled(model.store == nil)
            }
            CommandMenu("Format") {
                Button("Body Text") { LoreTextView.format(.body) }.keyboardShortcut("0", modifiers: [.command, .option])
                Button("Heading") { LoreTextView.format(.heading) }.keyboardShortcut("1", modifiers: [.command, .option])
                Button("Quote") { LoreTextView.format(.quote) }.keyboardShortcut("2", modifiers: [.command, .option])
                Button("List") { LoreTextView.format(.list) }.keyboardShortcut("3", modifiers: [.command, .option])
                Button("Author Note") { LoreTextView.format(.note) }.keyboardShortcut("4", modifiers: [.command, .option])
                Divider()
                Button("Add Comment…") { model.promptComment() }.keyboardShortcut("m", modifiers: [.command, .option]).disabled(model.selectedScene == nil)
                Divider()
                Button("Split Scene at Cursor") { model.splitSelectedScene() }.keyboardShortcut("k", modifiers: [.command, .option]).disabled(model.selectedScene == nil)
                Button("Merge with Next Scene") { if let id = model.selectedSceneID { model.mergeWithNext(id) } }.disabled(model.selectedScene == nil)
                Button("Move Scene Up") { if let id = model.selectedSceneID { model.move(scene: id, by: -1) } }.keyboardShortcut(.upArrow, modifiers: [.command, .option]).disabled(model.selectedScene == nil)
                Button("Move Scene Down") { if let id = model.selectedSceneID { model.move(scene: id, by: 1) } }.keyboardShortcut(.downArrow, modifiers: [.command, .option]).disabled(model.selectedScene == nil)
            }
            CommandGroup(after: .sidebar) {
                Toggle("Show All Sections", isOn: Binding(get: { model.showAllSections }, set: { model.showAllSections = $0 }))
                Button("Go to Section Bar") { model.sectionBarFocusRequest += 1 }.keyboardShortcut("b", modifiers: [.command, .option]).disabled(model.store == nil)
                Toggle("Show Inspector", isOn: Binding(get: { model.inspectorShown }, set: { model.inspectorShown = $0 })).keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                Button("Write") { model.section = .manuscript; UserDefaults.standard.set(ManuscriptMode.write.rawValue, forKey: "manuscriptMode") }.keyboardShortcut("1", modifiers: [.command, .control])
                Button("Cork Board") { model.section = .manuscript; UserDefaults.standard.set(ManuscriptMode.board.rawValue, forKey: "manuscriptMode") }.keyboardShortcut("2", modifiers: [.command, .control])
                Button("Outline") { model.section = .manuscript; UserDefaults.standard.set(ManuscriptMode.outline.rawValue, forKey: "manuscriptMode") }.keyboardShortcut("3", modifiers: [.command, .control])
                Toggle("Typewriter Mode", isOn: Binding(get: { UserDefaults.standard.bool(forKey: "typewriter") }, set: { UserDefaults.standard.set($0, forKey: "typewriter"); model.objectWillChange.send() })).keyboardShortcut("t", modifiers: [.command, .option])
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { SettingsNav.open(.general); Updater.shared.check(manual: true) }
            }
            CommandGroup(replacing: .help) {
                Button("Sample World Tour") { if !model.isSample { model.openSample() }; model.startTour() }
            }
            CommandMenu("World") {
                Button("Search…") { model.section = .search }.keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Dashboard") { model.section = .dashboard }.keyboardShortcut("1", modifiers: [.command, .shift])
                Button("Tasks") { model.section = .tasks }.keyboardShortcut("2", modifiers: [.command, .shift])
                Button("Manuscript") { model.section = .manuscript }.keyboardShortcut("1")
                Button("Codex") { model.section = .codex }.keyboardShortcut("2")
                Button("Timeline") { model.section = .timeline }.keyboardShortcut("3")
                Button("Atlas") { model.section = .atlas }.keyboardShortcut("6")
                Button("Families") { model.section = .families }.keyboardShortcut("7")
                Button("Time & Calendar") { model.section = .calendar }.keyboardShortcut("9")
                Button("Geography") { model.section = .geography }.keyboardShortcut("0")
                Button("History") { model.section = .history }.keyboardShortcut("0", modifiers: [.command, .shift])
                Button("Cartographer") { model.section = .cartographer }.keyboardShortcut("9", modifiers: [.command, .shift])
                Button("Globe") { model.section = .globe }.keyboardShortcut("8", modifiers: [.command, .shift])
                Button("Factions") { model.section = .factions }.keyboardShortcut("8")
                Button("Guardian") { model.section = .guardian }.keyboardShortcut("4")
                Button("Import Inbox") { model.section = .inbox }.keyboardShortcut("5")
                Divider()
                Button(model.pinned ? "Unpin World Date" : "Pin World Date") { model.pinned.toggle() }.keyboardShortcut("l", modifiers: [.command, .option])
                Button("Check Continuity") { model.flushSaves(); model.rebuild(); model.section = .guardian }.keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("privacyStepSeen") private var seen = false
    private var firstRun: Bool { get { !seen } nonmutating set { seen = !newValue } }

    var body: some View {
        Group {
            if model.store == nil {
                if firstRun { ZStack { LW.canvas.ignoresSafeArea(); PrivacyStep { firstRun = false } } } else { WelcomeView() }
            } else {
                MainView().overlay(alignment: .bottomTrailing) { if let i = model.tourStep { TourCard(i: model.tourStep ?? i) } }
            }
        }
        .onAppear {
            // Test hooks: --sample opens the sample world, --section <name> picks a section, --entity <id> selects an entry.
            SettingsNav.opener = { [model] in model.section = .settings }
            let a = CommandLine.arguments
            func arg(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
            if let ap = arg("--appearance") { DispatchQueue.main.async { NSApp.appearance = NSAppearance(named: ap == "light" ? .aqua : .darkAqua) } }
            if a.contains("--new-world") { model.showNewWorld = true }
            if let png = arg("--atlas") {
                // Test: import a map into the open world (if it has none), give it a scale, open the Atlas.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if model.world.maps.isEmpty, let root = model.store?.url,
                       var m = try? Atlas.importImage(URL(fileURLWithPath: png), world: root, into: nil, name: model.world.name, note: "First version", newID: "world-map") {
                        let w = Double(m.current?.width ?? 1000), h = Double(m.current?.height ?? 1000)
                        m.milesPerPixel = 400 / w; m.origin = [w * 0.38, h * 0.78]
                        model.world.maps = [m]; model.saveWorld()
                    }
                    model.section = .atlas
                }
            }
            if let t = arg("--settings") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { SettingsNav.open(SettingsTab(rawValue: t) ?? .general) } }
            if a.contains("--update-test") {
                // Test: finds the latest GitHub release and installs it over this copy, writing what happened to --report.
                let u = Updater.shared, f = arg("--report")
                u.check(manual: true)
                func wait(_ n: Int) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        if u.checking && n > 0 { wait(n - 1); return }
                        try? "status: \(u.status ?? "")\nrelease: \(u.release?.version ?? "none")\n".write(toFile: f ?? "/dev/null", atomically: true, encoding: .utf8)
                        if u.release != nil { u.installAndRelaunch {} }
                        func watch(_ m: Int) {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                if case .failed(let why) = u.stage { try? "failed: \(why)\n".write(toFile: (f ?? "/dev/null") + ".stage", atomically: true, encoding: .utf8); return }
                                if m > 0 { watch(m - 1) }
                            }
                        }
                        watch(60)
                    }
                }
                wait(20)
            }
            if let w = arg("--open-world") { model.open(URL(fileURLWithPath: w)); model.tourStep = nil }
            if let n = arg("--perf-typing").flatMap(Int.init) { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Perf.typing(model, n, report: arg("--report")) } }
            if let n = arg("--perf-date").flatMap(Int.init) { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Perf.worldDate(model, n, report: arg("--report")) } }
            if a.contains("--sample") { model.openSample(fresh: a.contains("--fresh")); model.tourStep = nil }
            if let n = arg("--create-world") { model.createWorld(name: n, calendar: .standard, startYear: 1) }
            if let s = arg("--section"), let sec = Section.allCases.first(where: { $0.rawValue.lowercased().hasPrefix(s.lowercased()) }) { model.section = sec }
            if let t = arg("--inspector"), let tab = InspectorTab.allCases.first(where: { $0.rawValue.lowercased().hasPrefix(t.lowercased()) }) { model.inspectorTab = tab; model.inspectorShown = true }
            if let t = arg("--task") { model.selectedTaskID = t; model.section = .tasks }
            if let f = arg("--sync-test") { let keep = a.contains("--sync-keep"); Task { @MainActor in try? await Task.sleep(nanoseconds: 1_500_000_000); await model.runSyncTest(report: f, keep: keep) } }
            if let f = arg("--sync-status") { model.writeSyncStatus(f) }
            if let e = arg("--entity") { model.selectedEntityID = e; model.inspectedEntityID = e }
            if let p = arg("--families-person") { model.familiesFocus = p; model.section = .families }
            if let sc = arg("--scene") { model.select(scene: sc) }
            if let mv = arg("--move-scene") { let p = mv.split(separator: ">").map(String.init); if p.count == 2, let t = model.scenes.first(where: { $0.id == p[1] }) { model.moveScene(p[0], before: t.id, book: t.book, chapter: t.chapter) } }
            if let t = arg("--tour"), let i = Int(t) { model.tourGo(i - 1) }
            if let q = arg("--search") { model.section = .search; model.searchText = q }
            if let r = arg("--goto-issue") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let i = model.issues.first(where: { $0.rule == r && (arg("--scene") == nil || $0.scene == arg("--scene")) }) { model.goTo(issue: i) }
                    if a.contains("--issue-pop") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NotificationCenter.default.post(name: .lwOpenIssue, object: r) } }
                }
            }
            if let st = arg("--ai-fake") {
                // Test of the decision path without a model: one made-up finding on the first sentence of a real scene
                // (--scene, else the tour scene).
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    guard let sc = model.scenes.first(where: { $0.id == arg("--scene") }) ?? model.tourScene else { return }
                    let para = sc.proseBody.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") } ?? ""
                    let sentence = para.range(of: ". ").map { String(para[..<$0.lowerBound]) + "." } ?? para
                    let item = FlagsResult.Item(scene: sc.id, flag: AIClient.Flag(sentence: sentence, reason: "A made-up finding for the test: this sentence is said to go against the Codex.", entities: Array(sc.present.prefix(2))))
                    if st == "sheet" { model.aiFlags = FlagsResult(scene: "Book \(sc.book), chapter \(sc.chapter)", flags: [item], asked: 10, provider: "Test, no model") }
                    else { model.decide(item, st); model.select(scene: sc.id); model.section = .manuscript }
                }
            }
            if let f = arg("--intent-test") {
                // Runs the Shortcuts actions in the app, the way the system would, and writes what they return.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    Task { @MainActor in
                        var out = ""
                        do {
                            // the tour's person and dates (world.json "tour", else found in the world)
                            guard let id = model.tourPerson, let e = model.world.entity(id) else { throw IntentProblem.message("no person in this world") }
                            var look = LookUpEntryIntent(); look.entry = EntryEntity(e); look.date = model.tourDate
                            out += "lookup: " + ((try await look.perform()).value ?? "") + "\n"
                            var day = WorldOnDateIntent(); day.date = model.tourEarlyDate ?? model.tourDate ?? ""
                            out += "state: " + ((try await day.perform()).value ?? "") + "\n"
                            var note = AddEntryNoteIntent(); note.entry = EntryEntity(e); note.text = "Test note from Shortcuts"
                            out += "note: " + ((try await note.perform()).value ?? "") + "\n"
                            out += "saved note: " + (model.world.entity(id)?["note"] ?? "") + "\n"
                            let q = String(e.name.split(separator: " ").first ?? "").lowercased()
                            let found = try await EntryQuery().entities(matching: q)
                            out += "query \(q): " + found.map(\.name).joined(separator: ", ") + "\n"
                            var task = AddTaskIntent(); task.text = "Revise the siege lifted tomorrow 9am #revise !high"
                            out += "task: " + ((try await task.perform()).value ?? "") + "\n"
                            if let t = model.tasks.tasks.last { out += "saved task: \(t.title) | \(t.kind.rawValue) | priority \(t.priority) | link \(t.link?.label ?? "none")\n" }
                        } catch { out += "error: \(error)\n" }
                        try? out.write(toFile: f, atomically: true, encoding: .utf8)
                    }
                }
            }
            if let d = arg("--world-date") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if let n = model.calendar.day(d) { model.worldDay = n } } }
            if let f = arg("--azgaar") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    let img = arg("--azgaar-image").map { URL(fileURLWithPath: $0) }
                    let into = img == nil ? model.world.maps.first?.id : nil
                    AtlasActions.importAzgaar(model, json: URL(fileURLWithPath: f), image: img, into: into)
                    model.section = arg("--section") == "Atlas" ? .atlas : .inbox
                }
            }
            if let f = arg("--migrate") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Importer.importFromTool(model, url: URL(fileURLWithPath: f)) } }
            if let f = arg("--publish") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.publishFormat = f } }
            if a.contains("--worlds") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.showWorlds = true } }
            if let w = arg("--switch-world") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.switchWorld(to: URL(fileURLWithPath: w)) } }
            if a.contains("--backups") { model.showBackups = true }
            if let f = arg("--edit-test") {
                // Edits the selected scene the way typing would (snapshot first), then opens the comparison.
                if let sc = model.selectedScene { model.updateBody(f + "\n\n" + sc.body, scene: sc.id); model.flushSaves() }
                if let u = model.snapshots(of: model.selectedSceneID ?? "").first { model.compareSnapshot = u }
            }
            if let f = arg("--import-notes") { Importer.importNotes(model, url: URL(fileURLWithPath: f)); model.section = .inbox }
            if a.contains("--open-conflict") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.conflict = model.proposals.first { $0.kind == .conflict } }
            }
            if let f = arg("--inbox-test") {
                // End to end: accept, resolve the conflicts (the first replaces canon from the tour date, the others
                // go to To Decide), write the state, undo the import, write it again.
                var watched: [(entity: String, attribute: String)] = []
                func state(_ t: String) -> String {
                    let w = model.world
                    let facts = watched.map { c in "\(c.entity).\(c.attribute)=" + w.facts.filter { $0["entity"] == c.entity && $0["attribute"] == c.attribute }
                        .map { "\($0["value"] ?? "") \($0.status)[\($0["from"] ?? "-")..\($0["until"] ?? "-")] alt=\($0["alternative"] ?? "")" }.joined(separator: "; ") }
                    return "\(t): entries=\(w.entities.count) facts=\(w.facts.count) \(facts.joined(separator: " ")) inbox=\(model.openProposals.count)\n"
                }
                var out = state("before")
                let report = arg("--report") ?? "/dev/null"
                Importer.importNotes(model, url: URL(fileURLWithPath: f)) {
                out += "found: " + model.proposals.map { "\($0.kind.rawValue):\($0.name)" }.joined(separator: ", ") + "\n"
                let conflicts = model.proposals.filter { $0.kind == .conflict }
                watched = conflicts.compactMap { p in p.entity.flatMap { e in p.attribute.map { (e, $0) } } }
                for p in model.proposals where p.kind != .conflict { model.accept(p) }
                for (n, p) in conflicts.enumerated() {
                    model.resolve(p, n == 0 ? .replace(from: model.tourDate ?? model.calendar.format(model.worldDay)) : .toDecide)
                }
                out += state("after")
                if let b = model.importBatches.first { model.undoImport(b.id) }
                out += state("undone")
                try? out.write(toFile: report, atomically: true, encoding: .utf8)
                }
            }
            if a.contains("--ai-check") {
                model.section = .manuscript
                if a.contains("--ai-send"), let sc = model.selectedScene {
                    model.runChecks(AIContext.sentenceChecks(world: model.world, scene: sc, day: model.calendar.day(sc.date)))
                } else { model.checkSceneWithAI() }
            }
            if let q = arg("--ai-ask") {
                // Test: asks about the selected scene; with --ai-send it skips the preview and writes the answer to --report.
                model.section = .manuscript
                if a.contains("--ai-send") {
                    let r = model.aiRequest(question: q, purpose: "test")
                    model.send(r, question: q)
                    if let f = arg("--report") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                            let res = model.aiResult
                            let out = "failed: \(res?.failed ?? true)\nanswer: \(res?.answer ?? "")\nlinked: \(res?.linked.joined(separator: ", ") ?? "")\ngiven: \(res?.given.count ?? 0)\n"
                            try? out.write(toFile: f, atomically: true, encoding: .utf8)
                        }
                    }
                } else { model.askAI(q) }
            }
            if a.contains("--scan") { Importer.scanManuscript(model, quiet: true) }
            if let f = arg("--import") { Importer.importManuscript(model, url: URL(fileURLWithPath: f)) }
            if let f = arg("--export-docx") { Exporter.manuscript(model, format: .docx, to: URL(fileURLWithPath: f)) }
            if let f = arg("--export-md") { Exporter.manuscript(model, format: .markdown, to: URL(fileURLWithPath: f)) }
            if let f = arg("--report"), !a.contains("--inbox-test"), !a.contains("--ai-send") && !a.contains("--ai-check"), !a.contains("--perf-date"), !a.contains("--perf-typing") {
                // Writes what the model holds, so a test can check it without the UI.
                var out = "message: \(model.message ?? "")\n"
                for q in ["Ald", "calder", "Orrick Hale"] { out += "link \(q): \(model.linkSuggestions(q).prefix(4).joined(separator: " | "))\n" }
                out += "proposals: \(model.proposals.map { "\($0.kind.rawValue):\($0.name) \($0.attribute ?? "") \($0.value ?? "")" }.joined(separator: ", "))\n"
                for sc in model.sortedScenes { out += "\(sc.id) | \(sc.title) | ch \(sc["chapterTitle"] ?? "") | \(sc.wordCount) words\n" }
                try? out.write(toFile: f, atomically: true, encoding: .utf8)
            }
            #if DEBUG
            if a.contains("--background") {
                // the window sits past the right edge of every screen: nothing covers it, so a click sent to this
                // process lands in it, and the keyboard stays with whatever the user is working in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    guard let w = NSApp.windows.first(where: { $0.isVisible }) else { return }
                    let edge = NSScreen.screens.map(\.frame.maxX).max() ?? 0
                    w.setFrameOrigin(NSPoint(x: edge + 40, y: w.frame.minY))
                    w.orderBack(nil); w.makeKey()
                }
            }
            if let f = arg("--state-log") { StateLog.start(model, file: f) }
            #endif
            if a.contains("--shot") {
                DispatchQueue.main.async {
                    // --shot-width <points> takes the shot in a narrower or wider window (the default is 1440)
                    let width = arg("--shot-width").flatMap(Double.init) ?? 1440
                    if let w = NSApp.windows.first(where: { $0.isVisible }) { w.setFrame(NSRect(x: 80, y: 60, width: width, height: 900), display: true) }
                }
            }
        }
        .sheet(isPresented: $model.showNewWorld) { NewWorldSheet() }
        .sheet(isPresented: $model.showNewEntry) { NewEntrySheet() }
        .sheet(isPresented: $model.showBackups) { BackupsSheet() }
        .sheet(item: Binding(get: { model.bookExport.map(CorkBoard.Ident.init) }, set: { model.bookExport = $0?.id })) { BookExportSheet(format: $0.id) }
        .sheet(item: Binding(get: { model.publishFormat.map(CorkBoard.Ident.init) }, set: { model.publishFormat = $0?.id })) { PublishSheet(format: $0.id) }
        .sheet(item: Binding(get: { model.aiPreview.map { IdentifiedRequest(r: $0) } }, set: { if $0 == nil { model.aiPreview = nil } })) { AIPreviewSheet(r: $0.r) }
        .sheet(item: $model.aiResult) { AIAnswerSheet(r: $0) }
        .sheet(item: $model.aiFlags) { FlagsSheet(r: $0) }
        .sheet(item: Binding(get: { model.aiChecks.map { IdentifiedChecks(c: $0) } }, set: { if $0 == nil { model.aiChecks = nil } })) { ChecksPreviewSheet(checks: $0.c) }
        .sheet(item: Binding(get: { model.compareSnapshot.map(IdentifiedURL.init) }, set: { model.compareSnapshot = $0?.url })) { SnapshotCompareSheet(url: $0.url) }
        .alert("Lorewright", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
}

struct IdentifiedURL: Identifiable { let url: URL; var id: URL { url } }

struct IdentifiedChecks: Identifiable { let c: [AIContext.SentenceCheck]; var id: String { c.first?.sentence ?? "" } }
struct IdentifiedRequest: Identifiable { let r: AIRequest; var id: String { r.user } }

#if DEBUG
/// Test hook, debug builds only (--state-log <file>): appends a line whenever what the window shows changes, so a test that drives
/// the app from outside can read what happened without looking at pixels.
enum StateLog {
    static var timer: Timer?
    static var last = ""
    static var input = "-"

    static func line(_ m: AppModel) -> String {
        let w = NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.frame.width > 600 }
        let responder = w?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        var p: [String] = []
        p.append("section=\(m.section.rawValue)")
        p.append("input=\(input)")
        // where the Guardian's shields are in the window (points, origin top left), so a test can click one
        if let w, let root = w.contentView {
            var marks: [String] = []
            func walk(_ v: NSView) {
                if String(describing: type(of: v)).contains("MarkButton"), !v.isHiddenOrHasHiddenAncestor {
                    let r = v.convert(v.bounds, to: nil)
                    if v.visibleRect.height > 4 { marks.append("\(Int(r.midX)),\(Int(w.frame.height - r.midY))") }
                }
                v.subviews.forEach(walk)
            }
            walk(root)
            p.append("shields=\(marks.joined(separator: ";"))")
        }
        p.append("scene=\(m.selectedSceneID ?? "-")")
        p.append("mode=\(UserDefaults.standard.string(forKey: "manuscriptMode") ?? "Write")")
        p.append("words=\(m.selectedScene?.wordCount ?? 0)")
        p.append("cursor=\(m.cursorLocation)")
        p.append("tab=\(m.inspectorTab.rawValue)")
        p.append("inspectorWanted=\(m.inspectorShown)")
        p.append("inspectorOnScreen=\(m.inspectorOnScreen)")
        p.append("issue=\(m.focusedIssueID ?? "-")")
        p.append("entity=\(m.inspectedEntityID ?? "-")")
        p.append("commentFocus=\(m.commentFocus ?? "-")")
        p.append("comments=\(m.comments.count)")
        p.append("date=\(m.calendar.format(m.worldDay, era: true))")
        p.append("pinned=\(m.pinned)")
        p.append("bar=\(m.sectionBarOnScreen)")
        p.append("barFocus=\(m.sectionBarFocused)")
        p.append("worlds=\(m.showWorlds)")
        p.append("tasks=\(m.tasks.tasks.count)")
        p.append("responder=\(responder)")
        p.append("key=\(w?.isKeyWindow ?? false)")
        p.append("width=\(Int(w?.frame.width ?? 0))")
        p.append("dark=\(Appearance.isDark)")
        p.append("popover=\(m.worldDateOpen ? "worldDate" : m.showWorlds ? "worlds" : "-")")
        return p.joined(separator: " | ")
    }

    /// Test hook: "click x y [count]" in <state log>.cmd (window points, origin top left) puts a mouse click into this
    /// app's own event queue. A click sent from outside to a window that is not in front arrives without a window.
    static func command(_ file: String) {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8), !text.isEmpty else { return }
        try? "".write(toFile: file, atomically: true, encoding: .utf8)
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 600 }) else { return }
        for l in text.split(separator: "\n") {
            let p = l.split(separator: " ")
            guard p.count >= 3, p[0] == "click", let x = Double(p[1]), let y = Double(p[2]) else { continue }
            let count = p.count > 3 ? Int(p[3]) ?? 1 : 1
            let at = NSPoint(x: x, y: Double(w.frame.height) - y)
            // press, hold for a moment, release: a tap gesture ignores a press and a release in the same instant
            for n in 1...count {
                for (k, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(n - 1) * 0.16 + Double(k) * 0.08) {
                        if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: type == .leftMouseDown ? 1 : 0) {
                            NSApp.postEvent(e, atStart: false)
                        }
                    }
                }
            }
        }
    }

    static func start(_ m: AppModel, file: String) {
        try? "".write(toFile: file, atomically: true, encoding: .utf8)
        // what reached the app: the last key and the last click, so a test can tell "not delivered" from "ignored"
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            input = e.type == .keyDown ? "key\(e.keyCode)" : "click@\(Int(e.locationInWindow.x)),\(Int(e.locationInWindow.y))\(e.window == nil ? " no window" : "")"
            return e
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak m] _ in
            guard let m else { return }
            command(file + ".cmd")
            let l = line(m)
            if l == last { return }
            last = l
            if let h = FileHandle(forWritingAtPath: file) { h.seekToEndOfFile(); h.write((l + "\n").data(using: .utf8)!); h.closeFile() }
        }
    }
}
#endif
