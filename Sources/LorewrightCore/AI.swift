import Foundation

// AI on this Mac (MVP D2, D3). Lorewright only talks to models on this computer: Apple Intelligence,
// Ollama or LM Studio. Every request passes the gate; there is no cloud path in this version.

public enum AIProvider: String, Codable, CaseIterable, Sendable {
    case apple, ollama, lmstudio
    public var title: String {
        switch self { case .apple: return "Apple Intelligence"; case .ollama: return "Ollama"; case .lmstudio: return "LM Studio" }
    }
    public var defaultEndpoint: String {
        switch self { case .apple: return ""; case .ollama: return "http://127.0.0.1:11434"; case .lmstudio: return "http://127.0.0.1:1234" }
    }
}

public struct AISettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var provider: AIProvider = .apple
    public var model = ""
    public var endpoint = ""
    public var previewBeforeSend = true
    public init() {}
    public var resolvedEndpoint: String { endpoint.isEmpty ? provider.defaultEndpoint : endpoint }
}

public enum AIGate {
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case off, notLocal(String), badEndpoint(String), cloud, confidentialCloud
        public var description: String {
            switch self {
            case .off: return "AI on this Mac is off. Turn it on in the Privacy Center."
            case .notLocal(let h): return "\(h) is not this Mac. Lorewright only talks to models on this computer."
            case .badEndpoint(let e): return "“\(e)” is not a valid local address."
            case .cloud: return "Cloud AI is not part of this version."
            case .confidentialCloud: return "This project is confidential: only AI on this Mac may read it."
            }
        }
    }

    static let loopback: Set<String> = ["127.0.0.1", "localhost", "::1"]

    /// The address an AI request may go to, or why not. Only loopback hosts, no user info, http or https.
    public static func endpoint(_ text: String) -> Result<URL, Refusal> {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespaces)), let scheme = c.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let rawHost = c.host, !rawHost.isEmpty, let url = c.url else { return .failure(.badEndpoint(text)) }
        if c.user != nil || c.password != nil { return .failure(.badEndpoint(text)) }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard loopback.contains(host) else { return .failure(.notLocal(host)) }
        return .success(url)
    }

    /// Whether a request may go out at all. `cloud` exists only so the self-test can prove it is refused.
    public static func check(_ s: AISettings, confidential: Bool, cloud: Bool = false) -> Result<URL?, Refusal> {
        if cloud { return .failure(confidential ? .confidentialCloud : .cloud) }
        guard s.enabled else { return .failure(.off) }
        if s.provider == .apple { return .success(nil) }
        return endpoint(s.resolvedEndpoint).map { Optional($0) }
    }

    /// The self-test from MVP D3: every way out that must be closed is closed.
    public static func selftest() -> [(String, Bool)] {
        var on = AISettings(); on.enabled = true; on.provider = .ollama
        func refused(_ e: String) -> Bool { var s = on; s.endpoint = e; if case .failure = check(s, confidential: false) { return true }; return false }
        func allowed(_ e: String) -> Bool { !refused(e) }
        var apple = AISettings(); apple.enabled = true
        var lm = on; lm.provider = .lmstudio
        return [
            ("off by default", { if case .failure(.off) = check(AISettings(), confidential: false) { return true }; return false }()),
            ("Ollama on 127.0.0.1 allowed", allowed("http://127.0.0.1:11434")),
            ("LM Studio default allowed", { if case .success = check(lm, confidential: true) { return true }; return false }()),
            ("localhost and ::1 allowed", allowed("http://localhost:11434") && allowed("http://[::1]:11434")),
            ("other hosts refused", refused("http://192.168.1.20:11434") && refused("https://api.anthropic.com") && refused("http://example.com")),
            ("look-alike hosts refused", refused("http://127.0.0.1.example.com") && refused("http://localhost.example.com:11434")),
            ("user info tricks refused", refused("http://localhost@example.com") && refused("http://user:pw@127.0.0.1:11434")),
            ("other schemes refused", refused("ftp://127.0.0.1") && refused("file:///etc/passwd") && refused("127.0.0.1:11434")),
            ("cloud refused", { if case .failure(.cloud) = check(apple, confidential: false, cloud: true) { return true }; return false }()),
            ("confidential: cloud refused", { if case .failure(.confidentialCloud) = check(apple, confidential: true, cloud: true) { return true }; return false }()),
            ("confidential: Apple on device allowed", { if case .success = check(apple, confidential: true) { return true }; return false }()),
        ]
    }
}

