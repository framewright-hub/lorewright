import SwiftUI
import AppKit
import LorewrightCore

// MARK: - Inbox decisions (MVP C3, C4). Every change is written to the import batch so it can be undone.

extension AppModel {
    var openProposals: [Proposal] { proposals.filter { $0.kind != .known } }

    func startImport(file: String) -> String {
        let b = ImportBatch(file: file)
        importBatches.insert(b, at: 0)
        return b.id
    }

    private func record(_ f: Finding, _ change: (inout ImportBatch) -> Void) {
        guard let bid = f.batch, let i = importBatches.firstIndex(where: { $0.id == bid }) else { return }
        change(&importBatches[i])
        try? store?.save(importBatches: importBatches.filter { !$0.isEmpty })
    }

    private func rememberFact(_ id: String, in f: Finding) {
        guard let old = world.facts.first(where: { $0.id == id }) else { return }
        record(f) { b in if b.changedFacts[id] == nil { b.changedFacts[id] = .object(old.raw) } }
    }

    func dismiss(_ f: Finding) { proposals.removeAll { $0.id == f.id } }

    @discardableResult
    private func newFact(_ f: Finding, entity: String, attribute: String, value: String, from: String?, until: String?, status: String,
                         extra: [String: JSONValue] = [:]) -> String {
        var r = Record(["id": .string(world.newID(for: "f-\(entity)-\(attribute)")), "entity": .string(entity),
                        "attribute": .string(attribute), "value": .string(value), "status": .string(status), "source": .string(f.source)])
        r.raw["from"] = from.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        r.raw["until"] = until.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        for (k, v) in extra { r.raw[k] = v }
        if !f.example.isEmpty { r["quote"] = f.example }
        world.facts.append(r)
        record(f) { $0.createdFacts.append(r.id) }
        return r.id
    }

