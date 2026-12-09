import SwiftUI
import LorewrightCore

// World setup › History (0.16): the lineage of realms on a time axis and the chronicle of one object or of every
// object of a kind. Changes of realm (founded, fell, merged, split, conquered, renamed, succeeded) are written as
// events plus the relations and facts the realm tree, Atlas and Timeline already read.

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var filterID = "all"
    @State private var object: String?
    @State private var changeSheet = false
    @State private var eventSheet = false
    @State private var error: String?
    @State private var showDerived = true

    var w: World { model.world }
    var filters: [History.KindFilter] { History.kindFilters(w) }
    var filter: History.KindFilter { filters.first { $0.id == filterID } ?? .all }
    var objects: [Record] { History.entries(filter, in: w) }

    var rows: [History.Row] {
        let ids = object.map { [$0] } ?? objects.map(\.id)
        let all = History.chronicle(of: ids, in: w)
        return showDerived ? all : all.filter { $0.kind == .change || $0.kind == .event || $0.kind == .founding || $0.kind == .ending }
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header.id("top")
                LineageChart(filter: filter, selected: object) { id in object = id }
                chronicleCard
                if let error { Text(error).font(.caption).foregroundStyle(LW.danger) }
            }
            .padding(20).frame(maxWidth: 1100, alignment: .leading)
        }
        .onAppear { DispatchQueue.main.async { proxy.scrollTo("top", anchor: .top) } }
        .onChange(of: object) { _, _ in proxy.scrollTo("top", anchor: .top) }
        }
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--history"), i + 1 < args.count { object = args[i + 1] }
            if let i = args.firstIndex(of: "--history-kind"), i + 1 < args.count { filterID = args[i + 1] }
            if let f = model.historyFocus { object = f; model.historyFocus = nil }
            if let i = args.firstIndex(of: "--history-change"), i + 1 < args.count, args[i + 1] == "open" { changeSheet = true }
        }
        .onChange(of: model.historyFocus) { _, f in if let f { object = f; model.historyFocus = nil } }
        .sheet(isPresented: $changeSheet) { ChangeSheet(subject: object) { changeSheet = false } }
        .sheet(isPresented: $eventSheet) { EventSheet(subject: object) { eventSheet = false } }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("History").font(LW.serif(28, .bold))
                Text(object.flatMap { w.entity($0)?.name }.map { "· \($0)" } ?? "· \(filter.title == "All" ? "every realm and place" : filter.title)")
                    .font(LW.serif(20)).foregroundStyle(LW.text2)
                Spacer()
                Button { eventSheet = true } label: { Label("Event", systemImage: "plus") }
                Button { changeSheet = true } label: { Label("Change of Realm…", systemImage: "arrow.triangle.branch") }.buttonStyle(.borderedProminent)
            }
            HStack(spacing: 10) {
                Text("Kind").font(.caption).foregroundStyle(LW.text3)
                Picker("", selection: $filterID) { ForEach(filters) { Text($0.title).tag($0.id) } }
                    .labelsHidden().fixedSize()
                    .onChange(of: filterID) { _, _ in if let o = object, let e = w.entity(o), !filter.matches(e) { object = nil } }
                Text("Object").font(.caption).foregroundStyle(LW.text3)
                Picker("", selection: Binding(get: { object ?? "" }, set: { object = $0.isEmpty ? nil : $0 })) {
                    Text("All \(objects.count)").tag("")
                    ForEach(objects) { Text($0.name).tag($0.id) }
                    if let o = object, !objects.contains(where: { $0.id == o }) { Text(w.entity(o)?.name ?? o).tag(o) }
                }.labelsHidden().fixedSize()
                Toggle("Rulers, relations, borders", isOn: $showDerived).toggleStyle(.checkbox).font(.caption)
                Spacer()
                if let o = object {
                    if Geography.kinds.contains(w.entity(o)?.kind ?? "") {
                        Button("Open in Geography") { model.geographyFocus = o; model.section = .geography }.controlSize(.small)
                    }
                    Button("Open in Codex") { model.show(entity: o) }.controlSize(.small)
                }
            }
        }
    }

    var chronicleCard: some View {
        let many = object == nil
        return Card {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(many ? "Chronicle" : "Chronicle of \(w.entity(object!)?.name ?? "")").font(.headline)
                    Spacer()
                    Text("\(rows.count) entries").font(.caption).foregroundStyle(LW.text3)
                }.padding(.bottom, 8)
                HStack {
                    Text("Date").frame(width: 130, alignment: .leading)
                    if many { Text("Object").frame(width: 150, alignment: .leading) }
                    Text("Event").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Changes").frame(width: 260, alignment: .leading)
                    Spacer().frame(width: 24)
                }.font(.caption.weight(.semibold)).foregroundStyle(LW.text3).padding(.vertical, 4)
                Divider()
                if rows.isEmpty { Text("Nothing dated yet. Add an event or a change of realm.").foregroundStyle(LW.text3).padding(.vertical, 10) }
                ForEach(rows) { r in
                    let future = (r.day ?? Int.min) > model.worldDay
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.date).font(.callout.monospacedDigit()).frame(width: 130, alignment: .leading)
                        if many {
                            Button(w.entity(r.subject)?.name ?? r.subject) { object = r.subject }.buttonStyle(.link).frame(width: 150, alignment: .leading).lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: symbol(r.kind)).foregroundStyle(r.kind == .change ? LW.accent : LW.text3).frame(width: 16)
                            Text(r.title).fontWeight(r.kind == .change ? .semibold : .regular)
                            if !r.canon { Text("draft").font(.caption2).foregroundStyle(LW.text3).padding(.horizontal, 5).background(LW.side, in: Capsule()) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(r.detail).font(.caption).foregroundStyle(LW.text2).frame(width: 260, alignment: .leading).lineLimit(2)
                        Group {
                            if r.kind == .change {
                                Button { undo(r.source) } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                                    .help("Remove this change and what it wrote")
                            } else { Color.clear }
                        }.frame(width: 24)
                    }
                    .padding(.vertical, 5)
                    .opacity(future ? 0.5 : 1)
                    Divider().opacity(0.5)
                }
                Text("Rows after the world date (\(model.calendar.format(model.worldDay))) are dimmed. Changes of realm also appear in the Timeline.")
                    .font(.caption).foregroundStyle(LW.text3).padding(.top, 8)
            }
        }
    }

    func symbol(_ k: History.Row.Kind) -> String {
        switch k {
        case .founding: return "flag"
        case .ending: return "flag.slash"
        case .change: return "arrow.triangle.branch"
        case .event: return "sparkle"
        case .rule: return "crown"
        case .relation: return "link"
        case .border: return "square.dashed"
        case .terrain: return "mountain.2"
        case .name: return "character.cursor.ibeam"
        }
    }

    func undo(_ id: String) {
        let ev = w.events.first { $0.id == id }
        let alert = NSAlert()
        alert.messageText = "Remove “\(ev?.name ?? id)”?"
        alert.informativeText = "The event goes, and so do the relations and dates it wrote. A backup is made first."
        alert.addButton(withTitle: "Remove"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.autoBackup(reason: "before removing \(ev?.name ?? id)", minAge: 0)
        var copy = model.world
        History.undo(id, in: &copy)
        model.world = copy; model.saveWorld(); model.rebuild()
    }
}

