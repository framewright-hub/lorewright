import Foundation
import NaturalLanguage
import PDFKit
import Vision
import AppKit

/// Something the Import Inbox found in a file or a scene (MVP C2 to C5). Nothing here changes the world;
/// the author decides on each finding.
public struct Finding: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case entry      // a name the Codex does not know
        case fact       // a value the Codex does not have yet
        case alias      // another name for a known entry
        case source     // the Codex already says this: the file can be added as a source
        case conflict   // the file says something else than canon
        case known      // already in the Codex, nothing to do
    }
    public var id = UUID().uuidString
    public var kind: Kind
    public var name: String
    public var entityKind = "person"
    public var entity: String?
    public var attribute: String?
    public var value: String?
    public var canonValue: String?
    public var canonFact: String?
    public var date: String?
    public var count = 1
    public var source: String
    public var example: String
    /// The import this came from, so the whole import can be undone.
    public var batch: String?
    /// What a migrated entry brings along (note, aliases joined by U+001F, born, died, file, private).
    public var details: [String: String] = [:]

    public init(kind: Kind, name: String, source: String, example: String) {
        self.kind = kind; self.name = name; self.source = source; self.example = example
    }

    /// Same thing found twice (in one file or in two scenes).
    public var key: String { "\(kind.rawValue)|\(entity ?? "")|\(attribute ?? "")|\(value ?? "")|\(kind == .entry ? name : "")" }
}

public enum InboxReader {
    /// Reads text the way the Import Inbox does. `sceneDate` and `manuscript` are for the author's own scenes (MVP C5):
    /// there only facts the Codex has no value for are proposed; contradictions in scenes are the Guardian's job.
    public static func read(_ text: String, source: String, world: World, sceneDate: String? = nil, manuscript: Bool = false) -> [Finding] {
        var out = names(text, source: source, world: world)
        out += facts(text, source: source, world: world, sceneDate: sceneDate, manuscript: manuscript)
        var seen: [String: Int] = [:], merged: [Finding] = []
        for f in out {
            if let i = seen[f.key] { merged[i].count += f.count } else { seen[f.key] = merged.count; merged.append(f) }
        }
        return merged
    }

    // MARK: names (C2)

    static let stop: Set<String> = ["The", "A", "An", "He", "She", "It", "They", "We", "I", "You", "His", "Her", "Their", "But", "And", "Or",
        "If", "When", "Then", "There", "This", "That", "What", "Who", "Why", "How", "Not", "No", "Yes", "In", "On", "At", "Of", "For",
        "With", "Some", "Someone", "Nobody", "Green", "Grey", "Lord", "Lady", "Sir", "Mr", "Mrs", "Chapter", "Book", "Scene", "My", "Our",
        "Your", "Use", "Most", "Seal", "Pays", "Loose", "People", "Places", "Notes", "Worldbuilding", "Old", "Not"]