    /// "x,y" in miles, as the Azgaar import writes it.
    static func coords(_ s: String?) -> (Double, Double)? {
        guard let p = s?.split(separator: ","), p.count == 2, let x = Double(p[0].trimmingCharacters(in: .whitespaces)), let y = Double(p[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return (x, y)
    }

    /// Accepts a finding. New entries and facts start as Draft unless the author says Canon.
    func accept(_ f: Finding, as status: String = "draft") {
        switch f.kind {
        case .entry:
            let id = addEntry(name: f.name, kind: f.entityKind, status: status, source: f.source)
            record(f) { $0.createdEntities.append(id) }
            if !f.details.isEmpty, let i = world.entities.firstIndex(where: { $0.id == id }) {
                let d = f.details
                var note = d["note"] ?? ""
                for k in ["born", "died"] {
                    // a date the world calendar reads becomes the field; any other stays in the note
                    if let v = d[k] { if calendar.day(v) != nil { world.entities[i][k] = v } else { note += (note.isEmpty ? "" : "\n") + "\(k.capitalized): \(v)" } }
                }
                if d["private"] != nil { note += (note.isEmpty ? "" : "\n") + "(Private in \(f.source.replacingOccurrences(of: " export", with: "")).)" }
                if !note.isEmpty { world.entities[i]["note"] = note }
                if let a = d["aliases"] { world.entities[i].raw["aliases"] = .array(a.components(separatedBy: "\u{1F}").map { .string($0) }) }
                if let c = Self.coords(d["coords"]) { world.entities[i].raw["coords"] = .array([.number(c.0), .number(c.1)]) }
            }
        case .fact:
            guard let e = f.entity, let a = f.attribute, let v = f.value else { break }
            rememberEntry(e)
            if a == "coords" {
                // a position on the map is the entry's coordinates, not a fact in time
                if let c = Self.coords(v), let i = world.entities.firstIndex(where: { $0.id == e }) {
                    let old = world.entities[i]
                    record(f) { b in if b.changedEntities[e] == nil { b.changedEntities[e] = .object(old.raw) } }
                    world.entities[i].raw["coords"] = .array([.number(c.0), .number(c.1)])
                }
                break
            }
            newFact(f, entity: e, attribute: a, value: v, from: f.date, until: nil, status: status)
        case .alias:
            guard let e = f.entity, let v = f.value, let i = world.entities.firstIndex(where: { $0.id == e }) else { break }
            rememberEntry(e)
            let old = world.entities[i]
            record(f) { b in b.addedAliases.append([e, v]); if b.changedEntities[e] == nil { b.changedEntities[e] = .object(old.raw) } }
            world.entities[i].raw["aliases"] = .array((old.aliases + [v]).map { .string($0) })
        case .source:
            guard let id = f.canonFact, let i = world.facts.firstIndex(where: { $0.id == id }) else { break }
            rememberFact(id, in: f)
            let s = world.facts[i]["source"] ?? ""
            world.facts[i]["source"] = s.isEmpty ? f.source : s + "; " + f.source
        case .conflict:
            conflict = f; return
        case .known:
            break
        }
        saveWorld()
        dismiss(f)
    }

    /// A new name is another name of an existing entry.
    func merge(_ f: Finding, into entity: String) {
        guard let i = world.entities.firstIndex(where: { $0.id == entity }) else { return }
        rememberEntry(entity)
        let old = world.entities[i]
        record(f) { b in b.addedAliases.append([entity, f.name]); if b.changedEntities[entity] == nil { b.changedEntities[entity] = .object(old.raw) } }
        world.entities[i].raw["aliases"] = .array((old.aliases + [f.name]).map { .string($0) })
        saveWorld()
        dismiss(f)
    }

    enum Resolution { case keepCanon, replace(from: String), toDecide }

    /// The three answers to a conflict with canon (MVP C4).
    func resolve(_ f: Finding, _ how: Resolution) {
        guard let e = f.entity, let a = f.attribute, let v = f.value else { dismiss(f); conflict = nil; return }
        rememberEntry(e)
        switch how {
        case .keepCanon:
            break
        case .replace(let date):
            if let id = f.canonFact, let i = world.facts.firstIndex(where: { $0.id == id }) {
                rememberFact(id, in: f)
                world.facts[i].raw["until"] = .string(date)
            } else if let canon = f.canonValue {
                // The old value only lived in the entry note: keep it as a fact that ends on the date.
                var stub = f; stub.source = "Entry note"; stub.example = ""
                newFact(stub, entity: e, attribute: a, value: canon, from: nil, until: date, status: "canon")
            }
            newFact(f, entity: e, attribute: a, value: v, from: date, until: nil, status: "canon")
        case .toDecide:
            newFact(f, entity: e, attribute: a, value: v, from: f.date, until: nil, status: "decide",
                    extra: ["alternative": .string(f.canonValue ?? ""), "alternativeSource": .string(f.canonFact.flatMap { id in world.facts.first { $0.id == id }?["source"] } ?? "Entry note")])
        }
        saveWorld()
        dismiss(f)
        conflict = nil
    }

    /// Takes back everything one import added or changed, and its waiting findings.
    func undoImport(_ id: String) {
        guard let i = importBatches.firstIndex(where: { $0.id == id }) else { return }
        flushSaves()
        autoBackup(reason: "before undo import", minAge: 0)
        world.undo(importBatches[i])
        importBatches[i].undone = true
        proposals.removeAll { $0.batch == id }
        try? store?.save(importBatches: importBatches.filter { !$0.isEmpty })
        saveWorld()
        message = "The import of \(importBatches[i].file) is undone. A backup of the state before was made."
    }

    func valueTitle(_ f: Finding) -> String { valueName(f.value) }
    func valueName(_ v: String?) -> String { entity(v)?.name ?? v ?? "" }
}

// MARK: - Inbox view

struct InboxView: View {
    @EnvironmentObject var model: AppModel
    @State private var selected = Set<String>()
    @State private var showKnown = false

    static let groups: [(Finding.Kind, String, String)] = [
        (.conflict, "Conflicts with canon", "The file says something else than the Codex. Decide what is true."),
        (.entry, "New entries", "Names the Codex does not know yet."),
        (.fact, "New facts", "Values the Codex has no entry for yet, with the sentence they come from."),
        (.alias, "Other names", "New names for entries you already have."),
        (.source, "Adds a source", "The Codex already says this. The file can be added as one more source."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Import Inbox").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                    Spacer()
                    if !model.openProposals.isEmpty { Button("Remind Me to Review") { model.taskReviewInbox() }.help("A task for tomorrow. It closes when the Inbox is empty.") }
                    Button("Scan My Manuscript") { Importer.scanManuscript(model) }
                    Button("Import Notes…") { Importer.importNotes(model) }.buttonStyle(.borderedProminent).tint(LW.accent)
                }
                Text("Names, facts and contradictions found in your notes or scenes. Read on this Mac with Apple's language tools and text recognition for scans; no AI service is used. Nothing reaches the Codex until you decide, and accepted items start as Draft.")
                    .font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
                if let b = model.busy {
                    Card { HStack { ProgressView().controlSize(.small); Text(b).foregroundStyle(LW.text2) } }
                }
                if model.openProposals.isEmpty && model.busy == nil {
                    Card { Text("The inbox is empty. Import Markdown, text, Word or PDF notes (scans too), or scan the manuscript for facts you have not written down yet.").foregroundStyle(LW.text2) }
                } else {
                    bulkBar
                }
                ForEach(Self.groups, id: \.0) { kind, title, hint in
                    let items = model.proposals.filter { $0.kind == kind }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(title).font(.headline)
                                Text("\(items.count)").font(.caption.weight(.semibold)).foregroundStyle(LW.text3)
                                Text(hint).font(.caption).foregroundStyle(LW.text3)
                            }
                            ForEach(items) { f in FindingRow(f: f, selected: binding(f.id)) }
                        }
                    }
                }
                let known = model.proposals.filter { $0.kind == .known }
                if !known.isEmpty {
                    DisclosureGroup(isExpanded: $showKnown) {
                        ForEach(known) { f in
                            HStack {
                                Image(systemName: "checkmark.circle").foregroundStyle(LW.accent)
                                Text("\(f.name): \((f.attribute ?? "").humanized) \(model.valueTitle(f))").font(.callout)
                                Text("“\(f.example)”").font(.caption).foregroundStyle(LW.text3).lineLimit(1)
                            }
                        }
                        Button("Clear") { model.proposals.removeAll { $0.kind == .known } }.controlSize(.small)
                    } label: { Text("Already in the Codex (\(known.count))").font(.headline) }
                }
                imports
            }.padding(16)
        }
        .sheet(item: $model.conflict) { ConflictSheet(f: $0) }
    }

    func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { if $0 { selected.insert(id) } else { selected.remove(id) } })
    }

    var bulkBar: some View {
        let open = model.openProposals
        let sel = open.filter { selected.contains($0.id) }
        return HStack {
            Toggle(isOn: Binding(get: { !open.isEmpty && sel.count == open.count }, set: { all in selected = all ? Set(open.map(\.id)) : [] })) {
                Text(sel.isEmpty ? (open.count == 1 ? "1 item" : "\(open.count) items") : "\(sel.count) selected").font(.headline)
            }.toggleStyle(.checkbox)
            Spacer()
            Button("Accept Selected as Draft") {
                for f in sel where f.kind != .conflict { model.accept(f) }
                selected = []
            }.disabled(sel.filter { $0.kind != .conflict }.isEmpty)
            Button("Dismiss Selected") { for f in sel { model.dismiss(f) }; selected = [] }.disabled(sel.isEmpty)
        }
        .controlSize(.small)
    }

    @ViewBuilder var imports: some View {
        let list = model.importBatches.filter { b in !b.isEmpty || model.proposals.contains(where: { p in p.batch == b.id }) }.prefix(6)
        if !list.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent imports").font(.headline)
                    ForEach(Array(list)) { b in
                        HStack {
                            Image(systemName: "tray.and.arrow.down").foregroundStyle(LW.text3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(b.file).font(.callout)
                                Text("\(b.date.formatted(date: .abbreviated, time: .shortened)) · \(summary(b))").font(.caption2).foregroundStyle(LW.text3)
                            }
                            Spacer()
                            if b.undone { Text("Undone").font(.caption).foregroundStyle(LW.text3) }
                            else { Button("Undo Import") { model.undoImport(b.id) }.controlSize(.small).disabled(b.isEmpty) }
                        }
                    }
                }
            }
        }
    }

    func summary(_ b: ImportBatch) -> String {
        if b.isEmpty { return "nothing accepted yet" }
        var parts: [String] = []
        if !b.createdEntities.isEmpty { parts.append("\(b.createdEntities.count) entries") }
        if !b.createdFacts.isEmpty { parts.append("\(b.createdFacts.count) facts") }
        if !b.addedAliases.isEmpty { parts.append("\(b.addedAliases.count) names") }
        if !b.changedFacts.isEmpty { parts.append("\(b.changedFacts.count) changed") }
        return parts.joined(separator: ", ")
    }
}

