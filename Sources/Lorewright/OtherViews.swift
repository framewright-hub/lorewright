import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Timeline (MVP B8)

struct TimelineView: View {
    @EnvironmentObject var model: AppModel
    @State private var order = 0

    struct Item: Identifiable { let id: String; let day: Int; let title: String; let detail: String; let kind: String; let status: String; let sceneID: String? }

    var items: [Item] {
        let c = model.calendar
        var out: [Item] = model.world.events.compactMap { e in
            c.day(e["date"]).map { Item(id: e.id, day: $0, title: e.name, detail: [e["place"].map(model.name), e["note"]].compactMap { $0 }.joined(separator: " · "), kind: "event", status: e.status, sceneID: nil) }
        }
        out += model.scenes.compactMap { s in
            c.day(s.date).map { Item(id: "scene-" + s.id, day: $0, title: s.title, detail: "\(model.bookTitle(s.book)), ch. \(s.chapter)" + (s.place.map { " · " + model.name($0) } ?? ""), kind: "scene", status: s["status"] ?? "draft", sceneID: s.id) }
        }
        return out.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
    }

    var lanes: [Record] {
        let ids = Set(model.scenes.flatMap { $0.present + [$0.pov].compactMap { $0 } })
        return model.world.entities.filter { ids.contains($0.id) && $0.kind == "person" }
            .sorted { (model.calendar.day($0["born"]) ?? 0) < (model.calendar.day($1["born"]) ?? 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Timeline").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                Text("\(model.calendar.name), \(model.calendar.months.count) months" + (model.calendar.sameLengthMonths ? " of \(model.calendar.daysPerMonth) days" : ", \(model.calendar.daysPerYear) days a year") + (model.calendar.weekdays.isEmpty ? "" : ", \(model.calendar.weekdays.count)-day week")).font(.caption).foregroundStyle(LW.text2)
                Spacer()
                Picker("", selection: $order) { Text("World order").tag(0); Text("Book order").tag(1) }.pickerStyle(.segmented).frame(width: 220)
            }
            // a large cast is taller than the window: the lanes scroll and leave room for the list
            Card(padding: 12) {
                let h = CGFloat(lanes.count) * 26 + 40
                ScrollView { lanesChart.frame(height: h) }.frame(height: min(h, 300))
            }
            Card(padding: 0) {
                List {
                    ForEach(order == 0 ? items : bookOrder) { it in
                        HStack(alignment: .top, spacing: 10) {
                            Text(model.calendar.format(it.day)).font(.caption.monospacedDigit()).foregroundStyle(it.day <= model.worldDay ? LW.text : LW.text3).frame(width: 110, alignment: .leading)
                            Image(systemName: it.kind == "scene" ? "text.book.closed" : "sparkles").foregroundStyle(it.kind == "scene" ? LW.accent : LW.lamp)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(it.title).foregroundStyle(LW.text)
                                if !it.detail.isEmpty { Text(it.detail).font(.caption).foregroundStyle(LW.text3) }
                            }
                            Spacer()
                            if it.kind == "event" { StatusPill(status: it.status) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let s = it.sceneID { model.section = .manuscript; model.select(scene: s) }
                            else { model.worldDay = it.day; model.pinned = true }
                        }
                    }
                }.scrollContentBackground(.hidden).frame(minHeight: 200)
            }
        }.padding(16)
    }

    var bookOrder: [Item] {
        let s = model.sortedScenes.map(\.id)
        return items.filter { $0.kind == "scene" }.sorted { s.firstIndex(of: $0.sceneID!)! < s.firstIndex(of: $1.sceneID!)! }
    }

