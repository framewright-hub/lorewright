import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Appearance: system, light or dark, for every window

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: return "Match System"; case .light: return "Light"; case .dark: return "Dark" } }

    static var current: Appearance { Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system }

    static func apply(_ a: Appearance = current) {
        switch a {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// True when the app is drawn dark right now (also in "Match System").
    static var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

/// The sun and moon button next to the world date lock: switches between light and dark.
struct AppearanceToggle: View {
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            let next: Appearance = scheme == .dark ? .light : .dark
            appearance = next.rawValue
            Appearance.apply(next)
        } label: {
            Image(systemName: scheme == .dark ? "sun.max" : "moon").frame(width: 18)
        }
        .help(scheme == .dark ? "Switch to light mode" : "Switch to dark mode")
    }
}

// MARK: - Settings window (Lorewright › Settings…, ⌘,)

enum SettingsTab: String { case general, ai, connect, privacy }

/// Settings live in the main window, opened from the bottom of the sidebar (as in Passage) or with Command-comma.
struct SettingsPage: View {
    @AppStorage("settingsTab") private var tab = SettingsTab.general.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $tab) {
                Text("General").tag(SettingsTab.general.rawValue)
                Text("AI Helper").tag(SettingsTab.ai.rawValue)
                Text("Claude & ChatGPT").tag(SettingsTab.connect.rawValue)
                Text("Privacy").tag(SettingsTab.privacy.rawValue)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 480)
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 4)
            switch SettingsTab(rawValue: tab) ?? .general {
            case .general: GeneralSettings()
            case .ai: AIHelperSettings()
            case .connect: IntegrationsSettings()
            case .privacy: PrivacyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The Settings button at the bottom of the sidebar.
struct SettingsRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var u = Updater.shared

    var body: some View {
        Button { model.section = .settings } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape").frame(width: 18)
                Text("Settings")
                Spacer()
                if u.release != nil {
                    Text("Update").font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(LW.lamp)).foregroundStyle(LW.onLamp)
                }
            }
            .foregroundStyle(LW.text)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 7).fill(model.section == .settings ? LW.accent.opacity(0.2) : .clear))
        }
        .buttonStyle(.plain)
    }
}

