import Foundation

/// Which years are leap years and where their extra days go (0.14). Either "every N years, except every M, unless
/// every K" (the Gregorian rule is 4, 100, 400) or a fixed list of positions in a cycle (7 of 19 years for a lunar
/// calendar). A month of length 0 that receives the days exists only in leap years (an intercalary month).
public struct LeapRule: Equatable, Sendable {
    public var every: Int = 0
    public var except: Int = 0
    public var unless: Int = 0
    public var cycle: Int = 0
    public var years: [Int] = []
    public var month: Int
    public var days: Int

    public init(every: Int, except: Int = 0, unless: Int = 0, month: Int, days: Int) {
        self.every = every; self.except = except; self.unless = unless; self.month = month; self.days = days
    }

    public init(cycle: Int, years: [Int], month: Int, days: Int) {
        self.cycle = cycle; self.years = years.filter { $0 >= 0 && $0 < cycle }.sorted(); self.month = month; self.days = days
    }

    static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

    /// Leap years in [0, y) (negative for years before 0), so that year starts stay simple sums.
    public func count(before y: Int) -> Int {
        if cycle > 0 {
            let whole = LeapRule.floorDiv(y, cycle), rest = y - whole * cycle
            return whole * years.count + years.filter { $0 < rest }.count
        }
        guard every > 0 else { return 0 }
        func multiples(_ n: Int) -> Int { n > 0 ? LeapRule.floorDiv(y + n - 1, n) : 0 }
        return multiples(every) - multiples(except) + multiples(unless)
    }

    public func isLeap(_ y: Int) -> Bool { count(before: y + 1) > count(before: y) }

    /// Years per leap year on average, for estimates.
    var share: Double {
        if cycle > 0 { return Double(years.count) / Double(cycle) }
        guard every > 0 else { return 0 }
        return 1 / Double(every) - (except > 0 ? 1 / Double(except) : 0) + (unless > 0 ? 1 / Double(unless) : 0)
    }

    public func summary(months: [String]) -> String {
        let where_ = month < months.count ? months[month] : "the last month"
        let what = "+\(days) day\(days == 1 ? "" : "s") to \(where_)"
        if cycle > 0 { return "\(years.count) of every \(cycle) years, \(what)" }
        var s = "Every \(every) years"
        if except > 0 { s += ", not every \(except)" + (unless > 0 ? " unless every \(unless)" : "") }
        return s + ", \(what)"
    }
}

