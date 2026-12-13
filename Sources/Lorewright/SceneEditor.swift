import SwiftUI
import AppKit
import LorewrightCore

/// TextKit 2 text view. Mentions are rendering attributes (tinted background, as the prototype measured),
/// so highlighting never changes the stored text.
final class LoreTextView: NSTextView {
    var onMentionClick: ((String) -> Void)?
    var onAddDraft: ((String) -> Void)?
    var mentionAt: ((Int) -> String?)?
    /// The card shown after resting the pointer on a mention (MVP A6).
    var hoverCard: ((String) -> NSViewController?)?
    private var hoverTimer: Timer?
    private var hoverID: String?
    private var popover: NSPopover?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo?["hover"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: ["hover": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let i = characterIndexForInsertion(at: p)
        let id = mentionAt?(i) ?? nil
        if id == hoverID { return }
        hoverID = id
        hoverTimer?.invalidate()
        guard let id else { hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in self?.closeHover() }; return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.showHover(id, at: p) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverTimer?.invalidate(); hoverID = nil
        closeHover()
    }

    override func keyDown(with event: NSEvent) {
        closeHover()
        super.keyDown(with: event)
    }

    func showHover(_ id: String, at p: NSPoint) {
        guard window?.isKeyWindow == true, let vc = hoverCard?(id) else { return }
        popover?.close()
        let pop = NSPopover()
        pop.behavior = .semitransient
        pop.animates = false
        pop.contentViewController = vc
        pop.show(relativeTo: NSRect(x: p.x - 4, y: p.y - 10, width: 8, height: 20), of: self, preferredEdge: .maxY)
        popover = pop
    }

    func closeHover() { popover?.close(); popover = nil }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard selectedRange().length == 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let i = characterIndexForInsertion(at: p)
        if let id = mentionAt?(i) ?? mentionAt?(max(0, i - 1)) { onMentionClick?(id) }
    }