    static func names(_ text: String, source: String, world: World) -> [Finding] {
        let known = Set(world.entities.flatMap { [$0.name] + $0.aliases })
        let knownLower = known.map { $0.lowercased() }
        let cal = world.calendar
        let knownWords = Set(known.flatMap { $0.split(separator: " ").map(String.init) }).union(cal.months).union([cal.era])
        var knownCache: [String: Bool] = [:]
        func isKnown(_ n: String) -> Bool {
            if let k = knownCache[n] { return k }
            let k = known.contains(n) || (n.contains(" ") && knownLower.contains { $0.contains(n.lowercased()) })
            knownCache[n] = k
            return k
        }
        var found: [String: (kind: String, count: Int, example: String)] = [:]
        // Headings are labels, not names.
        let prose = text.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")

        // How often each word occurs (a single-word place must occur twice); counted once instead of per name.
        var wordCount: [Substring: Int] = [:]
        for w in prose.split(whereSeparator: { !$0.isLetter }) { wordCount[w, default: 0] += 1 }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = prose
        tagger.enumerateTags(in: prose.startIndex..<prose.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, r in
            guard let tag else { return true }
            let kind: String? = tag == .personalName ? "person" : tag == .placeName ? "place" : tag == .organizationName ? "group" : nil
            if let kind {
                let name = String(prose[r])
                let single = !name.contains(" ")
                if !isKnown(name) && !name.split(separator: " ").allSatisfy({ knownWords.contains(String($0)) || stop.contains(String($0)) })
                    && !stop.contains(name) && name.count > 2
                    && !(single && kind != "person" && (wordCount[Substring(name)] ?? 0) < 2) {
                    found[name, default: (kind, 0, sentence(around: r, in: prose))].count += 1
                }
            }
            return true
        }
        let ns = prose as NSString
        // Titled names ("Old Mother Kett", "Captain Rhess") and "X of Y" places ("The Saltpans of Orle").
        let patterns: [(String, String)] = [
            ("\\b((?:Old |Young )?(?:Mother|Father|Captain|Master|Mistress|Brother|Sister|Aunt|Uncle) [A-Z][a-z]+)\\b", "person"),
            ("\\b((?:The )?[A-Z][a-z]+ of (?:the )?[A-Z][a-z]+)\\b", "place"),
        ]
        for (p, kind) in patterns {
            let re = try! NSRegularExpression(pattern: p)
            for m in re.matches(in: prose, range: NSRange(location: 0, length: ns.length)) {
                var name = ns.substring(with: m.range(at: 1))
                if name.hasPrefix("The ") { name.removeFirst(4) }
                guard !isKnown(name), !name.split(separator: " ").allSatisfy({ knownWords.contains(String($0)) || stop.contains(String($0)) }) else { continue }
                found[name, default: (kind, 0, sentence(around: Range(m.range, in: prose)!, in: prose))].count += found[name] == nil ? 1 : 0
                found[name]!.kind = kind
            }
        }
        // Repeated capitalised phrases not at sentence start ("House Corwen", "Grey Reach").
        let re = try! NSRegularExpression(pattern: "(?<=[a-z,;] )([A-Z][a-z]+(?: [A-Z][a-z]+){0,2})")
        var counts: [String: Int] = [:]
        for m in re.matches(in: prose, range: NSRange(location: 0, length: ns.length)) { counts[ns.substring(with: m.range), default: 0] += 1 }
        for (name, c) in counts where c >= 2 && found[name] == nil && !isKnown(name) && !stop.contains(name) {
            if name.split(separator: " ").allSatisfy({ knownWords.contains(String($0)) || stop.contains(String($0)) }) { continue }
            let r = ns.range(of: name)
            found[name] = (name.hasPrefix("House ") ? "family" : "person", c, sentence(around: Range(r, in: prose)!, in: prose))
        }
        // "Kett" is not separate when "Old Mother Kett" is a proposal; nor "Mother Kett".
        let keys = Array(found.keys)
        for k in keys {
            guard let part = found[k], let longer = keys.first(where: { $0 != k && $0.count > k.count && $0.hasSuffix(k) || ($0 != k && $0.split(separator: " ").map(String.init).contains(k)) }),
                  found[longer] != nil else { continue }
            found[longer]!.count = max(found[longer]!.count, part.count)
            found[k] = nil
        }
        return found.sorted { $0.value.count > $1.value.count }.map { name, v in
            var f = Finding(kind: .entry, name: name, source: source, example: v.example)
            f.entityKind = v.kind; f.count = v.count
            return f
        }
    }

    // MARK: facts, aliases, conflicts (C2, C4, C5)

    struct Hit { let range: NSRange; let entity: String }

    static let fractionRE = try! NSRegularExpression(pattern: "\\b(one|a) (half|third|quarter|fifth|sixth|seventh|eighth|ninth|tenth|twelfth)\\b", options: .caseInsensitive)
    static func fraction(in s: String) -> String? {
        let ns = s as NSString
        guard let m = fractionRE.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return "one " + ns.substring(with: m.range(at: 2)).lowercased()
    }

