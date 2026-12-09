import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LorewrightCore

// Stage 4: Publish World (series bible, wiki, game JSON) and the MCP connection to Claude and ChatGPT.

struct PublishSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var format: String
    @State private var upToDate = false
    @State private var dateText = ""
    @State private var drafts = false
    @State private var sections = Set(PublishSection.allCases)
    @State private var author = ""

    var asOf: Int? { upToDate ? model.calendar.day(dateText) : nil }
    var view: WorldView {
        WorldView(world: model.world, scenes: model.scenes, options: PublishOptions(asOf: asOf, includeDrafts: drafts, sections: sections))
    }

    var body: some View {
        let v = view
        VStack(alignment: .leading, spacing: 14) {
            Text("Publish World").font(LW.serif(24, .bold))
            Picker("Format", selection: $format) {
                Text("Series Bible, PDF").tag("bible-pdf")
                Text("Series Bible, EPUB").tag("bible-epub")
                Text("Wiki, a folder of web pages").tag("wiki")
                Text("Game engine, JSON").tag("game")
            }
            Text(blurb).font(.caption).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
            Form {
                Toggle("Only what the reader knows by a world date", isOn: $upToDate)
                if upToDate {
                    TextField("World date", text: $dateText, prompt: Text("12 Bloodbloom 1009"))
                    if asOf == nil { Text("Not a date of this world.").font(.caption).foregroundStyle(Color(nsColor: .guardianNS)) }
                }
                Toggle("Include drafts and entries to decide", isOn: $drafts)
                if format != "game" {
                    LabeledContent("Sections") {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(PublishSection.allCases) { s in
                                Toggle(s.title, isOn: Binding(get: { sections.contains(s) }, set: { if $0 { sections.insert(s) } else { sections.remove(s) } }))
                            }
                        }
                    }
                }
                if format.hasPrefix("bible") { TextField("Author", text: $author, prompt: Text("Your name as it goes on the title page")) }
            }
            Text("\(v.entries.count) entries, \(v.events.count) events, \(v.relations.count) relations. \(v.scopeLine)")
                .font(.caption).foregroundStyle(LW.text3)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Publish…") { publish() }.keyboardShortcut(.defaultAction).disabled(upToDate && asOf == nil)
            }
        }
        .padding(22).frame(width: 500)
        .onAppear {
            author = model.bookAuthor
            dateText = model.calendar.format(model.worldDay)
        }
    }

    var blurb: String {
        switch format {
        case "bible-pdf": return "A book of the world for an editor, a translator or a co-writer: every entry with its facts, dates and sources, the timeline and the relations, laid out like your print book."
        case "bible-epub": return "The same series bible as an e-book, for reading on a phone or a tablet."
        case "wiki": return "Plain web pages, one per entry, that open from disk or any web host. No script and nothing loaded from elsewhere. Publishing it is up to you; Lorewright uploads nothing."
        default: return "The canon as data for Unity, Godot or a script: entries, facts as states with start and end days, events, relations and the calendar. Days are whole numbers from the start of year 0."
        }
    }

    func publish() {
        model.flushSaves()
        let v = view
        do {
            switch format {
            case "wiki":
                let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                p.prompt = "Publish Here"; p.message = "Choose where the wiki folder goes."
                guard p.runModal() == .OK, let base = p.url else { return }
                let dir = base.appendingPathComponent("\(model.world.name) Wiki")
                for f in StaticWiki.files(v) {
                    let u = dir.appendingPathComponent(f.path)
                    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try f.data.write(to: u, options: .atomic)
                }
                model.message = "Wrote the wiki, \(v.entries.count) entry pages, to \(dir.lastPathComponent)."
                NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent("index.html")])
            default:
                let ext = format == "game" ? "json" : format == "bible-epub" ? "epub" : "pdf"
                let p = NSSavePanel()
                p.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
                p.nameFieldStringValue = model.world.name + (format == "game" ? " (game)" : " Series Bible") + "." + ext
                guard p.runModal() == .OK, let url = p.url else { return }
                if author != model.bookAuthor { model.bookAuthor = author }
                switch format {
                case "game": try GameExport.json(v).write(to: url, options: .atomic); model.message = "Exported \(v.entries.count) entries to \(url.lastPathComponent)."
                case "bible-epub": try Workshop.epub(SeriesBible.book(v, author: author)).write(to: url, options: .atomic); model.message = "Exported the series bible to \(url.lastPathComponent)."
                default:
                    let r = try Workshop.pdf(SeriesBible.book(v, author: author), format: .trade, to: url)
                    model.message = "Exported the series bible, \(r.pages) pages, to \(url.lastPathComponent)."
                }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            dismiss()
        } catch { model.message = "Publishing failed: \(error.localizedDescription)" }
    }
}

// MARK: - MCP: Lorewright inside Claude Desktop, the ChatGPT app and Codex

/// Adds the read-only helper to Claude Desktop and to ~/.codex/config.toml (ChatGPT app and Codex), only on the
/// writer's click, with a backup of each file next to it.
enum MCPInstall {
    static let key = "lorewright"
    static var command: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lorewright-mcp").path }
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var claudeConfig: URL { home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json") }
    static var codexConfig: URL { home.appendingPathComponent(".codex/config.toml") }
    static var inApplications: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }
    static var helperPresent: Bool { FileManager.default.isExecutableFile(atPath: command) }

