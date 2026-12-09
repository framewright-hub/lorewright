import Foundation

/// A full copy of world.json and the manuscript (MVP E2). Plain folders inside the world, readable without the app.
public struct Backup: Identifiable, Hashable, Sendable {
    public let url: URL
    public let date: Date
    public let reason: String
    public var id: String { url.lastPathComponent }
}

/// One earlier state of a Codex entry and its facts (MVP E2, history of entries).
public struct EntryVersion: Identifiable, Sendable {
    public let date: Date
    public let entry: Record
    public let facts: [Record]
    public var id: String { "\(date.timeIntervalSince1970)-\(entry.id)" }
}

extension ProjectStore {
    public var backupsURL: URL { url.appendingPathComponent("backups", isDirectory: true) }
    public var historyURL: URL { url.appendingPathComponent("history", isDirectory: true) }

    static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyyMMdd-HHmmss"; return f
    }()

    /// Copies world.json and manuscript into backups/<time>-<reason>/, then thins old copies.
    @discardableResult
    public func backup(reason: String, now: Date = Date(), prune doPrune: Bool = true) throws -> Backup {
        let fm = FileManager.default
        let base = "\(Self.stamp.string(from: now))-\(reason.replacingOccurrences(of: " ", with: "-"))"
        var dir = backupsURL.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: dir.path) { dir = backupsURL.appendingPathComponent("\(base)-\(n)", isDirectory: true); n += 1 }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: worldURL.path) { try fm.copyItem(at: worldURL, to: dir.appendingPathComponent("world.json")) }
        if fm.fileExists(atPath: manuscriptURL.path) { try fm.copyItem(at: manuscriptURL, to: dir.appendingPathComponent("manuscript")) }
        if doPrune { prune(now: now) }
        return Backup(url: dir, date: now, reason: reason)
    }

    public func backups() -> [Backup] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backupsURL.path)) ?? []
        return names.compactMap { n -> Backup? in
            guard n.count >= 15, let d = Self.stamp.date(from: String(n.prefix(15))) else { return nil }
            let reason = n.count > 16 ? String(n.dropFirst(16)).replacingOccurrences(of: "-", with: " ") : ""
            return Backup(url: backupsURL.appendingPathComponent(n, isDirectory: true), date: d, reason: reason)
        }.sorted { $0.date > $1.date }
    }

    /// Rotation: the 10 newest, then the newest of each day for 14 days, then the newest of each week for 8 weeks.
    public func prune(now: Date = Date()) {
        let all = backups()
        var keep = Set(all.prefix(10).map(\.id))
        var days = Set<String>(), weeks = Set<String>()
        let cal = Calendar(identifier: .gregorian)
        for b in all {
            let age = now.timeIntervalSince(b.date)
            if age < 14 * 86_400 {
                if days.insert(String(Self.stamp.string(from: b.date).prefix(8))).inserted { keep.insert(b.id) }
            } else if age < 56 * 86_400 {
                let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: b.date)
                if weeks.insert("\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)").inserted { keep.insert(b.id) }
            }
        }
        for b in all where !keep.contains(b.id) { try? FileManager.default.removeItem(at: b.url) }
    }

    /// Puts a backup back. The current state is backed up first, so a restore can itself be undone.
    public func restore(_ b: Backup) throws {
        let fm = FileManager.default
        try backup(reason: "before restore", prune: false)
        let w = b.url.appendingPathComponent("world.json")
        // copy beside the target first, then swap in one step: a failed copy leaves the current files as they were
        func put(_ src: URL, _ dst: URL) throws {
            let tmp = dst.deletingLastPathComponent().appendingPathComponent(".restore-\(UUID().uuidString)-" + dst.lastPathComponent)
            try fm.copyItem(at: src, to: tmp)
            if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dst) }
        }
        if fm.fileExists(atPath: w.path) { try put(w, worldURL) }
        let m = b.url.appendingPathComponent("manuscript")
        if fm.fileExists(atPath: m.path) { try put(m, manuscriptURL) }
    }

    // MARK: entry history

    var entryHistoryURL: URL { historyURL.appendingPathComponent("entries.jsonl") }

    /// Appends the state of an entry (with its facts) before a change. One JSON object per line.
    public func recordHistory(entry: Record, facts: [Record], now: Date = Date()) throws {
        try FileManager.default.createDirectory(at: historyURL, withIntermediateDirectories: true)
        let line: JSONValue = .object(["time": .number(now.timeIntervalSince1970), "entry": .object(entry.raw),
                                       "facts": .array(facts.map { .object($0.raw) })])
        var data = try JSONEncoder().encode(line)
        data.append(0x0A)
        if let h = try? FileHandle(forWritingTo: entryHistoryURL) {
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: data)
        } else {
            try data.write(to: entryHistoryURL, options: .atomic)
        }
    }

    /// Earlier versions of one entry, newest first.
    public func history(of id: String) -> [EntryVersion] {
        guard let text = try? String(contentsOf: entryHistoryURL, encoding: .utf8) else { return [] }
        var out: [EntryVersion] = []
        for line in text.split(separator: "\n") {
            guard let v = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)), let o = v.object,
                  let e = o["entry"]?.object, e["id"]?.string == id, let t = o["time"]?.number else { continue }
            out.append(EntryVersion(date: Date(timeIntervalSince1970: t), entry: Record(e),
                                    facts: (o["facts"]?.array ?? []).compactMap { $0.object.map(Record.init) }))
        }
        return out.reversed()
    }
}
