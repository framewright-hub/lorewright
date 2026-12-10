import SwiftUI
import AppKit
import LorewrightCore

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            LW.canvas.ignoresSafeArea()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    AppIcon().frame(width: 84, height: 84).padding(.bottom, 6)
                    Text("Lorewright").font(LW.serif(34, .bold)).foregroundStyle(LW.text)
                    Text("Write your book inside the world it happens in.").foregroundStyle(LW.text2).padding(.bottom, 14)
                    action("Start a New World", "An empty world with a calendar of your choice", "square.and.pencil") { model.showNewWorld = true }
                    action("Open the Sample World", "\(AppModel.sampleName): three books, a thousand years of history, a Guardian report", "books.vertical") { model.openSample() }
                    action("Open a World…", "A Lorewright world folder on this Mac", "folder") { model.openPanel() }
                }
                .padding(36).frame(width: 440, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    Text("RECENT WORLDS").font(.system(size: 11, weight: .semibold)).foregroundStyle(LW.text3)
                    if Recents.urls.isEmpty {
                        Spacer()
                        Text("No worlds yet.").foregroundStyle(LW.text2).frame(maxWidth: .infinity)
                        Text("Worlds you open appear here.").font(.caption).foregroundStyle(LW.text3).frame(maxWidth: .infinity)
                        Spacer()
                    } else {
                        ForEach(Recents.urls, id: \.self) { u in
                            Button { model.open(u) } label: {
                                HStack {
                                    Image(systemName: "globe.europe.africa").foregroundStyle(LW.accent)
                                    VStack(alignment: .leading) {
                                        Text(u.deletingPathExtension().lastPathComponent).foregroundStyle(LW.text)
                                        Text(u.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.caption).foregroundStyle(LW.text3)
                                    }
                                    Spacer()
                                }.padding(8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .contextMenu { Button("Move to Trash…", role: .destructive) { model.trashWorld(u, name: u.deletingPathExtension().lastPathComponent) } }
                        }
                        Spacer()
                    }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.fill").foregroundStyle(LW.accent)
                        Text("Everything you write stays on this Mac. Lorewright connects to nothing unless you turn it on.").font(.callout).foregroundStyle(LW.text2)
                    }.padding(12).background(LW.accentBg.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(28).frame(width: 340).frame(maxHeight: .infinity)
                .background(LW.side.opacity(0.7))
            }
            .frame(height: 440)
            .background(LW.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 24, y: 8)
        }
    }

    func action(_ title: String, _ sub: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 30, height: 30).foregroundStyle(LW.onHero)
                    .background(LW.hero, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LW.text)
                    Text(sub).font(.system(size: 11)).foregroundStyle(LW.text2)
                }
                Spacer()
            }.padding(8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct AppIcon: View {
    var body: some View {
        if let img = NSApp.applicationIconImage, Bundle.main.bundlePath.hasSuffix(".app") {
            Image(nsImage: img).resizable().interpolation(.high)
        } else {
            RoundedRectangle(cornerRadius: 18).fill(LW.hero)
                .overlay(Image(systemName: "book.pages").font(.system(size: 34)).foregroundStyle(LW.lamp))
        }
    }
}

struct NewWorldSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var name = "The Hollow Crown"
    @State private var calendarKind = 0
    @State private var monthsText = "Thaw, Sowing, Rains, Bloom, Highsun, Embers, Harvest, Mists, Falling, Frost, Midwinter, Deepdark"
    @State private var daysPerMonth = 30
    @State private var era = "AR"
    @State private var weekText = ""
    @State private var startYear = 600

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New World").font(LW.serif(22, .bold))
            Text("A world folder is created in Documents › Lorewright. You can change the calendar later in World setup › Time & Calendar.")
                .font(.callout).foregroundStyle(LW.text2)
            Form {
                TextField("Name", text: $name)
                Picker("Calendar", selection: $calendarKind) {
                    Text("Simple fantasy (12 months of 30 days)").tag(0)
                    Text("Real (as on Earth, with leap years)").tag(1)
                    Text("Lunar (new moon to new moon)").tag(3)
                    Text("Nordic (Old Norse months)").tag(4)
                    Text("My own months").tag(2)
                }
                if calendarKind == 2 {
                    TextField("Months, in order", text: $monthsText, axis: .vertical).lineLimit(2...4)
                    Stepper("Days in a month: \(daysPerMonth)", value: $daysPerMonth, in: 5...60)
                    TextField("Days of the week (optional)", text: $weekText, prompt: Text("Moonday, Tidesday, Fireday"))
                }
                TextField("Era (after the year)", text: $era)
                TextField("Story starts in year", value: $startYear, format: .number.grouping(.never))
            }
            Text(calendarKind == 2 ? "A month can have its own length: write \"Frost 31\". Dates may also be approximate, such as \"about 540\" or \"winter 571\"." : "Dates may also be approximate, such as \"about 540\" or \"winter 571\".")
                .font(.caption).foregroundStyle(LW.text3)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create World") {
                    model.createWorld(name: name, calendar: calendar, startYear: startYear)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 520)
    }

    var calendar: WorldCalendar {
        switch calendarKind {
        case 1: return WorldCalendar.preset(.real, era: era)
        case 3: return WorldCalendar.preset(.lunar, era: era)
        case 4: return WorldCalendar.preset(.nordic, era: era)
        case 2:
            // "Frost 31" gives a month its own length; a bare name uses the stepper's value.
            var names: [String] = [], lengths: [Int] = []
            for item in monthsText.split(separator: ",") {
                let w = item.split(separator: " ").map(String.init)
                guard let first = w.first else { continue }
                if w.count == 2, let n = Int(w[1]), (1...400).contains(n) { names.append(first); lengths.append(n) }
                else if w.count == 1 { names.append(first); lengths.append(daysPerMonth) }
            }
            let week = weekText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains(" ") }
            return names.isEmpty ? WorldCalendar(name: "Calendar of \(name)", era: era, months: WorldCalendar.standard.months, daysPerMonth: daysPerMonth, weekdays: week)
                : WorldCalendar(name: "Calendar of \(name)", era: era, months: names, monthLengths: lengths, weekdays: week)
        default: return WorldCalendar(name: "Reckoning", era: era, months: ["Thaw", "Sowing", "Rains", "Bloom", "Highsun", "Embers", "Harvest", "Mists", "Falling", "Frost", "Midwinter", "Deepdark"], daysPerMonth: 30)
        }
    }
}

struct NewEntrySheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var kind = "person"
    @State private var status = "canon"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Codex Entry").font(LW.serif(22, .bold))
            Form {
                TextField("Name", text: $model.newEntryName)
                Picker("Kind", selection: $kind) {
                    ForEach(["person", "place", "family", "group", "item", "concept", "note"], id: \.self) { Text($0.kindTitle).tag($0) }
                }
                Picker("Status", selection: $status) {
                    Text("Canon").tag("canon"); Text("Draft").tag("draft"); Text("To Decide").tag("decide")
                }.pickerStyle(.segmented)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Entry") {
                    let n = model.newEntryName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    let id = model.addEntry(name: n, kind: kind, status: status, source: "Added by hand")
                    model.show(entity: id)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440)
    }
}