struct FindingRow: View {
    @EnvironmentObject var model: AppModel
    let f: Finding
    @Binding var selected: Bool
    @State private var mergeTarget = ""

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                Toggle("", isOn: $selected).toggleStyle(.checkbox).labelsHidden()
                VStack(alignment: .leading, spacing: 4) {
                    headline
                    Text("“\(f.example)”").font(.caption).foregroundStyle(LW.text2).lineLimit(2)
                    Text("\(f.count > 1 ? "\(f.count)× · " : "")\(f.source)").font(.caption2).foregroundStyle(LW.text3)
                }
                Spacer()
                actions.controlSize(.small)
            }
        }
    }

    func update(_ change: (inout Finding) -> Void) {
        if let i = model.proposals.firstIndex(where: { $0.id == f.id }) { change(&model.proposals[i]) }
    }

    @ViewBuilder var headline: some View {
        switch f.kind {
        case .entry:
            HStack {
                TextField("Name", text: Binding(get: { f.name }, set: { v in update { $0.name = v } }))
                    .textFieldStyle(.plain).font(.headline).frame(maxWidth: 240)
                Picker("", selection: Binding(get: { f.entityKind }, set: { v in update { $0.entityKind = v } })) {
                    ForEach(["person", "place", "family", "group", "event", "item", "concept"], id: \.self) { Text($0.kindTitle).tag($0) }
                }.labelsHidden().frame(width: 110)
            }
        case .fact:
            HStack(spacing: 4) {
                Text(f.name).font(.headline)
                Text((f.attribute ?? "").humanized).foregroundStyle(LW.text2)
                if model.entity(f.value) != nil {
                    Text(model.valueTitle(f)).font(.headline).foregroundStyle(LW.accent)
                } else {
                    TextField("Value", text: Binding(get: { f.value ?? "" }, set: { v in update { $0.value = v } }))
                        .textFieldStyle(.roundedBorder).frame(width: 150)
                }
                if let d = f.date { Text("from \(d)").font(.caption).foregroundStyle(LW.text3) }
            }
        case .alias:
            HStack(spacing: 4) { Text(f.name).font(.headline); Text("also called").foregroundStyle(LW.text2); Text("“\(f.value ?? "")”").font(.headline) }
        case .source:
            HStack(spacing: 4) {
                Text(f.name).font(.headline); Text((f.attribute ?? "").humanized).foregroundStyle(LW.text2)
                Text(model.valueTitle(f)).font(.headline)
                StatusPill(status: model.world.facts.first { $0.id == f.canonFact }?.status ?? "canon")
            }
        case .conflict:
            HStack(spacing: 6) {
                Text(f.name).font(.headline); Text((f.attribute ?? "").humanized).foregroundStyle(LW.text2)
                Text(model.valueName(f.canonValue)).strikethrough().foregroundStyle(LW.text3)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(LW.text3)
                Text(model.valueTitle(f)).font(.headline).foregroundStyle(LW.danger)
            }
        case .known:
            Text(f.name).font(.headline)
        }
    }

    @ViewBuilder var actions: some View {
        switch f.kind {
        case .entry:
            Menu("Merge Into") {
                ForEach(model.world.entities.sorted { $0.name < $1.name }.filter { $0.kind == f.entityKind }) { e in
                    Button(e.name) { model.merge(f, into: e.id) }
                }
            }.menuStyle(.borderlessButton).fixedSize()
            Button("Accept as Draft") { model.accept(f) }
            Button("Dismiss") { model.dismiss(f) }
        case .fact:
            Button("Accept as Draft") { model.accept(f) }
            Button("Dismiss") { model.dismiss(f) }
        case .alias:
            Button("Add Name") { model.accept(f) }
            Button("Dismiss") { model.dismiss(f) }
        case .source:
            Button("Add Source") { model.accept(f) }
            Button("Dismiss") { model.dismiss(f) }
        case .conflict:
            Button("Decide…") { model.conflict = f }.buttonStyle(.borderedProminent).tint(LW.accent)
        case .known:
            EmptyView()
        }
    }
}

