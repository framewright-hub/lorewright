import Foundation
import AppKit
import CoreText
import PDFKit

// Writer's workshop (stage 2, part 3): a book made from scenes, exported as a print PDF or an EPUB 3,
// and comments anchored to a quote in a scene.

// MARK: - Book

public struct Book: Sendable {
    public struct Chapter: Sendable {
        public var part: String?
        public var title: String
        public var scenes: [String]
        public init(part: String?, title: String, scenes: [String]) { self.part = part; self.title = title; self.scenes = scenes }
    }
    public var title: String
    public var subtitle: String?
    public var author: String
    public var language: String
    public var identifier: String
    public var chapters: [Chapter]
    public init(title: String, subtitle: String?, author: String, language: String = "en", identifier: String, chapters: [Chapter]) {
        self.title = title; self.subtitle = subtitle; self.author = author; self.language = language; self.identifier = identifier; self.chapters = chapters
    }

    public var wordCount: Int { chapters.flatMap(\.scenes).map { Scene.countWords($0) }.reduce(0, +) }

    /// Chapters from scenes in reading order. `book` nil takes every book; chapter titles come from the scene
    /// metadata "chapterTitle", the part line from `partTitle` where a part starts.
    public static func from(world: World, scenes: [Scene], book: Int?, author: String,
                            partTitle: (Int, Int) -> String? = { _, _ in nil }) -> Book {
        let sorted = scenes.filter { book == nil || $0.book == book }
            .sorted { ($0.book, $0.chapter, $0.order ?? Int.max, $0.id) < ($1.book, $1.chapter, $1.order ?? Int.max, $1.id) }
        var chapters: [Chapter] = []
        var key: (Int, Int)? = nil
        var n = 0
        for sc in sorted {
            if key == nil || key! != (sc.book, sc.chapter) {
                if key?.0 != sc.book { n = 0 }
                n += 1
                key = (sc.book, sc.chapter)
                let name = sc["chapterTitle"].map { "Chapter \(n): \($0)" } ?? "Chapter \(n)"
                chapters.append(Chapter(part: partTitle(sc.book, sc.chapter), title: name, scenes: []))
            }
            let prose = sc.proseBody.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prose.isEmpty { chapters[chapters.count - 1].scenes.append(prose) }
        }
        var titles: [Int: String] = [:]
        for b in world.raw["books"]?.array ?? [] { if let o = b.object, let x = o["number"]?.number { titles[Int(x)] = o["title"]?.string } }
        let title = book.flatMap { titles[$0] } ?? world.name
        let subtitle = book.map { titles[$0] != nil ? "Book \($0) of \(world.name)" : world.name }
        let seed = "\(world.name)|\(book.map(String.init) ?? "all")"
        return Book(title: title, subtitle: book == nil ? nil : subtitle, author: author, language: world.language,
                    identifier: "urn:uuid:" + Workshop.stableUUID(seed), chapters: chapters.filter { !$0.scenes.isEmpty })
    }
}

// MARK: - Text blocks and inline marks

public enum Workshop {
    public enum Block: Equatable, Sendable { case paragraph(String), heading(String), quote(String), item(String) }

    /// Lines of a scene as blocks; author notes ("%% ") never reach the reader.
    public static func blocks(_ prose: String) -> [Block] {
        prose.components(separatedBy: "\n").compactMap { raw in
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("%%") { return nil }
            if l.hasPrefix("## ") { return .heading(String(l.dropFirst(3))) }
            if l.hasPrefix("# ") { return .heading(String(l.dropFirst(2))) }
            if l.hasPrefix("> ") { return .quote(String(l.dropFirst(2))) }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { return .item(String(l.dropFirst(2))) }
            return .paragraph(l)
        }
    }

    public struct Run: Equatable, Sendable { public var text: String; public var bold: Bool; public var italic: Bool }

