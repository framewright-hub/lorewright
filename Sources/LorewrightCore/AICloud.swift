import Foundation

// The AI Helper outside this Mac: API keys (OpenAI-compatible providers and Anthropic) and the writer's own plan
// through the Codex or Claude Code program they installed and signed in to. Ported from Passage's AIClient.
// Only ever called after AIGate.check allowed the request and the writer gave permission for that provider.

extension AIClient {
    static func cloud(_ r: AIRequest, settings s: AISettings) async throws -> String {
        let user = r.user.count > 60_000 ? String(r.user.prefix(60_000)) : r.user
        switch s.provider {
        case .codex: return try await codex(system: r.system, prompt: user, model: s.model)
        case .claudeCode: return try await claudeCode(system: r.system, prompt: user, model: s.model)
        case .anthropic: return try await anthropic(system: r.system, prompt: user, model: s.model)
        default: return try await openAICompatible(system: r.system, prompt: user, settings: s)
        }
    }

    static var cloudSession: URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 300
        c.httpCookieStorage = nil; c.urlCache = nil; c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }

    // MARK: OpenAI-compatible APIs

    static func openAICompatible(system: String, prompt: String, settings s: AISettings) async throws -> String {
        guard case .success(let base) = AIGate.apiAddress(s.apiBase) else { throw Failure.unavailable("Enter the server address in Settings > AI Helper.") }
        guard !s.model.isEmpty else { throw Failure.unavailable("Choose a model in Settings > AI Helper.") }
        var req = URLRequest(url: base.appendingPathComponent("chat/completions"))
        req.httpMethod = "POST"
        guard let key = Keychain.get(s.provider.rawValue) else { throw Failure.unavailable("Add your \(s.provider.title) API key in Settings > AI Helper.") }
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if s.provider == .openrouter {
            req.setValue("https://github.com/framewright-hub/lorewright", forHTTPHeaderField: "HTTP-Referer")
            req.setValue("Lorewright", forHTTPHeaderField: "X-Title")
        }
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = ["model": s.model, "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await cloudSession.data(for: req) } catch { throw Failure.unavailable(connectionHelp(s.provider, error)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.unavailable(explain(s.provider, code: code, json: json, raw: data, model: s.model)) }
        let choice = (json["choices"] as? [[String: Any]])?.first
        let text = (choice?["message"] as? [String: Any])?["content"] as? String ?? ""
        // some reasoning models put their thinking in <think> tags before the answer
        let t = text.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Failure.empty }
        return t
    }

    // MARK: Anthropic API

    static func anthropic(system: String, prompt: String, model: String) async throws -> String {
        guard let key = Keychain.get(AIProvider.anthropic.rawValue) else { throw Failure.unavailable("Add your Anthropic API key in Settings > AI Helper.") }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model.isEmpty ? AIProvider.anthropic.suggestedModel : model,
            "max_tokens": 4000,
            "system": system,
            "output_config": ["effort": "low"],
            "fallbacks": "default",
            "messages": [["role": "user", "content": prompt]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await cloudSession.data(for: req) } catch { throw Failure.unavailable(connectionHelp(.anthropic, error)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.unavailable(explain(.anthropic, code: code, json: json, raw: data, model: model)) }
        if json["stop_reason"] as? String == "refusal" { throw Failure.unavailable("The model declined this request.") }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let t = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Failure.empty }
        return t
    }

    // MARK: errors in plain words

    static func connectionHelp(_ p: AIProvider, _ error: Error) -> String {
        p == .custom ? "Could not reach the server: \(error.localizedDescription)"
                     : "Could not reach \(p.title). Check the internet connection. (\(error.localizedDescription))"
    }

    static func explain(_ p: AIProvider, code: Int, json: [String: Any], raw: Data, model: String) -> String {
        var m = String(decoding: raw.prefix(200), as: UTF8.self)
        if let e = json["error"] as? [String: Any], let s = e["message"] as? String { m = s } else if let s = json["error"] as? String { m = s } else if let s = json["message"] as? String { m = s }
        let lower = m.lowercased()
        switch code {
        case 401, 403: return "\(p.title) did not accept the API key. Paste a new key in Settings > AI Helper."
        case 402: return "\(p.title) says the account has no credit left. Add credit on its website or choose a free option."
        case 404 where lower.contains("model") || lower.contains("not found"):
            return "\(p.title) has no model called “\(model)”. Choose one from the list in Settings > AI Helper."
        case 429: return "\(p.title) is limiting requests right now (rate limit or daily free quota). Wait a little or choose another model."
        default:
            if lower.contains("model") && (lower.contains("not") || lower.contains("invalid") || lower.contains("unknown")) {
                return "\(p.title) cannot use the model “\(model)”. Choose one from the list in Settings > AI Helper."
            }
            return "\(p.title) answered with an error (\(code)): \(m)"
        }
    }

    // MARK: model lists

    static func cloudModels(_ s: AISettings) async -> [String] {
        let p = s.provider
        switch p {
        case .anthropic:
            guard let key = Keychain.get(p.rawValue),
                  let d = try? await get("https://api.anthropic.com/v1/models?limit=100", key: nil, headers: ["x-api-key": key, "anthropic-version": "2026-10-21"]),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
            return ((o["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        case .codex:
            // the catalog of models this ChatGPT account may use; models marked for listing come first
            let dir = scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
            guard let tool = findTool("codex"),
                  let (code, out, _) = try? await run(tool, ["debug", "models"], input: "", cwd: dir, timeout: 30), code == 0,
                  let o = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return [] }
            let items = (o["models"] as? [[String: Any]]) ?? []
            let skip = ["review", "reserve", "embedding"]
            let usable = items.filter { m in let s = (m["slug"] as? String ?? "").lowercased(); return !s.isEmpty && !skip.contains { s.contains($0) } }
            return usable.filter { $0["visibility"] as? String == "list" }.compactMap { $0["slug"] as? String }
                + usable.filter { $0["visibility"] as? String != "list" }.compactMap { $0["slug"] as? String }
        case .claudeCode:
            return ["sonnet", "opus", "haiku"]
        default:
            guard case .success(let base) = AIGate.apiAddress(s.apiBase) else { return [] }   // never send a key where chat would refuse
            let key = Keychain.get(p.rawValue)
            if key == nil && p != .openrouter { return [] }
            guard let d = try? await get(base.appendingPathComponent("models").absoluteString, key: key),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
            let ids = ((o["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
            if p == .openrouter {
                let free = ids.filter { $0.hasSuffix(":free") }.sorted()
                return ["openrouter/free"] + free + ids.filter { !$0.hasSuffix(":free") && $0 != "openrouter/free" }.sorted()
            }
            return ids.filter { id in !["embed", "whisper", "tts", "dall-e", "image", "moderation", "audio", "transcribe"].contains { id.lowercased().contains($0) } }.sorted()
        }
    }

    static func get(_ url: String, key: String?, headers: [String: String] = [:]) async throws -> Data {
        guard let address = URL(string: url) else { throw Failure.unavailable("address") }
        var r = URLRequest(url: address)
        r.timeoutInterval = 8
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await cloudSession.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable("status") }
        return d
    }

    // MARK: programs installed by the writer (their own sign-in; Lorewright never sees a token)

    public static func findTool(_ name: String) -> String? {
        let home = NSHomeDirectory()
        let dirs = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin", "/usr/bin"]
        return dirs.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ tool: String, _ args: [String], input: String, cwd: URL, timeout: TimeInterval = 300) async throws -> (Int32, String, String) {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = args
                p.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = [URL(fileURLWithPath: tool).deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", env["PATH"] ?? ""].joined(separator: ":")
                // a plan sign-in must not be overridden by keys or endpoints set for other tools
                for k in env.keys where k.hasPrefix("CLAUDE_CODE_") || k == "CLAUDECODE" || k.hasPrefix("ANTHROPIC_") || k.hasPrefix("OPENAI_") || k.hasPrefix("CODEX_") {
                    env[k] = nil
                }
                p.environment = env
                let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
                p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
                do { try p.run() } catch { cont.resume(throwing: Failure.unavailable("Cannot start \(tool): \(error.localizedDescription)")); return }
                let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                var out = Data(), err = Data()
                let g = DispatchGroup()
                g.enter(); DispatchQueue.global().async { out = outPipe.fileHandleForReading.readDataToEndOfFile(); g.leave() }
                g.enter(); DispatchQueue.global().async { err = errPipe.fileHandleForReading.readDataToEndOfFile(); g.leave() }
                // the program may quit before reading its input; writing to the closed pipe must fail quietly (SIGPIPE is ignored)
                try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                try? inPipe.fileHandleForWriting.close()
                g.wait(); p.waitUntilExit(); timer.cancel()
                cont.resume(returning: (p.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self)))
            }
        }
    }

    static func scratchDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("lorewright-ai-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Whether the program is installed and signed in.
    public static func planStatus(_ p: AIProvider) async -> (ok: Bool, message: String) {
        let name = p == .codex ? "codex" : "claude"
        guard let tool = findTool(name) else { return (false, p == .codex ? "Codex is not installed." : "Claude Code is not installed.") }
        let dir = scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
        if p == .codex {
            let (code, out, err) = (try? await run(tool, ["login", "status"], input: "", cwd: dir, timeout: 20)) ?? (1, "", "")
            if code == 0 && !(out + err).lowercased().contains("not logged") { return (true, "Signed in to Codex.") }
            return (false, "Codex is installed but not signed in. Run “codex login” in Terminal.")
        }
        let (_, out, _) = (try? await run(tool, ["auth", "status", "--json"], input: "", cwd: dir, timeout: 20)) ?? (1, "", "")
        if let a = out.firstIndex(of: "{"), let b = out.lastIndex(of: "}"),
           let o = try? JSONSerialization.jsonObject(with: Data(out[a...b].utf8)) as? [String: Any], let logged = o["loggedIn"] as? Bool {
            if logged {
                let how = (o["authMethod"] as? String).map { $0 == "none" ? "" : " (\($0))" } ?? ""
                return (true, "Signed in to Claude Code\(how).")
            }
            return (false, "Claude Code is installed but not signed in. Run “claude auth login” in Terminal.")
        }
        return (true, "Claude Code is installed. Test the connection to check the sign-in.")
    }

    static func explainPlan(_ p: AIProvider, _ raw: String, model: String) -> String {
        let lines = raw.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.lowercased().hasPrefix("warning") }
        let line = lines.last(where: { $0.lowercased().contains("error") }) ?? lines.last ?? "no message"
        let lower = raw.lowercased()
        if lower.contains("not supported") || lower.contains("model_not_found") || lower.contains("not in accessible catalog") {
            return "Your \(p == .codex ? "ChatGPT" : "Claude") plan cannot use the model “\(model)”. Choose “Default” in Settings > AI Helper."
        }
        if lower.contains("not logged") || lower.contains("login") || lower.contains("authenticate") || lower.contains("oauth") {
            return p == .codex ? "Codex is not signed in. Run “codex login” in Terminal, then test again."
                               : "Claude Code is not signed in (or the sign-in expired). Run “claude auth login” in Terminal, then test again."
        }
        if lower.contains("usage limit") || lower.contains("rate limit") || lower.contains("quota") {
            return "Your plan's usage limit is reached for now. Try again later or choose another way."
        }
        return "\(p.title) stopped: \(line)"
    }

    static func unknownOption(_ output: String) -> Bool {
        let l = output.lowercased()
        return l.contains("unknown option") || l.contains("unexpected argument") || l.contains("unrecognized option") || l.contains("unknown argument")
    }

    static func claudeCode(system: String, prompt: String, model: String) async throws -> String {
        guard let tool = findTool("claude") else { throw Failure.unavailable("Claude Code is not installed. Install it, sign in once in Terminal with “claude”, then try again.") }
        let dir = scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
        var args = ["-p", "--output-format", "text", "--tools", "", "--system-prompt", system, "--no-session-persistence"]
        if !model.isEmpty { args += ["--model", model] }
        // The manuscript may contain anything, so the program gets no tools and none of the writer's own Claude Code setup:
        // --safe-mode leaves out their CLAUDE.md, hooks, plugins and MCP servers (the sign-in is kept).
        var (code, out, err): (Int32, String, String) = (1, "", "")
        for extra in [["--safe-mode", "--strict-mcp-config"], ["--strict-mcp-config"], []] {
            (code, out, err) = try await run(tool, args + extra, input: prompt, cwd: dir)
            if code == 0 || !unknownOption(out + err) { break }
        }
        guard code == 0 else { throw Failure.unavailable(explainPlan(.claudeCode, out + "\n" + err, model: model)) }
        let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Failure.empty }
        return t
    }

    static func codex(system: String, prompt: String, model: String) async throws -> String {
        guard let tool = findTool("codex") else { throw Failure.unavailable("Codex is not installed. Install it, sign in once in Terminal with “codex login”, then try again.") }
        let dir = scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let answer = dir.appendingPathComponent("answer.txt")
        var args = ["exec", "--ephemeral", "--skip-git-repo-check", "-s", "read-only", "-C", dir.path, "-o", answer.path]
        // no model chosen: take the first the account may use, because the writer's own Codex default may not be in the plan
        var m = model
        if m.isEmpty { var s = AISettings(); s.provider = .codex; m = await cloudModels(s).first ?? "" }
        if !m.isEmpty { args += ["-m", m] }
        // --ignore-user-config keeps the MCP servers and tools of the writer's own Codex settings out (the sign-in is kept)
        var (code, out, err) = try await run(tool, args + ["--ignore-user-config"], input: system + "\n\n" + prompt, cwd: dir)
        if code != 0, unknownOption(out + err) { (code, out, err) = try await run(tool, args, input: system + "\n\n" + prompt, cwd: dir) }
        guard code == 0, let text = try? String(contentsOf: answer, encoding: .utf8) else { throw Failure.unavailable(explainPlan(.codex, out + "\n" + err, model: m)) }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Failure.empty }
        return t
    }
}