/// One calendar per world (MVP B7, 0.14). Dates are absolute day numbers; text form is "D Month YYYY".
/// Months may differ in length and leap years may add days or a whole month. Years are counted in two eras:
/// from year 1 on (`era`, e.g. "AR") and, when `beforeEra` is set, before year 1 ("3 Thaw 120 BD", or "3 Thaw -120"),
/// with no year 0, as with AD and BC. Inside, year 0 is the first year before year 1.
/// Approximate dates ("about 540", "winter 571", "late 612") are read too: `day` gives a representative day and
/// `range` the days the text can mean. A time of day may follow a date ("3 Thaw 612, 14:00") and is ignored here.
public struct WorldCalendar: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case real, lunar, nordic, custom
        public var id: String { rawValue }
        public var title: String {
            switch self { case .real: return "Real"; case .lunar: return "Lunar"; case .nordic: return "Nordic"; case .custom: return "Custom" }
        }
    }

    public var name: String
    /// Abbreviation of the era from year 1 on ("AR"). Older worlds have only this.
    public var era: String
    public var months: [String]
    public var monthLengths: [Int] { didSet { cache() } }
    public var weekdays: [String]
    public var kind: Kind = .custom
    public var eraName = ""
    public var beforeEra = ""
    public var beforeEraName = ""
    public var hoursPerDay = 24
    public var leap: LeapRule? { didSet { cache() } }
    /// The weekday of day 0 (so that the real calendar has real weekdays).
    public var weekOffset = 0
    /// Earliest and latest year the world uses (inside numbering, see above); nil means open.
    public var firstYear: Int?
    public var lastYear: Int?
    /// Translations shown as tooltips (Old Norse month and day names).
    public var meanings: [String: String] = [:]

    /// The usual month length (the first month's); kept for older code and texts.
    public var daysPerMonth: Int { monthLengths.first(where: { $0 > 0 }) ?? 30 }
    /// Days in a common (not leap) year; kept with the average so that `year` stays cheap (it runs millions of times).
    public private(set) var daysPerYear = 360
    public private(set) var averageYear: Double = 360
    mutating func cache() {
        daysPerYear = max(1, monthLengths.reduce(0, +))
        averageYear = Double(daysPerYear) + (leap.map { $0.share * Double($0.days) } ?? 0)
    }
    public var sameLengthMonths: Bool { Set(monthLengths).count <= 1 && leap == nil }

    public init(name: String, era: String, months: [String], daysPerMonth: Int, weekdays: [String] = []) {
        self.init(name: name, era: era, months: months, monthLengths: Array(repeating: daysPerMonth, count: months.count), weekdays: weekdays)
    }

    public init(name: String, era: String, months: [String], monthLengths: [Int], weekdays: [String] = []) {
        self.name = name; self.era = era; self.months = months; self.weekdays = weekdays
        self.monthLengths = months.indices.map { $0 < monthLengths.count ? max(0, monthLengths[$0]) : (monthLengths.last ?? 30) }
        if self.monthLengths.allSatisfy({ $0 == 0 }), !self.monthLengths.isEmpty { self.monthLengths[0] = 1 }
        cache()
    }

    public static let standard = WorldCalendar(name: "Calendar", era: "",
        months: ["Month 1", "Month 2", "Month 3", "Month 4", "Month 5", "Month 6",
                 "Month 7", "Month 8", "Month 9", "Month 10", "Month 11", "Month 12"], daysPerMonth: 30)

    // MARK: presets

    public static func preset(_ kind: Kind, era: String = "", from old: WorldCalendar? = nil) -> WorldCalendar {
        var c: WorldCalendar
        switch kind {
        case .real:
            c = WorldCalendar(name: "Real calendar", era: era,
                months: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"],
                monthLengths: [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31],
                weekdays: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"])
            c.leap = LeapRule(every: 4, except: 100, unless: 400, month: 1, days: 1)
            // 1 January 2000 was a Saturday.
            c.weekOffset = ((5 - c.yearStart(2000)) % 7 + 7) % 7
        case .lunar:
            let ord = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth", "Eleventh", "Twelfth"]
            c = WorldCalendar(name: "Lunar calendar", era: era, months: ord.map { "\($0) Moon" } + ["Leap Moon"],
                monthLengths: (0..<12).map { $0 % 2 == 0 ? 30 : 29 } + [0],
                weekdays: ["Moonday", "Tideday", "Mistday", "Hearthday", "Starday", "Restday", "Sunday"])
            // The Metonic cycle: 7 leap years in 19 keep the seasons in place.
            c.leap = LeapRule(cycle: 19, years: [2, 5, 7, 10, 13, 15, 18], month: 12, days: 30)
        case .nordic:
            c = WorldCalendar(name: "Old Norse reckoning", era: era,
                months: ["Gormánuður", "Ýlir", "Mörsugur", "Þorri", "Góa", "Einmánuður", "Harpa", "Skerpla", "Sólmánuður", "Aukanætur", "Heyannir", "Tvímánuður", "Haustmánuður"],
                monthLengths: [30, 30, 30, 30, 30, 30, 30, 30, 30, 4, 30, 30, 30],
                weekdays: ["Sunnudagr", "Mánadagr", "Týsdagr", "Óðinsdagr", "Þórsdagr", "Frjádagr", "Laugardagr"])
            // Sumarauki, the summer eke: a week added to the extra nights in 5 years of every 28.
            c.leap = LeapRule(cycle: 28, years: [4, 10, 15, 21, 26], month: 9, days: 7)
            c.meanings = ["Gormánuður": "Slaughter month (mid October to mid November)", "Ýlir": "Yule month", "Mörsugur": "Fat-sucking month, midwinter",
                          "Þorri": "The frozen month (late January)", "Góa": "Late winter month", "Einmánuður": "Single month, the last of winter",
                          "Harpa": "First month of summer", "Skerpla": "Second month of summer", "Sólmánuður": "Sun month, midsummer",
                          "Aukanætur": "Extra nights: four days, seven more in a summer eke year", "Heyannir": "Haymaking", "Tvímánuður": "Two month, late summer",
                          "Haustmánuður": "Autumn month",
                          "Sunnudagr": "Sunday", "Mánadagr": "Monday, the moon's day", "Týsdagr": "Tuesday, Týr's day", "Óðinsdagr": "Wednesday, Odin's day",
                          "Þórsdagr": "Thursday, Thor's day", "Frjádagr": "Friday, Frigg's day", "Laugardagr": "Saturday, washing day"]
        case .custom:
            c = old ?? .standard
        }
        c.kind = kind
        if let old {
            c.era = old.era; c.eraName = old.eraName; c.beforeEra = old.beforeEra; c.beforeEraName = old.beforeEraName
            c.firstYear = old.firstYear; c.lastYear = old.lastYear
            if kind != .custom { c.hoursPerDay = 24 }
        }
        return c
    }

    // MARK: eras

    /// "After the Drowning" -> "AD": first letters of the words that carry meaning, with a leading
    /// before/after word kept so that the two eras differ.
    public static func initials(_ name: String) -> String {
        let stop: Set<String> = ["the", "of", "a", "an", "and", "before", "after", "from", "since", "in", "to"]
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        let lead = words.first.map { stop.contains($0.lowercased()) ? String($0.prefix(1)) : "" } ?? ""
        let rest = words.filter { !stop.contains($0.lowercased()) }.compactMap { $0.first.map(String.init) }.joined()
        return String((lead + rest).uppercased().prefix(4))
    }

    /// The year as written: 612, or "120 BD" before year 1.
    public func yearText(_ y: Int, era withEra: Bool = false) -> String {
        if !beforeEra.isEmpty && y <= 0 { return "\(1 - y) \(beforeEra)" }
        return "\(y)" + (withEra && !era.isEmpty ? " \(era)" : "")
    }

    /// A year number as typed, in inside numbering.
    public func insideYear(_ s: String, before: Bool) -> Int? {
        guard let n = Int(s) else { return nil }
        if before { return 1 - n }
        if n < 0 && !beforeEra.isEmpty { return n + 1 }
        return n
    }

    // MARK: years and months

    public func isLeap(_ y: Int) -> Bool { leap?.isLeap(y) ?? false }

    public func yearStart(_ y: Int) -> Int { y * daysPerYear + (leap.map { $0.count(before: y) * $0.days } ?? 0) }

    public func yearLength(_ y: Int) -> Int { daysPerYear + (isLeap(y) ? leap!.days : 0) }

    public func monthLengths(inYear y: Int) -> [Int] {
        guard let l = leap, isLeap(y), l.month < monthLengths.count else { return monthLengths }
        var m = monthLengths; m[l.month] += l.days; return m
    }

    public func monthLength(_ m: Int, year y: Int) -> Int { monthLengths(inYear: y)[m] }

    /// Day of the year on which month `m` starts (in a common year unless a year is given).
    public func monthStart(_ m: Int, year y: Int? = nil) -> Int {
        let l = y.map { monthLengths(inYear: $0) } ?? monthLengths
        return l.prefix(max(0, min(m, l.count))).reduce(0, +)
    }

    /// Month index and day of month (1-based) for a day of the year.
    public func monthAndDay(ofYearDay t: Int, year y: Int? = nil) -> (month: Int, day: Int) {
        let lengths = y.map { monthLengths(inYear: $0) } ?? monthLengths
        var rest = t
        for (i, len) in lengths.enumerated() {
            if rest < len { return (i, rest + 1) }
            rest -= len
        }
        let last = lengths.lastIndex(where: { $0 > 0 }) ?? 0
        return (last, max(lengths[last], 1))
    }

    public func year(_ day: Int) -> Int {
        var y = Int((Double(day) / averageYear).rounded(.down))
        while yearStart(y) > day { y -= 1 }
        while yearStart(y + 1) <= day { y += 1 }
        return y
    }

    /// Day of the year (0-based).
    public func dayOfYear(_ day: Int) -> Int { day - yearStart(year(day)) }

    // MARK: reading dates

    static let approxWords: Set<String> = ["about", "around", "circa", "c.", "ca.", "approximately", "roughly", "~"]
    static let seasons: [String: Double] = ["spring": 0, "summer": 0.25, "autumn": 0.5, "fall": 0.5, "winter": 0.75]
    static let parts: [String: Double] = ["early": 0, "mid": 1.0 / 3, "middle": 1.0 / 3, "late": 2.0 / 3]

    /// Words of a date without era names, weekday and time of day, and whether it is before year 1.
    func words(_ text: String) -> (words: [String], before: Bool) {
        var before = false
        var out: [String] = []
        for raw in text.split(separator: " ") {
            let w = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: ","))
            if w.isEmpty { continue }
            if !beforeEra.isEmpty && w.caseInsensitiveCompare(beforeEra) == .orderedSame { before = true; continue }
            if !era.isEmpty && w.caseInsensitiveCompare(era) == .orderedSame { continue }
            if w.contains(":"), w.split(separator: ":").allSatisfy({ Int($0) != nil }) { continue }
            out.append(w)
        }
        if let f = out.first, weekdays.contains(f) { out.removeFirst() }
        return (out, before)
    }

    /// Exact days and the span an approximate text can mean.
    public func range(_ text: String?) -> ClosedRange<Int>? {
        guard let text, !text.isEmpty else { return nil }
        let (w0, before) = words(text)
        var w = w0
        var lower = w.map { $0.lowercased() }.filter { $0 != "of" && $0 != "in" }
        let approx = lower.first.map { WorldCalendar.approxWords.contains($0) } ?? false
        if approx { lower.removeFirst(); w.removeFirst() }
        if lower.count == 2, let y = insideYear(lower[1], before: before) {
            let a0 = yearStart(y), len = yearLength(y)
            if let s = WorldCalendar.seasons[lower[0]] {
                let a = a0 + Int(Double(len) * s)
                return a...(a + len / 4 - 1)
            }
            if let p = WorldCalendar.parts[lower[0]] {
                let a = a0 + Int(Double(len) * p)
                return a...(a + len / 3 - 1)
            }
        }
        guard let d = exactDay(w, before: before) else { return nil }
        if approx {
            let onlyYear = w.count == 1
            let spread = onlyYear ? daysPerYear * 2 : 30
            return (d - spread)...(d + (onlyYear ? daysPerYear * 3 - 1 : spread))
        }
        // "612" means the whole year, "Thaw 612" the whole month.
        let p = joined(w)
        if p.count == 1 { return d...(yearStart(year(d) + 1) - 1) }
        if p.count == 2, let m = months.firstIndex(of: p[0]) { return d...(d + max(monthLength(m, year: year(d)), 1) - 1) }
        return d...d
    }

    /// True for texts such as "about 540" or "winter 571".
    public func isApproximate(_ text: String?) -> Bool {
        guard let w = text?.lowercased().split(separator: " ").first.map(String.init) else { return false }
        return WorldCalendar.approxWords.contains(w) || WorldCalendar.seasons[w] != nil || WorldCalendar.parts[w] != nil
    }

    /// "14 Thaw 612" -> day number. Accepts "Thaw 612" (first day), "612" (first day of the year) and approximate
    /// dates ("about 540", "winter 571"), which give a representative day.
    public func day(_ text: String?) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        let (w, before) = words(text)
        if let d = exactDay(w, before: before) { return d }
        if let first = w.first?.lowercased(), WorldCalendar.approxWords.contains(first) { return exactDay(Array(w.dropFirst()), before: before) }
        return range(text)?.lowerBound
    }

    /// Month names may have spaces ("Month 1", "First Moon"): join everything between the day and the year.
    func joined(_ w: [String]) -> [String] {
        if w.count > 3, Int(w[0]) != nil, Int(w[w.count - 1]) != nil {
            return [w[0], w[1..<(w.count - 1)].joined(separator: " "), w[w.count - 1]]
        }
        if w.count == 3, Int(w[0]) == nil, months.contains(w[0] + " " + w[1]) { return [w[0] + " " + w[1], w[2]] }
        if w.count == 3, Int(w[0]) != nil, Int(w[2]) == nil, months.contains(w[1] + " " + w[2]) { return [w[0], w[1] + " " + w[2]] }
        if w.count == 2, Int(w[0]) == nil, Int(w[1]) == nil, months.contains(w[0] + " " + w[1]) { return [w[0] + " " + w[1]] }
        return w
    }

    func exactDay(_ w: [String], before: Bool) -> Int? {
        let p = joined(w)
        switch p.count {
        case 3:
            guard let d = Int(p[0]), let m = months.firstIndex(of: p[1]), let y = insideYear(p[2], before: before), d >= 1, d <= monthLength(m, year: y) else { return nil }
            return yearStart(y) + monthStart(m, year: y) + d - 1
        case 2:
            guard let m = months.firstIndex(of: p[0]), let y = insideYear(p[1], before: before), monthLength(m, year: y) > 0 else { return nil }
            return yearStart(y) + monthStart(m, year: y)
        case 1:
            guard let y = insideYear(p[0], before: before) else { return nil }
            return yearStart(y)
        default: return nil
        }
    }

    /// "15 Frost": a day of the year without a year (yearly periods), in a common year.
    public func yearDay(_ text: String) -> Int? {
        let p = joined(words(text).words)
        guard p.count == 2, let d = Int(p[0]), let m = months.firstIndex(of: p[1]), d >= 1, d <= monthLengths[m] else { return nil }
        return monthStart(m) + d - 1
    }

    // MARK: writing dates

    public func format(_ day: Int, era withEra: Bool = false) -> String {
        let y = year(day)
        let (m, d) = monthAndDay(ofYearDay: day - yearStart(y), year: y)
        return "\(d) \(months[m]) \(yearText(y, era: withEra))"
    }

    /// The weekday name of a day, when the calendar has a week.
    public func weekday(_ day: Int) -> String? {
        guard !weekdays.isEmpty else { return nil }
        let n = weekdays.count
        return weekdays[(((day + weekOffset) % n) + n) % n]
    }

    /// The moon on a day of a lunar calendar: months run from new moon to new moon.
    public func moonPhase(_ day: Int) -> String? {
        guard kind == .lunar else { return nil }
        let y = year(day)
        let d = monthAndDay(ofYearDay: day - yearStart(y), year: y).day
        switch d {
        case 1...2: return "New moon"
        case 3...6: return "Waxing crescent"
        case 7...9: return "First quarter"
        case 10...13: return "Waxing gibbous"
        case 14...16: return "Full moon"
        case 17...20: return "Waning gibbous"
        case 21...23: return "Last quarter"
        default: return "Waning crescent"
        }
    }

    /// Whole years between two days (age).
    public func years(from a: Int, to b: Int) -> Int {
        let ya = year(a), yb = year(b)
        var n = yb - ya
        // compare month and day, so that a leap day earlier in the year does not shift birthdays
        let ma = monthAndDay(ofYearDay: a - yearStart(ya), year: ya), mb = monthAndDay(ofYearDay: b - yearStart(yb), year: yb)
        let before = (mb.month, mb.day) < (ma.month, ma.day), after = (mb.month, mb.day) > (ma.month, ma.day)
        if n > 0 && before { n -= 1 }
        if n < 0 && after { n += 1 }
        return n
    }

    /// Days of the world's date range, when one is set.
    public var dayRange: ClosedRange<Int>? {
        guard firstYear != nil || lastYear != nil else { return nil }
        let lo = firstYear.map { yearStart($0) } ?? Int.min / 4, hi = lastYear.map { yearStart($0 + 1) - 1 } ?? Int.max / 4
        return lo <= hi ? lo...hi : nil
    }
}