    /// **bold**, *italic* and _italic_; [[Name]] and [[id|Name]] links become their visible name.
    public static func runs(_ s: String) -> [Run] {
        var text = s
        while let open = text.range(of: "[["), let close = text.range(of: "]]", range: open.upperBound..<text.endIndex) {
            let inner = String(text[open.upperBound..<close.lowerBound])
            text.replaceSubrange(open.lowerBound..<close.upperBound, with: inner.split(separator: "|").last.map(String.init) ?? inner)
        }
        var out: [Run] = []
        var cur = "", bold = false, italic = false
        let chars = Array(text)
        var i = 0
        func flush() { if !cur.isEmpty { out.append(Run(text: cur, bold: bold, italic: italic)); cur = "" } }
        while i < chars.count {
            let c = chars[i]
            if c == "*" && i + 1 < chars.count && chars[i + 1] == "*" {
                // only a pair that closes counts as a mark
                if bold || text[text.index(text.startIndex, offsetBy: i + 2)...].contains("**") { flush(); bold.toggle(); i += 2; continue }
            }
            if c == "*" || (c == "_" && (i == 0 || !chars[i - 1].isLetter || italic)) {
                let rest = String(chars[(i + 1)...])
                if italic || rest.contains(c) && !(c == "_" && rest.first == " ") { flush(); italic.toggle(); i += 1; continue }
            }
            // typographer's apostrophe in words (don't, Aldric's)
            if c == "'" && i > 0 && chars[i - 1].isLetter { cur.append("\u{2019}"); i += 1; continue }
            cur.append(c); i += 1
        }
        flush()
        return out
    }

    static func stableUUID(_ s: String) -> String {
        var h1: UInt64 = 0xcbf29ce484222325, h2: UInt64 = 0x84222325cbf29ce4
        for b in s.utf8 { h1 = (h1 ^ UInt64(b)) &* 0x100000001b3; h2 = (h2 ^ UInt64(b)) &* 0x100000001b3 &+ 7 }
        let hex = String(format: "%016llx%016llx", h1, h2)
        let c = Array(hex)
        return "\(String(c[0..<8]))-\(String(c[8..<12]))-5\(String(c[13..<16]))-a\(String(c[17..<20]))-\(String(c[20..<32]))"
    }
}

// MARK: - PDF (Core Text, real pages)

public enum PrintFormat: String, CaseIterable, Sendable, Identifiable {
    case trade, digest, pocket, a5, largePrint, manuscript, manuscriptA4, standardPL
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .trade: return "Paperback, 6 × 9 in"
        case .digest: return "Paperback, 5.5 × 8.5 in"
        case .pocket: return "Paperback, 5 × 8 in"
        case .a5: return "A5"
        case .largePrint: return "Large print, 6 × 9 in, 16 pt"
        case .manuscript: return "Manuscript, Letter, double spaced"
        case .manuscriptA4: return "Manuscript, A4, double spaced"
        case .standardPL: return "Polish standard page, A4, 1800 characters"
        }
    }
    /// For agents, editors and publishers: one column, left aligned, no hyphenation, page header with name and title.
    public var isManuscript: Bool { self == .manuscript || self == .manuscriptA4 || self == .standardPL }
    var size: CGSize {
        switch self {
        case .trade, .largePrint: return CGSize(width: 432, height: 648)
        case .digest: return CGSize(width: 396, height: 612)
        case .pocket: return CGSize(width: 360, height: 576)
        case .a5: return CGSize(width: 419.53, height: 595.28)
        case .manuscript: return CGSize(width: 612, height: 792)
        case .manuscriptA4, .standardPL: return CGSize(width: 595.28, height: 841.89)
        }
    }
    var margins: (top: CGFloat, bottom: CGFloat, inner: CGFloat, outer: CGFloat) {
        switch self {
        case .manuscript, .manuscriptA4: return (72, 72, 72, 72)
        // 60 characters of 12 pt Courier (432 pt) and 30 lines of 24 pt (720 pt) on A4
        case .standardPL: return (62, 40, 81.6, 81.6)   // Core Text needs a little slack below the 30th line
        case .pocket: return (48, 52, 48, 38)
        default: return (54, 58, 54, 44)
        }
    }
    var bodySize: CGFloat { isManuscript ? 12 : self == .largePrint ? 16 : self == .pocket ? 10 : 10.5 }
    var leading: CGFloat { isManuscript ? 2.0 : self == .largePrint ? 1.3 : 1.28 }
    /// A fixed line height, for the Polish standard page (30 lines a page).
    var lineHeight: CGFloat? { self == .standardPL ? 24 : nil }
    var family: String { self == .standardPL ? "Courier New" : isManuscript ? "Times New Roman" : "Iowan Old Style" }
}

