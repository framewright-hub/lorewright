import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Search (MVP B5)

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focused: Bool
    @AppStorage("searchByMeaning") private var byMeaning = false
    @State private var hits: [AppModel.Hit] = []
    @State private var busy = false

    func run() {
        let q = model.searchText, m = byMeaning
        if !m { hits = model.search(q); return }
        busy = true
        let idx = model.currentIndex
        DispatchQueue.global(qos: .userInitiated).async {
            idx.warmMeaning()
            DispatchQueue.main.async {
                if q == model.searchText && m == byMeaning { hits = model.search(q, meaning: true) }
                busy = false
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Search").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(LW.text2)
                TextField("Search the manuscript and the Codex", text: $model.searchText)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                if !model.searchText.isEmpty { Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(LW.text3) }
            }
            .padding(12).background(LW.card, in: RoundedRectangle(cornerRadius: 14))
            HStack {
                Picker("", selection: $byMeaning) { Text("Words").tag(false); Text("Meaning").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                    .help("Words finds every word you type. Meaning finds passages about the same thing in other words.")
                if busy { ProgressView().controlSize(.small) }
                Text(model.searchText.count < 2 ? (byMeaning ? "Describe what you look for, such as \"a betrayal at a feast\". Runs on this Mac, no network." : "Type at least two letters. Search runs on this Mac and needs no network.")
                     : "\(hits.filter { $0.sceneID != nil }.count) in the manuscript · \(hits.filter { $0.entityID != nil }.count) in the Codex" + (byMeaning ? ", closest first" : ""))
                    .font(.caption).foregroundStyle(LW.text2)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(hits) { h in
                        Button { model.open(h) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: h.sceneID != nil ? "text.book.closed" : (model.entity(h.entityID)?.kind ?? "note").kindSymbol)
                                    .foregroundStyle(LW.accent).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack { Text(h.title).font(.headline).foregroundStyle(LW.text); Text(h.detail).font(.caption).foregroundStyle(LW.text3) }
                                    highlighted(h.snippet).font(.callout).foregroundStyle(LW.text2).lineLimit(2)
                                }
                                Spacer()
                            }
                            .padding(10).background(LW.card, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        // walking past Search with the arrow keys in the section bar must not drop the cursor into the field
        .onAppear { if !model.sectionBarFocused { focused = true }; run() }
        .onChange(of: model.contentFocusRequest) { _, _ in DispatchQueue.main.async { focused = true } }
        .onChange(of: model.searchText) { _, _ in run() }
        .onChange(of: byMeaning) { _, _ in run() }
    }

    func highlighted(_ s: String) -> Text {
        var a = AttributedString(s)
        guard !byMeaning else { return Text(a) }
        for t in model.searchText.components(separatedBy: CharacterSet.alphanumerics.inverted) where t.count >= 2 {
            var from = a.startIndex
            while let r = a[from...].range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) {
                a[r].backgroundColor = LW.accentBg; a[r].foregroundColor = LW.text
                from = r.upperBound
            }
        }
        return Text(a)
    }
}

// MARK: - Backups (MVP E2)

struct BackupsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var confirm: Backup?

    var body: some View {
        let list = model.store?.backups() ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text("Backups").font(LW.serif(22, .bold))
            Text("Full copies of the Codex and the manuscript, kept inside the world folder. Lorewright makes one when you open a world, every 20 minutes while you write and when you close it. It keeps the 10 newest, one a day for two weeks and one a week for two months.")
                .font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
            List(list) { b in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.date.formatted(date: .abbreviated, time: .shortened)).font(.callout.weight(.semibold))
                        Text(b.reason.capitalizedFirst).font(.caption).foregroundStyle(LW.text3)
                    }
                    Spacer()
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([b.url]) }
                    Button("Restore…") { confirm = b }
                }.controlSize(.small)
            }
            .frame(minHeight: 260)
            HStack {
                Button("Back Up Now") { model.backupNow() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 560, height: 480)
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { b in
            Button("Restore") { model.restore(b); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { b in
            Text("The Codex and every scene go back to \(b.date.formatted(date: .abbreviated, time: .shortened)). The current state is backed up first, so you can return to it.")
        }
    }
}

// MARK: - Scene snapshots (MVP A4)

struct SnapshotsCard: View {
    @EnvironmentObject var model: AppModel
    let scene: Scene

    var body: some View {
        let snaps = model.snapshots(of: scene.id)
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Snapshots").font(.headline)
                    Spacer()
                    Button { model.takeSnapshot() } label: { Label("Take", systemImage: "camera") }.controlSize(.small)
                }
                Text("Saved versions of this scene. Lorewright takes one before your first edit in a session and before merge, split or restore.")
                    .font(.caption).foregroundStyle(LW.text3)
                if snaps.isEmpty { Text("None yet.").font(.caption).foregroundStyle(LW.text3) }
                ForEach(snaps.prefix(8), id: \.self) { u in
                    Button { model.compareSnapshot = u } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Self.date(u)).font(.callout)
                                Text(Self.label(u)).font(.caption2).foregroundStyle(LW.text3)
                            }
                            Spacer()
                            Text("Compare").font(.caption).foregroundStyle(LW.accent)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    static func date(_ u: URL) -> String {
        let n = u.deletingPathExtension().lastPathComponent
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: String(n.prefix(15))).map { $0.formatted(date: .abbreviated, time: .standard) } ?? n
    }
    static func label(_ u: URL) -> String {
        let n = u.deletingPathExtension().lastPathComponent
        return n.count > 16 ? String(n.dropFirst(16)).replacingOccurrences(of: "-", with: " ").capitalizedFirst : ""
    }
}

