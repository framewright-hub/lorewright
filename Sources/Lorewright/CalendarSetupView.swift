import SwiftUI
import LorewrightCore

// World setup › Time & Calendar (0.14). The author edits a copy of the calendar; nothing changes until Apply,
// which makes a backup, converts every date of the world and the manuscript and shows what it could not read.

struct CalendarSetupView: View {
    @EnvironmentObject var model: AppModel
    @State private var draft: WorldCalendar = .standard
    @State private var loaded = false
    @State private var mode: CalendarChange.Mode = .days
    @State private var showPreview = false
    @State private var confirm = false
    @State private var eraAbbrEdited = false
    @State private var beforeAbbrEdited = false
    @State private var firstText = ""
    @State private var lastText = ""
    @State private var done: String?

    var current: WorldCalendar { model.calendar }
    var changed: Bool { draft != current }
    /// Months, lengths or leap years differ: dates move, not only their names.
    var structural: Bool { draft.monthLengths != current.monthLengths || draft.leap != current.leap }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                typeCard
                HStack(alignment: .top, spacing: 14) {
                    monthsCard.frame(maxWidth: .infinity)
                    VStack(spacing: 14) { erasCard; previewCard }.frame(maxWidth: .infinity)
                }
                applyCard
            }
            .padding(20).frame(maxWidth: 1100, alignment: .leading)
        }
        .onAppear {
            if !loaded { reset() }
            // screenshot hooks: --calendar-kind nordic, --calendar-eras "After the Drowning|Before the Drowning"
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--calendar-kind"), i + 1 < args.count, let k = WorldCalendar.Kind(rawValue: args[i + 1]) { choose(k) }
            if let i = args.firstIndex(of: "--calendar-eras"), i + 1 < args.count {
                let p = args[i + 1].split(separator: "|").map(String.init)
                draft.eraName = p[0]; draft.era = WorldCalendar.initials(p[0])
                if p.count > 1 { draft.beforeEraName = p[1]; draft.beforeEra = WorldCalendar.initials(p[1]) }
            }
            if args.contains("--calendar-apply") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { apply() } }
        }
        .onChange(of: model.world.raw["calendar"]) { _, _ in reset() }
        .sheet(isPresented: $showPreview) { CalendarPreviewSheet(items: plan(), mode: mode) }
        .alert("Apply the new calendar?", isPresented: $confirm) {
            Button("Back Up and Apply") { apply() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let items = plan()
            Text("\(items.filter(\.changed).count) dates will be rewritten" + (items.contains { $0.new == nil } ? ", \(items.filter { $0.new == nil }.count) cannot be read and stay as they are" : "") + ". A backup is made first, so Settings › Backups can bring the old calendar back.")
        }
    }

    // MARK: cards

    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Time & Calendar").font(LW.serif(26, .bold))
            Text("The calendar every date of this world is written in: months, the week, leap years, the names of the eras and the years the world spans.")
                .font(.callout).foregroundStyle(LW.text2)
        }
    }

    var typeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Calendar type").font(.headline)
                    Spacer()
                    Picker("", selection: Binding(get: { draft.kind }, set: { choose($0) })) {
                        ForEach(WorldCalendar.Kind.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 360)
                }
                Text(describe(draft.kind)).font(.callout).foregroundStyle(LW.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var monthsCard: some View {
        let custom = draft.kind == .custom
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Months and week").font(.headline)
                field("Name") { TextField("", text: $draft.name).textFieldStyle(.roundedBorder) }
                field("Days in a year") {
                    Text(draft.leap.map { "\(draft.daysPerYear), \(draft.daysPerYear + $0.days) in leap years" } ?? "\(draft.daysPerYear)").font(.callout)
                }
                field("Hours in a day") {
                    Stepper("\(draft.hoursPerDay)", value: $draft.hoursPerDay, in: 1...100).fixedSize()
                }
                field("Leap years") { leapEditor(custom) }
                Divider()
                VStack(spacing: 0) {
                    HStack { Text("Month").font(.caption.weight(.semibold)); Spacer(); Text("Days").font(.caption.weight(.semibold)).frame(width: 120, alignment: .leading) }
                        .foregroundStyle(LW.text3).padding(.bottom, 4)
                    ForEach(draft.months.indices, id: \.self) { i in monthRow(i, custom) }
                }
                if custom {
                    HStack {
                        Button("Add Month") { draft.months.append("Month \(draft.months.count + 1)"); draft.monthLengths.append(30) }
                        Text("The year is as long as its months.").font(.caption).foregroundStyle(LW.text3)
                    }.controlSize(.small)
                }
                Divider()
                Text("Week").font(.caption.weight(.semibold)).foregroundStyle(LW.text3)
                WrapLayout {
                    ForEach(draft.weekdays.indices, id: \.self) { i in
                        if custom {
                            HStack(spacing: 2) {
                                TextField("", text: Binding(get: { i < draft.weekdays.count ? draft.weekdays[i] : "" }, set: { if i < draft.weekdays.count { draft.weekdays[i] = $0.replacingOccurrences(of: " ", with: "") } }))
                                    .textFieldStyle(.roundedBorder).frame(width: 96)
                                Button { draft.weekdays.remove(at: i) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                            }
                        } else {
                            Text(draft.weekdays[i]).font(.callout).padding(.horizontal, 8).padding(.vertical, 2)
                                .background(LW.side, in: Capsule()).help(draft.meanings[draft.weekdays[i]] ?? "")
                        }
                    }
                    if custom { Button("Add Day") { draft.weekdays.append("Day\(draft.weekdays.count + 1)") }.controlSize(.small) }
                }
                if draft.weekdays.isEmpty { Text("No week: dates have no weekday.").font(.caption).foregroundStyle(LW.text3) }
                if !custom {
                    Button("Change Months and Week…") { draft.kind = .custom }.controlSize(.small)
                        .help("Turns this calendar into a Custom one with the same months, which you can then rename and resize")
                }
            }
        }
    }

    func monthRow(_ i: Int, _ custom: Bool) -> some View {
        let leapHere = draft.leap?.month == i
        return HStack(spacing: 6) {
            if custom {
                TextField("", text: Binding(get: { i < draft.months.count ? draft.months[i] : "" }, set: { if i < draft.months.count { draft.months[i] = $0 } }))
                    .textFieldStyle(.roundedBorder)
                Stepper(value: Binding(get: { i < draft.monthLengths.count ? draft.monthLengths[i] : 0 }, set: { if i < draft.monthLengths.count { draft.monthLengths[i] = $0 } }), in: 0...400) {
                    Text(i < draft.monthLengths.count ? "\(draft.monthLengths[i])" : "").monospacedDigit().frame(width: 34, alignment: .trailing)
                }.frame(width: 90)
                Button { removeMonth(i) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(LW.text3)
                    .disabled(draft.months.count <= 1).help("Remove this month")
            } else {
                Text(draft.months[i]).help(draft.meanings[draft.months[i]] ?? "")
                if let m = draft.meanings[draft.months[i]] { Text(m).font(.caption).foregroundStyle(LW.text3).lineLimit(1) }
                Spacer()
                Text(draft.monthLengths[i] == 0 ? "\(draft.leap?.days ?? 0), leap years only" : leapHere ? "\(draft.monthLengths[i]) / \(draft.monthLengths[i] + (draft.leap?.days ?? 0))" : "\(draft.monthLengths[i])")
                    .monospacedDigit().frame(width: 120, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder func leapEditor(_ custom: Bool) -> some View {
        if !custom {
            Text(draft.leap?.summary(months: draft.months) ?? "None").font(.callout)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Leap years", isOn: Binding(get: { draft.leap != nil }, set: { on in
                    draft.leap = on ? LeapRule(every: 4, month: max(0, draft.months.count - 1), days: 1) : nil
                })).controlSize(.small)
                if let l = draft.leap {
                    if l.cycle > 0 {
                        Text(l.summary(months: draft.months)).font(.caption)
                    } else {
                        HStack {
                            Stepper("Every \(l.every) years", value: Binding(get: { l.every }, set: { draft.leap?.every = max(1, $0) }), in: 1...100).fixedSize()
                            Stepper("+\(l.days) days", value: Binding(get: { l.days }, set: { draft.leap?.days = max(1, $0) }), in: 1...60).fixedSize()
                        }.controlSize(.small)
                        Picker("to", selection: Binding(get: { min(l.month, draft.months.count - 1) }, set: { draft.leap?.month = $0 })) {
                            ForEach(draft.months.indices, id: \.self) { Text(draft.months[$0]).tag($0) }
                        }.fixedSize().controlSize(.small)
                    }
                }
            }
        }
    }

    var erasCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Eras and range").font(.headline)
                Text("Instead of AD and BC. The short form is made from the first letters and can be changed. There is no year 0.")
                    .font(.caption).foregroundStyle(LW.text3).fixedSize(horizontal: false, vertical: true)
                field("From year 1") {
                    HStack {
                        TextField("", text: Binding(get: { draft.eraName }, set: { draft.eraName = $0; if !eraAbbrEdited { draft.era = WorldCalendar.initials($0) } }), prompt: Text("After the Drowning"))
                        TextField("", text: Binding(get: { draft.era }, set: { draft.era = $0.replacingOccurrences(of: " ", with: ""); eraAbbrEdited = true }), prompt: Text("AD")).frame(width: 64)
                    }.textFieldStyle(.roundedBorder)
                }
                field("Before year 1") {
                    HStack {
                        TextField("", text: Binding(get: { draft.beforeEraName }, set: { draft.beforeEraName = $0; if !beforeAbbrEdited { draft.beforeEra = WorldCalendar.initials($0) } }), prompt: Text("Before the Drowning (optional)"))
                        TextField("", text: Binding(get: { draft.beforeEra }, set: { draft.beforeEra = $0.replacingOccurrences(of: " ", with: ""); beforeAbbrEdited = true }), prompt: Text("BD")).frame(width: 64)
                    }.textFieldStyle(.roundedBorder)
                }
                if !draft.beforeEra.isEmpty && draft.beforeEra.caseInsensitiveCompare(draft.era) == .orderedSame {
                    Text("The two short forms must differ.").font(.caption).foregroundStyle(LW.danger)
                }
                field("Earliest year") { yearField($firstText, placeholder: draft.beforeEra.isEmpty ? "e.g. 400" : "e.g. 1200 \(draft.beforeEra)") }
                field("Latest year") { yearField($lastText, placeholder: "e.g. 700") }
                if let e = rangeError { Text(e).font(.caption).foregroundStyle(LW.danger) }
                Text("Guardian reports canon dates outside the range; the world date and the Timeline stay inside it.").font(.caption).foregroundStyle(LW.text3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var previewCard: some View {
        let probe = previewDays
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("How dates will look").font(.headline)
                ForEach(probe, id: \.0) { label, day in
                    HStack(alignment: .firstTextBaseline) {
                        Text(label).font(.caption).foregroundStyle(LW.text3).frame(width: 96, alignment: .leading)
                        Text(written(day)).font(.system(.callout, design: .monospaced))
                    }
                }
                let d0 = probe.first?.1 ?? 0, y0 = draft.year(d0), m0 = draft.monthAndDay(ofYearDay: d0 - draft.yearStart(y0), year: y0).month
                Text("Type a date as \(draft.format(d0)), a month as \(draft.months[m0]) \(draft.yearText(y0)) or a year alone. \(draft.beforeEra.isEmpty ? "" : "\"-120\" means 120 \(draft.beforeEra). ")A time may follow: \(draft.format(d0)), 14:00.")
                    .font(.caption).foregroundStyle(LW.text3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var applyCard: some View {
        let items = changed ? plan() : []
        let unread = items.filter { $0.new == nil }
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                if !changed {
                    Text(done ?? "This is the world's calendar. Change anything above to see what happens to its dates.").font(.callout).foregroundStyle(LW.text2)
                } else {
                    Text("Changing the calendar").font(.headline)
                    if structural {
                        Picker("", selection: $mode) {
                            ForEach(CalendarChange.Mode.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 380)
                        Text(mode == .days
                             ? "Every date stays the same day, counted from the start of the reckoning. With longer or shorter years, year numbers change: 14 Thaw 612 may become 3 September 603."
                             : "Every date keeps its year and moves to the same point of that year. Ages and the days between events change a little.")
                            .font(.caption).foregroundStyle(LW.text3).fixedSize(horizontal: false, vertical: true)
                    }
                    let sample = items.filter(\.changed).prefix(3)
                    ForEach(Array(sample)) { it in
                        HStack { Text(it.label).font(.caption).foregroundStyle(LW.text3).frame(width: 200, alignment: .leading).lineLimit(1); Text(it.old); Image(systemName: "arrow.right").foregroundStyle(LW.text3); Text(it.new ?? "") }.font(.callout)
                    }
                    if !unread.isEmpty {
                        Label("\(unread.count) date\(unread.count == 1 ? "" : "s") cannot be read in the current calendar and will stay as written. They are listed in the preview.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(LW.danger)
                    }
                    Text("Dates written inside the prose of scenes are not changed.").font(.caption).foregroundStyle(LW.text3)
                    HStack {
                        Button("Preview \(items.filter(\.changed).count) Dates…") { showPreview = true }
                        Button("Apply Calendar") { confirm = true }.buttonStyle(.borderedProminent).disabled(!valid)
                        Button("Discard Changes") { reset() }
                    }
                }
            }
        }
    }

    // MARK: helpers

    func field<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(LW.text3).frame(width: 104, alignment: .leading)
            c()
        }
    }

    func yearField(_ text: Binding<String>, placeholder: String) -> some View {
        TextField("", text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = $0; readRange() }), prompt: Text(placeholder))
            .textFieldStyle(.roundedBorder).frame(maxWidth: 160)
    }

    func readYear(_ s: String) -> Int?? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .some(nil) }
        var w = t.split(separator: " ").map(String.init)
        var before = false
        if w.count == 2, !draft.beforeEra.isEmpty, w[1].caseInsensitiveCompare(draft.beforeEra) == .orderedSame { before = true; w.removeLast() }
        else if w.count == 2, w[1].caseInsensitiveCompare(draft.era) == .orderedSame { w.removeLast() }
        guard w.count == 1, let y = draft.insideYear(w[0], before: before) else { return nil }
        return .some(y)
    }

    func readRange() {
        if case .some(let f) = readYear(firstText) { draft.firstYear = f }
        if case .some(let l) = readYear(lastText) { draft.lastYear = l }
    }

    var rangeError: String? {
        if readYear(firstText) == nil { return "Write the earliest year as a number\(draft.beforeEra.isEmpty ? "" : ", or with \(draft.beforeEra)")." }
        if readYear(lastText) == nil { return "Write the latest year as a number." }
        if let a = draft.firstYear, let b = draft.lastYear, a > b { return "The earliest year is after the latest." }
        return nil
    }

    var valid: Bool {
        rangeError == nil && !draft.months.isEmpty && draft.daysPerYear > 0 && !draft.months.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            && Set(draft.months).count == draft.months.count
            && !(draft.beforeEra.isEmpty == false && draft.beforeEra.caseInsensitiveCompare(draft.era) == .orderedSame)
    }

    var previewDays: [(String, Int)] {
        let r = model.dateRange
        var out = [("World date", model.worldDay), ("Earliest", r.lowerBound), ("Latest", r.upperBound)]
        if !draft.beforeEra.isEmpty { out.append(("Before year 1", draft.yearStart(-119) + 2)) }
        // the days themselves change when the year changes length; show them as they would be converted
        if structural && mode == .keepYears {
            out = out.map { l, d in
                let y = current.year(d), f = Double(d - current.yearStart(y)) / Double(current.yearLength(y))
                return (l, draft.yearStart(y) + min(Int(f * Double(draft.yearLength(y))), draft.yearLength(y) - 1))
            }
        }
        return out
    }

    func written(_ day: Int) -> String {
        [draft.weekday(day).map { $0 + "," }, draft.format(day, era: true), draft.moonPhase(day).map { "· \($0)" }].compactMap { $0 }.joined(separator: " ")
    }

    func describe(_ k: WorldCalendar.Kind) -> String {
        switch k {
        case .real: return "As on Earth: twelve months, 365 days, a leap day in February every 4 years except in years divisible by 100 unless also by 400, a 7-day week, 24 hours."
        case .lunar: return "Months run from new moon to new moon, 29 and 30 days by turns: 354 days. A thirteenth month in 7 years of every 19 keeps the seasons in place. Each date shows the moon."
        case .nordic: return "The old Icelandic reckoning: twelve months of 30 days and four extra nights in summer (364 days, exactly 52 weeks); every few years a summer eke week. Names in Old Norse; hover over one for its meaning."
        case .custom: return "Your own months and their lengths, your own week, hours in a day and an optional leap rule. The year is as long as its months."
        }
    }

    func choose(_ k: WorldCalendar.Kind) {
        guard k != draft.kind else { return }
        draft = k == .custom ? { var c = current; c.kind = .custom; c.eraName = draft.eraName; c.era = draft.era; c.beforeEra = draft.beforeEra; c.beforeEraName = draft.beforeEraName; c.firstYear = draft.firstYear; c.lastYear = draft.lastYear; return c }()
            : WorldCalendar.preset(k, from: draft)
        if k == current.kind { draft = { var c = current; c.eraName = draft.eraName; c.era = draft.era; c.beforeEra = draft.beforeEra; c.beforeEraName = draft.beforeEraName; c.firstYear = draft.firstYear; c.lastYear = draft.lastYear; return c }() }
    }

    func removeMonth(_ i: Int) {
        guard draft.months.count > 1, i < draft.months.count else { return }
        draft.months.remove(at: i); draft.monthLengths.remove(at: i)
        if let l = draft.leap { if l.month == i { draft.leap = nil } else if l.month > i { draft.leap?.month -= 1 } }
    }

    func reset() {
        draft = current; loaded = true
        eraAbbrEdited = !current.eraName.isEmpty && current.era != WorldCalendar.initials(current.eraName)
        beforeAbbrEdited = !current.beforeEraName.isEmpty && current.beforeEra != WorldCalendar.initials(current.beforeEraName)
        firstText = current.firstYear.map { current.yearText($0) } ?? ""
        lastText = current.lastYear.map { current.yearText($0) } ?? ""
    }

    func plan() -> [CalendarChange.Item] {
        CalendarChange.plan(world: model.world, scenes: model.scenes, to: draft, mode: structural ? mode : .days)
    }

    func apply() {
        let n = model.applyCalendar(draft, mode: structural ? mode : .days)
        done = "Applied: \(n.changed) dates rewritten\(n.unread > 0 ? ", \(n.unread) left as written" : ""). The previous calendar is in the backup made just before."
        reset()
    }
}

/// Every date before and after, the unreadable ones first.
struct CalendarPreviewSheet: View {
    @Environment(\.dismiss) var dismiss
    let items: [CalendarChange.Item]
    let mode: CalendarChange.Mode

    var body: some View {
        let sorted = items.filter { $0.new == nil } + items.filter { $0.new != nil && $0.changed } + items.filter { $0.new != nil && !$0.changed }
        VStack(alignment: .leading, spacing: 10) {
            Text("Dates before and after").font(LW.serif(20, .bold))
            Text("\(items.filter(\.changed).count) of \(items.count) dates change. \(mode.title).").font(.callout).foregroundStyle(LW.text2)
            Table(sorted) {
                TableColumn("Where") { Text($0.label).lineLimit(1) }
                TableColumn("Field") { Text($0.key) }.width(60)
                TableColumn("Now") { Text($0.old) }
                TableColumn("After") { it in
                    if let n = it.new { Text(n).foregroundStyle(it.changed ? LW.text : LW.text3) }
                    else { Text("cannot be read, stays").foregroundStyle(LW.danger) }
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 760, height: 560)
    }
}