// MARK: - What the model gets

public struct AIRequest: Sendable {
    public var purpose: String
    public var system: String
    public var user: String
    public var entities: [String]
    public var bytes: Int { system.utf8.count + user.utf8.count }
}

public enum AIContext {
    public static let checkPrompt = """
    Find sentences in the scene that contradict the Codex on this date: a wrong age, someone dead or alive who should not be, someone in two places, a closed road crossed, a colour or relation stated differently.
    Rules: missing information is never a problem; a detail the Codex does not mention is fine; do not repeat facts that agree. If something could be explained by the scene itself, say so instead of calling it an error.
    Answer with at most 5 items, each on its own line: the quoted sentence, then the Codex entry and fact it contradicts. If there are none, answer exactly: No conflicts found.
    """

    /// The Codex as it stands on the scene's date: only entries the scene mentions or lists, and their facts on that day.
    public static func request(world: World, scene: Scene?, question: String, purpose: String, day: Int?) -> AIRequest {
        let index = MentionIndex(entities: world.entities)
        var ids: [String] = []
        if let sc = scene {
            for id in sc.present + [sc.pov, sc.place].compactMap({ $0 }) + index.scan(sc.body).map(\.entity) where !ids.contains(id) { ids.append(id) }
        }
        for h in index.scan(question) where !ids.contains(h.entity) { ids.append(h.entity) }
        let cal = world.calendar
        let codex = ids.compactMap { entry($0, world: world, scene: scene, day: day) }
        let system = systemPrompt(cal)
        var user = ""
        if let sc = scene {
            user += "Scene: \(sc.title)\(sc.date.map { ", world date \($0)" } ?? "")\(sc.place.flatMap { world.entity($0)?.name }.map { ", at \($0)" } ?? "")\n\n"
            user += sc.proseBody.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
        }
        user += "Codex on this date:\n" + (codex.isEmpty ? "(no entries)" : codex.joined(separator: "\n")) + "\n\nQuestion: " + question
        return AIRequest(purpose: purpose, system: system, user: user, entities: ids)
    }

    static func systemPrompt(_ cal: WorldCalendar) -> String {
        """
        You help a fiction writer keep their world consistent. The Codex below is the truth about the world; the scene is a draft that may contain mistakes. Use only these two; do not invent facts.
        When you refer to a person, place or thing, write its Codex name exactly as given. Quote the scene when you point at a problem.
        If the Codex does not say, answer that it does not say. Keep the answer short. World calendar: months in order with their days: \(zip(cal.months, cal.monthLengths).map { "\($0) (\($1))" }.joined(separator: ", ")); era \(cal.era).
        """
    }

    /// One Codex entry as the model reads it: facts on the day, ages, events up to the day, closed periods.
    static func entry(_ id: String, world: World, scene: Scene?, day: Int?) -> String? {
        let cal = world.calendar
        guard let e = world.entity(id) else { return nil }
            var lines = ["- \(e.name) (\(e.kind), \(e.status))"]
            if !e.aliases.isEmpty { lines.append("  also called: \(e.aliases.joined(separator: ", "))") }
            for k in ["born", "died", "founded", "ended", "note"] { if let v = e[k] { lines.append("  \(k): \(v)") } }
            if let c = e.raw["closed"]?.object, let from = c["from"]?.string, let until = c["until"]?.string {
                lines.append("  closed every year from \(from) until \(until)\(c["note"]?.string.map { " (\($0))" } ?? "")")
                if let d = day, let open = openDays(from: from, until: until, on: d, cal: cal) {
                    lines.append(open == 0 ? "  on the scene date it is CLOSED, so nobody can have crossed it in the weeks before" : "  on the scene date it is open")
                }
            }
            let names = [e.name] + e.aliases
            for ev in world.events where names.contains(where: { ev.name.localizedCaseInsensitiveContains($0) }) {
                guard let d = cal.day(ev["date"]), day.map({ d <= $0 }) ?? true else { continue }
                var line = "  event: \(ev.name), \(ev["date"] ?? "")"
                if let pov = scene?.pov, pov != id, let p = world.entity(pov), let b = cal.day(p["born"]) {
                    line += d < b ? " (before \(p.name) was born)" : " (\(p.name), the point of view character, was \(cal.years(from: b, to: d)) then)"
                }
                lines.append(line)
            }
            if let b = cal.day(e["born"]), let d = day { lines.append("  age on this date: \(cal.years(from: b, to: d))") }
            let facts = day.map { world.facts(for: id, on: $0) } ?? world.allFacts(for: id)
            for f in facts {
                let v = world.entity(f["value"])?.name ?? f["value"] ?? ""
                lines.append("  \((f["attribute"] ?? "").humanized): \(v) [\(f.status)\(f["source"].map { ", source: \($0)" } ?? "")]")
            }
        return lines.joined(separator: "\n")
    }

