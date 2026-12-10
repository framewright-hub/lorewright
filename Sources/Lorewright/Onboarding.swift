import SwiftUI
import AppKit
import LorewrightCore

// MVP D4 (first run), D5 (progressive disclosure), D6 (sample world tour).

// MARK: - D5: which sections the sidebar shows

extension AppModel {
    static let showAllKey = "showAllSections"
    var showAllSections: Bool {
        get { UserDefaults.standard.bool(forKey: Self.showAllKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.showAllKey); objectWillChange.send() }
    }

    /// A new world starts with Manuscript, Codex and Timeline. The rest appears when it has something to show,
    /// or for good with View › Show All Sections.
    func isVisible(_ s: Section) -> Bool {
        if showAllSections || tourStep != nil || section == s { return true }
        switch s {
        case .dashboard, .tasks, .manuscript, .codex, .timeline, .calendar, .geography, .history, .cartographer, .globe: return true
        case .atlas: return !world.maps.isEmpty || world.entities.contains { $0.kind == "place" }
        case .families: return world.entities.contains { !$0.list("parents").isEmpty }
        case .factions: return !world.relations.isEmpty || world.entities.filter { FactionsView.partyKinds.contains($0.kind) }.count >= 2
        case .search: return scenes.count >= 3
        case .guardian: return !world.entities.isEmpty && scenes.contains { !$0.proseBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .inbox: return !openProposals.isEmpty || !importBatches.isEmpty
        case .settings: return true
        }
    }
}

// MARK: - D6: the sample world tour

struct TourStep {
    let title: String
    let text: (AppModel) -> String
    let go: (AppModel) -> Void
    var action: (title: String, run: (AppModel) -> Void)? = nil
}

// Where the tour and the test hooks point: the optional "tour" object in world.json (docs/SAMPLE-WORLD.md),
// else something found in the world itself, so they work on any world.
extension AppModel {
    func tourValue(_ k: String) -> String? { world.raw["tour"]?.object?[k]?.string.flatMap { $0.isEmpty ? nil : $0 } }
    func tourText(_ k: String, _ fallback: String) -> String { world.raw["tour"]?.object?["text"]?.object?[k]?.string ?? fallback }
    /// tour.scene, else the first scene with an open finding anchored in its text, else the first scene.
    var tourScene: Scene? {
        if let id = tourValue("scene"), let s = scenes.first(where: { $0.id == id }) { return s }
        return scenes.first { s in issues.contains { $0.scene == s.id && !$0.onPurpose && $0.quote != nil } } ?? scenes.first
    }
    /// tour.date, else the tour scene's date.
    var tourDate: String? { tourValue("date") ?? tourScene?.date }
    /// tour.earlyDate, else the earliest scene date.
    var tourEarlyDate: String? {
        tourValue("earlyDate") ?? scenes.compactMap(\.date).filter { calendar.day($0) != nil }.min { calendar.day($0)! < calendar.day($1)! }
    }
    /// tour.place, else the first canon place or state with a ruler, else the first canon place.
    var tourPlace: String? {
        if let p = tourValue("place") { return p }
        let canon = world.entities.filter { $0.isCanon && ($0.kind == "place" || $0.kind == "state") }
        return (canon.first { e in world.allFacts(for: e.id).contains { $0["attribute"] == "ruledBy" } } ?? canon.first { $0.kind == "place" })?.id
    }
    /// tour.person, else the first canon person on stage in the tour scene with a birth date, else the first canon person.
    var tourPerson: String? {
        if let p = tourValue("person") { return p }
        let people = world.entities.filter { $0.isCanon && $0.kind == "person" }
        let born = people.filter { $0["born"] != nil }
        return (born.first { tourScene?.present.contains($0.id) == true } ?? born.first ?? people.first)?.id
    }
    /// The open finding of the tour scene, of rule tour.issueRule when set.
    var tourIssue: Issue? {
        let s = tourScene?.id, r = tourValue("issueRule")
        return issues.first { $0.scene == s && !$0.onPurpose && (r == nil || $0.rule == r) } ?? issues.first { $0.scene == s && !$0.onPurpose }
    }
    /// tour.names (a list), else up to three entries on stage in the tour scene.
    var tourNames: String {
        let ids = world.raw["tour"]?.object?["names"]?.stringArray ?? (tourScene.map { Array(($0.present + [$0.place].compactMap { $0 }).prefix(3)) } ?? [])
        let names = ids.map { world.entity($0)?.name ?? $0 }
        switch names.count {
        case 0: return "a marked name"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " or " + names.last!
        }
    }
}

extension AppModel {
    var isSample: Bool { store?.url.lastPathComponent == Self.sampleFolder }

