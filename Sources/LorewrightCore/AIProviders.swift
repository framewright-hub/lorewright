import Foundation
import Security

// The AI Helper (MVP D2, D3, and the cloud part of stage 2, brought forward on 9.12.2026). Three ways, as in Passage:
// a model on this Mac (Apple Intelligence, Ollama, LM Studio), the ChatGPT or Claude plan the writer already pays for
// (through their own Codex or Claude Code program, signed in by them, so Lorewright never sees a token), or an API key.
// Every request passes the gate: local models only on this Mac, keys only over https, and a confidential project
// only ever to a model on this Mac.

public enum AIMethod: String, CaseIterable, Identifiable, Sendable {
    case onMac, plan, apiKey
    public var id: String { rawValue }
    public var title: String {
        switch self { case .onMac: return "On this Mac"; case .plan: return "Your ChatGPT or Claude plan"; case .apiKey: return "API key" }
    }
    public var subtitle: String {
        switch self {
        case .onMac: return "Free and private. Nothing leaves your Mac."
        case .plan: return "Uses the subscription you already have."
        case .apiKey: return "OpenAI, Claude, DeepSeek, Gemini, OpenRouter (free models) and more."
        }
    }
    public var icon: String {
        switch self { case .onMac: return "laptopcomputer"; case .plan: return "person.crop.circle.badge.checkmark"; case .apiKey: return "key" }
    }
}

public enum AIProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case apple, ollama, lmstudio                                                   // on this Mac
    case codex, claudeCode                                                         // a plan, through the writer's own program
    case openai, anthropic, deepseek, openrouter, gemini, groq, mistral, custom    // API keys
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .apple: return "Apple Intelligence"
        case .ollama: return "Ollama"
        case .lmstudio: return "LM Studio"
        case .codex: return "ChatGPT plan (Codex)"
        case .claudeCode: return "Claude plan (Claude Code)"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic (Claude)"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter"
        case .gemini: return "Google Gemini"
        case .groq: return "Groq"
        case .mistral: return "Mistral"
        case .custom: return "Other (OpenAI compatible)"
        }
    }

    public var method: AIMethod {
        switch self {
        case .apple, .ollama, .lmstudio: return .onMac
        case .codex, .claudeCode: return .plan
        default: return .apiKey
        }
    }
    public var isLocal: Bool { method == .onMac }
    public var needsKey: Bool { method == .apiKey }

    /// Who receives the text, for the permission question and the Privacy Center. nil on this Mac.
    public var company: String? {
        switch self {
        case .apple, .ollama, .lmstudio: return nil
        case .codex, .openai: return "OpenAI"
        case .claudeCode, .anthropic: return "Anthropic"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter and the model provider it routes to"
        case .gemini: return "Google"
        case .groq: return "Groq"
        case .mistral: return "Mistral AI"
        case .custom: return "the server you entered"
        }
    }

    public var defaultEndpoint: String {
        switch self { case .ollama: return "http://127.0.0.1:11434"; case .lmstudio: return "http://127.0.0.1:1234"; default: return "" }
    }

    /// Base URL of an API provider (OpenAI-compatible chat/completions and models live under it; Anthropic has its own API).
    public var baseURL: String? {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .deepseek: return "https://api.deepseek.com"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .groq: return "https://api.groq.com/openai/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        default: return nil
        }
    }

    /// Where to get a key or the program.
    public var getURL: URL? {
        switch self {
        case .ollama: return URL(string: "https://ollama.com/download")
        case .lmstudio: return URL(string: "https://lmstudio.ai")
        case .codex: return URL(string: "https://developers.openai.com/codex/cli")
        case .claudeCode: return URL(string: "https://code.claude.com/docs")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .openrouter: return URL(string: "https://openrouter.ai/keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .groq: return URL(string: "https://console.groq.com/keys")
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys")
        default: return nil
        }
    }

    /// A good first choice when the model list cannot be read. Empty means the program's own default.
    public var suggestedModel: String {
        switch self {
        case .anthropic: return "claude-opus-5-5"
        case .deepseek: return "deepseek-v4-flash"
        case .openrouter: return "openrouter/free"
        default: return ""
        }
    }

    public var note: String {
        switch self {
        case .apple: return "Built into macOS 26 on a Mac with Apple Intelligence. Small model: fine for questions, weak for scene checks."
        case .ollama: return "Free app that runs open models (Llama, Qwen, Gemma and others) on your Mac. Install it, download a model, and Lorewright finds it. Use 7B or larger for scene checks."
        case .lmstudio: return "Free app with a model browser. Start its local server (Developer tab) and Lorewright finds the loaded models."
        case .codex: return "Uses the Codex program signed in with your ChatGPT account, so answers count towards your ChatGPT plan, not an API bill."
        case .claudeCode: return "Uses the Claude Code program signed in with your Claude account. Experimental: check that your Claude plan allows use by other apps."
        case .openrouter: return "One key for hundreds of models, including free ones (openrouter/free picks a free model). Free use has daily limits."
        case .deepseek: return "Low cost models from a Chinese company; check whether that suits your manuscript."
        case .custom: return "Any server that speaks the OpenAI chat format, for example a company AI gateway."
        default: return ""
        }
    }

    public static func list(_ m: AIMethod) -> [AIProvider] { allCases.filter { $0.method == m } }
}

