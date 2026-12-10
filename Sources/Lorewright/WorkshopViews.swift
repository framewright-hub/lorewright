import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LorewrightCore

// Writer's workshop (stage 2, part 3): cork board, outline, comments, typewriter mode, book export.

enum ManuscriptMode: String, CaseIterable, Identifiable {
    case write = "Write", board = "Cork Board", outline = "Outline"
    var id: String { rawValue }
    var symbol: String { switch self { case .write: return "pencil.line"; case .board: return "square.grid.3x2"; case .outline: return "list.bullet.indent" } }
}

extension AppModel {
    /// Moves a scene in front of another (or to the end of a chapter), across chapters and books too.
    func moveScene(_ id: String, before target: String?, book: Int, chapter: Int) {
        guard id != target, let sc = scenes.first(where: { $0.id == id }) else { return }
        commitLive()
        var from = chapterIDs(book: sc.book, chapter: sc.chapter)
        from.removeAll { $0 == id }
        let same = sc.book == book && sc.chapter == chapter
        if !same { renumber(book: sc.book, chapter: sc.chapter, ids: from) }
        var to = same ? from : chapterIDs(book: book, chapter: chapter)
        if let target, let i = to.firstIndex(of: target) { to.insert(id, at: i) } else { to.append(id) }
        renumber(book: book, chapter: chapter, ids: to)
        reloadToken += 1
        objectWillChange.send()
    }

    // MARK: comments

    func saveComments() {
        do { try store?.save(comments: comments) } catch { message = "Could not save comments: \(error.localizedDescription)" }
    }

    func comments(of scene: String, resolved: Bool = false) -> [SceneComment] {
        comments.filter { $0.scene == scene && $0.resolved == resolved }.sorted { $0.location < $1.location }
    }

    func addComment(scene: String, range: NSRange, text: String) {
        guard let body = scenes.first(where: { $0.id == scene })?.body, NSMaxRange(range) <= (body as NSString).length, range.length > 0 else { return }
        let quote = (body as NSString).substring(with: range)
        comments.append(SceneComment(scene: scene, quote: quote, location: range.location, text: text))
        saveComments()
        commentFocus = comments.last?.id
    }

    /// Prompts for the note on the selected words in the editor.
    func promptComment() {
        guard let tv = NSApp.keyWindow?.firstResponder as? LoreTextView, let id = selectedSceneID else {
            message = "Select words in a scene to comment on them."; return
        }
        let r = tv.selectedRange()
        guard r.length > 0 else { message = "Select the words the comment is about first."; return }
        let a = NSAlert()
        a.messageText = "Comment"
        a.informativeText = "On “\(String((tv.string as NSString).substring(with: r).prefix(80)))”. Comments stay in the project and never go into an export."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 64))
        field.placeholderString = "Check the date of the flood"
        a.accessoryView = field
        a.addButton(withTitle: "Add Comment"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        commitLive()
        addComment(scene: id, range: r, text: text)
    }

    // MARK: book

    var bookAuthor: String {
        get { world.raw["author"]?.string ?? "" }
        set { world.raw["author"] = newValue.isEmpty ? nil : .string(newValue); saveWorld() }
    }

    func book(_ n: Int?) -> Book {
        flushSaves()
        return Book.from(world: world, scenes: scenes, book: n, author: bookAuthor.isEmpty ? "Author" : bookAuthor) { [weak self] b, c in
            guard let self, let p = self.partStarting(book: b, chapter: c) else { return nil }
            return self.partTitle(book: b, part: p)
        }
    }
}

// MARK: - Mode bar

struct ManuscriptModeBar: View {
    @Binding var mode: String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(ManuscriptMode.allCases) { m in
                let on = mode == m.rawValue
                Button { mode = m.rawValue } label: {
                    Label(m.rawValue, systemImage: m.symbol).font(.callout.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(on ? LW.text : LW.text2)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? LW.accentBg : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(LW.card))
        .help("Write one scene, see the whole book as index cards, or read it as an outline.")
    }
}

// MARK: - Cork board

struct CorkBoard: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("manuscriptMode") private var mode = ManuscriptMode.write.rawValue
    @State private var editing: String?
    @State private var dropTarget: String?