// MARK: - Conflict with canon (MVP C4)

struct ConflictSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let f: Finding
    @State private var date = ""

    var body: some View {
        let canonFact = model.world.facts.first { $0.id == f.canonFact }
        VStack(alignment: .leading, spacing: 14) {
            Text("Conflict with canon").font(LW.serif(22, .bold))
            Text("\(f.name), \((f.attribute ?? "").humanized)").font(.title3).foregroundStyle(LW.text2)
            HStack(alignment: .top, spacing: 12) {
                side("Canon", model.valueName(f.canonValue),
                     canonFact.map { "\($0["from"].map { "from \($0)" } ?? "since always")\($0["until"].map { " until \($0)" } ?? "") · \($0["source"] ?? "")" }
                        ?? "From the entry note: “\(model.entity(f.entity)?["note"] ?? "")”", tint: LW.accentBg)
                side("In \(f.source)", model.valueTitle(f), "“\(f.example)”", tint: LW.danger.opacity(0.15))
            }
            VStack(alignment: .leading, spacing: 8) {
                Button { model.resolve(f, .keepCanon); dismiss() } label: {
                    choice("Keep canon", "The Codex stays as it is. The note is dismissed.")
                }.buttonStyle(.plain)
                HStack {
                    Button { model.resolve(f, .replace(from: date)); dismiss() } label: {
                        choice("Replace from a date", "Canon ends on the date and the new value starts there. History is kept.")
                    }.buttonStyle(.plain).disabled(model.calendar.day(date) == nil)
                    TextField("Date", text: $date).textFieldStyle(.roundedBorder).frame(width: 140)
                }
                Button { model.resolve(f, .toDecide); dismiss() } label: {
                    choice("Mark To Decide", "Both versions are kept side by side with their sources until you choose.")
                }.buttonStyle(.plain)
            }
            HStack { Spacer(); Button("Later") { model.conflict = nil; dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(24).frame(width: 620)
        .onAppear { date = f.date ?? model.calendar.format(model.worldDay) }
    }

    func side(_ title: String, _ value: String, _ detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(LW.text3)
            Text(value).font(LW.serif(20, .bold))
            Text(detail).font(.caption).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint, in: RoundedRectangle(cornerRadius: 12))
    }

    func choice(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(LW.text)
            Text(detail).font(.caption).foregroundStyle(LW.text2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(LW.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(LW.text3.opacity(0.3)))
        .contentShape(Rectangle())
    }
}