    // MARK: Scene check, one sentence at a time

    public struct SentenceCheck: Sendable {
        public let sentence: String
        public let entities: [String]
        public let request: AIRequest
    }

    /// Sentences of the scene that name a Codex entry, each with only those entries. Lines that are only dialogue are left out:
    /// characters may be wrong without the book being wrong.
    public static func sentenceChecks(world: World, scene: Scene, day: Int?) -> [SentenceCheck] {
        let index = MentionIndex(entities: world.entities)
        let text = scene.proseBody
        var out: [SentenceCheck] = []
        let head = "Scene: \(scene.title)\(scene.date.map { ", world date \($0)" } ?? "")\(scene.place.flatMap { world.entity($0)?.name }.map { ", at \($0)" } ?? "")\(scene.pov.flatMap { world.entity($0)?.name }.map { ", point of view \($0)" } ?? "")"
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sub, _, _, _ in
            guard let raw = sub?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count > 12 else { return }
            let quotes: Set<Character> = ["“", "”", "\""]
            if let f = raw.first, let l = raw.last, quotes.contains(f), quotes.contains(l) { return }
            var ids: [String] = []
            for h in index.scan(raw) where !ids.contains(h.entity) { ids.append(h.entity) }
            guard !ids.isEmpty else { return }
            let codex = ids.compactMap { entry($0, world: world, scene: scene, day: day) }.joined(separator: "\n")
            let user = head + "\n\nCodex:\n" + codex + "\n\nSentence: " + raw + "\n\nDoes this sentence contradict a Codex fact? Answer CONFLICT or OK first, then one short reason that names the Codex fact."
            out.append(SentenceCheck(sentence: raw, entities: ids, request: AIRequest(purpose: "scene check", system: sentenceSystem, user: user, entities: ids)))
        }
        return out
    }

    static let sentenceSystem = "You check one sentence of a fiction draft against the author's Codex. The Codex is always right. Missing information is not a conflict. A sentence that agrees with the Codex is OK."

    /// The second look at a flagged sentence.
    public static func verify(_ c: SentenceCheck, claim: String) -> AIRequest {
        let user = c.request.user.components(separatedBy: "\n\nDoes this sentence")[0] + "\n\nA checker claimed: " + claim + "\n\nCheck the claim. It is only right if the sentence and a specific Codex fact cannot both be true. Agreeing facts, missing details, and dates the sentence does not state are not conflicts. Answer TRUE or FALSE first, then one short reason."
        return AIRequest(purpose: "scene check", system: sentenceSystem, user: user, entities: c.entities)
    }

    /// Words in a reason that mean the model found agreement after all.
    static let agreeing = ["aligns", "consistent with", "matches", "agrees with", "does not contradict", "no conflict"]
    public static func isFlag(_ answer: String, word: String) -> Bool {
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard a.uppercased().hasPrefix(word) else { return false }
        let first = a.dropFirst(word.count).trimmingCharacters(in: CharacterSet(charactersIn: " :.-\n")).components(separatedBy: ". ")[0].lowercased()
        return !agreeing.contains { first.contains($0) }
    }

    /// 0 when a yearly closed period ("15 Frost" to "30 Thaw") covers the day, 1 when it does not, nil if unreadable.
    static func openDays(from: String, until: String, on day: Int, cal: WorldCalendar) -> Int? {
        func doy(_ s: String) -> Int? {
            let p = s.split(separator: " "); guard p.count == 2, let d = Int(p[0]), let m = cal.months.firstIndex(of: String(p[1])) else { return nil }
            return cal.monthStart(m) + d - 1
        }
        guard let a = doy(from), let b = doy(until) else { return nil }
        let t = ((day % cal.daysPerYear) + cal.daysPerYear) % cal.daysPerYear
        let closed = a <= b ? (t >= a && t <= b) : (t >= a || t <= b)
        return closed ? 0 : 1
    }

    /// Codex entries named in an answer, for the links under it.
    public static func linked(_ answer: String, world: World) -> [String] {
        var out: [String] = []
        for h in MentionIndex(entities: world.entities).scan(answer) where !out.contains(h.entity) { out.append(h.entity) }
        return out
    }
}