enum SettingsNav {
    /// Opens Settings in the main window on a tab, from menus and buttons.
    static func open(_ t: SettingsTab) {
        UserDefaults.standard.set(t.rawValue, forKey: "settingsTab")
        NSApp.activate(ignoringOtherApps: true)
        opener?()
    }
    static var opener: (() -> Void)?
}

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @AppStorage("openOn") private var openOn = OpenOn.dashboard.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settings").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Appearance").font(.headline)
                        Picker("Theme", selection: $appearance) {
                            ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                        .onChange(of: appearance) { _, v in Appearance.apply(Appearance(rawValue: v) ?? .system) }
                        Text("The sun and moon button next to the world date switches between light and dark.").font(.caption).foregroundStyle(LW.text2)
                        Picker("Open worlds on", selection: $openOn) {
                            ForEach(OpenOn.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                        }.pickerStyle(.segmented).frame(maxWidth: 360)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Writing goals").font(.headline)
                        HStack {
                            Text("Words a day in \(model.world.name)")
                            Spacer()
                            TextField("", value: Binding(get: { model.dailyGoal }, set: { model.setDailyGoal($0) }), format: .number.grouping(.never))
                                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
                        }
                        Text("0 turns the daily goal off. A goal for one scene is set in the scene inspector.").font(.caption).foregroundStyle(LW.text2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                UpdatesCard()
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Writing goals (MVP A5)

extension AppModel {
    var totalWords: Int { scenes.reduce(0) { $0 + $1.wordCount } }

    var dailyGoal: Int { Int(world.raw["goals"]?.object?["daily"]?.number ?? 0) }

    func setDailyGoal(_ n: Int) {
        var g = world.raw["goals"]?.object ?? [:]
        g["daily"] = .number(Double(max(0, n)))
        world.raw["goals"] = .object(g)
        saveWorld()
    }

    private var progressURL: URL? { store?.url.appendingPathComponent("history/progress.json") }
    private static var baselines: [String: Int] = [:]
    static let dayKey: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    /// Words in the manuscript when the day started (written once a day in history/progress.json).
    var todayBaseline: Int {
        guard let url = progressURL else { return totalWords }
        let key = url.path + "|" + AppModel.dayKey.string(from: Date())
        if let b = AppModel.baselines[key] { return b }
        var map = (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url))) ?? [:]
        let today = AppModel.dayKey.string(from: Date())
        if map[today] == nil {
            map[today] = totalWords
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(map).write(to: url, options: .atomic)
        }
        AppModel.baselines[key] = map[today]!
        return map[today]!
    }

    var wordsToday: Int { max(0, totalWords - todayBaseline) }
}

/// "312 / 1,500" with a thin bar; brass when reached.
struct GoalBar: View {
    let value: Int
    let goal: Int
    var label: String

    var body: some View {
        HStack(spacing: 6) {
            Text("\(label)\(value.formatted()) / \(goal.formatted())").monospacedDigit()
            ZStack(alignment: .leading) {
                Capsule().fill(LW.line).frame(width: 60, height: 4)
                Capsule().fill(value >= goal ? LW.lamp : LW.accent).frame(width: 60 * min(1, CGFloat(value) / CGFloat(max(goal, 1))), height: 4)
            }
        }
        .help(value >= goal ? "Goal reached" : "\((goal - value).formatted()) words to go")
    }
}

// MARK: - Parts between books and chapters (MVP A1)

extension Scene {
    var part: Int? { self["part"].flatMap(Int.init) }
}

extension AppModel {
    func partOf(book: Int, chapter: Int) -> Int? {
        scenes.first { $0.book == book && $0.chapter == chapter && $0.part != nil }?.part
    }

    /// The part that starts at this chapter, if any.
    func partStarting(book: Int, chapter: Int) -> Int? {
        guard let p = partOf(book: book, chapter: chapter) else { return nil }
        let earlier = scenes.filter { $0.book == book && $0.chapter < chapter }.map(\.chapter)
        return earlier.max().map { partOf(book: book, chapter: $0) == p ? nil : p } ?? p
    }

    func partTitle(book: Int, part: Int) -> String {
        let title = (world.raw["books"]?.array ?? []).compactMap(\.object).first { Int($0["number"]?.number ?? 0) == book }?["parts"]?
            .array?.compactMap(\.object).first { Int($0["number"]?.number ?? 0) == part }?["title"]?.string
        return "Part \(part)" + (title.map { " · \($0)" } ?? "")
    }

    func setPartTitle(book: Int, part: Int, title: String) {
        var books = world.raw["books"]?.array ?? []
        var i = books.firstIndex { Int($0.object?["number"]?.number ?? 0) == book }
        if i == nil { books.append(.object(["number": .number(Double(book))])); i = books.count - 1 }
        var b = books[i!].object ?? [:]
        var parts = (b["parts"]?.array ?? []).filter { Int($0.object?["number"]?.number ?? 0) != part }
        if !title.isEmpty { parts.append(.object(["number": .number(Double(part)), "title": .string(title)])) }
        b["parts"] = .array(parts)
        books[i!] = .object(b)
        world.raw["books"] = .array(books)
        saveWorld()
    }

    /// A new part in the current book, starting with a new chapter. Earlier chapters without a part become Part 1.
    func addPart() {
        let b = selectedScene?.book ?? 1
        let inBook = scenes.filter { $0.book == b }
        if !inBook.isEmpty && inBook.allSatisfy({ $0.part == nil }) {
            for sc in inBook { updateMeta("part", "1", scene: sc.id) }
        }
        let p = (scenes.filter { $0.book == b }.compactMap(\.part).max() ?? 0) + 1
        let c = (inBook.map(\.chapter).max() ?? 0) + 1
        addScene(book: b, chapter: c)
        if let id = selectedSceneID { updateMeta("part", "\(p)", scene: id) }
    }

    /// Moves a chapter into a part (or out of all parts with nil).
    func setPart(_ part: Int?, book: Int, chapter: Int) {
        for sc in scenes where sc.book == book && sc.chapter == chapter { updateMeta("part", part.map(String.init), scene: sc.id) }
    }
}

struct PartHeader: View {
    @EnvironmentObject var model: AppModel
    let book: Int
    let part: Int
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        Text(model.partTitle(book: book, part: part).uppercased())
            .font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(LW.accent).padding(.top, 8)
            .contextMenu { Button("Rename Part…") { text = ""; editing = true } }
            .popover(isPresented: $editing) {
                HStack {
                    TextField("Title of Part \(part)", text: $text).frame(width: 220).onSubmit { save() }
                    Button("Save") { save() }
                }.padding(12)
            }
    }

    func save() { model.setPartTitle(book: book, part: part, title: text.trimmingCharacters(in: .whitespaces)); editing = false }
}

// MARK: - Custom fields (MVP B1)

extension Record {
    /// Fields the writer added ("fields" object in world.json), in a stable order.
    var customFields: [(key: String, value: String)] {
        (raw["fields"]?.object ?? [:]).map { ($0.key, $0.value.string ?? "") }.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
    }
}

extension AppModel {
    /// Field names every entry of a kind shows ("fieldTemplates" in world.json).
    func fieldTemplate(_ kind: String) -> [String] { world.raw["fieldTemplates"]?.object?[kind]?.stringArray ?? [] }