    var lanesChart: some View {
        let c = model.calendar
        // The lanes show who is on stage when, so they span the scenes (a year either side), not the whole
        // history of the world: a thousand years would press every scene into the last pixels.
        let days = model.scenes.compactMap { c.day($0.date) }
        let r: ClosedRange<Int> = days.isEmpty ? model.dateRange : (days.min()! - c.daysPerYear)...(days.max()! + c.daysPerYear)
        let lo = Double(r.lowerBound), hi = Double(max(r.upperBound, r.lowerBound + 1))
        return GeometryReader { geo in
            let left: CGFloat = 120, w = geo.size.width - left - 8
            let x: (Int) -> CGFloat = { left + CGFloat((Double($0) - lo) / (hi - lo)) * w }
            ZStack(alignment: .topLeading) {
                ForEach(Array(stride(from: c.year(r.lowerBound) + 1, through: c.year(r.upperBound), by: max(1, (c.year(r.upperBound) - c.year(r.lowerBound)) / 8))), id: \.self) { y in
                    let xx = x(c.yearStart(y))
                    Path { p in p.move(to: CGPoint(x: xx, y: 18)); p.addLine(to: CGPoint(x: xx, y: geo.size.height)) }.stroke(LW.line)
                    Text(c.yearText(y)).font(.caption2).foregroundStyle(LW.text3).position(x: xx, y: 8)
                }
                ForEach(Array(lanes.enumerated()), id: \.element.id) { i, e in
                    let y = CGFloat(i) * 26 + 34
                    Text(e.name).font(.caption).foregroundStyle(LW.text2).frame(width: left - 8, alignment: .leading).position(x: (left - 8) / 2, y: y)
                    let b = c.day(e["born"]) ?? r.lowerBound, d = c.day(e["died"]) ?? r.upperBound
                    RoundedRectangle(cornerRadius: 4).fill(e.isCanon ? LW.accent.opacity(0.75) : LW.draft.opacity(0.4))
                        .frame(width: max(4, x(min(d, r.upperBound)) - x(max(b, r.lowerBound))), height: 10)
                        .position(x: (x(min(d, r.upperBound)) + x(max(b, r.lowerBound))) / 2, y: y)
                    ForEach(model.scenes.filter { $0.present.contains(e.id) }) { s in
                        if let sd = c.day(s.date) {
                            Circle().fill(LW.card).overlay(Circle().stroke(LW.hero, lineWidth: 2)).frame(width: 9, height: 9).position(x: x(sd), y: y)
                                .help("\(s.title), \(s.date ?? "")")
                        }
                    }
                }
                if r.contains(model.worldDay) {
                    Rectangle().fill(LW.lamp).frame(width: 2, height: geo.size.height - 16).position(x: x(model.worldDay), y: geo.size.height / 2 + 8)
                }
            }
        }
    }
}

// MARK: - Guardian (moved into the MVP 9.12.2026)

struct GuardianView: View {
    @EnvironmentObject var model: AppModel
    @State private var showPurpose = false
    @AppStorage("guardianScope") private var scopeKey = "all"

    var scope: ReportScope {
        let p = scopeKey.split(separator: ":").compactMap { Int($0) }
        return ReportScope(book: p.first, chapter: p.count > 1 ? p[1] : nil)
    }
    static func key(_ s: ReportScope) -> String { s.book.map { b in s.chapter.map { "\(b):\($0)" } ?? "\(b)" } ?? "all" }