    static func facts(_ text: String, source: String, world: World, sceneDate: String?, manuscript: Bool) -> [Finding] {
        let index = MentionIndex(entities: world.entities, language: world.language)
        let kinds = Dictionary(world.entities.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        var attrKinds: [String: Set<String>] = [:]
        for f in world.facts { if let a = f["attribute"], let e = f["entity"], let k = kinds[e] { attrKinds[a, default: []].insert(k) } }
        let spec = world.attributeSpec
        let cal = world.calendar
        let day = cal.day(sceneDate)
        // Long names by their first word in lower case, so a sentence only tries names whose first word it contains.
        var longByFirst: [String: [Record]] = [:]
        for e in world.entities where e.name.contains(" ") {
            longByFirst[String(e.name.lowercased().split(separator: " ")[0]), default: []].append(e)
        }

        func hits(_ s: String) -> [Hit] {
            let ns = s as NSString
            var out = index.scan(ns).map { Hit(range: $0.range, entity: $0.entity) }
            // Notes write names in lower case ("the salt tithe"): long names also match without case.
            let words = Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            for e in words.flatMap({ longByFirst[$0] ?? [] }) {
                var r = ns.range(of: e.name, options: .caseInsensitive)
                while r.location != NSNotFound {
                    if !out.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) { out.append(Hit(range: r, entity: e.id)) }
                    let next = NSMaxRange(r)
                    r = ns.range(of: e.name, options: .caseInsensitive, range: NSRange(location: next, length: ns.length - next))
                }
            }
            return out.sorted { $0.range.location < $1.range.location }
        }

        var out: [Finding] = []
        func classify(entity: String, attribute: String, value: String, example: String, date: String?) {
            let current: [Record]
            if manuscript, let day { current = world.facts(for: entity, attribute: attribute, on: day) }
            else { current = world.allFacts(for: entity).filter { $0["attribute"] == attribute && $0["until"] == nil } }
            let any = world.allFacts(for: entity).contains { $0["attribute"] == attribute }
            let name = world.entity(entity)?.name ?? entity
            if current.isEmpty {
                if manuscript && any { return }
                var f = Finding(kind: .fact, name: name, source: source, example: example)
                f.entity = entity; f.attribute = attribute; f.value = value; f.date = date ?? (manuscript ? sceneDate : nil)
                out.append(f)
            } else if let same = current.first(where: { $0["value"] == value }) {
                if manuscript { return }
                var f = Finding(kind: (same["source"] ?? "").contains(source) ? .known : .source, name: name, source: source, example: example)
                f.entity = entity; f.attribute = attribute; f.value = value; f.canonFact = same.id; f.canonValue = same["value"]
                out.append(f)
            } else {
                if manuscript { return }
                var f = Finding(kind: .conflict, name: name, source: source, example: example)
                f.entity = entity; f.attribute = attribute; f.value = value; f.canonFact = current[0].id; f.canonValue = current[0]["value"]
                f.date = date
                out.append(f)
            }
        }

        let dateRE = try! NSRegularExpression(pattern: "\\b(\\d{1,2} [A-Z][a-z]+ \\d{1,4})\\b")
        let swornRE = try! NSRegularExpression(pattern: "\\b(?:swore|sworn|swears|pledged)(?: an oath| allegiance| fealty)? to\\b", options: .caseInsensitive)
        let roleRE = try! NSRegularExpression(pattern: "^,? (?:the |a |an )?([a-z]+) (?:of|to|for) (?:the )?")
        let aliasRE = try! NSRegularExpression(pattern: "\\b(?:calls?|called|known as|nicknamed|names?)\\b", options: .caseInsensitive)
        let quoteRE = try! NSRegularExpression(pattern: "[\"“]([^\"”]{2,40})[\"”]")

        var heading: String?
        var recentPersons: [String] = []
        for rawLine in text.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                heading = hits(String(line.drop { $0 == "#" || $0 == " " })).first?.entity
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line.removeFirst(2) }
            if line.hasPrefix("%% ") { continue }
            guard !line.isEmpty else { continue }
            var sentences: [String] = []
            line.enumerateSubstrings(in: line.startIndex..<line.endIndex, options: .bySentences) { s, _, _, _ in if let s { sentences.append(s) } }
            for s in sentences {
                let ns = s as NSString
                let full = NSRange(location: 0, length: ns.length)
                let hs = hits(s)
                let example = s.trimmingCharacters(in: .whitespacesAndNewlines)
                let date = dateRE.matches(in: s, range: full).map { ns.substring(with: $0.range(at: 1)) }.first { cal.day($0) != nil }

                // Attributes the world defines, with keywords and values (eyes, seal, ruled by, ...).
                for (attr, sp) in spec {
                    let kwRE = try! NSRegularExpression(pattern: "\\b(" + sp.keywords.map(NSRegularExpression.escapedPattern).joined(separator: "|") + ")\\b", options: .caseInsensitive)
                    guard let kw = kwRE.firstMatch(in: s, range: full)?.range else { continue }
                    let lo = max(0, kw.location - 40), hi = min(ns.length, NSMaxRange(kw) + 40)
                    var best: (value: String, dist: Int)?
                    for (val, syns) in sp.values {
                        for syn in syns {
                            let r = ns.range(of: "\\b\(NSRegularExpression.escapedPattern(for: syn))\\b", options: [.regularExpression, .caseInsensitive], range: NSRange(location: lo, length: hi - lo))
                            guard r.location != NSNotFound else { continue }
                            let d = abs(r.location - kw.location)
                            if best == nil || d < best!.dist { best = (val, d) }
                        }
                    }
                    guard let value = best?.value else { continue }
                    let allowed = attrKinds[attr]
                    let cands = hs.filter { $0.entity != value && (allowed == nil || allowed!.contains(kinds[$0.entity] ?? "")) }
                    let subject = cands.filter { NSMaxRange($0.range) <= kw.location }.last?.entity
                        ?? cands.first { $0.range.location >= NSMaxRange(kw) }?.entity
                        ?? heading.flatMap { h in allowed == nil || allowed!.contains(kinds[h] ?? "") ? h : nil }
                    if let subject { classify(entity: subject, attribute: attr, value: value, example: example, date: date) }
                }

                // "X swore to Y" (Y may be "her" or "him": the last person named before).
                if let m = swornRE.firstMatch(in: s, range: full) {
                    let subject = hs.filter { NSMaxRange($0.range) <= m.range.location && kinds[$0.entity] == "person" }.last?.entity
                    let after = NSMaxRange(m.range)
                    var object = hs.first { $0.range.location >= after && $0.range.location - after < 6 }?.entity
                    if object == nil, ns.substring(from: after).range(of: "^ (her|him|them)\\b", options: .regularExpression) != nil {
                        object = recentPersons.last { $0 != subject }
                    }
                    if let subject, let object { classify(entity: subject, attribute: "swornTo", value: object, example: example, date: date) }
                }

                // "Orrin Vael, clerk of the Calder Guild": a role in a group or place.
                for (i, h) in hs.enumerated() where i + 1 < hs.count {
                    let gap = NSRange(location: NSMaxRange(h.range), length: max(0, hs[i + 1].range.location - NSMaxRange(h.range)))
                    let between = ns.substring(with: gap)
                    guard between.count < 30, let m = roleRE.firstMatch(in: between, range: NSRange(location: 0, length: (between as NSString).length)),
                          NSMaxRange(m.range) == (between as NSString).length, kinds[h.entity] == "person",
                          ["group", "place", "family"].contains(kinds[hs[i + 1].entity] ?? "") else { continue }
                    let role = (between as NSString).substring(with: m.range(at: 1))
                    classify(entity: h.entity, attribute: role + "Of", value: hs[i + 1].entity, example: example, date: date)
                }

                // 'The harbour calls Ilvane "the Heron"': another name for an entry.
                if let m = aliasRE.firstMatch(in: s, range: full),
                   let q = quoteRE.firstMatch(in: s, range: NSRange(location: NSMaxRange(m.range), length: ns.length - NSMaxRange(m.range))),
                   let who = hs.first(where: { $0.range.location >= NSMaxRange(m.range) && $0.range.location < q.range.location })?.entity,
                   let e = world.entity(who) {
                    let alias = ns.substring(with: q.range(at: 1))
                    var f = Finding(kind: (e.aliases + [e.name]).contains(alias) ? .known : .alias, name: e.name, source: source, example: example)
                    f.entity = who; f.attribute = "alias"; f.value = alias
                    if !manuscript || f.kind == .alias { out.append(f) }
                }

                // Shares written in an entry note ("One tenth of salt sold ..."): a different share is a conflict.
                if !manuscript, let frac = fraction(in: s) {
                    for id in Set(hs.map(\.entity) + [heading].compactMap { $0 }) {
                        guard let e = world.entity(id), let note = e["note"], let canon = fraction(in: note), canon != frac else { continue }
                        var f = Finding(kind: .conflict, name: e.name, source: source, example: example)
                        f.entity = id; f.attribute = "share"; f.value = frac; f.canonValue = canon; f.date = date
                        out.append(f)
                    }
                }

                for h in hs where kinds[h.entity] == "person" { recentPersons.removeAll { $0 == h.entity }; recentPersons.append(h.entity) }
            }
        }
        return out
    }

    static func sentence(around r: Range<String.Index>, in text: String) -> String {
        var out = ""
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { s, sr, _, stop in
            if sr.contains(r.lowerBound) { out = s ?? ""; stop = true }
        }
        var t = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("• ") { t.removeFirst(2) }
        return t
    }

    // MARK: PDF with OCR (C1)

    /// OCR gives one string per printed line. A line that does not end a sentence continues on the next one,
    /// unless the next one starts a list item or a heading.
    static func joinScannedLines(_ lines: [String]) -> String {
        var out: [String] = []
        for l in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !l.isEmpty {
            let starts = l.hasPrefix("-") || l.hasPrefix("•") || l.hasPrefix("#") || l.hasPrefix("*")
            if let last = out.last, !starts, !(last.last.map { ".!?:)”\"".contains($0) } ?? true) {
                out[out.count - 1] = last + " " + l
            } else {
                out.append(l)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Text of a PDF on this Mac. Pages without a text layer (scans) are read with Apple's Vision OCR, offline.
    public static func pdfText(_ url: URL, ocrPages: UnsafeMutablePointer<Int>? = nil) -> String? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var parts: [String] = []
        var ocr = 0
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let t = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count >= 20 { parts.append(t); continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 2200 / max(box.width, box.height)
            let img = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: cg).perform([req])
            let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty { parts.append(joinScannedLines(lines)); ocr += 1 }
        }
        ocrPages?.pointee = ocr
        return parts.joined(separator: "\n\n")
    }
}