    var groups: [(book: Int, chapter: Int, ids: [String])] {
        var out: [(Int, Int, [String])] = []
        for sc in model.sortedScenes {
            if let l = out.last, l.0 == sc.book, l.1 == sc.chapter { out[out.count - 1].2.append(sc.id) } else { out.append((sc.book, sc.chapter, [sc.id])) }
        }
        return out
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(groups, id: \.ids.first) { g in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if let p = model.partStarting(book: g.book, chapter: g.chapter) {
                                Text(model.partTitle(book: g.book, part: p).uppercased()).font(.caption.weight(.semibold)).kerning(1.2).foregroundStyle(LW.text3)
                            }
                            Text("\(model.bookTitle(g.book)) · Chapter \(g.chapter)").font(LW.serif(17, .bold)).foregroundStyle(LW.text)
                            Text("\(g.ids.compactMap { id in model.scenes.first { $0.id == id }?.wordCount }.reduce(0, +)) words").font(.caption).foregroundStyle(LW.text3)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 250), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                            ForEach(g.ids, id: \.self) { id in
                                if let sc = model.scenes.first(where: { $0.id == id }) { card(sc) }
                            }
                            endSlot(book: g.book, chapter: g.chapter)
                        }
                    }
                }
            }
            .padding(22)
        }
        .background(LW.canvas)
        .sheet(item: Binding(get: { editing.map(Ident.init) }, set: { editing = $0?.id })) { e in SynopsisEditor(sceneID: e.id) }
    }

    struct Ident: Identifiable { let id: String }

    /// The opening of the prose, cut at a word, for a card without a synopsis.
    static func teaser(_ prose: String) -> String {
        let t = prose.components(separatedBy: "\n").filter { !$0.hasPrefix("%%") }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 170 else { return t }
        let cut = t.prefix(170)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    static func statusColour(_ s: String?) -> Color {
        switch s { case "final": return Color(nsColor: .lw(0x2E7D5B, 0x6FCF9F)); case "revised": return LW.accent; default: return LW.draft }
    }

    func card(_ sc: Scene) -> some View {
        let sel = model.selectedSceneID == sc.id
        let synopsis = sc["synopsis"]
        let open = model.comments(of: sc.id).count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(Self.statusColour(sc["status"])).frame(width: 8, height: 8)
                Text(sc.title).font(.callout.weight(.semibold)).foregroundStyle(LW.text).lineLimit(2)
            }
            Group {
                if let synopsis, !synopsis.isEmpty { Text(synopsis).foregroundStyle(LW.text) }
                else { Text(Self.teaser(sc.proseBody)).italic().foregroundStyle(LW.text3) }
            }
            .font(.caption).lineLimit(6).frame(maxWidth: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let v = sc.pov { Label(model.name(v), systemImage: "eye").lineLimit(1) }
                if let d = sc.date { Text(d).lineLimit(1) }
                Spacer(minLength: 0)
                if open > 0 { Label("\(open)", systemImage: "text.bubble").foregroundStyle(LW.accent) }
                Text("\(sc.wordCount)")
            }
            .font(.caption2).foregroundStyle(LW.text2)
        }
        .padding(12)
        .frame(height: 168, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(LW.card).shadow(color: .black.opacity(0.08), radius: 3, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(sel ? LW.accent : (dropTarget == sc.id ? LW.lamp : LW.line), lineWidth: sel || dropTarget == sc.id ? 2 : 1))
        .overlay(alignment: .leading) { if dropTarget == sc.id { Rectangle().fill(LW.lamp).frame(width: 4).offset(x: -9) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.select(scene: sc.id); mode = ManuscriptMode.write.rawValue }
        .onTapGesture { model.select(scene: sc.id) }
        .draggable(sc.id)
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first else { return false }
            model.moveScene(id, before: sc.id, book: sc.book, chapter: sc.chapter); return true
        } isTargeted: { dropTarget = $0 ? sc.id : (dropTarget == sc.id ? nil : dropTarget) }
        .contextMenu {
            Button("Write") { model.select(scene: sc.id); mode = ManuscriptMode.write.rawValue }
            Button("Edit Synopsis…") { editing = sc.id }
            Menu("Status") {
                Button("Draft") { model.updateMeta("status", "draft", scene: sc.id) }
                Button("Revised") { model.updateMeta("status", "revised", scene: sc.id) }
                Button("Final") { model.updateMeta("status", "final", scene: sc.id) }
            }
            Divider()
            Button("New Scene After") { model.select(scene: sc.id); model.addScene() }
            Button("Add Task for This Scene…") { model.task(forScene: sc.id) }
        }
        .help("Drag to reorder, also into another chapter. Double-click to write.")
    }

    func endSlot(book: Int, chapter: Int) -> some View {
        let key = "end-\(book)-\(chapter)"
        return RoundedRectangle(cornerRadius: 10)
            .strokeBorder(dropTarget == key ? LW.lamp : LW.line, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(height: 168)
            .overlay(Text("Drop here to put a scene\nat the end of the chapter").font(.caption).multilineTextAlignment(.center).foregroundStyle(LW.text3))
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first else { return false }
                model.moveScene(id, before: nil, book: book, chapter: chapter); return true
            } isTargeted: { dropTarget = $0 ? key : (dropTarget == key ? nil : dropTarget) }
    }
}