extension WorldCalendar {
    /// The calendar as stored in world.json ("daysPerMonth" alone when every month has the same length).
    public static func encode(_ c: WorldCalendar) -> [String: JSONValue] {
        var o: [String: JSONValue] = ["name": .string(c.name), "era": .string(c.era),
                                      "daysPerMonth": .number(Double(c.daysPerMonth)), "months": .array(c.months.map(JSONValue.string))]
        if Set(c.monthLengths).count > 1 { o["monthLengths"] = .array(c.monthLengths.map { .number(Double($0)) }) }
        if !c.weekdays.isEmpty { o["weekdays"] = .array(c.weekdays.map(JSONValue.string)) }
        if c.kind != .custom { o["kind"] = .string(c.kind.rawValue) }
        if !c.eraName.isEmpty { o["eraName"] = .string(c.eraName) }
        if !c.beforeEra.isEmpty { o["beforeEra"] = .string(c.beforeEra) }
        if !c.beforeEraName.isEmpty { o["beforeEraName"] = .string(c.beforeEraName) }
        if c.hoursPerDay != 24 { o["hoursPerDay"] = .number(Double(c.hoursPerDay)) }
        if c.weekOffset != 0 { o["weekOffset"] = .number(Double(c.weekOffset)) }
        if let y = c.firstYear { o["firstYear"] = .number(Double(y)) }
        if let y = c.lastYear { o["lastYear"] = .number(Double(y)) }
        if !c.meanings.isEmpty { o["meanings"] = .object(c.meanings.mapValues(JSONValue.string)) }
        if let l = c.leap {
            var r: [String: JSONValue] = ["month": .number(Double(l.month)), "days": .number(Double(l.days))]
            if l.cycle > 0 { r["cycle"] = .number(Double(l.cycle)); r["years"] = .array(l.years.map { .number(Double($0)) }) }
            else {
                r["every"] = .number(Double(l.every))
                if l.except > 0 { r["except"] = .number(Double(l.except)) }
                if l.unless > 0 { r["unless"] = .number(Double(l.unless)) }
            }
            o["leap"] = .object(r)
        }
        return o
    }

