import Foundation

/// Finds codex names and aliases in text (MVP A6, B4). Case sensitive, whole words, longest form first,
/// no overlaps. "Ilvane's" matches "Ilvane". Works on UTF-16 offsets so ranges fit NSString and TextKit.
public struct MentionIndex: Sendable {
    public struct Hit: Equatable, Sendable { public let range: NSRange; public let entity: String }

    private var byFirst: [String: [(rest: [String], entity: String)]] = [:]

    public init(entities: [Record], includeDrafts: Bool = true) {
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

    public func scan(_ s: NSString, in range: NSRange? = nil) -> [Hit] {
        let r = range ?? NSRange(location: 0, length: s.length)
        let toks = Self.tokens(s, r)
        var hits: [Hit] = []
        var k = 0
        while k < toks.count {
            let w = s.substring(with: toks[k])
            var matched = false
            if let cands = byFirst[w] {
                for c in cands where k + c.rest.count < toks.count {
                    var ok = true
                    for (j, word) in c.rest.enumerated() where s.substring(with: toks[k + 1 + j]) != word { ok = false; break }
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
                        break
                    }
                }
            }
            if !matched { k += 1 }
        }
        return hits
    }

    public func scan(_ s: String) -> [Hit] { scan(s as NSString) }
}