    var body: some View {
        let report = GuardianReport(world: model.world, scenes: model.scenes, issues: model.issues, scope: scope)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Guardian").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                    Spacer()
                    Picker("Report for", selection: $scopeKey) {
                        ForEach(ReportScope.scopes(of: model.scenes), id: \.self) { s in
                            Text(s.title(bookTitles: model.bookTitles)).tag(Self.key(s))
                        }
                    }.frame(width: 320)
                    Toggle("Show “on purpose”", isOn: $showPurpose).toggleStyle(.switch).controlSize(.small)
                    Button { model.flushSaves(); model.rebuild() } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                    Button { model.exportGuardianReport(report) } label: { Label("Export Report…", systemImage: "square.and.arrow.up") }
                }
                Text("Checks the manuscript against canon facts and the world calendar. Rules only, no AI, nothing leaves this Mac. Draft and To Decide never raise a warning. The same findings show in the editor's margin while you write.")
                    .font(.callout).foregroundStyle(LW.text2)
                HStack(spacing: 8) {
                    Text("Manuscript language").font(.caption).foregroundStyle(LW.text3)
                    Picker("Manuscript language", selection: Binding(get: { model.world.language }, set: { model.world.language = $0; model.saveWorld(); model.rebuild() })) {
                        Text("English").tag("en")
                        Text("Polish, with inflected names").tag("pl")
                    }.labelsHidden().fixedSize().controlSize(.small)
                    Text(model.world.language == "pl" ? "Finds Ilvany, Heskiem, Calderze as Ilvane, Hesk, Calder." : "Finds names, aliases and ’s forms as written.")
                        .font(.caption).foregroundStyle(LW.text3)
                }
                HStack(spacing: 12) {
                    stat("\(report.open.count)", "to look at")
                    stat("\(report.onPurpose.count)", "on purpose")
                    stat("\(report.scenes.count)", "scenes checked")
                    stat("\(report.words.formatted())", "words")
                }
                if !report.byRule.isEmpty {
                    FlowRow(items: report.byRule.map { "\($0.title): \($0.count)" }) { t in
                        Text(t).font(.caption).foregroundStyle(LW.text2).padding(.horizontal, 8).padding(.vertical, 3).background(LW.card, in: Capsule())
                    }
                }
                if report.open.isEmpty {
                    HeroCard { Label("Nothing in \(scope.title(bookTitles: model.bookTitles).lowercased()) contradicts the canon.", systemImage: "checkmark.seal").font(.headline) }
                }
                ForEach(report.open + (showPurpose ? report.onPurpose : [])) { i in
                    Card {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(i.ruleTitle).font(.system(size: 11, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 2)
                                        .foregroundStyle(i.onPurpose ? LW.text2 : LW.onLamp)
                                        .background(i.onPurpose ? LW.draftBg : LW.lamp.opacity(0.8), in: Capsule())
                                    if let s = i.scene, let sc = model.scenes.first(where: { $0.id == s }) {
                                        Text("\(model.bookTitle(sc.book)), ch. \(sc.chapter), “\(sc.title)” · \(sc.date ?? "")").font(.caption).foregroundStyle(LW.text3)
                                    } else { Text("World data").font(.caption).foregroundStyle(LW.text3) }
                                }
                                Text(i.message).foregroundStyle(LW.text)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Button(i.scene == nil ? "Open" : "Go to Text") { model.goTo(issue: i) }
                                Button(i.onPurpose ? "Not on Purpose" : "It Is on Purpose") { model.markOnPurpose(i, !i.onPurpose) }
                                    .help("Keeps a deliberate contradiction (a lie, a forgery, a mistake of the character) out of the report.")
                                Button("Make a Task") { model.task(forIssue: i) }.help("A task in Tasks, linked to this finding. It closes by itself when the finding is gone.")
                                if i.rule == "ai" { Button("Dismiss") { model.setAINote(i, status: "dismissed") }.help("The model was wrong here.") }
                            }.controlSize(.small)
                        }
                    }.opacity(i.onPurpose ? 0.7 : 1)
                }
            }.padding(16)
        }
    }

    func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading) {
            Text(n).font(LW.serif(26, .bold)).foregroundStyle(LW.text)
            Text(label).font(.caption).foregroundStyle(LW.text2)
        }.padding(12).frame(width: 140, alignment: .leading).background(LW.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Import Inbox (MVP C, first version: names from notes and the manuscript)

// MARK: - Privacy Center (MVP D1)

struct PrivacyView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Privacy Center").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                Text("Your world stays on this Mac. Everything that could ever send data is listed here. In this version that is the AI Helper (on this Mac, your ChatGPT or Claude plan, or an API key), the update check, the connection to Claude and ChatGPT, and tasks in Reminders and Calendar, and all four are off until you turn them on.").foregroundStyle(LW.text2)
                HStack(alignment: .top, spacing: 12) {
                    HeroCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Saved on this Mac", systemImage: "internaldrive").font(.headline)
                            Text(model.store?.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "").font(.caption).foregroundStyle(LW.onHero2)
                            Text("Plain Markdown and JSON you can open without Lorewright.").font(.caption).foregroundStyle(LW.onHero2)
                            Button("Show in Finder") { if let u = model.store?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                                .buttonStyle(OnHeroButton())
                        }
                    }
                    SendLogCard()
                }
                AIPrivacyCard()
                UpdatesCard()
                ConnectPrivacyCard()
                TaskSyncCard()
            }.padding(16)
        }
    }
}

/// Privacy Center row for the read-only MCP connection (Settings › Claude & ChatGPT): says where Lorewright is added
/// and what those apps can read.
struct ConnectPrivacyCard: View {
    @EnvironmentObject var model: AppModel

    static func state(claude: Bool, codex: Bool) -> String {
        let apps = [claude ? "Claude Desktop" : nil, codex ? "the ChatGPT app and Codex" : nil].compactMap { $0 }
        if apps.isEmpty { return "Off. Lorewright is not added to Claude Desktop or the ChatGPT app, so they read nothing." }
        return "Added to \(apps.joined(separator: " and ")). Read-only tools: only what a tool returns goes to that app."
    }

    var body: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude and ChatGPT (MCP)").font(.callout.weight(.semibold))
                    Text(Self.state(claude: MCPInstall.claudeInstalled, codex: MCPInstall.codexInstalled))
                        .font(.caption).foregroundStyle(LW.text2)
                    if model.store != nil && model.confidential {
                        Text("This project is confidential: it answers nothing to those apps.").font(.caption).foregroundStyle(LW.accent)
                    }
                }
                Spacer()
                Button("Claude & ChatGPT Settings") { SettingsNav.open(.connect) }.controlSize(.small)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
