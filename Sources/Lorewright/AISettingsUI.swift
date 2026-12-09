import SwiftUI
import AppKit
import LorewrightCore

// Settings > AI Helper, as in Passage: three ways (on this Mac, your ChatGPT or Claude plan, an API key), the provider,
// its model, the key in the Keychain, the sign-in command for a plan, and a connection test.

/// What this Mac offers: readiness per provider and the models each one lists.
final class AIStatus: ObservableObject {
    static let shared = AIStatus()
    @Published var ready: [AIProvider: (ok: Bool, message: String)] = [:]
    @Published var available: [AIProvider: [String]] = [:]
    @Published var loading = false
    @Published var status = ""
    @Published var statusOK: Bool?
    @Published var busy = false

    func hasKey(_ p: AIProvider) -> Bool { Keychain.get(p.rawValue) != nil }

    func detect(_ s: AISettings) {
        ready[.apple] = AIClient.appleStatus().map { (false, $0) } ?? (true, "Ready on this Mac.")
        for p in [AIProvider.ollama, .lmstudio] {
            var t = s; t.provider = p
            if p != s.provider { t.endpoint = "" }
            Task {
                let list = await AIClient.models(t)
                await MainActor.run {
                    self.available[p] = list
                    self.ready[p] = list.isEmpty ? (false, p == .ollama ? "Ollama is not running or has no models yet." : "LM Studio's server is not running or no model is loaded.")
                                                 : (true, "\(list.count) model\(list.count == 1 ? "" : "s") found.")
                }
            }
        }
        for p in [AIProvider.codex, .claudeCode] {
            Task {
                let st = await AIClient.planStatus(p)
                await MainActor.run { self.ready[p] = st }
            }
        }
        for p in AIProvider.list(.apiKey) where p != .custom {
            ready[p] = hasKey(p) ? (true, "Key saved in Keychain.") : (false, "No key yet.")
        }
        if s.provider == .custom { ready[.custom] = s.customURL.isEmpty ? (false, "No server address yet.") : (true, "Server address saved.") }
    }

    func loadModels(_ s: AISettings, then pick: @escaping ([String]) -> Void = { _ in }) {
        guard s.provider != .apple else { return }
        loading = true
        Task {
            let list = await AIClient.models(s)
            await MainActor.run { self.available[s.provider] = list; self.loading = false; pick(list) }
        }
    }
}

extension AppModel {
    /// Asked once per provider (and per server for your own one) before anything leaves this Mac. Nothing is asked on this Mac.
    func ensureAIConsent() -> Bool {
        let s = aiSettings
        guard let company = s.provider.company else { return true }
        var key = "aiConsent.\(s.provider.rawValue)"
        if s.provider == .custom { key += "." + (URLComponents(string: s.customURL)?.host?.lowercased() ?? "") }
        if UserDefaults.standard.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = s.provider == .custom ? "Send text to your server?" : "Send text to \(company)?"
        let terms = s.provider == .custom ? "The terms of whoever runs that server apply to what it receives." : "\(company)'s own terms and privacy policy apply to what it receives."
        a.informativeText = "When you ask the AI Helper or check a scene, Lorewright sends your question, the scene you are in and the Codex entries it names to \(company) through \(s.provider.title). Nothing else from the world is sent, and a confidential project is never sent. \(terms) You can switch to a model on this Mac or turn the helper off at any time in Settings > AI Helper."
        a.addButton(withTitle: "Allow")
        a.addButton(withTitle: "Don't Allow")
        NSApp.activate(ignoringOtherApps: true)
        let ok = a.runModal() == .alertFirstButtonReturn
        if ok { UserDefaults.standard.set(true, forKey: key) }
        return ok
    }
}