/// Side by side: the snapshot and the scene now, paragraph by paragraph.
struct SnapshotCompareSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let url: URL

    enum Kind { case same, removed, added }
    struct Row: Identifiable { let id: Int; let text: String; let kind: Kind }

    var body: some View {
        let old = model.snapshotScene(url)?.body ?? ""
        let now = model.selectedScene?.body ?? ""
        let (left, right) = Self.diff(old, now)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Compare with snapshot").font(LW.serif(22, .bold))
                    Text("\(SnapshotsCard.date(url)) · \(SnapshotsCard.label(url))").font(.caption).foregroundStyle(LW.text2)
                }
                Spacer()
                HStack(spacing: 12) {
                    legend(LW.danger.opacity(0.18), "only in the snapshot")
                    legend(LW.accentBg, "only now")
                }
            }
            HStack(alignment: .top, spacing: 12) {
                column("Snapshot", left)
                column("Now", right)
            }
            HStack {
                Text("Restoring keeps the current text as a snapshot, so nothing is lost.").font(.caption).foregroundStyle(LW.text3)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore This Version") { model.restoreSnapshot(url); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 980, height: 640)
    }

    func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 14, height: 10); Text(t).font(.caption).foregroundStyle(LW.text2) }
    }

    func column(_ title: String, _ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(LW.text3)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { r in
                        Text(r.text).font(.system(size: 13, design: .serif)).foregroundStyle(LW.text)
                            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            .background(r.kind == .removed ? LW.danger.opacity(0.18) : r.kind == .added ? LW.accentBg : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .padding(8).background(LW.card, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    static func paragraphs(_ s: String) -> [String] {
        s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func diff(_ a: String, _ b: String) -> ([Row], [Row]) {
        let pa = paragraphs(a), pb = paragraphs(b)
        let d = pb.difference(from: pa)
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in d {
            switch c {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        let left = pa.enumerated().map { Row(id: $0.offset, text: $0.element, kind: removed.contains($0.offset) ? .removed : .same) }
        let right = pb.enumerated().map { Row(id: $0.offset, text: $0.element, kind: inserted.contains($0.offset) ? .added : .same) }
        return (left, right)
    }
}

// MARK: - Entry history and backlinks

struct EntryHistoryCard: View {
    @EnvironmentObject var model: AppModel
    let entity: Record
    @State private var confirm: EntryVersion?

    var body: some View {
        let versions = model.store?.history(of: entity.id) ?? []
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text("History").font(.headline)
                if versions.isEmpty { Text("No earlier versions. Changes are kept from now on.").font(.caption).foregroundStyle(LW.text3) }
                ForEach(versions.prefix(6)) { v in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.date.formatted(date: .abbreviated, time: .shortened)).font(.callout)
                            Text("\(v.entry.name) · \(v.entry.status) · \(v.facts.count) facts").font(.caption2).foregroundStyle(LW.text3)
                        }
                        Spacer()
                        Button("Restore") { confirm = v }.controlSize(.small)
                    }
                }
            }
        }
        .confirmationDialog("Restore this version of \(entity.name)?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { v in
            Button("Restore") { model.restore(entry: v) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The entry and its facts go back to that version. The current version is kept in the history.") }
    }
}

struct BacklinksCard: View {
    @EnvironmentObject var model: AppModel
    let entity: Record

    var body: some View {
        let links = model.backlinks(to: entity.id)
        if !links.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Linked from").font(.headline)
                    ForEach(links) { e in
                        Button { model.show(entity: e.id) } label: {
                            Label(e.name, systemImage: e.kind.kindSymbol).font(.callout)
                        }.buttonStyle(.plain).foregroundStyle(LW.accent)
                    }
                }
            }
        }
    }
}