    func setField(_ entity: String, _ key: String, _ value: String?) {
        updateEntity(entity) { r in
            var f = r.raw["fields"]?.object ?? [:]
            f[key] = value.map(JSONValue.string) ?? nil
            if value == nil { f.removeValue(forKey: key) }
            r.raw["fields"] = f.isEmpty ? nil : .object(f)
        }
    }

    func addFieldToKind(_ kind: String, _ key: String) {
        var t = world.raw["fieldTemplates"]?.object ?? [:]
        var list = t[kind]?.stringArray ?? []
        if !list.contains(key) { list.append(key) }
        t[kind] = .array(list.map(JSONValue.string))
        world.raw["fieldTemplates"] = .object(t)
        saveWorld()
    }

    func removeFieldFromKind(_ kind: String, _ key: String) {
        var t = world.raw["fieldTemplates"]?.object ?? [:]
        t[kind] = .array((t[kind]?.stringArray ?? []).filter { $0 != key }.map(JSONValue.string))
        world.raw["fieldTemplates"] = .object(t)
        saveWorld()
    }
}

struct CustomFieldsCard: View {
    @EnvironmentObject var model: AppModel
    let entity: Record
    @State private var newKey = ""
    @State private var forKind = false

    var keys: [String] {
        var k = model.fieldTemplate(entity.kind)
        for (key, _) in entity.customFields where !k.contains(key) { k.append(key) }
        return k
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Fields").font(.headline)
                Text("Your own fields: rank, colours, motto, anything. Fields that change over time belong in Facts in time.").font(.caption).foregroundStyle(LW.text3)
                ForEach(keys, id: \.self) { key in
                    HStack {
                        Text(key).font(.caption).foregroundStyle(LW.text3).frame(width: 90, alignment: .leading).lineLimit(1)
                        TextField("", text: Binding(get: { entity.raw["fields"]?.object?[key]?.string ?? "" },
                                                    set: { v in model.setField(entity.id, key, v.isEmpty ? nil : v) }))
                        Menu {
                            if model.fieldTemplate(entity.kind).contains(key) {
                                Button("Remove from Every \(entity.kind.kindTitle)") { model.removeFieldFromKind(entity.kind, key); model.setField(entity.id, key, nil) }
                            } else {
                                Button("Add to Every \(entity.kind.kindTitle)") { model.addFieldToKind(entity.kind, key) }
                                Button("Remove Field", role: .destructive) { model.setField(entity.id, key, nil) }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                    }
                }
                HStack {
                    TextField("New field name", text: $newKey).onSubmit(add)
                    Toggle("Every \(entity.kind.kindTitle.lowercased())", isOn: $forKind).toggleStyle(.checkbox).font(.caption)
                    Button("Add", action: add).disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    func add() {
        let k = newKey.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return }
        if forKind { model.addFieldToKind(entity.kind, k) } else { model.setField(entity.id, k, "") }
        newKey = ""
    }
}

// MARK: - Entity chooser: a button and a searchable list, light enough for worlds of thousands of entries

struct EntityChooser: View {
    @EnvironmentObject var model: AppModel
    let kind: String
    let selection: String?
    let onChange: (String?) -> Void
    @State private var open = false
    @State private var query = ""

    var matches: [Record] {
        let all = model.world.entities.lazy.filter { $0.kind == kind }
        let q = query.trimmingCharacters(in: .whitespaces)
        let hits = q.isEmpty ? Array(all.prefix(200)) : Array(all.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.aliases.contains { $0.localizedCaseInsensitiveContains(q) } }.prefix(200))
        return hits.sorted { $0.name < $1.name }
    }

    var body: some View {
        Button { query = ""; open = true } label: {
            HStack {
                Text(selection.map { model.name($0) } ?? "None").lineLimit(1).foregroundStyle(selection == nil ? LW.text3 : LW.text)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(LW.text3)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .popover(isPresented: $open, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search \(kind.kindTitle.lowercased())s", text: $query).textFieldStyle(.roundedBorder)
                List {
                    Button("None") { onChange(nil); open = false }.buttonStyle(.plain).foregroundStyle(LW.text3)
                    ForEach(matches) { e in
                        Button { onChange(e.id); open = false } label: {
                            HStack { Text(e.name); Spacer(); if e.id == selection { Image(systemName: "checkmark") } }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.frame(height: 260)
                let total = model.world.entities.lazy.filter { $0.kind == kind }.count
                if total > 200 { Text("Showing up to 200 of \(total). Type to narrow.").font(.caption2).foregroundStyle(.secondary) }
            }.padding(10).frame(width: 280)
        }
    }
}