    static func toml(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
    static var claudeJSON: String { "\"\(key)\": { \"command\": \"\(toml(command))\" }" }
    static var codexTOML: String { "[mcp_servers.\(key)]\ncommand = \"\(toml(command))\"" }

    static func backup(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let b = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".lorewright-backup")
        try? FileManager.default.removeItem(at: b)
        try? FileManager.default.copyItem(at: url, to: b)
    }

    static func unreadable(_ what: String) -> NSError {
        NSError(domain: "Lorewright", code: 1, userInfo: [NSLocalizedDescriptionKey: "The \(what) settings file exists but could not be read, so it was left unchanged."])
    }

    /// Writes a settings file in place of the old one with the old one's permissions (it may hold keys).
    static func write(_ data: Data, to url: URL) throws {
        let perms = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        try data.write(to: url, options: .atomic)
        if let perms { try? FileManager.default.setAttributes([.posixPermissions: perms], ofItemAtPath: url.path) }
    }

    static func claudeRoot() throws -> [String: Any] {
        if !FileManager.default.fileExists(atPath: claudeConfig.path) { return [:] }
        guard let d = try? Data(contentsOf: claudeConfig) else { throw unreadable("Claude Desktop") }
        if d.isEmpty { return [:] }
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw NSError(domain: "Lorewright", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Claude Desktop settings file could not be read, so it was left unchanged."])
        }
        return o
    }
    static var claudeInstalled: Bool { ((try? claudeRoot())?["mcpServers"] as? [String: Any])?[key] != nil }
    static func setClaude(_ on: Bool) throws {
        var root = try claudeRoot()
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers[key] = on ? ["command": command, "args": [String]()] : nil
        root["mcpServers"] = servers
        try FileManager.default.createDirectory(at: claudeConfig.deletingLastPathComponent(), withIntermediateDirectories: true)
        backup(claudeConfig)
        try write(try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), to: claudeConfig)
    }

    static var codexInstalled: Bool {
        ((try? String(contentsOf: codexConfig, encoding: .utf8)) ?? "").components(separatedBy: .newlines)
            .contains { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.\(key)]" }
    }
    static func withoutUs(_ text: String) -> String {
        var out: [String] = [], skip = false
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { skip = t == "[mcp_servers.\(key)]" || t.hasPrefix("[mcp_servers.\(key).") }
            if !skip { out.append(line) }
        }
        while out.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }
    static func setCodex(_ on: Bool) throws {
        var old = ""
        if FileManager.default.fileExists(atPath: codexConfig.path) {
            guard let t = try? String(contentsOf: codexConfig, encoding: .utf8) else { throw unreadable("Codex") }
            old = t
        }
        var text = withoutUs(old)
        if on { text += (text.isEmpty ? "" : "\n\n") + codexTOML }
        try FileManager.default.createDirectory(at: codexConfig.deletingLastPathComponent(), withIntermediateDirectories: true)
        backup(codexConfig)
        try write(Data((text + "\n").utf8), to: codexConfig)
    }
}

struct IntegrationsSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var message = ""
    @State private var tick = 0

    var body: some View {
        let _ = tick
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Claude and ChatGPT").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                Text("Ask about your world in the chat you already use. Claude Desktop, the ChatGPT app and Codex can call Lorewright as a tool (MCP): search the world, read an entry, see who is alive and what is true on a world date, read the timeline. The tools only read; nothing in the world changes. Only what a tool returns goes to that app, and a world marked confidential answers nothing.")
                    .font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
                if !MCPInstall.inApplications {
                    Label("Move Lorewright to the Applications folder first, so the connection keeps working after updates.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color(nsColor: .guardianNS))
                }
                HStack(alignment: .top, spacing: 12) {
                    card("Claude Desktop", "Uses your Claude plan. Restart Claude Desktop after adding.", MCPInstall.claudeInstalled) { try MCPInstall.setClaude($0) }
                    card("ChatGPT app and Codex", "Uses your ChatGPT plan, through ~/.codex/config.toml. Restart the app after adding.", MCPInstall.codexInstalled) { try MCPInstall.setCodex($0) }
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Which world").font(.headline)
                        Text("The tools answer from the world you opened last (now \(model.world.name)); ask for another by name, for example “in atlas”. Confidential: \(model.confidential ? "yes, so this world is not shared" : "no").")
                            .font(.caption).foregroundStyle(LW.text2)
                    }
                }
                DisclosureGroup("Set it up by hand") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Claude Desktop, inside \"mcpServers\" in claude_desktop_config.json:").font(.caption)
                        Text(MCPInstall.claudeJSON).font(.caption.monospaced()).textSelection(.enabled)
                        Text("ChatGPT app and Codex, in ~/.codex/config.toml:").font(.caption)
                        Text(MCPInstall.codexTOML).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(LW.text2) }
            }
            .padding(18).frame(maxWidth: 760, alignment: .leading)
        }
    }

    func card(_ title: String, _ sub: String, _ on: Bool, _ set: @escaping (Bool) throws -> Void) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(sub).font(.caption).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
                Text(on ? "Lorewright is added." : "Not added.").font(.caption.weight(.semibold)).foregroundStyle(on ? LW.accent : LW.text3)
                Button(on ? "Remove" : "Add Lorewright") {
                    do { try set(!on); message = on ? "Removed from \(title)." : "Added to \(title). A backup of the old settings file was kept next to it." }
                    catch { message = error.localizedDescription }
                    tick += 1
                }
                .controlSize(.small).disabled(!MCPInstall.helperPresent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