    public static func decode(_ c: [String: JSONValue]?) -> WorldCalendar {
        guard let c else { return .standard }
        let months = c["months"]?.stringArray ?? WorldCalendar.standard.months
        let lengths = (c["monthLengths"]?.array ?? []).compactMap { $0.number.map(Int.init) }
        var cal = WorldCalendar(name: c["name"]?.string ?? "Calendar", era: c["era"]?.string ?? "", months: months,
                                monthLengths: lengths.isEmpty ? Array(repeating: Int(c["daysPerMonth"]?.number ?? 30), count: months.count) : lengths,
                                weekdays: c["weekdays"]?.stringArray ?? [])
        func int(_ k: String) -> Int? { c[k]?.number.map(Int.init) }
        cal.kind = c["kind"]?.string.flatMap(Kind.init(rawValue:)) ?? .custom
        cal.eraName = c["eraName"]?.string ?? ""
        cal.beforeEra = c["beforeEra"]?.string ?? ""
        cal.beforeEraName = c["beforeEraName"]?.string ?? ""
        cal.hoursPerDay = max(1, int("hoursPerDay") ?? 24)
        cal.weekOffset = int("weekOffset") ?? 0
        cal.firstYear = int("firstYear"); cal.lastYear = int("lastYear")
        for (k, v) in c["meanings"]?.object ?? [:] { if let s = v.string { cal.meanings[k] = s } }
        if let l = c["leap"]?.object, let m = l["month"]?.number.map(Int.init), let d = l["days"]?.number.map(Int.init), d > 0, m >= 0, m < months.count {
            if let cy = l["cycle"]?.number.map(Int.init), cy > 0 {
                cal.leap = LeapRule(cycle: cy, years: (l["years"]?.array ?? []).compactMap { $0.number.map(Int.init) }, month: m, days: d)
            } else if let e = l["every"]?.number.map(Int.init), e > 0 {
                cal.leap = LeapRule(every: e, except: max(0, l["except"]?.number.map(Int.init) ?? 0), unless: max(0, l["unless"]?.number.map(Int.init) ?? 0), month: m, days: d)
            }
        }
        return cal
    }
}
