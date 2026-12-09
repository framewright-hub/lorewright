import Foundation
import NaturalLanguage

/// Finds codex names and aliases in text (MVP A6, B4). Case sensitive, whole words, longest form first,
/// no overlaps. "Ilvane's" matches "Ilvane". Works on UTF-16 offsets so ranges fit NSString and TextKit.
public struct MentionIndex: Sendable {
    public struct Hit: Equatable, Sendable { public let range: NSRange; public let entity: String }

    private var byFirst: [String: [(rest: [String], entity: String)]] = [:]

    /// "pl" also finds inflected forms (Ilvany, Heskiem, Calderze); "en" only the names as written, with ’s split off by the tokens.
    public let language: String

    public init(entities: [Record], includeDrafts: Bool = true, language: String = "en") {
        self.language = language
        for e in entities where includeDrafts || e.isCanon {
            for form in Set([e.name] + e.aliases) {
                let words = Self.words(form)
                guard let first = words.first else { continue }
                byFirst[first, default: []].append((Array(words.dropFirst()), e.id))
            }
        }
        for k in byFirst.keys { byFirst[k]!.sort { $0.rest.count > $1.rest.count } }
    }

    static func isWordUnit(_ u: UInt16) -> Bool {
        (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || (u >= 48 && u <= 57) || (u >= 0xC0 && u <= 0x24F)
    }

    static func words(_ s: String) -> [String] {
        let ns = s as NSString
        return tokens(ns, NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0) }
    }

    static func tokens(_ s: NSString, _ range: NSRange) -> [NSRange] {
        let n = range.length
        guard n > 0 else { return [] }
        var buf = [UInt16](repeating: 0, count: n)
        s.getCharacters(&buf, range: range)
        var out: [NSRange] = []
        var i = 0
        while i < n {
            while i < n && !isWordUnit(buf[i]) { i += 1 }
            let start = i
            while i < n && isWordUnit(buf[i]) { i += 1 }
            if i > start { out.append(NSRange(location: range.location + start, length: i - start)) }
        }
        return out
    }

    static let plSuffixes = ["owie", "ami", "ach", "owi", "iem", "ego", "emu", "ów", "om", "em", "ie", "ze", "ą", "ę", "a", "u", "y", "i", "o", "e"]
    /// Locative and dative endings that change the last consonant: Calderze, Haście (t), Brodzie (d).
    static let plAlternations: [(String, String)] = [("rze", "r"), ("dzie", "d"), ("cie", "t"), ("sie", "s"), ("le", "ł"), ("ce", "k"), ("dze", "g")]

    /// The forms a word of the text may stand for: itself, and in Polish the stems it could be inflected from.
    func forms(_ w: String) -> [String] {
        if w == "The" { return ["The", "the"] }   // an alias such as "the tithe" at the start of a sentence
        guard language == "pl", w.count >= 4, w.first?.isUppercase == true else { return [w] }
        var out = [w]
        func add(_ x: String) { if x.count >= 3 && !out.contains(x) { out.append(x) } }
        for (end, base) in Self.plAlternations where w.hasSuffix(end) { add(String(w.dropLast(end.count)) + base) }
        for sfx in Self.plSuffixes where w.hasSuffix(sfx) {
            let stem = String(w.dropLast(sfx.count))
            add(stem)
            for v in ["a", "e", "o"] { add(stem + v) }
        }
        return out
    }

    public func scan(_ s: NSString, in range: NSRange? = nil) -> [Hit] {
        let r = range ?? NSRange(location: 0, length: s.length)
        let toks = Self.tokens(s, r)
        var hits: [Hit] = []
        var k = 0
        while k < toks.count {
            let w = s.substring(with: toks[k])
            var matched = false
            search: for f in forms(w) {
                guard let cands = byFirst[f] else { continue }
                for c in cands where k + c.rest.count < toks.count {
                    var ok = true
                    for (j, word) in c.rest.enumerated() where !forms(s.substring(with: toks[k + 1 + j])).contains(word) { ok = false; break }
                    // the words of a multi-word name must be separated by single spaces only
                    if ok && !c.rest.isEmpty {
                        let span = NSRange(location: toks[k].location, length: NSMaxRange(toks[k + c.rest.count]) - toks[k].location)
                        let text = s.substring(with: span)
                        if text.contains("\n") || text.contains(",") || text.contains(".") { ok = false }
                    }
                    if ok {
                        let end = NSMaxRange(toks[k + c.rest.count])
                        hits.append(Hit(range: NSRange(location: toks[k].location, length: end - toks[k].location), entity: c.entity))
                        k += 1 + c.rest.count
                        matched = true
                        break search
                    }
                }
            }
            if !matched { k += 1 }
        }
        return hits
    }

    public func scan(_ s: String) -> [Hit] { scan(s as NSString) }
}

public extension MentionIndex {
    /// The main language of a manuscript, from its text ("pl" or "en"; others are read as "en" for now).
    static func detectLanguage(_ texts: [String]) -> String {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.english, .polish]
        r.processString(String(texts.joined(separator: "\n").prefix(20_000)))
        return r.dominantLanguage == .polish ? "pl" : "en"
    }
}
