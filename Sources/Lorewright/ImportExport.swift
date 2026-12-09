import SwiftUI
import AppKit
import PDFKit
import NaturalLanguage
import UniformTypeIdentifiers
import LorewrightCore

enum Importer {
    // MARK: manuscript (MVP A9): Scrivener, Word, RTF, Markdown, text

    static func importManuscript(_ model: AppModel) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.plainText, .rtf, UTType(filenameExtension: "md")!, UTType(filenameExtension: "docx")!,
                                 UTType(filenameExtension: "scriv") ?? .package, .package, .folder]
        p.canChooseDirectories = true
        p.treatsFilePackagesAsDirectories = false
        p.message = "Choose a Scrivener project (.scriv), a Word or RTF file, or Markdown or text. It becomes a new book."
        p.prompt = "Import"
        guard p.runModal() == .OK, let url = p.url else { return }
        importManuscript(model, url: url)
    }

    static func importManuscript(_ model: AppModel, url: URL) {
        do {
            var chapters: [(title: String, scenes: [(title: String, text: String)])]
            if url.pathExtension.lowercased() == "scriv" { chapters = try scrivener(url) }
            else { chapters = split(try plainText(url), fallbackTitle: url.deletingPathExtension().lastPathComponent) }
            // Rich text has one line per paragraph; Lorewright scenes keep a blank line between paragraphs.
            let rich = !["md", "markdown", "txt", "text"].contains(url.pathExtension.lowercased())
            if rich {
                chapters = chapters.map { ch in
                    (title: ch.title, scenes: ch.scenes.map { sc in (title: sc.title, text: paragraphs(sc.text)) })
                }
            }
            let book = (model.scenes.map(\.book).max() ?? 0) + 1
            var n = 0
            for (ci, ch) in chapters.enumerated() {
                for (si, sc) in ch.scenes.enumerated() {
                    let id = String(format: "b%d-c%02d-s%d", book, ci + 1, si + 1)
                    let scene = Scene(meta: [("id", id), ("book", "\(book)"), ("chapter", "\(ci + 1)"), ("title", sc.title),
                                             ("chapterTitle", ch.title), ("status", "draft"), ("source", url.lastPathComponent)],
                                      body: sc.text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n", fileName: "\(id).md")
                    try model.store?.save(scene: scene)
                    model.scenes.append(scene)
                    n += 1
                }
            }
            var books = model.world.raw["books"]?.array ?? []
            books.append(.object(["number": .number(Double(book)), "title": .string(url.deletingPathExtension().lastPathComponent)]))
            model.world.raw["books"] = .array(books)
            model.saveWorld()
            if let first = model.sortedScenes.first(where: { $0.book == book }) { model.select(scene: first.id) }
            model.section = .manuscript
            scanManuscript(model, onlyBook: book, quiet: true)
            model.message = "Imported \(n) scenes in \(chapters.count) chapters as Book \(book). \(model.proposals.count) names wait in the Import Inbox. Add world dates in the scene inspector so the Guardian can check them."
        } catch {
            model.message = "Could not import \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Paragraph breaks become blank lines; a soft break (Shift+Return, U+2028) stays one line break.
    static func paragraphs(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\u{2028}", with: "\n").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    static func plainText(_ url: URL) throws -> String {
        switch url.pathExtension.lowercased() {
        case "docx":
            return try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil).string
        case "rtf", "rtfd":
            return try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        case "pdf":
            return InboxReader.pdfText(url) ?? ""
        case "doc":
            return try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.docFormat], documentAttributes: nil).string
        default:
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    static func isSceneBreak(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        return ["***", "* * *", "#", "###", "~", "* * * *", "—", "❧"].contains(t) || (t.count >= 3 && t.allSatisfy { $0 == "*" || $0 == " " })
    }

    static func isChapterHeading(_ l: String) -> String? {
        let t = l.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("# ") { return String(t.dropFirst(2)) }
        if t.range(of: "^(chapter|CHAPTER|Chapter)\\s+\\S+", options: .regularExpression) != nil && t.count < 80 { return t }
        return nil
    }

    /// Chapters by "# " or "Chapter N" lines, scenes by "## " or scene breaks (***).
    static func split(_ text: String, fallbackTitle: String) -> [(title: String, scenes: [(title: String, text: String)])] {
        var chapters: [(title: String, scenes: [(title: String, text: String)])] = []
        var chTitle = fallbackTitle
        var scenes: [(title: String, text: String)] = []
        var cur: [String] = []
        var scTitle: String? = nil
        func endScene() {
            let body = cur.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { scenes.append((scTitle ?? "Scene \(scenes.count + 1)", body)) }
            cur = []; scTitle = nil
        }
        func endChapter() { endScene(); if !scenes.isEmpty { chapters.append((chTitle, scenes)) }; scenes = [] }
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.range(of: "^\\s*(Book|BOOK|Part|PART)\\s+\\S+.{0,60}$", options: .regularExpression) != nil { endChapter() }
            else if let h = isChapterHeading(line) { endChapter(); chTitle = h }
            else if line.hasPrefix("## ") { endScene(); scTitle = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            else if isSceneBreak(line) { endScene() }
            else { cur.append(line) }
        }
        endChapter()
        // A title page before the first chapter (a few words) is not a scene.
        if chapters.count > 1, chapters[0].title == fallbackTitle,
           chapters[0].scenes.reduce(0, { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }) < 12 {
            chapters.removeFirst()
        }
        return chapters
    }

    /// Scrivener 3 (and 2) projects: Draft folder order from the .scrivx binder, text from content.rtf.
    static func scrivener(_ url: URL) throws -> [(title: String, scenes: [(title: String, text: String)])] {
        let fm = FileManager.default
        guard let scrivx = try fm.contentsOfDirectory(atPath: url.path).first(where: { $0.hasSuffix(".scrivx") }) else {
            throw NSError(domain: "Lorewright", code: 1, userInfo: [NSLocalizedDescriptionKey: "No .scrivx file inside the project."])
        }
        let parser = BinderParser()
        let xml = XMLParser(contentsOf: url.appendingPathComponent(scrivx))!
        xml.delegate = parser
        xml.parse()
        guard let draft = parser.root.children.first(where: { $0.type == "DraftFolder" }) else {
            throw NSError(domain: "Lorewright", code: 2, userInfo: [NSLocalizedDescriptionKey: "No Draft folder in the binder."])
        }
        func text(_ id: String) -> String {
            let candidates = [url.appendingPathComponent("Files/Data/\(id)/content.rtf"), url.appendingPathComponent("Files/Docs/\(id).rtf")]
            for c in candidates where fm.fileExists(atPath: c.path) {
                if let a = try? NSAttributedString(url: c, options: [:], documentAttributes: nil) { return a.string }
            }
            return ""
        }
        var chapters: [(title: String, scenes: [(title: String, text: String)])] = []
        var loose: [(title: String, text: String)] = []
        func collect(_ item: BinderParser.Item, into scenes: inout [(title: String, text: String)]) {
            if item.type == "Text" {
                let t = text(item.id)
                if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { scenes.append((item.title, t)) }
            }
            for c in item.children { collect(c, into: &scenes) }
        }
        for item in draft.children {
            if item.type == "Folder" {
                var s: [(title: String, text: String)] = []
                collect(item, into: &s)
                if !s.isEmpty { chapters.append((item.title, s)) }
            } else { collect(item, into: &loose) }
        }
        if !loose.isEmpty { chapters.insert(("Chapter", loose), at: 0) }
        return chapters
    }

    final class BinderParser: NSObject, XMLParserDelegate {
        final class Item { var id = ""; var type = ""; var title = ""; var children: [Item] = [] }
        let root = Item()
        private var stack: [Item] = []
        private var inTitle = false
        private var buffer = ""
        override init() { super.init(); stack = [root] }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "BinderItem" {
                let it = Item(); it.id = attributes["UUID"] ?? attributes["ID"] ?? ""; it.type = attributes["Type"] ?? ""
                stack.last!.children.append(it); stack.append(it)
            } else if name == "Title" { inTitle = true; buffer = "" }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inTitle { buffer += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "BinderItem" { stack.removeLast() }
            else if name == "Title" { inTitle = false; if stack.count > 1, stack.last!.title.isEmpty { stack.last!.title = buffer } }
        }
    }

    // MARK: notes and names (MVP C1, C2, C5)

    static func importNotes(_ model: AppModel) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.plainText, .rtf, .pdf, UTType(filenameExtension: "md")!, UTType(filenameExtension: "docx")!]
        p.allowsMultipleSelection = true
        p.message = "Choose notes to read. Names the Codex does not know yet go to the Import Inbox."
        guard p.runModal() == .OK else { return }
        model.section = .inbox
        for u in p.urls { importNotes(model, url: u) }
    }

    /// One file of notes into the Inbox, as one import that can be undone as a whole.
    /// Reading (and OCR of scans) runs off the main thread so the window stays responsive.
    static func importNotes(_ model: AppModel, url u: URL, done: (() -> Void)? = nil) {
        model.busy = "Reading \(u.lastPathComponent)…"
        DispatchQueue.global(qos: .userInitiated).async {
            let t = try? plainText(u)
            DispatchQueue.main.async {
                model.busy = nil
                guard let t, !t.isEmpty else { model.message = "Could not read any text in \(u.lastPathComponent)."; done?(); return }
                let b = model.startImport(file: u.lastPathComponent)
                if propose(from: t, source: u.lastPathComponent, model: model, batch: b) == 0 {
                    model.message = "Nothing new in \(u.lastPathComponent): every name and fact is already in the Codex."
                }
                done?()
            }
        }
    }

    /// A World Anvil, Campfire or Kanka export (a folder or a zip) into the Inbox, as one import that can be undone.
    static func importFromTool(_ model: AppModel) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = true
        p.allowedContentTypes = [.folder, .zip, .json]
        p.message = "Choose an export from World Anvil, Campfire or Kanka: the zip, its unpacked folder, or a JSON file."
        guard p.runModal() == .OK, let u = p.url else { return }
        importFromTool(model, url: u)
    }

    /// Total unpacked size of a zip from its directory (zipinfo -t), nil when it cannot tell.
    static func unpackedSize(_ zip: URL) -> Int64? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo"); p.arguments = ["-t", zip.path]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        // "3 files, 1234 bytes uncompressed, 567 bytes compressed:  54.1%"
        let s = String(decoding: d, as: UTF8.self)
        guard let r = s.range(of: #"(\d+) bytes uncompressed"#, options: .regularExpression) else { return nil }
        return Int64(s[r].split(separator: " ").first ?? "")
    }

    static func importFromTool(_ model: AppModel, url u: URL) {
        model.busy = "Reading \(u.lastPathComponent)…"
        DispatchQueue.global(qos: .userInitiated).async {
            var folder = u, temp: URL?
            if u.pathExtension.lowercased() == "zip" {
                if let size = Importer.unpackedSize(u), size > 1_000_000_000 {
                    DispatchQueue.main.async { model.busy = nil; model.message = "\(u.lastPathComponent) would unpack to more than 1 GB, so Lorewright did not open it. Unpack it yourself and choose the folder." }
                    return
                }
                let t = FileManager.default.temporaryDirectory.appendingPathComponent("lw-migrate-\(UUID().uuidString)")
                let pr = Process(); pr.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); pr.arguments = ["-x", "-k", u.path, t.path]
                try? pr.run(); pr.waitUntilExit()
                folder = t; temp = t
            } else if u.pathExtension.lowercased() == "json" {
                let t = FileManager.default.temporaryDirectory.appendingPathComponent("lw-migrate-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: t, withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: u, to: t.appendingPathComponent(u.lastPathComponent))
                folder = t; temp = t
            }
            let r = Migration.read(folder: folder)
            if let temp { try? FileManager.default.removeItem(at: temp) }
            DispatchQueue.main.async {
                model.busy = nil
                model.section = .inbox
                guard !r.entries.isEmpty else { model.message = "No entries found in \(u.lastPathComponent). Lorewright reads the JSON exports of World Anvil, Campfire and Kanka."; return }
                let b = model.startImport(file: "\(r.tool.rawValue): \(u.lastPathComponent)")
                var new = 0
                for var f in Migration.findings(r, world: model.world) {
                    if model.proposals.contains(where: { $0.key == f.key }) { continue }
                    f.batch = b; model.proposals.append(f)
                    if f.kind != .known { new += 1 }
                }
                model.message = "Read \(r.entries.count) entries from the \(r.tool.rawValue) export; \(new) wait in the Inbox. Nothing is in the Codex until you accept it."
            }
        }
    }

    static func scanManuscript(_ model: AppModel, onlyBook: Int? = nil, quiet: Bool = false) {
        var added = 0
        let batch = model.startImport(file: onlyBook.map { "Manuscript, \(model.bookTitle($0))" } ?? "Manuscript")
        for sc in model.sortedScenes where onlyBook == nil || sc.book == onlyBook {
            added += propose(from: sc.body, source: "\(model.bookTitle(sc.book)), ch. \(sc.chapter)", model: model,
                             sceneDate: sc.date, manuscript: true, batch: batch)
        }
        if !quiet { model.section = .inbox; if added == 0 { model.message = "Every name and fact in the manuscript is already in the Codex." } }
    }

    /// Reads text into the Import Inbox as one import batch (MVP C2 to C5). Returns how many findings are new.
    @discardableResult
    static func propose(from text: String, source: String, model: AppModel, sceneDate: String? = nil, manuscript: Bool = false, batch: String? = nil) -> Int {
        var added = 0
        for var f in InboxReader.read(text, source: source, world: model.world, sceneDate: sceneDate, manuscript: manuscript) {
            if let i = model.proposals.firstIndex(where: { $0.key == f.key }) { model.proposals[i].count += f.count; continue }
            f.batch = batch
            model.proposals.append(f)
            if f.kind != .known { added += 1 }
        }
        return added
    }

    static func sentence(around r: Range<String.Index>, in text: String) -> String {
        var out = ""
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { s, sr, _, stop in
            if sr.contains(r.lowerBound) { out = s ?? ""; stop = true }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Exporter {
    enum Format { case docx, markdown }

    static func manuscript(_ model: AppModel, format: Format) {
        model.flushSaves()
        let p = NSSavePanel()
        p.nameFieldStringValue = model.world.name + (format == .docx ? ".docx" : ".md")
        guard p.runModal() == .OK, let url = p.url else { return }
        manuscript(model, format: format, to: url)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func manuscript(_ model: AppModel, format: Format, to url: URL) {
        model.flushSaves()
        do {
            switch format {
            case .markdown:
                var out = "# \(model.world.name)\n"
                var lastBook = -1, lastCh = -1
                for sc in model.sortedScenes {
                    if sc.book != lastBook { out += "\n# \(model.bookTitle(sc.book))\n"; lastBook = sc.book; lastCh = -1 }
                    if sc.chapter != lastCh, let p = model.partStarting(book: sc.book, chapter: sc.chapter) { out += "\n# \(model.partTitle(book: sc.book, part: p))\n" }
                    if sc.chapter != lastCh { out += "\n## Chapter \(sc.chapter)\(sc["chapterTitle"].map { ": \($0)" } ?? "")\n"; lastCh = sc.chapter }
                    else { out += "\n* * *\n" }
                    out += "\n" + sc.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
                }
                try out.write(to: url, atomically: true, encoding: .utf8)
            case .docx:
                let doc = NSMutableAttributedString()
                let bodyFont = NSFont(name: "Times New Roman", size: 12) ?? .systemFont(ofSize: 12)
                let para = NSMutableParagraphStyle(); para.firstLineHeadIndent = 28; para.lineSpacing = 6
                let center = NSMutableParagraphStyle(); center.alignment = .center; center.paragraphSpacing = 12; center.paragraphSpacingBefore = 24
                func add(_ s: String, _ attrs: [NSAttributedString.Key: Any]) { doc.append(NSAttributedString(string: s + "\n", attributes: attrs)) }
                add(model.world.name, [.font: NSFont.boldSystemFont(ofSize: 20), .paragraphStyle: center])
                var lastBook = -1, lastCh = -1
                for sc in model.sortedScenes {
                    if sc.book != lastBook { add(model.bookTitle(sc.book), [.font: NSFont.boldSystemFont(ofSize: 16), .paragraphStyle: center]); lastBook = sc.book; lastCh = -1 }
                    if sc.chapter != lastCh, let p = model.partStarting(book: sc.book, chapter: sc.chapter) { add(model.partTitle(book: sc.book, part: p), [.font: NSFont.boldSystemFont(ofSize: 15), .paragraphStyle: center]) }
                    if sc.chapter != lastCh { add("Chapter \(sc.chapter)", [.font: NSFont.boldSystemFont(ofSize: 14), .paragraphStyle: center]); lastCh = sc.chapter }
                    else { add("#", [.font: bodyFont, .paragraphStyle: center]) }
                    for line in sc.body.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        add(line, [.font: bodyFont, .paragraphStyle: para])
                    }
                }
                let data = try doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
                try data.write(to: url, options: .atomic)
            }
        } catch { model.message = "Export failed: \(error.localizedDescription)" }
    }

    /// Full export (MVP E1): the whole world folder, Markdown scenes with front matter plus world.json.
    static func project(_ model: AppModel) {
        model.flushSaves(); model.saveWorld()
        guard let src = model.store?.url else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = src.lastPathComponent.replacingOccurrences(of: ".lorewright", with: "") + " export"
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            try FileManager.default.copyItem(at: src, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { model.message = "Export failed: \(error.localizedDescription)" }
    }
}