struct SynopsisEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let sceneID: String
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Synopsis: \(model.scenes.first { $0.id == sceneID }?.title ?? "")").font(.headline)
            TextEditor(text: $text).font(.body).frame(height: 110).scrollContentBackground(.hidden).padding(6)
                .background(LW.card, in: RoundedRectangle(cornerRadius: 8))
            Text("One or two sentences: what happens and what changes. It shows on the card and in the outline, never in an export.").font(.caption).foregroundStyle(LW.text3)
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Save") { save() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 440)
        .onAppear { text = model.scenes.first { $0.id == sceneID }?["synopsis"] ?? "" }
    }
    func save() {
        let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        model.updateMeta("synopsis", t.isEmpty ? nil : t, scene: sceneID)
        dismiss()
    }
}

// MARK: - Outline

struct OutlineView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("manuscriptMode") private var mode = ManuscriptMode.write.rawValue

    var body: some View {
        let rows = model.sortedScenes
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, sc in
                    if i == 0 || rows[i - 1].chapter != sc.chapter || rows[i - 1].book != sc.book {
                        HStack(spacing: 8) {
                            if sc.book != (i == 0 ? -1 : rows[i - 1].book) { Text(model.bookTitle(sc.book)).font(LW.serif(18, .bold)) }
                            if let p = model.partStarting(book: sc.book, chapter: sc.chapter) { Text(model.partTitle(book: sc.book, part: p)).font(.callout.weight(.semibold)).foregroundStyle(LW.text2) }
                            Text("Chapter \(sc.chapter)").font(.callout.weight(.semibold)).foregroundStyle(LW.text2)
                        }
                        .padding(.top, 16).padding(.bottom, 6).padding(.horizontal, 10)
                    }
                    row(sc)
                }
            }
            .padding(20)
        }
        .background(LW.canvas)
    }

    var header: some View {
        HStack(spacing: 10) {
            Text("Scene").frame(width: 200, alignment: .leading)
            Text("Synopsis").frame(maxWidth: .infinity, alignment: .leading)
            Text("POV").frame(width: 110, alignment: .leading)
            Text("World date").frame(width: 110, alignment: .leading)
            Text("Place").frame(width: 110, alignment: .leading)
            Text("Status").frame(width: 64, alignment: .leading)
            Text("Words").frame(width: 54, alignment: .trailing)
            Image(systemName: "text.bubble").frame(width: 30)
        }
        .font(.caption.weight(.semibold)).foregroundStyle(LW.text3).padding(.horizontal, 10).padding(.bottom, 4)
    }

    func row(_ sc: Scene) -> some View {
        let sel = model.selectedSceneID == sc.id
        let open = model.comments(of: sc.id).count
        return HStack(alignment: .top, spacing: 10) {
            Button { model.select(scene: sc.id); mode = ManuscriptMode.write.rawValue } label: {
                Text(sc.title).font(.callout.weight(.semibold)).foregroundStyle(LW.text).lineLimit(2).multilineTextAlignment(.leading)
            }.buttonStyle(.plain).frame(width: 200, alignment: .leading).help("Open in Write")
            TextField("Add a synopsis", text: Binding(get: { sc["synopsis"] ?? "" }, set: { model.updateMeta("synopsis", $0.isEmpty ? nil : $0.replacingOccurrences(of: "\n", with: " "), scene: sc.id) }), axis: .vertical)
                .textFieldStyle(.plain).font(.callout).lineLimit(1...4).frame(maxWidth: .infinity, alignment: .leading)
            Text(sc.pov.map { model.name($0) } ?? "").frame(width: 110, alignment: .leading).lineLimit(1)
            Text(sc.date ?? "").frame(width: 110, alignment: .leading).lineLimit(1)
            Text(sc.place.map { model.name($0) } ?? "").frame(width: 110, alignment: .leading).lineLimit(1)
            HStack(spacing: 4) { Circle().fill(CorkBoard.statusColour(sc["status"])).frame(width: 7, height: 7); Text((sc["status"] ?? "draft").capitalized) }
                .frame(width: 64, alignment: .leading)
            Text("\(sc.wordCount)").monospacedDigit().frame(width: 54, alignment: .trailing)
            Text(open > 0 ? "\(open)" : "").foregroundStyle(LW.accent).frame(width: 30)
        }
        .font(.callout).foregroundStyle(LW.text2)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(sel ? LW.accentBg : LW.card))
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .onTapGesture { model.select(scene: sc.id) }
    }
}