public struct AISettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var provider: AIProvider = .apple
    /// The chosen model per provider, so switching back keeps the earlier choice.
    public var models: [String: String] = [:]
    /// Address of a local server when it is not the default one.
    public var endpoint = ""
    /// Address of your own OpenAI-compatible server.
    public var customURL = ""
    public var previewBeforeSend = true
    public init() {}

    public var model: String {
        get { models[provider.rawValue] ?? provider.suggestedModel }
        set { models[provider.rawValue] = newValue }
    }
    public var resolvedEndpoint: String { endpoint.isEmpty ? provider.defaultEndpoint : endpoint }
    /// Where an API request goes.
    public var apiBase: String { (provider == .custom ? customURL : (provider.baseURL ?? "")).trimmingCharacters(in: .whitespacesAndNewlines) }

    enum K: String, CodingKey { case enabled, provider, model, models, endpoint, customURL, previewBeforeSend }

    // Settings saved by 0.3 and earlier (one model, three providers) still load.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        provider = (try c.decodeIfPresent(String.self, forKey: .provider)).flatMap(AIProvider.init(rawValue:)) ?? .apple
        models = try c.decodeIfPresent([String: String].self, forKey: .models) ?? [:]
        if let old = try c.decodeIfPresent(String.self, forKey: .model), !old.isEmpty, models[provider.rawValue] == nil { models[provider.rawValue] = old }
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        customURL = try c.decodeIfPresent(String.self, forKey: .customURL) ?? ""
        previewBeforeSend = try c.decodeIfPresent(Bool.self, forKey: .previewBeforeSend) ?? true
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(provider.rawValue, forKey: .provider)
        try c.encode(models, forKey: .models)
        try c.encode(endpoint, forKey: .endpoint)
        try c.encode(customURL, forKey: .customURL)
        try c.encode(previewBeforeSend, forKey: .previewBeforeSend)
    }

    /// Where the text goes, in plain words, for the preview, the answer and the Privacy Center.
    public var destination: String {
        switch provider.method {
        case .onMac: return "\(provider.title) on this Mac"
        case .plan: return "\(provider.company ?? "") through your \(provider == .codex ? "ChatGPT" : "Claude") plan"
        case .apiKey:
            let host = URLComponents(string: apiBase)?.host ?? apiBase
            return "\(provider.company ?? provider.title) (\(host))"
        }
    }

    /// Host for the send log.
    public var logHost: String {
        switch provider.method {
        case .onMac: return provider == .apple ? "on device" : (URLComponents(string: resolvedEndpoint)?.host ?? "")
        case .plan: return provider == .codex ? "codex (ChatGPT plan)" : "claude (Claude plan)"
        case .apiKey: return URLComponents(string: apiBase)?.host ?? apiBase
        }
    }
}