/// Bars from founding to end on a time axis, with the successions between them.
struct LineageChart: View {
    @EnvironmentObject var model: AppModel
    let filter: History.KindFilter
    let selected: String?
    var pick: (String) -> Void

    var body: some View {
        let w = model.world, cal = model.calendar
        let (spans, links) = History.lineage(w, filter: filter)
        let starts = spans.compactMap(\.start), ends = spans.compactMap(\.end)
        let lo = cal.firstYear.map { cal.yearStart($0) } ?? (starts.min() ?? model.worldDay) - cal.daysPerYear * 5
        let hi = cal.lastYear.map { cal.yearStart($0 + 1) } ?? max(ends.max() ?? model.worldDay, model.worldDay) + cal.daysPerYear * 5
        let rowH: CGFloat = 26, top: CGFloat = 22, label: CGFloat = 170
        return Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Lineage of realms").font(.headline)
                    Spacer()
                    Text("Click a bar for its chronicle").font(.caption).foregroundStyle(LW.text3)
                }
                if spans.isEmpty {
                    Text(filter.id == "all" ? "No states yet, and no houses or groups with a founding date." : "Nothing of this kind has a founding date or a successor, so there is no bar to draw. The chronicle is below.").foregroundStyle(LW.text3)
                } else {
                    GeometryReader { geo in
                        let width = geo.size.width - label - 10
                        let x: (Int) -> CGFloat = { d in label + CGFloat(Double(d - lo) / Double(max(hi - lo, 1))) * width }
                        let rowOf = Dictionary(uniqueKeysWithValues: spans.enumerated().map { ($1.id, $0) })
                        ZStack(alignment: .topLeading) {
                            Canvas { ctx, size in
                                // year ticks
                                let y0 = cal.year(lo), y1 = cal.year(hi)
                                let step = max(1, Int(pow(10, floor(log10(Double(max(y1 - y0, 1)))))) / ((y1 - y0) > 300 ? 1 : 2))
                                var y = (y0 / step) * step
                                while y <= y1 {
                                    let px = x(cal.yearStart(y))
                                    if px >= label {
                                        ctx.stroke(Path { $0.move(to: CGPoint(x: px, y: top - 4)); $0.addLine(to: CGPoint(x: px, y: size.height)) }, with: .color(LW.line.opacity(0.5)), lineWidth: 0.5)
                                        ctx.draw(Text(cal.yearText(y)).font(.caption2).foregroundColor(LW.text3), at: CGPoint(x: px, y: 8))
                                    }
                                    y += step
                                }
                                // world date
                                let wd = x(model.worldDay)
                                ctx.stroke(Path { $0.move(to: CGPoint(x: wd, y: top - 6)); $0.addLine(to: CGPoint(x: wd, y: size.height)) }, with: .color(LW.lamp), lineWidth: 1.2)
                                // successions
                                for l in links {
                                    guard let a = rowOf[l.from], let b = rowOf[l.to] else { continue }
                                    let d = l.day ?? spans[a].end ?? lo
                                    let ya = top + CGFloat(a) * rowH + rowH / 2, yb = top + CGFloat(b) * rowH + rowH / 2
                                    var p = Path(); p.move(to: CGPoint(x: x(d), y: ya))
                                    p.addCurve(to: CGPoint(x: x(d) + 6, y: yb), control1: CGPoint(x: x(d) + 18, y: ya), control2: CGPoint(x: x(d) - 12, y: yb))
                                    ctx.stroke(p, with: .color(LW.accent), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                                    ctx.fill(Path(ellipseIn: CGRect(x: x(d) + 3, y: yb - 3, width: 6, height: 6)), with: .color(LW.accent))
                                }
                            }
                            ForEach(Array(spans.enumerated()), id: \.element.id) { i, s in
                                let y = top + CGFloat(i) * rowH
                                Button { pick(s.id) } label: {
                                    Text(s.name).font(.callout.weight(selected == s.id ? .bold : .regular)).lineLimit(1)
                                        .frame(width: label - 10, alignment: .leading)
                                }.buttonStyle(.plain).position(x: (label - 10) / 2, y: y + rowH / 2)
                                let a = x(max(s.start ?? lo, lo)), b = x(min(s.end ?? hi, hi))
                                Button { pick(s.id) } label: {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(selected == s.id ? LW.accent : LW.accentBg)
                                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(LW.accent.opacity(s.start == nil ? 0.3 : 0.8), style: StrokeStyle(lineWidth: 1, dash: s.start == nil ? [3, 2] : [])))
                                        .overlay(alignment: .leading) {
                                            Text(s.rank ?? "").font(.caption2).foregroundStyle(selected == s.id ? Color.white : LW.text2).padding(.leading, 6).lineLimit(1)
                                        }
                                }.buttonStyle(.plain)
                                .frame(width: max(b - a, 4), height: rowH - 8)
                                .position(x: (a + b) / 2, y: y + rowH / 2)
                                .help("\(s.name): \(s.start.map { cal.format($0) } ?? "since before the record") to \(s.end.map { cal.format($0) } ?? "now")")
                            }
                        }
                    }
                    .frame(height: top + CGFloat(spans.count) * rowH + 4)
                }
            }
        }
    }
}