// MARK: - Comments card in the scene inspector

struct CommentsCard: View {
    @EnvironmentObject var model: AppModel
    let scene: Scene
    @State private var showResolved = false

    var body: some View {
        let open = model.comments(of: scene.id), done = model.comments(of: scene.id, resolved: true)
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Comments").font(.headline).foregroundStyle(LW.text)
                    Spacer()
                    Button { model.promptComment() } label: { Image(systemName: "plus.bubble") }.buttonStyle(.plain).foregroundStyle(LW.accent)
                        .help("Comment on the selected words (⌥⌘M)")
                }
                if open.isEmpty { Text("Select words and press ⌥⌘M to leave yourself a note on them. Comments never go into an export.").font(.caption).foregroundStyle(LW.text3) }
                ForEach(open) { c in item(c) }
                if !done.isEmpty {
                    Button(showResolved ? "Hide \(done.count) resolved" : "Show \(done.count) resolved") { showResolved.toggle() }.buttonStyle(.link).font(.caption)
                    if showResolved { ForEach(done) { c in item(c).opacity(0.6) } }
                }
            }
        }
    }

    func item(_ c: SceneComment) -> some View {
        let r = c.range(in: scene.body)
        let focus = model.commentFocus == c.id
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                model.commentFocus = c.id
                if let r { model.editorScroll = r }
            } label: {
                Text("“\(String(c.quote.prefix(60)))\(c.quote.count > 60 ? "…" : "")”").font(.caption).italic().foregroundStyle(r == nil ? LW.danger : LW.text2).lineLimit(2).multilineTextAlignment(.leading)
            }.buttonStyle(.plain).help(r == nil ? "These words are no longer in the scene." : "Show in the text")
            if r == nil { Text("The commented words were changed or removed.").font(.caption2).foregroundStyle(LW.danger) }
            Text(c.text).font(.callout).foregroundStyle(LW.text).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text(c.created, format: .dateTime.day().month().hour().minute()).font(.caption2).foregroundStyle(LW.text3)
                Spacer()
                if !c.resolved { Button("Task") { model.task(forComment: c) }.buttonStyle(.link).font(.caption).help("Turn this comment into a task. Resolving the comment closes it.") }
                Button(c.resolved ? "Reopen" : "Resolve") { set(c.id) { $0.resolved.toggle() } }.buttonStyle(.link).font(.caption)
                Button { model.comments.removeAll { $0.id == c.id }; model.saveComments() } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(LW.text3).help("Delete comment")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(focus ? LW.lamp.opacity(0.18) : LW.canvas))
        .onAppear { if let r, r.location != c.location { set(c.id) { $0.location = r.location } } }
    }

    func set(_ id: String, _ f: (inout SceneComment) -> Void) {
        guard let i = model.comments.firstIndex(where: { $0.id == id }) else { return }
        f(&model.comments[i]); model.saveComments()
    }
}

