import Foundation

// Stage 4: moving in from World Anvil, Campfire and Kanka. Their exports are folders (or zips) of JSON whose
// shape differs by tool and by version, so the reader is tolerant: it looks for records with a name or title,
// guesses the kind from the record's type fields and the folder it sits in, and keeps the text as the note.
// Everything goes to the Import Inbox; nothing enters the Codex until the writer accepts it.

public struct ImportedEntry: Equatable, Sendable {
    public var name: String
    public var kind: String
    public var aliases: [String] = []
    public var note: String = ""
    public var born: String?
    public var died: String?
    public var file: String
    public var isPrivate = false
}

public enum Migration {
    public enum Tool: String, Sendable { case worldAnvil = "World Anvil", kanka = "Kanka", campfire = "Campfire", other = "JSON" }

    /// Every entry found in the JSON files of a folder (an unpacked export), with the tool it most likely came from.
    public static func read(folder: URL) -> (tool: Tool, entries: [ImportedEntry]) {
        var out: [ImportedEntry] = []
        var votes: [Tool: Int] = [:]
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        // only plain files inside the export: a link could point anywhere on the Mac (or at a device that never ends)
        let files = (fm.enumerator(at: folder, includingPropertiesForKeys: keys)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension.lowercased() == "json" && !$0.lastPathComponent.hasPrefix("._") }
            .filter { u in
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return false }
                return v.isRegularFile == true && v.isSymbolicLink != true && (v.fileSize ?? 0) < 20_000_000
            }
            .sorted { $0.path < $1.path }
        for f in files {
            guard let d = try? Data(contentsOf: f), d.count < 20_000_000, let j = try? JSONSerialization.jsonObject(with: d) else { continue }
            let rel = f.path.replacingOccurrences(of: folder.path + "/", with: "")
            let hint = f.deletingLastPathComponent().lastPathComponent + " " + f.deletingPathExtension().lastPathComponent
            for (o, key) in records(j) {
                votes[tool(o), default: 0] += 1
                if let e = entry(o, hint: key.isEmpty ? hint : key, file: rel) { out.append(e) }
            }
        }
        // one entry per name: a later file with more text wins
        var seen: [String: Int] = [:], merged: [ImportedEntry] = []
        for e in out {
            let k = e.name.lowercased()
            if let i = seen[k] { if e.note.count > merged[i].note.count { merged[i] = e } } else { seen[k] = merged.count; merged.append(e) }
        }
        let best = votes.filter { $0.key != .other }.max { $0.value < $1.value }?.key ?? .other
        return (best, merged)
    }

    /// Objects that stand for one record: the top level, the items of a top-level array, and the items of arrays
    /// one level down ("articles", "data", "characters" and so on). Deeper objects are fields, not records.
    static func records(_ j: Any) -> [(record: [String: Any], key: String)] {
        func isRecord(_ o: [String: Any]) -> Bool { title(o) != nil }
        func items(_ a: [Any], _ k: String) -> [([String: Any], String)] { a.compactMap { $0 as? [String: Any] }.filter(isRecord).map { ($0, k) } }
        if let a = j as? [Any] { return items(a, "") }
        guard let o = j as? [String: Any] else { return [] }
        if isRecord(o) && (o["content"] != nil || o["entry"] != nil || o["templateType"] != nil || o["type"] != nil || o["description"] != nil) { return [(o, "")] }
        var out: [([String: Any], String)] = []
        for (k, v) in o {
            if let a = v as? [Any] { out += items(a, k) }
            else if let inner = v as? [String: Any] {
                for (k2, w) in inner { if let a = w as? [Any] { out += items(a, k2) } }
            }
        }
        if out.isEmpty && isRecord(o) { out = [(o, "")] }
        return out
    }

    static func title(_ o: [String: Any]) -> String? {
        for k in ["name", "title", "Name", "Title"] {
            if let s = o[k] as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty && t.count < 120 { return t } }
        }
        return nil
    }

    static func tool(_ o: [String: Any]) -> Tool {
        if o["templateType"] != nil || o["entityClass"] != nil || o["wordcount"] != nil { return .worldAnvil }
        if o["entry"] != nil || o["is_private"] != nil || o["entity_id"] != nil { return .kanka }
        if o["panels"] != nil || o["module"] != nil || o["elements"] != nil { return .campfire }
        return .other
    }

    /// The kind of a record from its own type fields, then from the folder and file name.
    public static func kind(_ o: [String: Any], hint: String) -> String {
        let typed = ["templateType", "entityClass", "entity_type", "module", "category", "type", "kind"].compactMap { o[$0] as? String }
        for t in typed + [hint] {
            let s = t.lowercased()
            if ["family", "house", "dynasty", "bloodline", "clan"].contains(where: s.contains) { return "family" }
            if ["person", "character", "people", "npc", "creature"].contains(where: s.contains) { return "person" }
            if ["location", "place", "settlement", "landmark", "building", "city", "country", "region", "geograph", "map"].contains(where: s.contains) { return "place" }
            if ["organi", "faction", "guild", "group", "military", "religion", "ethnicity", "species", "race"].contains(where: s.contains) { return "group" }
            if ["item", "artifact", "artefact", "object", "vehicle", "weapon", "material"].contains(where: s.contains) { return "item" }
            if ["event", "condition", "spell", "tradition", "law", "language", "concept", "lore", "myth", "technology", "note", "journal"].contains(where: s.contains) { return "concept" }
        }
        return "concept"
    }

    static func entry(_ o: [String: Any], hint: String, file: String) -> ImportedEntry? {
        guard let name = title(o) else { return nil }
        var e = ImportedEntry(name: name, kind: kind(o, hint: hint), file: file)
        for k in ["aliases", "alias", "nicknames", "otherNames", "other_names", "aka"] {
            if let a = o[k] as? [String] { e.aliases += a }
            else if let s = o[k] as? String { e.aliases += s.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) } }
        }
        e.aliases = e.aliases.filter { !$0.isEmpty && $0.lowercased() != name.lowercased() }
        var parts: [String] = []
        for k in ["excerpt", "summary", "content", "entry", "description", "body", "text", "vignette", "value"] {
            if let s = o[k] as? String { let t = plain(s); if !t.isEmpty && !parts.contains(t) { parts.append(t) } }
        }
        // Campfire-style panels and elements: a list of {title, text}
        for k in ["panels", "elements", "fields"] {
            for p in (o[k] as? [[String: Any]]) ?? [] {
                let label = title(p) ?? (p["label"] as? String)
                if let v = (p["text"] ?? p["value"] ?? p["content"]) as? String {
                    let t = plain(v); if !t.isEmpty { parts.append((label.map { $0 + ": " } ?? "") + t) }
                }
            }
        }
        e.note = String(parts.joined(separator: "\n").prefix(2000))
        e.born = ["dob", "birthdate", "born", "dateOfBirth", "birth_date", "birth"].lazy.compactMap { o[$0] as? String }.first
        e.died = ["dod", "deathdate", "died", "dateOfDeath", "death_date", "death"].lazy.compactMap { o[$0] as? String }.first
        e.isPrivate = (o["is_private"] as? Bool) == true || (o["isPrivate"] as? Bool) == true || (o["state"] as? String) == "private"
        return e
    }

    /// Text without HTML tags, BBCode ([b], [url:…]) or World Anvil @[mentions](…), with entities decoded.
    public static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<br\\s*/?>|</p>|</h[1-6]>|</li>", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "@\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\[/?[a-zA-Z0-9]+(?:[:=][^\\]]*)?\\]", with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&rsquo;", "’")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Inbox findings: a new entry per unknown name (kind, aliases, dates and note travel with it), an alias
    /// finding when an imported alias names a known entry, and "known" for names the Codex has.
    public static func findings(_ r: (tool: Tool, entries: [ImportedEntry]), world: World) -> [Finding] {
        var out: [Finding] = []
        let src = "\(r.tool.rawValue) export"
        func known(_ n: String) -> Record? {
            let k = n.lowercased()
            return world.entities.first { $0.name.lowercased() == k || $0.list("aliases").contains { $0.lowercased() == k } }
        }
        for e in r.entries {
            if let k = known(e.name) {
                for a in e.aliases where known(a) == nil {
                    var f = Finding(kind: .alias, name: k.name, source: src, example: "\(e.file): \(e.name) is also called \(a).")
                    f.entity = k.id; f.value = a; f.entityKind = k["kind"] ?? "person"
                    out.append(f)
                }
                var f = Finding(kind: .known, name: e.name, source: src, example: e.file)
                f.entity = k.id
                out.append(f)
                continue
            }
            var f = Finding(kind: .entry, name: e.name, source: src, example: String((e.note.isEmpty ? e.file : e.note).prefix(220)))
            f.entityKind = e.kind
            var d: [String: String] = ["file": e.file]
            if !e.note.isEmpty { d["note"] = e.note }
            if !e.aliases.isEmpty { d["aliases"] = e.aliases.joined(separator: "\u{1F}") }
            if let b = e.born { d["born"] = b }
            if let x = e.died { d["died"] = x }
            if e.isPrivate { d["private"] = "yes" }
            f.details = d
            out.append(f)
        }
        return out
    }
}