public struct PDFResult: Sendable { public var pages: Int; public var chapterPages: [Int] }

public extension Workshop {
    static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false, family: String = "Iowan Old Style") -> NSFont {
        var f = NSFont(name: family, size: size) ?? NSFont(name: "Times New Roman", size: size) ?? .systemFont(ofSize: size)
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        if !traits.isEmpty { f = NSFontManager.shared.convert(f, toHaveTrait: traits) }
        return f
    }

    static func attributed(_ runs: [Run], size: CGFloat, para: NSParagraphStyle, family: String, italicAll: Bool = false) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for r in runs {
            let italic = italicAll ? !r.italic : r.italic
            let f = font(size, bold: r.bold, italic: italic, family: family)
            out.append(NSAttributedString(string: r.text, attributes: [.font: f, .paragraphStyle: para, .foregroundColor: NSColor.black]))
        }
        out.append(NSAttributedString(string: "\n", attributes: [.font: font(size, family: family), .paragraphStyle: para]))
        return out
    }

    /// One chapter as text: the opening sinks a third of the page, scenes are divided by a centred mark,
    /// the first paragraph after a heading or a break has no indent.
    static func chapterText(_ ch: Book.Chapter, format f: PrintFormat) -> NSAttributedString {
        let ms = f.isManuscript, size = f.bodySize
        let out = NSMutableAttributedString()
        func para(_ build: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            if let h = f.lineHeight { p.minimumLineHeight = h; p.maximumLineHeight = h } else { p.lineHeightMultiple = f.leading }
            p.alignment = ms ? .left : .justified
            p.hyphenationFactor = ms ? 0 : 0.85
            build(p); return p
        }
        let centre = para { $0.alignment = .center; $0.hyphenationFactor = 0 }
        let sink: CGFloat = 0   // the opening page is lowered by the frame itself (Core Text ignores space before the first line)
        if let part = ch.part {
            out.append(NSAttributedString(string: part.uppercased() + "\n", attributes: [.font: font(size * 0.85, family: f.family), .kern: 1.6, .foregroundColor: NSColor.darkGray,
                                                                                    .paragraphStyle: para { $0.alignment = .center; $0.paragraphSpacingBefore = sink; $0.paragraphSpacing = 6 }]))
        }
        out.append(NSAttributedString(string: ch.title + "\n", attributes: [.font: font(size * 1.7, family: f.family), .foregroundColor: NSColor.black,
                                                                       .paragraphStyle: para { $0.alignment = .center; $0.hyphenationFactor = 0; $0.paragraphSpacingBefore = ch.part == nil ? sink : 0; $0.paragraphSpacing = size * 3 }]))
        let first = para { $0.firstLineHeadIndent = 0 }
        let indented = para { $0.firstLineHeadIndent = size * 1.6 }
        let quote = para { $0.headIndent = size * 2; $0.firstLineHeadIndent = size * 2; $0.tailIndent = -size * 2; $0.paragraphSpacing = size * 0.6; $0.paragraphSpacingBefore = size * 0.6 }
        let item = para { $0.headIndent = size * 1.6; $0.firstLineHeadIndent = size * 0.6; $0.alignment = .left }
        let heading = para { $0.alignment = .center; $0.hyphenationFactor = 0; $0.paragraphSpacingBefore = size; $0.paragraphSpacing = size * 0.5 }
        for (i, sc) in ch.scenes.enumerated() {
            if i > 0 {
                out.append(NSAttributedString(string: "*  *  *\n", attributes: [.font: font(size, family: f.family), .foregroundColor: NSColor.black,
                                                                              .paragraphStyle: para { $0.alignment = .center; $0.paragraphSpacingBefore = size * 0.8; $0.paragraphSpacing = size * 0.8 }]))
            }
            var fresh = true
            for b in blocks(sc) {
                switch b {
                case .paragraph(let s): out.append(attributed(runs(s), size: size, para: fresh ? first : indented, family: f.family)); fresh = false
                case .heading(let s): out.append(attributed(runs(s), size: size * 1.15, para: heading, family: f.family)); fresh = true
                case .quote(let s): out.append(attributed(runs(s), size: size, para: quote, family: f.family, italicAll: true)); fresh = true
                case .item(let s): out.append(attributed([Run(text: "•  ", bold: false, italic: false)] + runs(s), size: size, para: item, family: f.family)); fresh = true
                }
            }
        }
        _ = centre
        return out
    }

    /// Print PDF: title page, then each chapter on a new page, running head with the title and the page number
    /// at the foot. Mirrored margins for a printed book.
    @discardableResult
    static func pdf(_ book: Book, format f: PrintFormat, to url: URL) throws -> PDFResult {
        var box = CGRect(origin: .zero, size: f.size)
        let info: [CFString: Any] = [kCGPDFContextTitle: book.title, kCGPDFContextAuthor: book.author, kCGPDFContextCreator: "Lorewright"]
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, info as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        let ms = f.isManuscript
        var page = 0
        var chapterPages: [Int] = []

        func draw(_ s: NSAttributedString, in r: CGRect) {
            let fs = CTFramesetterCreateWithAttributedString(s)
            let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), CGPath(rect: r, transform: nil), nil)
            CTFrameDraw(frame, ctx)
        }
        func small(_ t: String, italic: Bool = false) -> NSAttributedString {
            let p = NSMutableParagraphStyle(); p.alignment = .center
            return NSAttributedString(string: t, attributes: [.font: font(f.bodySize * 0.8, italic: italic, family: f.family), .foregroundColor: NSColor.darkGray, .paragraphStyle: p])
        }

        // title page
        ctx.beginPDFPage(nil); page += 1
        let tp = NSMutableParagraphStyle(); tp.alignment = .center; tp.paragraphSpacing = 14
        let title = NSMutableAttributedString(string: book.title + "\n", attributes: [.font: font(f.bodySize * 2.6, family: f.family), .paragraphStyle: tp, .foregroundColor: NSColor.black])
        if let s = book.subtitle { title.append(NSAttributedString(string: s + "\n", attributes: [.font: font(f.bodySize * 1.2, italic: true, family: f.family), .paragraphStyle: tp, .foregroundColor: NSColor.darkGray])) }
        title.append(NSAttributedString(string: "\n" + book.author + "\n", attributes: [.font: font(f.bodySize * 1.3, family: f.family), .paragraphStyle: tp, .foregroundColor: NSColor.black]))
        if ms { title.append(NSAttributedString(string: "\nabout \((book.wordCount + 50) / 100 * 100) words\n", attributes: [.font: font(f.bodySize, family: f.family), .paragraphStyle: tp])) }
        draw(title, in: CGRect(x: 54, y: 0, width: f.size.width - 108, height: f.size.height * 0.68))
        ctx.endPDFPage()
        if !ms { ctx.beginPDFPage(nil); page += 1; ctx.endPDFPage() }   // blank verso: chapter one opens on a right page

        let m = f.margins
        for ch in book.chapters {
            let text = chapterText(ch, format: f)
            let fs = CTFramesetterCreateWithAttributedString(text)
            var start = 0
            var opening = true
            chapterPages.append(page + 1)
            while start < text.length {
                ctx.beginPDFPage(nil); page += 1
                let right = page % 2 == 1 || ms
                let x = right ? m.inner : m.outer
                let w = f.size.width - m.inner - m.outer
                let drop = opening ? f.size.height * 0.2 : 0
                let r = CGRect(x: x, y: m.bottom, width: w, height: f.size.height - m.top - m.bottom - drop)
                let frame = CTFramesetterCreateFrame(fs, CFRange(location: start, length: 0), CGPath(rect: r, transform: nil), nil)
                CTFrameDraw(frame, ctx)
                let vis = CTFrameGetVisibleStringRange(frame)
                if vis.length == 0 { ctx.endPDFPage(); break }
                start += vis.length
                if !opening {
                    let head = ms ? "\(book.author.split(separator: " ").last.map(String.init) ?? book.author) / \(book.title) / \(page)" : (right ? book.title : book.author)
                    draw(small(head, italic: !ms), in: CGRect(x: x, y: f.size.height - m.top + 10, width: w, height: 20))
                }
                if !ms { draw(small("\(page)"), in: CGRect(x: x, y: m.bottom - 34, width: w, height: 20)) }
                ctx.endPDFPage()
                opening = false
            }
        }
        ctx.closePDF()
        return PDFResult(pages: page, chapterPages: chapterPages)
    }
}

