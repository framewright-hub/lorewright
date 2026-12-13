import SwiftUI
import AppKit
import LorewrightCore

// Guardian in the editor margin (stage 3, M7 A): the words a finding is about get a dotted underline,
// and a mark in the left margin on their line opens the finding with "It Is on Purpose". Rules only, no AI.

extension NSColor { static let guardianNS = NSColor.lw(0x9A3B2E, 0xF0A08F) }
extension Notification.Name { static let lwOpenIssue = Notification.Name("lwOpenIssue") }

extension AppModel {
    func issues(in scene: String?) -> [Issue] { issues.filter { $0.scene == scene && $0.scene != nil } }

    /// Saves the report as Markdown (opens in any editor, prints, and goes to an editor or a co-author as it is).
    func exportGuardianReport(_ r: GuardianReport, to url: URL? = nil) {
        let text = r.markdown(worldName: world.name, bookTitles: bookTitles)
        var target = url
        if target == nil {
            let p = NSSavePanel()
            p.allowedContentTypes = [.init(filenameExtension: "md")!]
            p.nameFieldStringValue = "Guardian report, \(r.scope.title(bookTitles: bookTitles)).md".replacingOccurrences(of: ":", with: " ")
            guard p.runModal() == .OK else { return }
            target = p.url
        }
        guard let target else { return }
        do { try text.write(to: target, atomically: true, encoding: .utf8) } catch { message = "The report could not be saved: \(error.localizedDescription)" }
    }
}

extension Issue {
    /// Where the finding's words stand in the scene's text (the first time), if the text names them.
    func range(in text: String) -> NSRange? {
        guard let q = quote, !q.isEmpty else { return nil }
        let r = (text as NSString).range(of: q)
        return r.location == NSNotFound ? nil : r
    }
}

/// Transparent strip over the text view's left inset that holds one mark per finding.
final class GuardianMarginView: NSView {
    override var isFlipped: Bool { true }
    var onOpen: ((Issue, NSView) -> Void)?

    /// Marks at the given line heights; findings on the same line share one mark.
    /// The mark of the finding picked in the inspector is filled; the others are outlines.
    func show(_ marks: [(y: CGFloat, issues: [Issue])], focus: String? = nil) {
        subviews.forEach { $0.removeFromSuperview() }
        for m in marks {
            let b = MarkButton(issues: m.issues, focused: m.issues.contains { $0.id == focus })
            b.frame = NSRect(x: 18, y: m.y - 10, width: 22, height: 20)
            b.target = self; b.action = #selector(open(_:))
            addSubview(b)
        }
    }

    @objc func open(_ b: MarkButton) { if let i = b.issues.first { onOpen?(i, b) } }

    /// Test hook: opens the mark that holds a finding of this rule.
    func open(rule: String) {
        for case let b as MarkButton in subviews where b.issues.contains(where: { $0.rule == rule }) { open(b); return }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }

    final class MarkButton: NSButton {
        let issues: [Issue]
        init(issues: [Issue], focused: Bool = false) {
            self.issues = issues
            super.init(frame: .zero)
            isBordered = false
            let open = issues.contains { !$0.onPurpose }
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                .applying(.init(paletteColors: [open ? .guardianNS : LW.draftNS]))
            image = NSImage(systemSymbolName: open ? (focused ? "exclamationmark.shield.fill" : "exclamationmark.shield") : "checkmark.shield", accessibilityDescription: "Guardian")?
                .withSymbolConfiguration(cfg)
            imagePosition = .imageOnly
            toolTip = issues.map { "\($0.ruleTitle)\($0.onPurpose ? " (on purpose)" : ""): \($0.message)" }.joined(separator: "\n")
            setAccessibilityLabel("Guardian: " + issues.map(\.ruleTitle).joined(separator: ", "))
        }
        required init?(coder: NSCoder) { fatalError() }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

/// The finding behind a margin mark, with the same choices as in the Guardian.
struct IssuePopover: View {
    @EnvironmentObject var model: AppModel
    let ids: [String]
    var close: () -> Void

    var body: some View {
        let list = model.issues.filter { ids.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            ForEach(list) { i in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: i.onPurpose ? "checkmark.shield" : "exclamationmark.shield.fill")
                            .foregroundStyle(i.onPurpose ? LW.text3 : LW.danger)
                        Text(i.ruleTitle).font(.headline).foregroundStyle(LW.text)
                        if i.onPurpose { Text("on purpose").font(.caption).foregroundStyle(LW.text3) }
                    }
                    Text(i.message).font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(i.onPurpose ? "Not on Purpose" : "It Is on Purpose") { model.markOnPurpose(i, !i.onPurpose); close() }
                            .help("Keeps a deliberate contradiction (a lie, a forgery, a mistake of the character) out of the report.")
                        if i.rule == "ai" { Button("Dismiss") { model.setAINote(i, status: "dismissed"); close() } }
                        if model.entity(i.entity) != nil {
                            Button("Open \(model.name(i.entity))") { close(); model.inspectedEntityID = i.entity }
                        }
                        Spacer()
                        Button("Guardian") { close(); model.section = .guardian }
                    }.controlSize(.small)
                }
            }
            Text(list.allSatisfy { $0.rule == "ai" } ? "Found by the AI Helper and kept by you. The model can be wrong." :
                    "Rules only, on this Mac. Canon facts and the world date decide; Draft and To Decide never raise a finding.")
                .font(.caption).foregroundStyle(LW.text3)
        }
        .padding(16).frame(width: 360)
    }
}