    var onComment: (() -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = super.menu(for: event) ?? NSMenu()
        let sel = (string as NSString).substring(with: selectedRange()).trimmingCharacters(in: .whitespacesAndNewlines)
        if !sel.isEmpty, onComment != nil {
            let c = NSMenuItem(title: "Add Comment…", action: #selector(addComment(_:)), keyEquivalent: "")
            c.target = self
            m.insertItem(c, at: 0)
            m.insertItem(.separator(), at: 1)
        }
        if !sel.isEmpty && sel.count < 60 && !sel.contains("\n") {
            let item = NSMenuItem(title: "Add “\(sel)” to Codex as Draft", action: #selector(addDraft(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sel
            m.insertItem(item, at: 0)
            m.insertItem(.separator(), at: 1)
        }
        return m
    }

    @objc func addComment(_ sender: NSMenuItem) { onComment?() }

    @objc func addDraft(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? String { onAddDraft?(s) }
    }

    // MARK: paragraph styles (MVP A3), stored as Markdown line prefixes

    enum Style { case body, heading, quote, list, note
        var prefix: String { switch self { case .body: return ""; case .heading: return "## "; case .quote: return "> "; case .list: return "- "; case .note: return "%% " } }
    }
    static let prefixes = ["## ", "# ", "> ", "- ", "* ", "%% "]

    static func format(_ style: Style) {
        (NSApp.keyWindow?.firstResponder as? LoreTextView)?.apply(style)
    }

    func apply(_ style: Style) {
        let ns = string as NSString
        let lines = ns.lineRange(for: selectedRange())
        var out: [String] = []
        let block = ns.substring(with: lines)
        let hadNewline = block.hasSuffix("\n")
        var parts = block.components(separatedBy: "\n"); if hadNewline { parts.removeLast() }
        // The same style again turns it off.
        let allHave = !style.prefix.isEmpty && parts.filter { !$0.isEmpty }.allSatisfy { $0.hasPrefix(style.prefix) }
        for line in parts {
            var l = line
            if let pre = Self.prefixes.first(where: { l.hasPrefix($0) }) { l.removeFirst(pre.count) }
            out.append(l.isEmpty || allHave ? l : style.prefix + l)
        }
        let new = out.joined(separator: "\n") + (hadNewline ? "\n" : "")
        if shouldChangeText(in: lines, replacementString: new) {
            textStorage?.replaceCharacters(in: lines, with: new)
            didChangeText()
            setSelectedRange(NSRange(location: lines.location, length: (new as NSString).length - (hadNewline ? 1 : 0)))
        }
    }

    // MARK: [[ suggestions (MVP A7)

    /// After "[[" the completion covers everything typed since the brackets, spaces included.
    override var rangeForUserCompletion: NSRange {
        if let r = linkRange() { return r }
        return super.rangeForUserCompletion
    }

    func linkRange() -> NSRange? {
        let ns = string as NSString
        let caret = selectedRange().location
        let lo = max(0, caret - 60)
        let before = ns.substring(with: NSRange(location: lo, length: caret - lo))
        guard let open = before.range(of: "[[", options: .backwards) else { return nil }
        let typed = before[open.upperBound...]
        if typed.contains("\n") || typed.contains("]]") { return nil }
        let start = lo + (before.distance(from: before.startIndex, to: open.upperBound))
        return NSRange(location: start, length: caret - start)
    }

    override func insertCompletion(_ word: String, forPartialWordRange charRange: NSRange, movement: Int, isFinal flag: Bool) {
        guard linkRange() != nil, charRange.location >= 2 else {
            super.insertCompletion(word, forPartialWordRange: charRange, movement: movement, isFinal: flag); return
        }
        // Moving through the list previews nothing; the final choice replaces "[[typed" with the name.
        guard flag, movement != NSCancelTextMovement, movement != NSOtherTextMovement || !word.isEmpty else { return }
        let full = NSRange(location: charRange.location - 2, length: charRange.length + 2)
        var name = word
        if word.hasPrefix(Self.newEntryPrefix) {
            name = String(word.dropFirst(Self.newEntryPrefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "“”"))
            onAddDraft?(name)
        }
        if shouldChangeText(in: full, replacementString: name) {
            textStorage?.replaceCharacters(in: full, with: name)
            didChangeText()
            setSelectedRange(NSRange(location: full.location + (name as NSString).length, length: 0))
        }
    }

    static let newEntryPrefix = "New Draft entry: "
}

struct SceneEditor: NSViewRepresentable {
    @ObservedObject var model: AppModel
    let sceneID: String

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let tv = LoreTextView(usingTextLayoutManager: true)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 56, height: 36)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isContinuousSpellCheckingEnabled = true
        tv.isGrammarCheckingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = true
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.textColor = LW.textNS
        tv.insertionPointColor = LW.accentNS
        tv.font = Coordinator.bodyFont
        tv.defaultParagraphStyle = Coordinator.paragraph
        tv.typingAttributes = Coordinator.attributes
        tv.delegate = context.coordinator
        tv.onMentionClick = { [weak model] id in model?.inspectedEntityID = id }
        tv.onAddDraft = { [weak model] name in
            guard let model else { return }
            let kind = Coordinator.guessKind(name)
            let id = model.addEntry(name: name, kind: kind, status: "draft", source: "Manuscript, \(model.selectedScene?.title ?? "scene")")
            model.inspectedEntityID = id
            context.coordinator.highlightAll()
        }
        tv.onComment = { [weak model] in model?.promptComment() }
        tv.mentionAt = { [weak coordinator = context.coordinator] i in coordinator?.mention(at: i) }
        tv.hoverCard = { [weak model] id in
            guard let model, let e = model.entity(id) else { return nil }
            let day = model.calendar.day(model.selectedScene?.date) ?? model.worldDay
            let v = NSHostingController(rootView: EntryCard(entity: e, day: day).environmentObject(model).frame(width: 300).padding(6))
            v.sizingOptions = .preferredContentSize
            return v
        }
        scroll.documentView = tv
        let margin = GuardianMarginView(frame: NSRect(x: 0, y: 0, width: 50, height: 10))
        tv.addSubview(margin)
        context.coordinator.margin = margin
        margin.onOpen = { [weak coordinator = context.coordinator] issue, view in coordinator?.openIssue(issue, from: view) }
        tv.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.frameChanged), name: NSView.frameDidChangeNotification, object: tv)
        NotificationCenter.default.addObserver(forName: .lwOpenIssue, object: nil, queue: .main) { [weak margin] n in
            if let r = n.object as? String { MainActor.assumeIsolated { margin?.open(rule: r) } }
        }
        context.coordinator.textView = tv
        context.coordinator.load(sceneID)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        if c.sceneID != sceneID || c.reloadToken != model.reloadToken { c.reloadToken = model.reloadToken; c.load(sceneID) }
        else if c.mentionVersion != model.world.entities.count || c.commentVersion != c.commentKey || c.guardianVersion != c.guardianKey { c.highlightAll() }
        if c.focusRequest != model.contentFocusRequest {
            c.focusRequest = model.contentFocusRequest
            if let tv = c.textView { DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) } }
        }
        let tw = UserDefaults.standard.bool(forKey: "typewriter")
        if c.typewriter != tw {
            c.typewriter = tw
            scroll.automaticallyAdjustsContentInsets = false
            scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: tw ? max(200, scroll.bounds.height / 2) : 0, right: 0)
            if tw { DispatchQueue.main.async { c.centreCaret(animated: false) } }
        }
        if let r = model.editorScroll, let tv = c.textView, NSMaxRange(r) <= (tv.string as NSString).length {
            DispatchQueue.main.async {
                tv.setSelectedRange(r)
                tv.scrollRangeToVisible(r)
                tv.showFindIndicator(for: r)
                model.editorScroll = nil
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: AppModel
        weak var textView: LoreTextView?
        var sceneID: String?
        var hits: [MentionIndex.Hit] = []
        var mentionVersion = -1
        var reloadToken = 0
        lazy var focusRequest = model.contentFocusRequest
        var commentVersion = 0
        var typewriter = false
        var guardianVersion = 0
        weak var margin: GuardianMarginView?
        private var issuePopover: NSPopover?
        private var pending: DispatchWorkItem?

        var guardianKey: Int {
            var h = Hasher()
            for i in model.issues(in: sceneID) { h.combine(i.id); h.combine(i.onPurpose); h.combine(i.quote) }
            h.combine(model.focusedIssueID)
            return h.finalize()
        }

        /// Guardian findings of this scene: dotted underline on their words, a mark on their line in the margin.
        func placeGuardian() {
            guard let tv = textView, let tlm = tv.textLayoutManager, let cs = tlm.textContentManager, let margin else { return }
            guardianVersion = guardianKey
            margin.frame = NSRect(x: 0, y: 0, width: 50, height: max(tv.bounds.height, 10))
            let text = tv.string
            let doc = cs.documentRange
            var marks: [CGFloat: [Issue]] = [:]
            let top = tv.textContainerInset.height + 14
            for i in model.issues(in: sceneID) {
                var y = top
                if let r = i.range(in: text), let a = cs.location(doc.location, offsetBy: r.location),
                   let b = cs.location(a, offsetBy: r.length), let tr = NSTextRange(location: a, end: b) {
                    if !i.onPurpose {
                        tlm.addRenderingAttribute(.backgroundColor, value: NSColor.guardianNS.withAlphaComponent(0.22), for: tr)
                        tlm.addRenderingAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, for: tr)
                        tlm.addRenderingAttribute(.underlineColor, value: NSColor.guardianNS, for: tr)
                    }
                    tlm.ensureLayout(for: tr)
                    if let frag = tlm.textLayoutFragment(for: a) {
                        let inPara = cs.offset(from: frag.rangeInElement.location, to: a)
                        let line = frag.textLineFragments.first { NSLocationInRange(inPara, $0.characterRange) } ?? frag.textLineFragments.first
                        y = frag.layoutFragmentFrame.minY + (line?.typographicBounds.midY ?? 12) + tv.textContainerInset.height
                    }
                }
                marks[(y / 4).rounded() * 4, default: []].append(i)
            }
            margin.show(marks.sorted { $0.key < $1.key }.map { (y: $0.key, issues: $0.value.sorted { !$0.onPurpose && $1.onPurpose }) }, focus: model.focusedIssueID)
        }

        @objc func frameChanged() {
            DispatchQueue.main.async { [weak self] in self?.placeGuardian() }
        }

        func openIssue(_ issue: Issue, from view: NSView) {
            issuePopover?.close()
            // With the inspector in sight the finding opens there, next to the scene's date, place and cast.
            if model.inspectorOnScreen {
                let ids = (view as? GuardianMarginView.MarkButton)?.issues.map(\.id) ?? [issue.id]
                // a second click on a mark that holds several findings moves to the next one
                let next = ids.firstIndex(of: model.focusedIssueID ?? "").map { ids[($0 + 1) % ids.count] } ?? issue.id
                model.inspectorTab = .guardian
                model.focusedIssueID = next
                return
            }
            let ids = (view as? GuardianMarginView.MarkButton)?.issues.map(\.id) ?? [issue.id]
            let p = NSPopover()
            p.behavior = .transient
            let host = NSHostingController(rootView: IssuePopover(ids: ids, close: { [weak p] in p?.close() }).environmentObject(model))
            host.sizingOptions = .preferredContentSize
            p.contentViewController = host
            p.show(relativeTo: view.bounds, of: view, preferredEdge: .maxX)
            issuePopover = p
        }

        var commentKey: Int {
            var h = Hasher()
            for c in model.comments where c.scene == sceneID { h.combine(c.id); h.combine(c.resolved); h.combine(c.quote) }
            h.combine(model.commentFocus)
            return h.finalize()
        }

        /// Typewriter mode: the line being written stays in the middle of the view.
        func centreCaret(animated: Bool = true) {
            guard typewriter, let tv = textView, let tlm = tv.textLayoutManager, let cs = tlm.textContentManager,
                  let clip = tv.enclosingScrollView?.contentView else { return }
            let caret = tv.selectedRange().location
            guard let loc = cs.location(cs.documentRange.location, offsetBy: caret) else { return }
            tlm.ensureLayout(for: NSTextRange(location: loc))
            guard let frag = tlm.textLayoutFragment(for: loc) else { return }
            let inPara = cs.offset(from: frag.rangeInElement.location, to: loc)
            let line = frag.textLineFragments.first { NSLocationInRange(inPara, $0.characterRange) } ?? frag.textLineFragments.last
            let y = frag.layoutFragmentFrame.minY + (line?.typographicBounds.midY ?? frag.layoutFragmentFrame.height / 2) + tv.textContainerInset.height
            let target = max(0, y - clip.bounds.height / 2)
            if abs(clip.bounds.origin.y - target) < 1 { return }
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.12; clip.animator().setBoundsOrigin(NSPoint(x: 0, y: target)) }
            } else { clip.setBoundsOrigin(NSPoint(x: 0, y: target)) }
            tv.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        static let bodyFont: NSFont = {
            let base = NSFont.systemFont(ofSize: 17)
            return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 17) } ?? base
        }()
        static let paragraph: NSParagraphStyle = {
            let p = NSMutableParagraphStyle(); p.lineHeightMultiple = 1.4; p.paragraphSpacing = 10; return p
        }()
        static var attributes: [NSAttributedString.Key: Any] { [.font: bodyFont, .paragraphStyle: paragraph, .foregroundColor: LW.textNS] }

        static func guessKind(_ name: String) -> String {
            let n = name.lowercased()
            if n.hasPrefix("house ") { return "family" }
            if ["port ", "fort ", "mount ", "lake ", "river "].contains(where: { n.hasPrefix($0) }) || n.hasSuffix(" hall") || n.hasSuffix(" tower") { return "place" }
            if n.hasPrefix("the ") && n.hasSuffix(" company") || n.hasSuffix(" guild") || n.hasSuffix(" council") { return "group" }
            return "person"
        }

        init(model: AppModel) { self.model = model }

        func load(_ id: String) {
            sceneID = id
            guard let tv = textView else { return }
            let body = model.scenes.first { $0.id == id }?.body ?? ""
            // Codex names are not spelling mistakes.
            for w in Set(model.world.entities.flatMap { [$0.name] + $0.aliases }.flatMap { $0.split(separator: " ").map(String.init) }) {
                NSSpellChecker.shared.ignoreWord(w, inSpellDocumentWithTag: tv.spellCheckerDocumentTag)
            }
            tv.textStorage?.setAttributedString(NSAttributedString(string: body, attributes: Self.attributes))
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            tv.undoManager?.removeAllActions()
            highlightAll()
            tv.scroll(.zero)
        }

        func mention(at i: Int) -> String? {
            hits.first { NSLocationInRange(i, $0.range) }?.entity
        }

        func highlightAll() {
            guard let tv = textView, let tlm = tv.textLayoutManager, let cs = tlm.textContentManager else { return }
            mentionVersion = model.world.entities.count
            let s = tv.string as NSString
            hits = model.mentions.scan(s)
            applyStyles(tv)
            let doc = cs.documentRange
            tlm.removeRenderingAttribute(.backgroundColor, for: doc)
            tlm.removeRenderingAttribute(.underlineStyle, for: doc)
            tlm.removeRenderingAttribute(.underlineColor, for: doc)
            // comments: a brass wash under the words, stronger for the one in focus
            commentVersion = commentKey
            for c in model.comments where c.scene == sceneID && !c.resolved {
                guard let cr = c.range(in: s as String), let a = cs.location(doc.location, offsetBy: cr.location),
                      let b = cs.location(a, offsetBy: cr.length), let r = NSTextRange(location: a, end: b) else { continue }
                tlm.addRenderingAttribute(.backgroundColor, value: LW.lampNS.withAlphaComponent(model.commentFocus == c.id ? 0.5 : 0.24), for: r)
            }
            for h in hits {
                guard let a = cs.location(doc.location, offsetBy: h.range.location),
                      let b = cs.location(a, offsetBy: h.range.length),
                      let r = NSTextRange(location: a, end: b) else { continue }
                let status = model.entity(h.entity)?.status ?? "canon"
                tlm.addRenderingAttribute(.backgroundColor, value: status == "canon" ? LW.mentionBgNS : LW.draftBgNS, for: r)
                if status != "canon" {
                    tlm.addRenderingAttribute(.underlineStyle, value: NSUnderlineStyle.patternDash.rawValue | NSUnderlineStyle.single.rawValue, for: r)
                    tlm.addRenderingAttribute(.underlineColor, value: LW.draftNS, for: r)
                }
            }
            placeGuardian()
        }

        func textView(_ textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>?) -> [String] {
            guard let tv = textView as? LoreTextView, tv.linkRange() != nil else { return words }
            let out = model.linkSuggestions((tv.string as NSString).substring(with: charRange))
            index?.pointee = out.isEmpty ? -1 : 0
            return out
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            if let tv = textView { model.cursorLocation = tv.selectedRange().location }
            if typewriter && textView?.selectedRange().length == 0 { centreCaret() }
        }

        func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
            guard value != 0, NSMaxRange(range) <= (textView.string as NSString).length else { return value }
            let word = (textView.string as NSString).substring(with: range)
            var w = word
            for suffix in ["'s", "’s", "'", "’"] where w.hasSuffix(suffix) { w.removeLast(suffix.count); break }
            return nameWords.contains(word) || nameWords.contains(w) ? 0 : value
        }

        var nameWords: Set<String> {
            Set(model.world.entities.flatMap { [$0.name] + $0.aliases }.flatMap { $0.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init) })
        }

        static let headingFont: NSFont = {
            let base = NSFont.systemFont(ofSize: 22, weight: .bold)
            return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 22) } ?? base
        }()
        static let quoteFont: NSFont = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
        static let noteFont = NSFont.systemFont(ofSize: 13)

        /// Paragraph styles from Markdown prefixes. Attributes only; the text itself never changes here.
        func applyStyles(_ tv: NSTextView) {
            guard let ts = tv.textStorage else { return }
            let ns = ts.string as NSString
            ts.beginEditing()
            ts.setAttributes(Self.attributes, range: NSRange(location: 0, length: ns.length))
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, r, enclosing, _ in
                let line = ns.substring(with: r)
                var attrs: [NSAttributedString.Key: Any]? = nil
                let ps = NSMutableParagraphStyle(); ps.setParagraphStyle(Self.paragraph)
                if line.hasPrefix("## ") || line.hasPrefix("# ") {
                    ps.paragraphSpacingBefore = 14
                    attrs = [.font: Self.headingFont, .paragraphStyle: ps, .foregroundColor: LW.textNS]
                } else if line.hasPrefix("> ") {
                    ps.headIndent = 28; ps.firstLineHeadIndent = 28
                    attrs = [.font: Self.quoteFont, .paragraphStyle: ps, .foregroundColor: LW.text2NS]
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    ps.headIndent = 18; ps.firstLineHeadIndent = 4; ps.paragraphSpacing = 4
                    attrs = [.font: Self.bodyFont, .paragraphStyle: ps, .foregroundColor: LW.textNS]
                } else if line.hasPrefix("%% ") {
                    ps.lineHeightMultiple = 1.2
                    attrs = [.font: Self.noteFont, .paragraphStyle: ps, .foregroundColor: LW.draftNS, .backgroundColor: LW.draftBgNS]
                }
                if let attrs { ts.setAttributes(attrs, range: enclosing) }
            }
            ts.endEditing()
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView, let id = sceneID else { return }
            model.updateBody(tv.string, scene: id)
            let caret = tv.selectedRange().location
            if caret >= 2, (tv.string as NSString).substring(with: NSRange(location: caret - 2, length: 2)) == "[[" {
                DispatchQueue.main.async { tv.complete(nil) }
            }
            pending?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.highlightAll() }
            pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
        }
    }
}