    static let tour: [TourStep] = [
        TourStep(title: "Names know what they are",
                 text: { m in m.tourText("names", "Names from the Codex are marked in the text. Click \(m.tourNames) to see the card as it stands on this scene's date.") },
                 go: { m in m.section = .manuscript; m.selectedSceneID = m.tourScene?.id; if let d = m.calendar.day(m.tourDate) { m.worldDay = d } }),
        TourStep(title: "The world has a date",
                 text: { m in
                     let who = m.tourPlace.map { "who rules \(m.world.entity($0)?.name ?? $0)" } ?? "who rules where"
                     let dates = [m.tourEarlyDate, m.tourDate].compactMap { $0 }
                     let tryIt = dates.count == 2 && dates[0] != dates[1] ? " Try \(dates[0]), then \(dates[1])." : ""
                     return m.tourText("date", "Drag the World date at the top. Every card changes with it: ages, who is alive, \(who).\(tryIt)")
                 },
                 go: { m in m.section = .codex; m.selectedEntityID = m.tourPlace; if let d = m.calendar.day(m.tourEarlyDate) { m.worldDay = d } }),
        TourStep(title: "The Guardian reads with you",
                 text: { m in m.tourText("guardian", "Mistakes are planted in these books and in the world itself: someone on stage after their death, in two places at once, a journey too fast, a wrong age, a wrong relation, a border that outlives its realm. The Guardian finds them against the Codex, by rules, with the sentence and the source.") },
                 go: { m in m.section = .guardian }),
        TourStep(title: "And in the margin while you write",
                 text: { m in m.tourText("margin", "A shield in the margin marks a finding on that line, and the words are underlined. Click one: keep it, or mark it on purpose. A finding marked on purpose stays quiet.") },
                 go: { m in m.section = .manuscript; if let s = m.tourScene?.id { m.select(scene: s) }; if let i = m.tourIssue { m.goTo(issue: i) } }),
        TourStep(title: "Bring your notes in",
                 text: { m in m.tourText("inbox", "The Import Inbox reads notes, Word files and scanned PDFs, and proposes entries and facts. Nothing enters the Codex until you accept it, and a whole import can be undone.") },
                 go: { m in m.section = .inbox },
                 action: ("Import the Sample Notes", { m in
                     if let u = m.store?.url.appendingPathComponent("notes-import.md") { Importer.importNotes(m, url: u) }
                 })),
    ]

    func startTour() { tourStep = 0; Self.tour[0].go(self) }
    func tourGo(_ i: Int) {
        guard Self.tour.indices.contains(i) else { endTour(); return }
        tourStep = i; Self.tour[i].go(self)
    }
    func endTour() { tourStep = nil; UserDefaults.standard.set(true, forKey: "tourDone") }
}

struct TourCard: View {
    @EnvironmentObject var model: AppModel
    let i: Int
    static let bg = Color(red: 0x0E / 255, green: 0x3B / 255, blue: 0x43 / 255)
    static let ink = Color(red: 0xF3 / 255, green: 0xF0 / 255, blue: 0xE8 / 255)
    static let dim = Color(red: 0xB3 / 255, green: 0xCA / 255, blue: 0xCC / 255)

    var body: some View {
        let s = AppModel.tour[i]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tour · \(i + 1) of \(AppModel.tour.count)").font(.caption.weight(.semibold)).foregroundStyle(TourCard.dim)
                Spacer()
                Button { model.endTour() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(TourCard.dim)
                    .help("End the tour")
            }
            Text(s.title).font(LW.serif(18, .bold)).foregroundStyle(TourCard.ink)
            Text(s.text(model)).font(.callout).foregroundStyle(TourCard.ink).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let a = s.action { Button(a.title) { a.run(model) }.controlSize(.small) }
                Spacer()
                if i > 0 { Button("Back") { model.tourGo(i - 1) }.controlSize(.small) }
                Button(i == AppModel.tour.count - 1 ? "Done" : "Next") { model.tourGo(i + 1) }
                    .controlSize(.small).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 360)
        .background(TourCard.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        .environment(\.colorScheme, .dark)   // same deep teal card in both modes, with dark controls
        .padding(20)
    }
}

// MARK: - D4: the privacy step on first run

struct PrivacyStep: View {
    @EnvironmentObject var model: AppModel
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 26)).foregroundStyle(LW.accent)
            Text("Before you start").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
            point("internaldrive", "Your world is a folder on this Mac", "Plain Markdown and JSON in Documents › Lorewright. You can open it without Lorewright and copy it anywhere.")
            point("network.slash", "Lorewright connects to nothing on its own", "No account, no analytics. The update check and AI stay off until you turn them on in Settings.")
            point("sparkles", "AI is off", "If you want it, it runs on this Mac (Apple Intelligence, Ollama or LM Studio), with your ChatGPT or Claude plan, or with an API key. You see what it reads before it reads it, and a confidential project never leaves this Mac.")
            point("clock.arrow.circlepath", "Copies are kept for you", "Lorewright backs up the world while you write and keeps a history of every entry.")
            HStack { Spacer(); Button("Continue") { done() }.keyboardShortcut(.defaultAction).controlSize(.large) }
        }
        .padding(32).frame(width: 560)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 24, y: 8)
    }

    func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).frame(width: 28).foregroundStyle(LW.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LW.text)
                Text(text).font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
