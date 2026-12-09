import SwiftUI
import LorewrightCore

// The family of one person, editable (0.13). The same view sits in the Codex entry of a person and in the
// Families side panel, and both call FamilyEdit, so the tree and the card can never disagree.

struct FamilyCard: View {
    @EnvironmentObject var model: AppModel
    let id: String
    /// Families moves its selection; the Codex opens the entry.
    var open: (String) -> Void
    var authorView = true

    @State private var error: String?
    @State private var spouse: String?          // chosen, waiting for dates
    @State private var spouseFrom = ""
    @State private var spouseUntil = ""
    @State private var bondKind: RelationKind?
    @State private var bondOther: String?
    @State private var bondReverse = false      // "Apprentice of" instead of "Mentor of"
    @State private var bondFrom = ""
    @State private var bondUntil = ""
    @State private var bondSecret = false

    var w: World { model.world }
    var me: Record? { w.entity(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            parentRow("Father", .father)
            parentRow("Mother", .mother)
            let others = FamilyEdit.otherParents(of: id, in: w)
            if !others.isEmpty {
                row("Also") { ForEach(others, id: \.self) { p in parentChip(p) } }
            }
            row("") {
                PersonPicker(title: "Add another parent…", exclude: [id] + (me?.list("parents") ?? [])) { p in
                    apply { try FamilyEdit.addParent(p, to: id, link: .adopted, in: &$0) }
                }
            }
            Divider()
            spousesRow
            Divider()
            childrenRow
            Divider()
            bondsRow
            let problems = FamilyEdit.problems(of: id, in: w)
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(LW.danger) }
                }
            }
            if let error {
                HStack(alignment: .top) {
                    Text(error).font(.caption).foregroundStyle(LW.danger).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { self.error = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                }
            }
        }
    }

    // MARK: rows

    func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption).foregroundStyle(LW.text3).frame(width: 64, alignment: .leading)
            WrapLayout { c() }
        }
    }

    func parentRow(_ label: String, _ role: FamilyRole) -> some View {
        row(label) {
            if let p = FamilyEdit.parent(role, of: id, in: w), authorView || w.parentLink(child: id, parent: p) != .secret {
                parentChip(p)
            } else {
                PersonPicker(title: "Choose or create…", exclude: [id], sex: FamilyEdit.sex(role), family: me?["family"]) { p in
                    apply { try FamilyEdit.setParent(role, of: id, to: p, in: &$0) }
                }
            }
        }
    }

    func parentChip(_ p: String) -> some View {
        let link = w.parentLink(child: id, parent: p)
        return HStack(spacing: 4) {
            Button(w.entity(p)?.name ?? p) { open(p) }.buttonStyle(.link)
            Menu {
                ForEach(ParentLink.allCases) { l in
                    Button { apply { FamilyEdit.setLink(child: id, parent: p, l, in: &$0) } } label: {
                        if l == link { Label(l.title, systemImage: "checkmark") } else { Text(l.title) }
                    }
                }
                Divider()
                Button("Remove as Parent", role: .destructive) { apply { FamilyEdit.removeParent(p, of: id, in: &$0) } }
            } label: { Text(link.title.lowercased()).font(.caption) }
                .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(LW.side, in: Capsule())
    }

    var spousesRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Spouses") {
                ForEach(FamilyEdit.marriages(of: id, in: w)) { f in
                    let other = f["entity"] == id ? f["value"] ?? "" : f["entity"] ?? ""
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Button(w.entity(other)?.name ?? other) { open(other) }.buttonStyle(.link)
                            Button { removeFact(f.id) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3).help("Remove this marriage")
                        }
                        Text("married " + dates(f["from"], f["until"])).font(.caption).foregroundStyle(LW.text2)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3).background(LW.side, in: RoundedRectangle(cornerRadius: 8))
                }
                // partners with children together but no marriage recorded
                let married = Set(FamilyEdit.marriages(of: id, in: w).flatMap { [$0["entity"] ?? "", $0["value"] ?? ""] })
                ForEach(w.partners(of: id).filter { !married.contains($0) }, id: \.self) { p in
                    HStack(spacing: 4) {
                        Button(w.entity(p)?.name ?? p) { open(p) }.buttonStyle(.link)
                        Text("children together, not married").font(.caption).foregroundStyle(LW.text3)
                    }
                }
                if spouse == nil {
                    PersonPicker(title: "Add spouse…", exclude: [id]) { spouse = $0; spouseFrom = ""; spouseUntil = "" }
                }
            }
            if let s = spouse {
                datesForm("Married to \(w.entity(s)?.name ?? s)", from: $spouseFrom, until: $spouseUntil, extra: { EmptyView() }) {
                    apply { try FamilyEdit.marry(id, s, from: spouseFrom, until: spouseUntil, in: &$0) }; spouse = nil
                } cancel: { spouse = nil }
            }
        }
    }

    var childrenRow: some View {
        row("Children") {
            ForEach(w.children(of: id)) { c in
                let l = w.parentLink(child: c.id, parent: id)
                if authorView || l != .secret {
                    HStack(spacing: 4) {
                        Button(c.name) { open(c.id) }.buttonStyle(.link)
                        if l != .birth { Text(l.title.lowercased()).font(.caption).foregroundStyle(LW.text2) }
                        Button { apply { FamilyEdit.removeParent(id, of: c.id, in: &$0) } } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(LW.text3).help("\(c.name) is not their child")
                    }
                    .padding(.horizontal, 8).padding(.vertical, 2).background(LW.side, in: Capsule())
                }
            }
            PersonPicker(title: "Add child…", exclude: [id] + w.children(of: id).map(\.id), family: me?["family"]) { c in
                apply { try FamilyEdit.addChild(c, to: id, in: &$0) }
            }
        }
    }

    // MARK: bonds

    var bondsRow: some View {
        let mine = w.relations.filter { (RelationKind(rawValue: $0["kind"] ?? "")?.isBond ?? false) && ($0["a"] == id || $0["b"] == id) && (authorView || $0.raw["secret"]?.bool != true) }
        return VStack(alignment: .leading, spacing: 6) {
            row("Bonds") {
                ForEach(mine) { r in
                    let k = RelationKind(rawValue: r["kind"] ?? "")!
                    let other = r["a"] == id ? r["b"] ?? "" : r["a"] ?? ""
                    let title = k.directed && r["b"] == id ? (k.reverseTitle ?? k.title) : k.title
                    let active = w.relations(on: model.worldDay, involving: id).contains { $0.id == r.id }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Circle().fill(active ? FactionsView.colour(k) : LW.line).frame(width: 7, height: 7)
                            Text(title).font(.caption.weight(.semibold))
                            Button(w.entity(other)?.name ?? other) { open(other) }.buttonStyle(.link)
                            Button { removeRelation(r.id) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3).help("Remove this bond")
                        }
                        Text(dates(r["from"], r["until"]) + (r.raw["secret"]?.bool == true ? " · secret" : "")).font(.caption).foregroundStyle(LW.text2)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3).background(LW.side, in: RoundedRectangle(cornerRadius: 8))
                }
                if bondKind == nil {
                    Menu("Add Bond") {
                        ForEach(RelationKind.bonds) { k in
                            Button(k.title) { bondKind = k; bondReverse = false; bondOther = nil; bondFrom = model.calendar.format(model.worldDay); bondUntil = ""; bondSecret = false }
                            if let r = k.reverseTitle {
                                Button(r) { bondKind = k; bondReverse = true; bondOther = nil; bondFrom = model.calendar.format(model.worldDay); bondUntil = ""; bondSecret = false }
                            }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().controlSize(.small)
                }
            }
            if let k = bondKind {
                let title = bondReverse ? (k.reverseTitle ?? k.title) : k.title
                if let o = bondOther {
                    datesForm("\(title) \(w.entity(o)?.name ?? o)", from: $bondFrom, until: $bondUntil, extra: {
                        Toggle("Secret (author only)", isOn: $bondSecret).controlSize(.small)
                    }) {
                        let (a, b) = bondReverse ? (o, id) : (id, o)
                        apply { try FamilyEdit.addBond(k, a, b, from: bondFrom, until: bondUntil, secret: bondSecret, in: &$0) }
                        bondKind = nil
                    } cancel: { bondKind = nil }
                } else {
                    row("") {
                        Text(title).font(.caption.weight(.semibold))
                        PersonPicker(title: "Choose or create…", exclude: [id]) { bondOther = $0 }
                        Button("Cancel") { bondKind = nil }.controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: helpers

    func datesForm<X: View>(_ title: String, from: Binding<String>, until: Binding<String>, @ViewBuilder extra: () -> X, add: @escaping () -> Void, cancel: @escaping () -> Void) -> some View {
        let cal = model.calendar
        let bad = (!from.wrappedValue.isEmpty && cal.day(from.wrappedValue) == nil) || (!until.wrappedValue.isEmpty && cal.day(until.wrappedValue) == nil)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold))
            HStack {
                TextField("From", text: from, prompt: Text("from, e.g. \(cal.format(model.worldDay))")).frame(maxWidth: 170)
                TextField("Until", text: until, prompt: Text("until (empty: still)")).frame(maxWidth: 150)
            }.textFieldStyle(.roundedBorder).controlSize(.small)
            extra()
            if bad { Text("Write dates as in the world's calendar, for example \(cal.format(model.worldDay)).").font(.caption).foregroundStyle(LW.danger) }
            HStack {
                Button("Add", action: add).disabled(bad).keyboardShortcut(.defaultAction)
                Button("Cancel", action: cancel)
            }.controlSize(.small)
        }
        .padding(8).background(LW.accentBg, in: RoundedRectangle(cornerRadius: 10))
    }

    func dates(_ from: String?, _ until: String?) -> String {
        switch (from, until) {
        case (nil, nil): return "no dates"
        case let (f?, nil): return "from \(f)"
        case let (nil, u?): return "until \(u)"
        case let (f?, u?): return "\(f) to \(u)"
        }
    }

    /// Runs one change on a copy of the world; a refusal shows its reason and changes nothing.
    func apply(_ change: (inout World) throws -> Void) {
        var copy = model.world
        do {
            try change(&copy)
            let created = copy.entities.count != model.world.entities.count
            model.rememberEntry(id)
            model.world = copy
            model.saveWorld()
            if created { model.rebuild() }
            error = nil
        } catch {
            self.error = (error as? FamilyEdit.Refusal)?.description ?? error.localizedDescription
        }
    }

    func removeFact(_ fid: String) { apply { $0.facts.removeAll { $0.id == fid } } }
    func removeRelation(_ rid: String) { apply { w in w.relations = w.relations.filter { $0.id != rid } } }
}

/// A button that opens a search over the people of the world, with "Create “name”" when nobody matches.
struct PersonPicker: View {
    @EnvironmentObject var model: AppModel
    var title: String
    var exclude: [String] = []
    var sex: String? = nil
    var family: String? = nil
    var pick: (String) -> Void
    @State private var open = false
    @State private var query = ""

    var matches: [Record] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.world.entities.filter { e in
            e.kind == "person" && !exclude.contains(e.id) && (sex == nil || (e["sex"] ?? "").isEmpty || e["sex"] == sex)
                && (q.isEmpty || e.name.lowercased().contains(q) || e.aliases.contains { $0.lowercased().contains(q) })
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        Button(title) { query = ""; open = true }
            .buttonStyle(.borderless).foregroundStyle(LW.accent).font(.caption)
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Name", text: $query).textFieldStyle(.roundedBorder).onSubmit(submit)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(matches.prefix(40)) { e in
                                Button { choose(e.id) } label: {
                                    HStack {
                                        Text(e.name)
                                        Spacer()
                                        Text([e["born"].map { "b. \($0)" }, e["family"].flatMap { model.world.entity($0)?.name }].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(LW.text3)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).padding(.vertical, 3)
                            }
                        }
                    }.frame(height: min(CGFloat(max(matches.count, 1)) * 24, 260))
                    let name = query.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty && !matches.contains(where: { $0.name.lowercased() == name.lowercased() }) {
                        Divider()
                        Button { create(name) } label: { Label("Create “\(name)” as a person (Draft)", systemImage: "plus.circle") }.buttonStyle(.borderless)
                    }
                }
                .padding(10).frame(width: 300)
            }
    }

    func submit() {
        let name = query.trimmingCharacters(in: .whitespaces)
        if let m = matches.first(where: { $0.name.lowercased() == name.lowercased() }) ?? (matches.count == 1 ? matches.first : nil) { choose(m.id) }
        else if !name.isEmpty { create(name) }
    }

    func choose(_ id: String) { open = false; pick(id) }

    func create(_ name: String) {
        var w = model.world
        let id = FamilyEdit.createPerson(name, sex: sex, family: family, in: &w)
        model.world = w; model.saveWorld(); model.rebuild()
        choose(id)
    }
}

/// Lays its children out left to right and wraps them onto new lines.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6
    /// Ideal size, but a piece wider than the row is given the row's width (its text wraps).
    func fit(_ s: LayoutSubview, _ width: CGFloat) -> CGSize {
        let z = s.sizeThatFits(.unspecified)
        return z.width <= width ? z : s.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = fit(s, width)
            if x > 0 && x + z.width > width { y += line + spacing; x = 0; line = 0 }
            x += z.width + spacing; line = max(line, z.height); widest = max(widest, x)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let z = fit(s, bounds.width)
            if x > bounds.minX && x + z.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; line = max(line, z.height)
        }
    }
}