// MARK: - Send log (MVP D1)

public struct SendRecord: Codable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var date: Date
    public var provider: String
    public var host: String
    public var bytes: Int
    public var purpose: String
    public var world: String
    public var leftThisMac: Bool
    public init(date: Date = Date(), provider: String, host: String, bytes: Int, purpose: String, world: String, leftThisMac: Bool) {
        self.date = date; self.provider = provider; self.host = host; self.bytes = bytes; self.purpose = purpose; self.world = world; self.leftThisMac = leftThisMac
    }
}

public enum SendLog {
    public static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Lorewright", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sends.jsonl")
    }

    public static func add(_ r: SendRecord) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard var d = try? enc.encode(r) else { return }
        d.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: d) }
        else { try? d.write(to: url, options: .atomic) }
    }

    /// The last 30 days, newest first. Older lines are dropped from the file.
    public static func recent(days: Int = 30) -> [SendRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let all = text.split(separator: "\n").compactMap { try? dec.decode(SendRecord.self, from: Data($0.utf8)) }
        let keep = all.filter { $0.date >= cutoff }
        if keep.count < all.count {
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            let lines = keep.compactMap { try? enc.encode($0) }.compactMap { String(data: $0, encoding: .utf8) }
            try? (lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).write(to: url, atomically: true, encoding: .utf8)
        }
        return keep.reversed()
    }
}

// MARK: - Talking to the model

public enum AIClient {
    public enum Failure: Error, CustomStringConvertible {
        case refused(AIGate.Refusal), unavailable(String), http(Int, String), empty
        public var description: String {
            switch self {
            case .refused(let r): return r.description
            case .unavailable(let s): return s
            case .http(let c, let s): return "The model answered with error \(c). \(s)"
            case .empty: return "The model gave no answer."
            }
        }
    }