struct AIHelperSettings: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st = AIStatus.shared
    @State private var key = ""

    var s: AISettings { model.aiSettings }

    func update(_ f: (inout AISettings) -> Void) { var n = model.aiSettings; f(&n); model.aiSettings = n }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI Helper").font(LW.serif(26, .bold)).foregroundStyle(LW.text)
                Text("Optional. The helper answers questions about the scene you are in and checks a scene against the Codex. It reads only that scene and the Codex entries it names. Choose how it runs:")
                    .foregroundStyle(LW.text2)
                summary
                HStack(spacing: 10) { ForEach(AIMethod.allCases) { methodCard($0) } }
                if s.enabled { Card { details.frame(maxWidth: .infinity, alignment: .leading) } }
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Show what is sent before every request", isOn: Binding(get: { s.previewBeforeSend }, set: { v in update { $0.previewBeforeSend = v } }))
                            .toggleStyle(.checkbox)
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Confidential project").font(.callout.weight(.semibold))
                                Text("Only a model on this Mac may read \(model.store == nil ? "this world" : model.world.name). Your plan and API keys are refused for it. Saved inside the project.")
                                    .font(.caption).foregroundStyle(LW.text2)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { model.confidential }, set: { model.confidential = $0 })).toggleStyle(.switch).labelsHidden()
                                .disabled(model.store == nil)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { st.detect(s); if s.enabled { st.loadModels(s) } }
    }

    // MARK: what is chosen now

    var modelText: String {
        switch s.provider {
        case .apple: return "Apple on-device model"
        case .claudeCode: return s.model.isEmpty ? "Default of your plan" : s.model.capitalized
        default: return s.model.isEmpty ? "none chosen yet" : s.model
        }
    }

    var summary: some View {
        let p = s.provider, r = st.ready[p]
        let good = s.enabled && r?.ok == true
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: !s.enabled ? "power.circle" : good ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.title2).foregroundStyle(!s.enabled ? LW.text3 : good ? LW.accent : LW.lamp)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.enabled ? p.title : "AI Helper is off").font(.headline)
                        Text(!s.enabled ? "Nothing leaves this Mac." : good ? "Ready to use" : (r?.message ?? "Not checked yet. Press Test Connection."))
                            .font(.caption).foregroundStyle(LW.text2)
                    }
                    Spacer()
                    if s.enabled { Button("Turn Off") { update { $0.enabled = false } }.controlSize(.small) }
                }
                if s.enabled {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow { Text("Runs").foregroundStyle(LW.text3); Text(p.method.title) }
                        GridRow { Text("Model").foregroundStyle(LW.text3); Text(modelText) }
                        GridRow { Text("Sent out").foregroundStyle(LW.text3)
                            Text(p.company.map { "Your question, the scene and the Codex entries it names go to \($0)." } ?? "Nothing. It runs on this Mac.") }
                        if p.needsKey { GridRow { Text("Key").foregroundStyle(LW.text3); Text(st.hasKey(p) ? "Saved in your Keychain" : "Not saved yet") } }
                    }.font(.callout)
                }
                if !key.isEmpty {
                    Label("The key you typed is not saved yet. Press Save next to it.", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(LW.lamp)
                } else {
                    Label("Saved automatically. Every choice below applies as soon as you make it.", systemImage: "checkmark.circle").font(.caption).foregroundStyle(LW.text3)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: the three ways

    func methodCard(_ m: AIMethod) -> some View {
        let selected = s.enabled && s.provider.method == m
        let anyReady = AIProvider.list(m).contains { st.ready[$0]?.ok == true }
        return Button {
            if !selected {
                let p = AIProvider.list(m).first { st.ready[$0]?.ok == true } ?? AIProvider.list(m)[0]
                update { $0.enabled = true; $0.provider = p }
                st.status = ""; st.loadModels(model.aiSettings) { pick($0) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: m.icon).font(.title3).foregroundStyle(selected ? LW.accent : LW.text3)
                    Spacer()
                    if anyReady { Image(systemName: "checkmark.circle.fill").foregroundStyle(LW.accent).help("Something is ready to use") }
                }
                Text(m.title).font(.callout.weight(.semibold)).foregroundStyle(LW.text).multilineTextAlignment(.leading)
                Text(m.subtitle).font(.caption).foregroundStyle(LW.text2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? LW.accent.opacity(0.14) : LW.card))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? LW.accent : LW.text3.opacity(0.3), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Keep the chosen model when the provider still offers it, otherwise take the suggestion or the first one.
    func pick(_ list: [String]) {
        guard !list.isEmpty, s.provider != .claudeCode else { return }
        if s.model.isEmpty || !list.contains(s.model) { let m = list.contains(s.provider.suggestedModel) ? s.provider.suggestedModel : list[0]; update { $0.model = m } }
    }

    // MARK: the chosen provider

    @ViewBuilder var details: some View {
        let p = s.provider
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker(p.method == .apiKey ? "Provider" : "Use", selection: Binding(get: { s.provider }, set: { v in
                    update { $0.provider = v }; st.status = ""; st.loadModels(model.aiSettings) { pick($0) }
                })) {
                    ForEach(AIProvider.list(p.method)) { q in Text(q.title + (st.ready[q]?.ok == true ? "  \u{2713}" : "")).tag(q) }
                }.frame(maxWidth: 380)
                if p.method != .apiKey { Button { st.detect(s) } label: { Image(systemName: "arrow.clockwise") }.help("Check again") }
            }
            if let r = st.ready[p] {
                Label(r.message, systemImage: r.ok ? "checkmark.circle.fill" : "exclamationmark.circle").font(.callout).foregroundStyle(r.ok ? LW.accent : LW.lamp)
            }
            if !p.note.isEmpty { Text(p.note).font(.caption).foregroundStyle(LW.text2) }

            if p == .ollama || p == .lmstudio {
                TextField("Address", text: Binding(get: { s.endpoint }, set: { v in update { $0.endpoint = v } }), prompt: Text(p.defaultEndpoint))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                if case .failure(let why) = AIGate.endpoint(s.resolvedEndpoint) { Text(why.description).font(.caption).foregroundStyle(LW.danger) }
            }
            if p == .custom {
                TextField("Server address", text: Binding(get: { s.customURL }, set: { v in update { $0.customURL = v } }), prompt: Text("https://example.com/v1"))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 420).onSubmit { st.loadModels(s) { pick($0) } }
                if !s.customURL.isEmpty, case .failure(let why) = AIGate.apiAddress(s.customURL) { Text(why.description).font(.caption).foregroundStyle(LW.danger) }
            }
            if p.needsKey {
                HStack {
                    SecureField(st.hasKey(p) ? "Key saved in Keychain" : "Paste your \(p.title) API key", text: $key).textFieldStyle(.roundedBorder).onSubmit { save(p) }
                    Button("Save") { save(p) }.disabled(key.isEmpty)
                    if st.hasKey(p) { Button("Remove", role: .destructive) { Keychain.set(p.rawValue, nil); st.detect(s) } }
                }.frame(maxWidth: 560)
            }
            modelRow(p)
            HStack(spacing: 12) {
                if let url = p.getURL, st.ready[p]?.ok != true {
                    Button(p.needsKey ? "Get a Key" : "Get \(p.method == .plan ? (p == .codex ? "Codex" : "Claude Code") : p.title)") { NSWorkspace.shared.open(url) }
                }
                if p.method == .plan, st.ready[p]?.ok != true {
                    Button("Copy Sign-in Command") {
                        let cmd = p == .codex ? "codex login" : "claude auth login"
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string)
                        st.status = "Copied “\(cmd)”. Paste it in Terminal, sign in with your \(p == .codex ? "ChatGPT" : "Claude") account in the browser, then press the refresh button."
                        st.statusOK = nil
                    }
                }
                Spacer()
                Button("Test Connection") { test() }.disabled(st.busy)
                if st.busy { ProgressView().controlSize(.small) }
            }
            if !st.status.isEmpty {
                Label(st.status, systemImage: st.statusOK == true ? "checkmark.circle.fill" : st.statusOK == false ? "xmark.octagon.fill" : "info.circle")
                    .font(.callout).foregroundStyle(st.statusOK == true ? LW.accent : st.statusOK == false ? LW.danger : LW.text2)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Text(p.company == nil ? "Runs on this Mac: your world never leaves it."
                                  : "Only your question, the scene and the Codex entries it names go to \(p.company!). You are asked once before the first request, and every request is listed in Privacy.")
                .font(.caption).foregroundStyle(LW.text3)
        }
    }

    func save(_ p: AIProvider) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        Keychain.set(p.rawValue, k); key = ""
        st.detect(s); st.loadModels(s) { pick($0) }
    }

    @ViewBuilder func modelRow(_ p: AIProvider) -> some View {
        let list = st.available[p] ?? []
        switch p {
        case .apple:
            LabeledContent("Model", value: "Apple on-device model")
        case .claudeCode:
            Picker("Model", selection: Binding(get: { s.model }, set: { v in update { $0.model = v } })) {
                Text("Default of your plan (recommended)").tag("")
                ForEach(list, id: \.self) { Text($0.capitalized).tag($0) }
            }.frame(maxWidth: 380)
        default:
            HStack {
                if list.isEmpty {
                    TextField("Model", text: Binding(get: { s.model }, set: { v in update { $0.model = v } }),
                              prompt: Text(p.suggestedModel.isEmpty ? "model name" : p.suggestedModel)).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                } else {
                    Picker("Model", selection: Binding(get: { s.model }, set: { v in update { $0.model = v } })) {
                        if !list.contains(s.model) && !s.model.isEmpty { Text(s.model).tag(s.model) }
                        ForEach(list, id: \.self) { m in Text(m + (m.hasSuffix(":free") || m == "openrouter/free" ? "  (free)" : "")).tag(m) }
                    }.frame(maxWidth: 380)
                }
                Button { st.loadModels(s) { pick($0) } } label: { Image(systemName: "arrow.clockwise") }.help("Load the model list")
                if st.loading { ProgressView().controlSize(.small) }
            }
            if list.isEmpty && (p.isLocal || st.hasKey(p) || p == .openrouter) {
                Text(p.isLocal ? "No models found yet. Start the app and download a model, then press the refresh button."
                               : "The model list could not be read; type a model name instead.").font(.caption).foregroundStyle(LW.text3)
            }
        }
    }

    func test() {
        let cur = model.aiSettings
        if case .failure(let why) = AIGate.check(cur, confidential: model.store != nil && model.confidential) { st.status = why.description; st.statusOK = false; return }
        guard model.ensureAIConsent() else { st.status = "Not sent: permission was not given."; st.statusOK = false; return }
        st.busy = true; st.status = "Asking \(cur.provider.title) for a short reply…"; st.statusOK = nil
        let started = Date()
        let r = AIRequest(purpose: "connection test", system: "Reply with the single word OK.", user: "Connection test.", entities: [])
        Task { @MainActor in
            do {
                let a = try await AIClient.ask(r, settings: cur, confidential: false, world: model.world.name)
                st.status = "Working. \(cur.provider.title) answered “\(a.prefix(30))” in \(String(format: "%.1f", Date().timeIntervalSince(started))) s."
                st.statusOK = true
                st.ready[cur.provider] = (true, "Ready to use.")
            } catch {
                st.status = (error as? AIClient.Failure)?.description ?? error.localizedDescription
                st.statusOK = false
            }
            st.busy = false
        }
    }
}

/// The AI line in the Privacy Center: what is on and where it sends, with a way to Settings > AI Helper.
struct AIPrivacyCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.aiSettings
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI Helper").font(.callout.weight(.semibold))
                    Text(!s.enabled ? "Off. Nothing is sent."
                         : s.provider.company == nil ? "\(s.provider.title) on this Mac. Nothing leaves it."
                         : "\(s.destination). Your question, the scene and the Codex entries it names leave this Mac when you ask."
                    ).font(.caption).foregroundStyle(LW.text2)
                    if model.store != nil && model.confidential {
                        Text("This project is confidential: only a model on this Mac may read it.").font(.caption).foregroundStyle(LW.accent)
                    }
                }
                Spacer()
                Button("AI Helper Settings") { SettingsNav.open(.ai) }.controlSize(.small)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