// MARK: - EPUB 3

public extension Workshop {
    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func xhtml(_ runs: [Run]) -> String {
        runs.map { r in
            var t = xml(r.text)
            if r.italic { t = "<em>\(t)</em>" }
            if r.bold { t = "<strong>\(t)</strong>" }
            return t
        }.joined()
    }

    static func chapterXHTML(_ ch: Book.Chapter, lang: String) -> String {
        var body = ""
        if let p = ch.part { body += "<p class=\"part\">\(xml(p))</p>\n" }
        body += "<h1>\(xml(ch.title))</h1>\n"
        for (i, sc) in ch.scenes.enumerated() {
            if i > 0 { body += "<hr class=\"break\"/>\n" }
            var fresh = true, inList = false
            for b in blocks(sc) {
                if case .item = b {} else if inList { body += "</ul>\n"; inList = false }
                switch b {
                case .paragraph(let s): body += "<p\(fresh ? " class=\"first\"" : "")>\(xhtml(runs(s)))</p>\n"; fresh = false
                case .heading(let s): body += "<h2>\(xhtml(runs(s)))</h2>\n"; fresh = true
                case .quote(let s): body += "<blockquote><p>\(xhtml(runs(s)))</p></blockquote>\n"; fresh = true
                case .item(let s): if !inList { body += "<ul>\n"; inList = true }; body += "<li>\(xhtml(runs(s)))</li>\n"; fresh = true
                }
            }
            if inList { body += "</ul>\n" }
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(lang)" lang="\(lang)">
        <head><meta charset="UTF-8"/><title>\(xml(ch.title))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body><section epub:type="chapter">
        \(body)</section></body>
        </html>
        """
    }

    static let epubCSS = """
    body { font-family: serif; line-height: 1.45; margin: 0 5%; }
    h1 { text-align: center; font-weight: normal; font-size: 1.6em; margin: 3em 0 2em; }
    h2 { text-align: center; font-size: 1.1em; margin: 1.5em 0 0.6em; }
    p { margin: 0; text-indent: 1.5em; text-align: justify; hyphens: auto; -webkit-hyphens: auto; }
    p.first { text-indent: 0; }
    p.part { text-align: center; text-indent: 0; text-transform: uppercase; letter-spacing: 0.15em; margin-top: 3em; color: #555; }
    hr.break { border: none; margin: 1.2em 0; text-align: center; }
    hr.break::after { content: "*  *  *"; }
    blockquote { margin: 0.8em 2em; font-style: italic; }
    blockquote p { text-indent: 0; }
    .titlepage { text-align: center; margin-top: 30%; }
    .titlepage h1 { margin: 0 0 0.5em; font-size: 2em; }
    .titlepage p { text-indent: 0; text-align: center; }
    """

    /// EPUB 3 as a ZIP with the mimetype entry first and stored, as the standard asks.
    static func epub(_ book: Book, modified: Date = Date()) -> Data {
        let lang = book.language
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        var files: [(String, Data)] = [("mimetype", Data("application/epub+zip".utf8))]
        files.append(("META-INF/container.xml", Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """.utf8)))
        let names = book.chapters.indices.map { String(format: "chapter-%03d.xhtml", $0 + 1) }
        let manifest = names.enumerated().map { "<item id=\"c\($0.offset + 1)\" href=\"\($0.element)\" media-type=\"application/xhtml+xml\"/>" }.joined(separator: "\n    ")
        let spine = names.indices.map { "<itemref idref=\"c\($0 + 1)\"/>" }.joined(separator: "\n    ")
        files.append(("OEBPS/content.opf", Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="\(lang)">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="bookid">\(xml(book.identifier))</dc:identifier>
            <dc:title>\(xml(book.title))</dc:title>
            <dc:creator>\(xml(book.author))</dc:creator>
            <dc:language>\(lang)</dc:language>
            <meta property="dcterms:modified">\(f.string(from: modified))</meta>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="css" href="style.css" media-type="text/css"/>
            <item id="title" href="title.xhtml" media-type="application/xhtml+xml"/>
            \(manifest)
          </manifest>
          <spine>
            <itemref idref="title"/>
            \(spine)
          </spine>
        </package>
        """.utf8)))
        let toc = zip(names, book.chapters).map { "<li><a href=\"\($0)\">\(xml($1.title))</a></li>" }.joined(separator: "\n")
        files.append(("OEBPS/nav.xhtml", Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(lang)" lang="\(lang)">
        <head><meta charset="UTF-8"/><title>Contents</title></head>
        <body><nav epub:type="toc" id="toc"><h1>Contents</h1><ol>
        \(toc)
        </ol></nav></body>
        </html>
        """.utf8)))
        files.append(("OEBPS/style.css", Data(epubCSS.utf8)))
        files.append(("OEBPS/title.xhtml", Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(lang)" lang="\(lang)">
        <head><meta charset="UTF-8"/><title>\(xml(book.title))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body><section epub:type="titlepage" class="titlepage"><h1>\(xml(book.title))</h1>\(book.subtitle.map { "<p><em>\(xml($0))</em></p>" } ?? "")<p>\(xml(book.author))</p></section></body>
        </html>
        """.utf8)))
        for (n, ch) in zip(names, book.chapters) { files.append(("OEBPS/" + n, Data(chapterXHTML(ch, lang: lang).utf8))) }
        return StoredZip.make(files)
    }
}

/// A ZIP without compression: enough for EPUB, no dependency.
public enum StoredZip {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    public static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    public static func make(_ files: [(String, Data)]) -> Data {
        var out = Data(), central = Data()
        func u16(_ v: Int, _ d: inout Data) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        func u32(_ v: UInt32, _ d: inout Data) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        let time = 0, date = (2026 - 1980) << 9 | 1 << 5 | 1
        for (name, data) in files {
            let n = Data(name.utf8), crc = crc32(data), offset = UInt32(out.count)
            u32(0x04034b50, &out); u16(20, &out); u16(0x0800, &out); u16(0, &out); u16(time, &out); u16(date, &out)
            u32(crc, &out); u32(UInt32(data.count), &out); u32(UInt32(data.count), &out); u16(n.count, &out); u16(0, &out)
            out.append(n); out.append(data)
            u32(0x02014b50, &central); u16(20, &central); u16(20, &central); u16(0x0800, &central); u16(0, &central); u16(time, &central); u16(date, &central)
            u32(crc, &central); u32(UInt32(data.count), &central); u32(UInt32(data.count), &central); u16(n.count, &central)
            u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central); u32(0, &central); u32(offset, &central)
            central.append(n)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        u32(0x06054b50, &out); u16(0, &out); u16(0, &out); u16(files.count, &out); u16(files.count, &out)
        u32(UInt32(central.count), &out); u32(cdOffset, &out); u16(0, &out)
        return out
    }

    /// Reads entries back (stored only); used by the self-test.
    public static func read(_ d: Data) -> [(name: String, data: Data, crcOK: Bool)] {
        var out: [(String, Data, Bool)] = []
        let b = [UInt8](d)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
        var i = 0
        while i + 30 <= b.count, u32(i) == 0x04034b50 {
            let method = u16(i + 8), crc = u32(i + 14), size = Int(u32(i + 18)), nl = u16(i + 26), xl = u16(i + 28)
            let name = String(decoding: b[(i + 30)..<(i + 30 + nl)], as: UTF8.self)
            let start = i + 30 + nl + xl
            let data = Data(b[start..<(start + size)])
            out.append((name, data, method == 0 && crc32(data) == crc))
            i = start + size
        }
        return out
    }
}

// MARK: - Comments anchored to a quote

public struct SceneComment: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var scene: String
    public var quote: String
    public var location: Int
    public var text: String
    public var created: Date
    public var resolved: Bool
    public init(id: String = UUID().uuidString, scene: String, quote: String, location: Int, text: String, created: Date = Date(), resolved: Bool = false) {
        self.id = id; self.scene = scene; self.quote = quote; self.location = location; self.text = text; self.created = created; self.resolved = resolved
    }

    /// Where the quoted words are now: the occurrence nearest the last known place. Nil when the words are gone.
    public func range(in body: String) -> NSRange? {
        guard !quote.isEmpty else { return nil }
        let ns = body as NSString
        var best: NSRange?
        var search = NSRange(location: 0, length: ns.length)
        while true {
            let r = ns.range(of: quote, options: [], range: search)
            if r.location == NSNotFound { break }
            if best == nil || abs(r.location - location) < abs(best!.location - location) { best = r }
            let next = r.location + 1
            if next >= ns.length { break }
            search = NSRange(location: next, length: ns.length - next)
        }
        return best
    }
}

public extension ProjectStore {
    var commentsURL: URL { url.appendingPathComponent("comments.json") }

    func loadComments() -> [SceneComment] {
        guard let d = try? Data(contentsOf: commentsURL) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([SceneComment].self, from: d)) ?? []
    }

    func save(comments: [SceneComment]) throws {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(comments).write(to: commentsURL, options: .atomic)
    }
}

// MARK: - Self-test (lw-check)

public extension Workshop {
    static func selftest(world: World, scenes: [Scene]) -> (ok: Bool, detail: String, failures: [String]) {
        var fail: [String] = []
        let book = Book.from(world: world, scenes: scenes, book: 1, author: "Test Author")
        if book.chapters.isEmpty { fail.append("no chapters") }
        // inline marks
        let r = runs("He said **no** and *meant* it, [[aldric-morrow|Aldric]] too.")
        if r.map(\.text).joined() != "He said no and meant it, Aldric too." || !(r.contains { $0.bold && $0.text == "no" }) || !(r.contains { $0.italic && $0.text == "meant" }) { fail.append("inline marks") }
        if blocks("one\n%% note\n> said\n## Head").count != 3 { fail.append("blocks") }
        // PDF
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lw-workshop-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var pages = 0
        do {
            let u = tmp.appendingPathComponent("b.pdf")
            let res = try pdf(book, format: .trade, to: u)
            pages = res.pages
            guard let doc = PDFDocument(url: u) else { throw CocoaError(.fileReadCorruptFile) }
            if doc.pageCount != res.pages { fail.append("pdf page count") }
            let text = doc.string ?? ""
            let firstChapterPage = doc.page(at: res.chapterPages.first! - 1)?.string ?? ""
            if !firstChapterPage.contains("Chapter 1") { fail.append("pdf chapter opening") }
            if text.contains("%% ") || text.contains("[[") { fail.append("pdf leaks notes or links") }
            let firstWords = blocks(book.chapters[0].scenes[0]).first.map { b -> String in if case .paragraph(let s) = b { return String(s.prefix(20)) }; return "" } ?? ""
            if !text.replacingOccurrences(of: "\n", with: " ").contains(firstWords.split(separator: " ").prefix(3).joined(separator: " ")) { fail.append("pdf prose missing") }
            if Set(res.chapterPages).count != book.chapters.count { fail.append("chapters share a page") }
        } catch { fail.append("pdf: \(error)") }
        // EPUB
        let data = epub(book)
        let entries = StoredZip.read(data)
        if entries.first?.name != "mimetype" || entries.first.map({ String(decoding: $0.data, as: UTF8.self) }) != "application/epub+zip" { fail.append("epub mimetype") }
        if !entries.allSatisfy(\.crcOK) { fail.append("epub crc") }
        if entries.count != 6 + book.chapters.count { fail.append("epub entries") }
        for e in entries where e.name.hasSuffix(".xhtml") || e.name.hasSuffix(".opf") || e.name.hasSuffix(".xml") {
            let p = XMLParser(data: e.data)
            if !p.parse() { fail.append("epub xml \(e.name)") }
        }
        // comments
        let body = "The heron stood. Later the heron flew."
        let c = SceneComment(scene: "s", quote: "the heron", location: 20, text: "check")
        if c.range(in: body)?.location != 23 { fail.append("comment anchor") }
        if c.range(in: "Nothing here.") != nil { fail.append("comment lost") }
        return (fail.isEmpty, "\(book.chapters.count) chapters, \(pages) PDF pages, EPUB \(entries.count) files", fail)
    }
}
