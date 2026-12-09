import Foundation

/// Lorewright as a local, read-only MCP server (stdio, JSON-RPC 2.0, one message per line). Claude Desktop,
/// the ChatGPT app and Codex start the helper themselves; the writer asks in the chat they already use and the
/// tools answer from the world on this Mac. Nothing is written, and a world marked confidential answers nothing.
public final class WorldMCP {
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    public struct RPCError: Error { public var code: Int; public var message: String }

    let worlds: () -> [URL]
    let version: String

    /// `worlds`: the world packages to offer, most recent first (the first is the default).
    /// Shortcuts on this Mac may read a confidential world; other apps (MCP) may not.
    let allowConfidential: Bool
    public init(version: String, allowConfidential: Bool = false, worlds: @escaping () -> [URL]) {
        self.version = version; self.allowConfidential = allowConfidential; self.worlds = worlds
    }

    static func log(_ s: String) { FileHandle.standardError.write(Data(("lorewright-mcp: " + s + "\n").utf8)) }

    public func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]); continue
            }
            guard let id = msg["id"] else { continue }
            do { send(["jsonrpc": "2.0", "id": id, "result": try handle(msg["method"] as? String ?? "", msg["params"] as? [String: Any] ?? [:])]) }
            catch let e as RPCError { send(["jsonrpc": "2.0", "id": id, "error": ["code": e.code, "message": e.message]]) }
            catch { send(["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "\(error)"]]) }
        }
        exit(0)
    }

    private func send(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        do { try FileHandle.standardOutput.write(contentsOf: d + Data("\n".utf8)) } catch { exit(0) }
    }

    public func handle(_ method: String, _ params: [String: Any]) throws -> Any {
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return ["protocolVersion": Self.protocolVersions.contains(asked) ? asked : Self.protocolVersions[0],
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": ["name": "lorewright", "title": "Lorewright: World Canon", "version": version],
                    "instructions": """
                    Lorewright holds the writer's fictional world on this Mac: entries (people, places, houses), facts that \
                    hold between world dates, events and the manuscript. Dates use the world's own calendar (for example \
                    "14 Thaw 612"). Use search_world first, then get_entry or world_state_at for what is true on a date. \
                    Answer from what the tools return; say so when the canon is silent instead of inventing lore.
                    """]
        case "ping": return [String: Any]()
        case "tools/list": return ["tools": Self.tools]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            do {
                return ["content": [["type": "text", "text": try call(name, params["arguments"] as? [String: Any] ?? [:])]]]
            } catch let e as RPCError where e.code == -32602 { throw e }
            catch { return ["content": [["type": "text", "text": "Error: \(error)"]], "isError": true] }
        default: throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    static func tool(_ name: String, _ title: String, _ desc: String, _ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        var p = props
        p["world"] = ["type": "string", "description": "World name, when the writer has more than one (default: the one opened last)"]
        return ["name": name, "title": title, "description": desc,
                "inputSchema": ["type": "object", "properties": p, "required": required],
                "annotations": ["readOnlyHint": true, "openWorldHint": false]]
    }

    public static let tools: [[String: Any]] = [
        tool("list_worlds", "List my worlds", "The writer's worlds in Lorewright, most recent first, with counts of entries, events and scenes.", [:]),
        tool("search_world", "Search the world", "Find entries (by name, alias, note or fact), events and scenes that mention the words. Returns ids to use with get_entry.",
             ["query": ["type": "string"], "limit": ["type": "integer", "description": "1 to 30 (default 10)"]], required: ["query"]),
        tool("get_entry", "Read an entry", "One entry as the canon has it: kind, house, life dates, every fact with the dates it holds and its source, relations, and where it first appears. With a date, also its age and state on that date.",
             ["entry": ["type": "string", "description": "Name, alias or id"], "date": ["type": "string", "description": "World date, e.g. 14 Thaw 612"]], required: ["entry"]),
        tool("world_state_at", "The world on a date", "Who is alive (with ages), what exists, the value of every fact, and the relations between houses on one world date.",
             ["date": ["type": "string"], "kind": ["type": "string", "description": "Only this kind: person, place, family, group, item, concept"]], required: ["date"]),
        tool("timeline", "Timeline", "Events between two world dates (both optional); with an entry, also its births, deaths and changes of fact.",
             ["from": ["type": "string"], "to": ["type": "string"], "entry": ["type": "string"]]),
    ]

    // MARK: tools

    func load(_ args: [String: Any]) throws -> (World, [Scene]) {
        let list = worlds()
        guard !list.isEmpty else { throw RPCError(code: -32000, message: "No Lorewright world has been opened on this Mac yet.") }
        var url = list[0]
        if let w = (args["world"] as? String)?.lowercased(), !w.isEmpty {
            guard let m = list.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased().contains(w) }) else {
                throw RPCError(code: -32602, message: "No world named \(w). Known: \(list.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ", "))")
            }
            url = m
        }
        let store = ProjectStore(url: url)
        let world = try store.loadWorld()
        if world.raw["confidential"]?.bool == true && !allowConfidential {
            throw RPCError(code: -32000, message: "“\(world.name)” is marked confidential in Lorewright, so it is not shared with other apps.")
        }
        return (world, (try? store.loadScenes()) ?? [])
    }

    func day(_ s: Any?, _ cal: WorldCalendar, _ field: String) throws -> Int? {
        guard let t = s as? String, !t.isEmpty else { return nil }
        guard let d = cal.day(t) else {
            throw RPCError(code: -32602, message: "\(field) “\(t)” is not a date of this world. Months: \(cal.months.joined(separator: ", ")); write it like “14 \(cal.months.first ?? "Month") 612”.")
        }
        return d
    }

    func find(_ q: String, _ v: WorldView) -> Record? {
        let k = q.lowercased()
        return v.entries.first { $0.id == q || $0.name.lowercased() == k || $0.list("aliases").contains { $0.lowercased() == k } }
            ?? v.entries.first { $0.name.lowercased().contains(k) }
    }

    public func call(_ name: String, _ args: [String: Any]) throws -> String {
        switch name {
        case "list_worlds":
            if worlds().isEmpty { return "No Lorewright world has been opened on this Mac yet." }
            return worlds().compactMap { url -> String? in
                guard let w = try? ProjectStore(url: url).loadWorld() else { return nil }
                let n = (try? ProjectStore(url: url).loadScenes().count) ?? 0
                return "- \(w.name): \(w.entities.count) entries, \(w.events.count) events, \(n) scenes\(w.raw["confidential"]?.bool == true ? " (confidential, not shared)" : "")"
            }.joined(separator: "\n")
        case "search_world":
            guard let q = (args["query"] as? String)?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { throw RPCError(code: -32602, message: "query is required") }
            let limit = min(30, max(1, (args["limit"] as? Int) ?? 10))
            let (w, scenes) = try load(args)
            let v = WorldView(world: w, scenes: scenes, options: PublishOptions(includeDrafts: true))
            let words = q.lowercased().split(separator: " ").map(String.init)
            func hit(_ s: String) -> Bool { let l = s.lowercased(); return words.allSatisfy { l.contains($0) } }
            var out: [String] = []
            for e in v.entries {
                let hay = ([e.name] + e.list("aliases") + [e["note"] ?? ""] + w.allFacts(for: e.id).map { "\($0["attribute"] ?? "") \($0["value"] ?? "")" }).joined(separator: " ")
                if hit(hay) { out.append("entry \(e.id): \(e.name) (\(e["kind"] ?? "")\(e.isCanon ? "" : ", draft"))\(e["note"].map { ". " + $0.prefix(120) } ?? "")") }
            }
            for e in v.events where hit(e.name + " " + (e["note"] ?? "")) {
                out.append("event \(e["date"] ?? "undated"): \(e.name)\(e["note"].map { ". " + $0 } ?? "")")
            }
            for sc in v.readScenes {
                let b = sc.proseBody
                guard hit(sc.title + " " + b) else { continue }
                var snip = ""
                if let r = b.range(of: words[0], options: .caseInsensitive) {
                    let a = b.index(r.lowerBound, offsetBy: -80, limitedBy: b.startIndex) ?? b.startIndex
                    let z = b.index(r.upperBound, offsetBy: 120, limitedBy: b.endIndex) ?? b.endIndex
                    snip = ": …" + b[a..<z].replacingOccurrences(of: "\n", with: " ") + "…"
                }
                out.append("scene \(sc.id) (\(v.bookTitle(sc.book)), ch. \(sc.chapter), “\(sc.title)”, \(sc.date ?? "undated"))\(snip)")
            }
            return out.isEmpty ? "Nothing in “\(w.name)” mentions \(q)." : out.prefix(limit).joined(separator: "\n")
        case "get_entry":
            let (w, scenes) = try load(args)
            let d = try day(args["date"], w.calendar, "date")
            let v = WorldView(world: w, scenes: scenes, options: PublishOptions(includeDrafts: true))
            guard let q = args["entry"] as? String, let e = find(q, v) else { throw RPCError(code: -32602, message: "No entry matches \(args["entry"] ?? ""). Try search_world.") }
            var t = SeriesBible.entryMarkdown(e, v, seen: v.appearances()[e.id])
            if let d {
                let at = WorldView(world: w, scenes: scenes, options: PublishOptions(asOf: d, includeDrafts: true))
                t += "\nOn \(w.calendar.format(d)): \(at.lifeLine(e))\n"
                if let died = w.calendar.day(e["died"]), died <= d { t += "Not alive on this date.\n" }
                for (a, val) in v.state(e.id, on: d) { t += "- \(a): \(val)\n" }
            }
            let rel = v.relations.filter { $0["a"] == e.id || $0["b"] == e.id }
            for r in rel { t += "- relation: \(v.name(r["a"]) ?? "") and \(v.name(r["b"]) ?? ""), \(r["kind"] ?? ""), \(v.span(r["from"], r["until"]))\n" }
            return t
        case "world_state_at":
            let (w, scenes) = try load(args)
            guard let d = try day(args["date"], w.calendar, "date") else { throw RPCError(code: -32602, message: "date is required") }
            let v = WorldView(world: w, scenes: scenes, options: PublishOptions(asOf: d, includeDrafts: false))
            let kind = args["kind"] as? String
            var t = "\(w.name) on \(w.calendar.format(d, era: true)) (canon only):\n"
            for e in v.entries where kind == nil || e["kind"] == kind {
                if let died = w.calendar.day(e["died"] ?? e["ended"]), died <= d { continue }
                let st = v.state(e.id, on: d).map { "\($0.attribute) \($0.value)" }.joined(separator: "; ")
                t += "- \(e.name) (\(e["kind"] ?? "")\(v.lifeLine(e).isEmpty ? "" : ", " + v.lifeLine(e)))\(st.isEmpty ? "" : ": " + st)\n"
            }
            let rel = v.relations.filter { r in w.calendar.day(r["until"]).map { $0 > d } ?? true }
            if !rel.isEmpty { t += "Relations:\n" + rel.map { "- \(v.name($0["a"]) ?? "") and \(v.name($0["b"]) ?? ""): \($0["kind"] ?? "")" }.joined(separator: "\n") + "\n" }
            let dead = v.entries.filter { e in w.calendar.day(e["died"]).map { $0 <= d } ?? false }.map(\.name)
            if !dead.isEmpty && (kind == nil || kind == "person") { t += "Dead by then: \(dead.joined(separator: ", ")).\n" }
            return t
        case "timeline":
            let (w, scenes) = try load(args)
            let a = try day(args["from"], w.calendar, "from"), b = try day(args["to"], w.calendar, "to")
            let v = WorldView(world: w, scenes: scenes, options: PublishOptions(includeDrafts: true))
            var rows: [(Int, String)] = []
            func inRange(_ x: Int) -> Bool { (a == nil || x >= a!) && (b == nil || x <= b!) }
            for e in v.events { if let x = w.calendar.day(e["date"]), inRange(x) { rows.append((x, "\(e["date"]!): \(e.name)\(e["note"].map { ". " + $0 } ?? "")")) } }
            if let q = args["entry"] as? String {
                guard let e = find(q, v) else { throw RPCError(code: -32602, message: "No entry matches \(q).") }
                for k in ["born", "founded", "died", "ended"] { if let s = e[k], let x = w.calendar.day(s), inRange(x) { rows.append((x, "\(s): \(e.name) \(k)")) } }
                for f in v.facts(e.id) { if let s = f["from"], let x = w.calendar.day(s), inRange(x) { rows.append((x, "\(s): \(e.name), \(f["attribute"] ?? "") becomes \(v.value(f))")) } }
                let names = [e.name] + e.list("aliases")
                rows = rows.filter { r in names.contains { r.1.contains($0) } }
            }
            return rows.isEmpty ? "No events in that range." : rows.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "\n")
        default:
            throw RPCError(code: -32602, message: "Unknown tool: \(name)")
        }
    }

    /// The worlds the app opened last, from its own settings (the helper runs outside the app).
    public static func recentWorlds() -> [URL] {
        // CFPreferences, not UserDefaults(suiteName:): inside the app bundle the helper shares the app's identifier.
        let list = CFPreferencesCopyAppValue("recentWorlds" as CFString, "com.framewright.lorewright" as CFString) as? [String] ?? []
        return list.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("world.json").path) }
    }
}