// MARK: - Import log, so a whole import can be undone (C3)

public struct ImportBatch: Codable, Identifiable, Sendable {
    public var id: String
    public var file: String
    public var date: Date
    public var createdEntities: [String] = []
    public var createdFacts: [String] = []
    public var addedAliases: [[String]] = []          // [entity, alias]
    public var changedFacts: [String: JSONValue] = [:] // fact id -> state before the import
    public var changedEntities: [String: JSONValue] = [:]
    public var undone = false
    public init(id: String = UUID().uuidString, file: String, date: Date = Date()) { self.id = id; self.file = file; self.date = date }
    public var isEmpty: Bool { createdEntities.isEmpty && createdFacts.isEmpty && addedAliases.isEmpty && changedFacts.isEmpty && changedEntities.isEmpty }
}

extension ProjectStore {
    var importsURL: URL { historyURL.appendingPathComponent("imports.json") }

    public func importBatches() -> [ImportBatch] {
        guard let d = try? Data(contentsOf: importsURL) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([ImportBatch].self, from: d)) ?? []
    }

    public func save(importBatches: [ImportBatch]) throws {
        try FileManager.default.createDirectory(at: historyURL, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(importBatches).write(to: importsURL, options: .atomic)
    }
}

extension World {
    /// Takes back everything one import added or changed.
    public mutating func undo(_ b: ImportBatch) {
        entities.removeAll { b.createdEntities.contains($0.id) }
        facts.removeAll { b.createdFacts.contains($0.id) }
        for (id, old) in b.changedFacts {
            guard let o = old.object else { continue }
            if let i = facts.firstIndex(where: { $0.id == id }) { facts[i] = Record(o) } else { facts.append(Record(o)) }
        }
        for (id, old) in b.changedEntities {
            guard let o = old.object, let i = entities.firstIndex(where: { $0.id == id }) else { continue }
            entities[i] = Record(o)
        }
        for pair in b.addedAliases where pair.count == 2 {
            guard let i = entities.firstIndex(where: { $0.id == pair[0] }), b.changedEntities[pair[0]] == nil else { continue }
            let rest = entities[i].aliases.filter { $0 != pair[1] }
            entities[i].raw["aliases"] = .array(rest.map { .string($0) })
        }
    }
}