/// Change of realm: one form for the seven kinds, refused with a reason when it cannot hold.
struct ChangeSheet: View {
    @EnvironmentObject var model: AppModel
    var subject: String?
    var close: () -> Void
    @State private var change: History.Change = .conquered
    @State private var subjects: [String] = []
    @State private var results: [String] = []
    @State private var by: String?
    @State private var vassal = false
    @State private var newName = ""
    @State private var date = ""
    @State private var name = ""
    @State private var note = ""
    @State private var source = ""
    @State private var error: String?

    let realmKinds: Set<String> = ["state", "family", "group", "realm", "country", "faction", "place", "continent"]
    var w: World { model.world }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change of Realm").font(LW.serif(22, .bold))
            Picker("", selection: $change) { ForEach(History.Change.allCases) { Text($0.short).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            Text(change.help).font(.callout).foregroundStyle(LW.text2)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text(change == .merged ? "Realms" : "Realm").gridColumnAlignment(.trailing)
                    chips($subjects, multi: change == .merged)
                }
                if change == .merged || change == .split {
                    GridRow { Text(change == .merged ? "Become" : "Into"); chips($results, multi: change == .split, create: true) }
                }
                if change == .conquered || change == .succeeded || change == .fell || change == .founded {
                    GridRow {
                        Text(change == .conquered ? "By" : change == .founded ? "Part of" : change == .fell ? "Land goes to" : "Followed by")
                        HStack {
                            if let b = by {
                                Text(w.entity(b)?.name ?? b).fontWeight(.semibold)
                                Button { by = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                            } else {
                                EntryPicker(title: change == .fell || change == .founded ? "Choose (optional)…" : "Choose…", kinds: realmKinds, exclude: subjects + results, createKind: change == .succeeded ? "state" : nil) { by = $0 }
                            }
                            if change == .conquered || change == .founded { Toggle("as a vassal", isOn: $vassal).toggleStyle(.checkbox) }
                        }
                    }
                }
                if change == .renamed { GridRow { Text("New name"); TextField("", text: $newName).textFieldStyle(.roundedBorder).frame(width: 260) } }
                GridRow {
                    Text("Date")
                    HStack {
                        TextField("", text: $date, prompt: Text(model.calendar.format(model.worldDay))).textFieldStyle(.roundedBorder).frame(width: 180)
                        if !date.isEmpty && model.calendar.day(date) == nil { Text("not a date in this calendar").font(.caption).foregroundStyle(LW.danger) }
                    }
                }
                GridRow { Text("Title"); TextField("", text: $name, prompt: Text("leave empty for a title from the change")).textFieldStyle(.roundedBorder) }
                GridRow { Text("Note"); TextField("", text: $note, prompt: Text("what happened"), axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3) }
                GridRow { Text("Source"); TextField("", text: $source, prompt: Text("e.g. Book 2, ch. 6")).textFieldStyle(.roundedBorder).frame(width: 260) }
            }
            Text(effect).font(.caption).foregroundStyle(LW.text3).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.callout).foregroundStyle(LW.danger) }
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Record Change") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(width: 640)
        .onAppear { if let s = subject { subjects = [s] }; date = model.calendar.format(model.worldDay) }
        .onChange(of: change) { _, c in if c != .merged && subjects.count > 1 { subjects = Array(subjects.prefix(1)) } }
    }

    var effect: String {
        switch change {
        case .founded: return "Writes the founding date, and Part of or Vassal of from that day when you choose a realm."
        case .fell: return "Writes the end date and ends its ruler; with a realm chosen, adds Succeeded by."
        case .merged: return "Ends each realm, adds Succeeded by to the new one and gives it a founding date."
        case .split: return "Ends the realm, adds Succeeded by to each part and gives each a founding date."
        case .conquered: return "Ends its Part of or Vassal of links on that day and starts the new one under the conqueror."
        case .renamed: return "Changes the name; the old name stays as an alias and as a dated fact."
        case .succeeded: return "Ends the realm and its ruler, adds Succeeded by, and founds the successor if it has no date."
        }
    }

    @ViewBuilder func chips(_ list: Binding<[String]>, multi: Bool, create: Bool = false) -> some View {
        WrapLayout {
            ForEach(list.wrappedValue, id: \.self) { id in
                HStack(spacing: 4) {
                    Text(w.entity(id)?.name ?? id)
                    Button { list.wrappedValue.removeAll { $0 == id } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                }.font(.callout).padding(.horizontal, 8).padding(.vertical, 3).background(LW.side, in: Capsule())
            }
            if multi || list.wrappedValue.isEmpty {
                EntryPicker(title: list.wrappedValue.isEmpty ? "Choose…" : "Add…", kinds: realmKinds, exclude: subjects + results + [by].compactMap { $0 }, createKind: create ? "state" : nil) { list.wrappedValue.append($0) }
            }
        }
    }

    func save() {
        var copy = model.world
        do {
            let before = copy.entities.count
            model.autoBackup(reason: "before \(change.title.lowercased())", minAge: 60)
            try History.record(change, subjects: subjects, results: results, by: by, asVassal: vassal, newName: newName, date: date,
                               name: name.isEmpty ? nil : name, note: note, source: source, in: &copy)
            model.world = copy; model.saveWorld()
            if copy.entities.count != before || change == .renamed { model.rebuild() } else { model.rebuild() }
            close()
        } catch { self.error = (error as? History.Refusal)?.description ?? error.localizedDescription }
    }
}