    static var session: URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 180
        c.httpCookieStorage = nil; c.urlCache = nil; c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }

    /// Models the local server offers, for the picker.
    public static func models(_ s: AISettings) async -> [String] {
        guard s.provider != .apple, case .success(let base) = AIGate.endpoint(s.resolvedEndpoint) else { return [] }
        let url = base.appendingPathComponent(s.provider == .ollama ? "api/tags" : "v1/models")
        guard let (d, _) = try? await session.data(from: url), let o = try? JSONDecoder().decode(JSONValue.self, from: d).object else { return [] }
        if s.provider == .ollama { return (o["models"]?.array ?? []).compactMap { $0.object?["name"]?.string } }
        return (o["data"]?.array ?? []).compactMap { $0.object?["id"]?.string }
    }

    /// Sends one request after the gate allows it, and logs it. The answer is plain text.
    public static func ask(_ r: AIRequest, settings s: AISettings, confidential: Bool, world: String, log: Bool = true) async throws -> String {
        let base: URL?
        switch AIGate.check(s, confidential: confidential) {
        case .failure(let f): throw Failure.refused(f)
        case .success(let u): base = u
        }
        if s.provider == .apple { return try await apple(r, world: world, log: log) }
        guard let base else { throw Failure.refused(.badEndpoint(s.resolvedEndpoint)) }
        let msgs: JSONValue = .array([.object(["role": .string("system"), "content": .string(r.system)]),
                                      .object(["role": .string("user"), "content": .string(r.user)])])
        var req: URLRequest
        var body: [String: JSONValue] = ["messages": msgs, "stream": .bool(false), "model": .string(s.model)]
        if s.provider == .ollama {
            req = URLRequest(url: base.appendingPathComponent("api/chat"))
            body["options"] = .object(["temperature": .number(0), "num_predict": .number(500), "num_ctx": .number(8192)])
        } else {
            req = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
            body["temperature"] = .number(0)
            body["max_tokens"] = .number(500)
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(JSONValue.object(body))
        if log { SendLog.add(SendRecord(provider: s.provider.title, host: base.host ?? "", bytes: req.httpBody?.count ?? 0, purpose: r.purpose, world: world, leftThisMac: false)) }
        let (d, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.http(code, String(data: d.prefix(300), encoding: .utf8) ?? "") }
        let o = try JSONDecoder().decode(JSONValue.self, from: d).object
        let text = s.provider == .ollama
            ? o?["message"]?.object?["content"]?.string
            : o?["choices"]?.array?.first?.object?["message"]?.object?["content"]?.string
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { throw Failure.empty }
        return t
    }

    public struct Flag: Sendable, Identifiable {
        public var id: String { sentence }
        public let sentence: String
        public let reason: String
        public let entities: [String]
    }

    /// Asks about each sentence, then takes a second look at each flag. One line in the send log for the whole check.
    public static func checkScene(_ checks: [AIContext.SentenceCheck], settings s: AISettings, confidential: Bool, world: String,
                                  progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async throws -> [Flag] {
        if case .failure(let f) = AIGate.check(s, confidential: confidential) { throw Failure.refused(f) }
        let host = s.provider == .apple ? "on device" : ((try? AIGate.endpoint(s.resolvedEndpoint).get())?.host ?? "")
        var bytes = 0, flags: [Flag] = []
        for (i, c) in checks.enumerated() {
            await progress(i, checks.count)
            bytes += c.request.bytes
            let a = try await ask(c.request, settings: s, confidential: confidential, world: world, log: false)
            let debug = ProcessInfo.processInfo.environment["LW_AI_DEBUG"] != nil
            if debug { print("  [ask] \(c.sentence.prefix(60)) => \(a.prefix(200).replacingOccurrences(of: "\n", with: " "))") }
            guard AIContext.isFlag(a, word: "CONFLICT") else { continue }
            let v = AIContext.verify(c, claim: a)
            bytes += v.bytes
            let b = try await ask(v, settings: s, confidential: confidential, world: world, log: false)
            if debug { print("  [verify] => \(b.prefix(200).replacingOccurrences(of: "\n", with: " "))") }
            guard AIContext.isFlag(b, word: "TRUE") else { continue }
            var reason = a.trimmingCharacters(in: .whitespacesAndNewlines)
            reason = String(reason.dropFirst("CONFLICT".count)).trimmingCharacters(in: CharacterSet(charactersIn: " :.-\n"))
            flags.append(Flag(sentence: c.sentence, reason: reason, entities: c.entities))
        }
        await progress(checks.count, checks.count)
        SendLog.add(SendRecord(provider: s.provider.title, host: host, bytes: bytes, purpose: "scene check, \(checks.count) sentences", world: world, leftThisMac: false))
        return flags
    }

    static func apple(_ r: AIRequest, world: String, log: Bool = true) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return try await AppleModel.ask(r, world: world, log: log) }
        #endif
        throw Failure.unavailable("Apple Intelligence needs macOS 26 or later.")
    }

    public static func appleStatus() -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return AppleModel.status() }
        #endif
        return "Apple Intelligence needs macOS 26 or later."
    }
}

#if canImport(FoundationModels)
import FoundationModels

@available(macOS 26.0, *)
enum AppleModel {
    /// nil when the on-device model is ready, otherwise why not.
    static func status() -> String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let why):
            switch why {
            case .deviceNotEligible: return "This Mac cannot run Apple Intelligence."
            case .appleIntelligenceNotEnabled: return "Apple Intelligence is off. Turn it on in System Settings."
            case .modelNotReady: return "The Apple Intelligence model is not ready yet (it may still be downloading)."
            @unknown default: return "Apple Intelligence is not available."
            }
        }
    }

    static func ask(_ r: AIRequest, world: String, log: Bool) async throws -> String {
        if let why = status() { throw AIClient.Failure.unavailable(why) }
        if log { SendLog.add(SendRecord(provider: "Apple Intelligence", host: "on device", bytes: r.bytes, purpose: r.purpose, world: world, leftThisMac: false)) }
        let session = LanguageModelSession(instructions: r.system)
        let out = try await session.respond(to: r.user)
        return out.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