/// API keys live in the login keychain, never in preferences or in the project.
public enum Keychain {
    public static let service = "com.framewright.lorewright.ai"
    public static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    public static func set(_ account: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // this Mac only: a key does not travel in a backup to another computer
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

public enum AIGate {
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case off, notLocal(String), badEndpoint(String), insecure(String), confidentialCloud
        public var description: String {
            switch self {
            case .off: return "The AI Helper is off. Turn it on in Settings > AI Helper."
            case .notLocal(let h): return "\(h) is not this Mac. A model on this Mac must run on this computer."
            case .badEndpoint(let e): return "“\(e)” is not a valid address."
            case .insecure(let e): return "“\(e)” must start with https://, so the text and your key are encrypted on the way. Plain http only works for a server on this Mac."
            case .confidentialCloud: return "This project is confidential: only a model on this Mac may read it. Choose one in Settings > AI Helper, or turn off Confidential project in Settings > Privacy."
            }
        }
    }

    static let loopback: Set<String> = ["127.0.0.1", "localhost", "::1"]

    /// The address a local model may be reached at, or why not. Only loopback hosts, no user info, http or https.
    public static func endpoint(_ text: String) -> Result<URL, Refusal> {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespaces)), let scheme = c.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let rawHost = c.host, !rawHost.isEmpty, let url = c.url else { return .failure(.badEndpoint(text)) }
        if c.user != nil || c.password != nil { return .failure(.badEndpoint(text)) }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard loopback.contains(host) else { return .failure(.notLocal(host)) }
        return .success(url)
    }

    /// The address an API request may go to: https, or plain http only to a server on this Mac. No user info.
    public static func apiAddress(_ text: String) -> Result<URL, Refusal> {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespaces)), let scheme = c.scheme?.lowercased(),
              let rawHost = c.host, !rawHost.isEmpty, c.user == nil, c.password == nil, let url = c.url else { return .failure(.badEndpoint(text)) }
        if scheme == "https" { return .success(url) }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if scheme == "http" && loopback.contains(host) { return .success(url) }
        return .failure(scheme == "http" ? .insecure(text) : .badEndpoint(text))
    }

    /// Whether a request may go out at all, and where (nil for Apple Intelligence and the plan programs).
    public static func check(_ s: AISettings, confidential: Bool) -> Result<URL?, Refusal> {
        guard s.enabled else { return .failure(.off) }
        switch s.provider.method {
        case .onMac:
            if s.provider == .apple { return .success(nil) }
            return endpoint(s.resolvedEndpoint).map { Optional($0) }
        case .plan:
            return confidential ? .failure(.confidentialCloud) : .success(nil)
        case .apiKey:
            if confidential { return .failure(.confidentialCloud) }
            return apiAddress(s.apiBase).map { Optional($0) }
        }
    }

    /// The self-test from MVP D3: every way out that must be closed is closed.
    public static func selftest() -> [(String, Bool)] {
        var on = AISettings(); on.enabled = true; on.provider = .ollama
        func refused(_ e: String) -> Bool { var s = on; s.endpoint = e; if case .failure = check(s, confidential: false) { return true }; return false }
        func allowed(_ e: String) -> Bool { !refused(e) }
        func ok(_ s: AISettings, _ conf: Bool) -> Bool { if case .success = check(s, confidential: conf) { return true }; return false }
        var apple = AISettings(); apple.enabled = true
        var lm = on; lm.provider = .lmstudio
        var openai = AISettings(); openai.enabled = true; openai.provider = .openai
        var plan = AISettings(); plan.enabled = true; plan.provider = .claudeCode
        func custom(_ u: String) -> Bool { var c = AISettings(); c.enabled = true; c.provider = .custom; c.customURL = u; return ok(c, false) }
        let confRefused: Bool = {
            guard case .failure(.confidentialCloud) = check(openai, confidential: true), case .failure(.confidentialCloud) = check(plan, confidential: true) else { return false }
            return true
        }()
        return [
            ("off by default", { if case .failure(.off) = check(AISettings(), confidential: false) { return true }; return false }()),
            ("Ollama on 127.0.0.1 allowed", allowed("http://127.0.0.1:11434")),
            ("LM Studio default allowed", ok(lm, true)),
            ("localhost and ::1 allowed", allowed("http://localhost:11434") && allowed("http://[::1]:11434")),
            ("local model on another host refused", refused("http://192.168.1.20:11434") && refused("https://api.anthropic.com") && refused("http://example.com")),
            ("look-alike hosts refused", refused("http://127.0.0.1.example.com") && refused("http://localhost.example.com:11434")),
            ("user info tricks refused", refused("http://localhost@example.com") && refused("http://user:pw@127.0.0.1:11434")),
            ("other schemes refused", refused("ftp://127.0.0.1") && refused("file:///etc/passwd") && refused("127.0.0.1:11434")),
            ("API key provider over https allowed", ok(openai, false) && ok(plan, false)),
            ("own server: https allowed, plain http and user info refused", custom("https://ai.example.edu/v1") && !custom("http://ai.example.edu/v1") && !custom("https://u:p@ai.example.edu/v1")),
            ("confidential: API and plan refused", confRefused),
            ("confidential: Apple on device allowed", ok(apple, true)),
        ]
    }
}