// MARK: - Book export

struct BookExportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State var format: String
    @State private var book = 0
    @State private var print = PrintFormat.trade
    @State private var author = ""

    var books: [Int] { Array(Set(model.scenes.map(\.book))).sorted() }

    var body: some View {
        let b = model.book(book == 0 ? nil : book)
        VStack(alignment: .leading, spacing: 14) {
            Text(format == "epub" ? "Export as EPUB" : "Export as PDF").font(LW.serif(22, .bold))
            Form {
                Picker("Book", selection: $book) {
                    if books.count > 1 { Text("All books").tag(0) }
                    ForEach(books, id: \.self) { Text(model.bookTitle($0)).tag($0) }
                }
                TextField("Author", text: $author, prompt: Text("Your name as it goes on the title page"))
                if format == "pdf" {
                    Picker("Page", selection: $print) { ForEach(PrintFormat.allCases) { Text($0.title).tag($0) } }
                }
            }
            Text("\(b.chapters.count) chapters, \(b.wordCount) words. Author notes (%%), comments and synopses stay out; [[links]] print as plain names.")
                .font(.caption).foregroundStyle(LW.text2)
            if format == "epub" { Text("EPUB 3 with a table of contents, for Apple Books, Kobo and most stores' upload forms.").font(.caption).foregroundStyle(LW.text3) }
            else { Text(print.isManuscript ? "Standard manuscript for agents and editors: Times 12, double spaced, name, title and page in the header." : "Book pages with mirrored margins, running heads and page numbers; chapter one opens on a right-hand page.").font(.caption).foregroundStyle(LW.text3) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { export() }.keyboardShortcut(.defaultAction).disabled(b.chapters.isEmpty)
            }
        }
        .padding(22).frame(width: 470)
        .onAppear { author = model.bookAuthor; if books.count == 1 { book = books[0] } else if let s = model.selectedScene { book = s.book } }
    }

    func export() {
        if author != model.bookAuthor { model.bookAuthor = author }
        let b = model.book(book == 0 ? nil : book)
        let p = NSSavePanel()
        p.allowedContentTypes = [format == "epub" ? (UTType(filenameExtension: "epub") ?? .data) : .pdf]
        p.nameFieldStringValue = b.title + (format == "epub" ? ".epub" : ".pdf")
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            if format == "epub" {
                try Workshop.epub(b).write(to: url, options: .atomic)
                model.message = "Exported \(b.chapters.count) chapters to \(url.lastPathComponent)."
            } else {
                let r = try Workshop.pdf(b, format: print, to: url)
                model.message = "Exported \(r.pages) pages to \(url.lastPathComponent)."
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            dismiss()
        } catch { model.message = "Export failed: \(error.localizedDescription)" }
    }
}
