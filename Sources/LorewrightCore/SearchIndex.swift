import Foundation
import SQLite3
import NaturalLanguage

/// Search without the network (MVP B5): a full-text index (SQLite FTS5, in memory, rebuilt from the world files)
/// and search by meaning with the sentence embedding built into macOS. Nothing is stored in the world folder.
public final class SearchIndex {
    public struct Doc: Sendable {
        public enum Kind: Sendable { case scene, entry }
        public let kind: Kind
        public let ref: String          // scene id or entry id
        public let location: Int        // paragraph start in the scene body (UTF-16), 0 for entries
        public let text: String
        public init(kind: Kind, ref: String, location: Int, text: String) {
            self.kind = kind; self.ref = ref; self.location = location; self.text = text
        }
    }

    public struct Result: Sendable {
        public let doc: Int
        public let score: Double
        public let snippet: String
    }

    public let docs: [Doc]
    private var db: OpaquePointer?

    /// Paragraphs of scenes (author notes left out) and one document per Codex entry.
    public static func docs(scenes: [Scene], world: World) -> [Doc] {
        var out: [Doc] = []
        for sc in scenes {
            let ns = sc.body as NSString
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { p, r, _, _ in
                guard let p, !p.hasPrefix("%% "), p.trimmingCharacters(in: .whitespaces).count > 1 else { return }
                out.append(Doc(kind: .scene, ref: sc.id, location: r.location, text: p))
            }
            out.append(Doc(kind: .scene, ref: sc.id, location: 0, text: sc.title))
        }
        for e in world.entities {
            var parts = [e.name] + e.aliases + [e.kind, e["note"] ?? ""]
            parts += (e.raw["fields"]?.object ?? [:]).map { "\($0.key) \($0.value.string ?? "")" }
            parts += world.allFacts(for: e.id).map { f in "\(f["attribute"] ?? "") \(world.entity(f["value"])?.name ?? f["value"] ?? "")" }
            out.append(Doc(kind: .entry, ref: e.id, location: 0, text: parts.filter { !$0.isEmpty }.joined(separator: ". ")))
        }
        return out
    }

    public init(docs: [Doc]) {
        self.docs = docs
        guard sqlite3_open(":memory:", &db) == SQLITE_OK else { db = nil; return }
        exec("CREATE VIRTUAL TABLE d USING fts5(body, tokenize = 'unicode61 remove_diacritics 2')")
        exec("BEGIN")
        var st: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO d(rowid, body) VALUES (?, ?)", -1, &st, nil)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, d) in docs.enumerated() {
            sqlite3_bind_int64(st, 1, Int64(i))
            sqlite3_bind_text(st, 2, d.text, -1, transient)
            sqlite3_step(st); sqlite3_reset(st)
        }
        sqlite3_finalize(st)
        exec("COMMIT")
    }

    deinit { sqlite3_close(db) }

    public var available: Bool { db != nil }

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    /// Words: every word of the query must occur (the last one may be the start of a word), best first.
    public func words(_ query: String, limit: Int = 200) -> [Result] {
        let terms = query.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        guard let db, !terms.isEmpty else { return [] }
        let match = terms.enumerated().map { i, t in "\"\(t)\"" + (i == terms.count - 1 ? "*" : "") }.joined(separator: " ")
        var st: OpaquePointer?
        let sql = "SELECT rowid, bm25(d), snippet(d, 0, '\u{1}', '\u{2}', '…', 18) FROM d WHERE d MATCH ? ORDER BY bm25(d) LIMIT ?"
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, match, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(st, 2, Int32(limit))
        var out: [Result] = []
        while sqlite3_step(st) == SQLITE_ROW {
            let snip = sqlite3_column_text(st, 2).map { String(cString: $0) } ?? ""
            out.append(Result(doc: Int(sqlite3_column_int64(st, 0)), score: -sqlite3_column_double(st, 1), snippet: snip))
        }
        return out
    }

    // MARK: meaning

    private static let embedding = NLEmbedding.sentenceEmbedding(for: .english)
    private static var cache: [String: [Double]] = [:]
    private static let lock = NSLock()

    public static var meaningAvailable: Bool { embedding != nil }

    static func vector(_ text: String) -> [Double]? {
        let key = String(text.prefix(2000))
        lock.lock(); if let v = cache[key] { lock.unlock(); return v }; lock.unlock()
        guard let e = embedding, let v = e.vector(for: key) else { return nil }
        let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
        let unit = n > 0 ? v.map { $0 / n } : v
        lock.lock(); cache[key] = unit; lock.unlock()
        return unit
    }

    /// Meaning: paragraphs and entries closest to the query, also without shared words. Vectors are kept in memory,
    /// so the first search in a world takes longest.
    public func meaning(_ query: String, limit: Int = 25, minScore: Double = 0.2) -> [Result] {
        guard let q = SearchIndex.vector(query) else { return [] }
        var scored: [(Int, Double)] = []
        scored.reserveCapacity(docs.count)
        for (i, d) in docs.enumerated() where d.text.count >= 60 {
            guard let v = SearchIndex.vector(d.text) else { continue }
            var s = 0.0
            for k in 0..<min(q.count, v.count) { s += q[k] * v[k] }
            if s >= minScore { scored.append((i, s)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map { i, s in
            let t = docs[i].text
            return Result(doc: i, score: s, snippet: t.count > 220 ? String(t.prefix(220)) + "…" : t)
        }
    }

    /// Fills the vector cache ahead of the first search by meaning.
    public func warmMeaning() { for d in docs where d.text.count >= 60 { _ = SearchIndex.vector(d.text) } }
}