/// A plain event pinned to an object, so it shows in its chronicle and in the Timeline.
struct EventSheet: View {
    @EnvironmentObject var model: AppModel
    var subject: String?
    var close: () -> Void
    @State private var name = ""
    @State private var date = ""
    @State private var note = ""
    @State private var subjects: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Event").font(LW.serif(22, .bold))
            Form {
                TextField("Name", text: $name)
                TextField("Date", text: $date)
                TextField("Note", text: $note, axis: .vertical).lineLimit(1...3)
                LabeledContent("About") {
                    WrapLayout {
                        ForEach(subjects, id: \.self) { s in
                            Button { subjects.removeAll { $0 == s } } label: { Label(model.world.entity(s)?.name ?? s, systemImage: "xmark") }.buttonStyle(.borderless)
                        }
                        EntryPicker(title: "Add…", kinds: History.chronicleKinds, exclude: subjects) { subjects.append($0) }
                    }
                }
            }
            HStack {
                if !date.isEmpty && model.calendar.day(date) == nil { Text("not a date in this calendar").font(.caption).foregroundStyle(LW.danger) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Add Event") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || model.calendar.day(date) == nil)
            }
        }
        .padding(20).frame(width: 520)
        .onAppear { if let s = subject { subjects = [s] }; date = model.calendar.format(model.worldDay) }
    }

    func save() {
        var copy = model.world
        let id = copy.newID(for: name)
        var raw: [String: JSONValue] = ["id": .string("e-" + id), "name": .string(name.trimmingCharacters(in: .whitespaces)), "date": .string(date), "status": .string("canon")]
        if !note.isEmpty { raw["note"] = .string(note) }
        if !subjects.isEmpty { raw["subjects"] = .array(subjects.map { .string($0) }) }
        copy.events.append(Record(raw))
        model.world = copy; model.saveWorld(); model.rebuild()
        close()
    }
}
