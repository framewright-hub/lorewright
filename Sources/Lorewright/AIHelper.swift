import SwiftUI
import AppKit
import LorewrightCore

// MARK: - AI Helper state (MVP D2, D3)

struct AIResult: Identifiable {
    let id = UUID()
    let question: String
    var answer: String
    let given: [String]
    var linked: [String]
    let provider: String
    var failed = false
}

extension AppModel {
    var aiSettings: AISettings {
        get { (UserDefaults.standard.data(forKey: "aiSettings")).flatMap { try? JSONDecoder().decode(AISettings.self, from: $0) } ?? AISettings() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "aiSettings"); objectWillChange.send() }
    }

    /// Confidential projects keep AI on this Mac only; the flag lives in world.json so it travels with the project.
    var confidential: Bool {
        get { world.raw["confidential"]?.bool ?? false }
        set { world.raw["confidential"] = .bool(newValue); saveWorld() }
    }

    func aiRequest(question: String, purpose: String) -> AIRequest {
        let sc = section == .manuscript ? selectedScene : nil
        return AIContext.request(world: world, scene: sc, question: question, purpose: purpose,
                                 day: sc.flatMap { calendar.day($0.date) } ?? worldDay)
    }

    /// Asks, after the preview when the author wants one.
    func askAI(_ question: String, purpose: String = "question") {
        commitLive()
        let r = aiRequest(question: question, purpose: purpose)
        if case .failure(let why) = AIGate.check(aiSettings, confidential: confidential) { message = why.description; return }
        if aiSettings.previewBeforeSend { aiPreview = r } else { send(r, question: question) }
    }

    func send(_ r: AIRequest, question: String) {
        aiPreview = nil
        let s = aiSettings, conf = confidential, name = world.name
        aiBusy = true
        Task { @MainActor in
            do {
                let a = try await AIClient.ask(r, settings: s, confidential: conf, world: name)
                aiResult = AIResult(question: question, answer: a, given: r.entities, linked: AIContext.linked(a, world: world), provider: s.provider.title)
            } catch {
                aiResult = AIResult(question: question, answer: (error as? AIClient.Failure)?.description ?? error.localizedDescription,
                                    given: r.entities, linked: [], provider: s.provider.title, failed: true)
            }
            aiBusy = false
        }
    }
}

struct FlagsResult: Identifiable {
    let id = UUID()
    let scene: String
    let flags: [AIClient.Flag]
    let asked: Int
    let provider: String
    var error: String?
}

extension AppModel {
    /// Check Scene: one short question per sentence that names a Codex entry, then a second look at each flag.
    func checkSceneWithAI() {
        commitLive()
        guard let sc = selectedScene else { return }
        if case .failure(let why) = AIGate.check(aiSettings, confidential: confidential) { message = why.description; return }
        let checks = AIContext.sentenceChecks(world: world, scene: sc, day: calendar.day(sc.date))
        guard !checks.isEmpty else { message = "No sentence in this scene names a Codex entry."; return }
        if aiSettings.previewBeforeSend { aiChecks = checks } else { runChecks(checks) }
    }

    func runChecks(_ checks: [AIContext.SentenceCheck]) {
        aiChecks = nil
        let s = aiSettings, conf = confidential, name = world.name, title = selectedScene?.title ?? ""
        aiBusy = true
        aiProgress = "Reading sentence 1 of \(checks.count)…"
        Task { @MainActor in
            do {
                let flags = try await AIClient.checkScene(checks, settings: s, confidential: conf, world: name) { i, n in
                    await MainActor.run { self.aiProgress = i < n ? "Reading sentence \(i + 1) of \(n)…" : nil }
                }
                aiFlags = FlagsResult(scene: title, flags: flags, asked: checks.count, provider: s.provider.title)
            } catch {
                aiFlags = FlagsResult(scene: title, flags: [], asked: checks.count, provider: s.provider.title,
                                      error: (error as? AIClient.Failure)?.description ?? error.localizedDescription)
            }
            aiBusy = false; aiProgress = nil
        }
    }
}

// MARK: - Card in the scene inspector

struct AIHelperCard: View {
    @EnvironmentObject var model: AppModel
    @State private var question = ""

    static let checkPrompt = AIContext.checkPrompt

    var body: some View {
        let s = model.aiSettings
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("AI Helper", systemImage: "sparkles").font(.headline)
                    Spacer()
                    Text(s.enabled ? "\(s.provider.title), on this Mac" : "Off").font(.caption).foregroundStyle(LW.text3)
                }
                if !s.enabled {
                    Text("Ask about this scene with a model on this Mac: Apple Intelligence, Ollama or LM Studio. Off until you turn it on.")
                        .font(.caption).foregroundStyle(LW.text2)
                    Button("Open Privacy Settings") { SettingsView.open(.privacy) }.controlSize(.small)
                } else {
                    Button { model.checkSceneWithAI() } label: { Label("Check Scene Against Codex", systemImage: "checklist") }
                        .controlSize(.small).disabled(model.aiBusy)
                    HStack {
                        TextField("Ask about this scene…", text: $question).textFieldStyle(.roundedBorder).onSubmit(ask)
                        Button("Ask", action: ask).controlSize(.small).disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || model.aiBusy)
                    }
                    if model.aiBusy { HStack { ProgressView().controlSize(.small); Text(model.aiProgress ?? "Thinking on this Mac…").font(.caption).foregroundStyle(LW.text2) } }
                    Text("Answers can be wrong. Nothing is changed in the Codex.").font(.caption2).foregroundStyle(LW.text3)
                }
            }
        }
    }

    func ask() {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        model.askAI(q)
    }
}

// MARK: - What is sent, before it is sent

struct AIPreviewSheet: View {
    @EnvironmentObject var model: AppModel
    let r: AIRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What the model will read").font(LW.serif(22, .bold))
            Text("Sent to \(model.aiSettings.provider.title) on this Mac (\(model.aiSettings.provider == .apple ? "on device" : AIGate.endpoint(model.aiSettings.resolvedEndpoint).map { $0.host ?? "" }.get(or: "?"))). \(r.entities.count) Codex entries, \(ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file)). Nothing leaves the Mac.")
                .font(.callout).foregroundStyle(LW.text2)
            ScrollView {
                Text(r.system + "\n\n" + r.user).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .background(LW.card, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Toggle("Show this before every request", isOn: Binding(get: { model.aiSettings.previewBeforeSend }, set: { v in var s = model.aiSettings; s.previewBeforeSend = v; model.aiSettings = s }))
                    .toggleStyle(.checkbox).font(.caption)
                Spacer()
                Button("Cancel") { model.aiPreview = nil }.keyboardShortcut(.cancelAction)
                Button("Send") { model.send(r, question: String(r.user.components(separatedBy: "Question: ").last ?? "")) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 720, height: 560)
    }
}

extension Result {
    func get(or fallback: Success) -> Success { (try? get()) ?? fallback }
}

// MARK: - Scene check: what is sent, and what came back

struct ChecksPreviewSheet: View {
    @EnvironmentObject var model: AppModel
    let checks: [AIContext.SentenceCheck]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What the model will read").font(LW.serif(22, .bold))
            Text("Lorewright asks \(model.aiSettings.provider.title) on this Mac about \(checks.count) sentences, one at a time, each with only the Codex entries it names. This is the first question. Nothing leaves the Mac.")
                .font(.callout).foregroundStyle(LW.text2)
            ScrollView {
                Text(checks[0].request.system + "\n\n" + checks[0].request.user).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .background(LW.card, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Toggle("Show this before every request", isOn: Binding(get: { model.aiSettings.previewBeforeSend }, set: { v in var s = model.aiSettings; s.previewBeforeSend = v; model.aiSettings = s }))
                    .toggleStyle(.checkbox).font(.caption)
                Spacer()
                Button("Cancel") { model.aiChecks = nil }.keyboardShortcut(.cancelAction)
                Button("Check \(checks.count) Sentences") { model.runChecks(checks) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 720, height: 560)
    }
}

struct FlagsSheet: View {
    @EnvironmentObject var model: AppModel
    let r: FlagsResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(r.error != nil ? "No answer" : "Worth a look", systemImage: r.error != nil ? "exclamationmark.triangle" : "sparkles").font(LW.serif(22, .bold))
                Spacer()
                Text("\(r.provider), on this Mac").font(.caption).foregroundStyle(LW.text3)
            }
            Text(r.error ?? (r.flags.isEmpty ? "The model found nothing against the Codex in \(r.asked) sentences of “\(r.scene)”."
                                              : "\(r.flags.count) of \(r.asked) sentences in “\(r.scene)” may disagree with the Codex. The model can be wrong: read each one yourself."))
                .font(.callout).foregroundStyle(LW.text2)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(r.flags) { f in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("“\(f.sentence)”").font(.system(size: 14, design: .serif)).textSelection(.enabled)
                            Text(f.reason).font(.callout).foregroundStyle(LW.text2).textSelection(.enabled)
                            FlowRow(items: f.entities) { id in
                                Button { model.aiFlags = nil; model.show(entity: id) } label: {
                                    Text(model.entity(id)?.name ?? id).font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(LW.accentBg, in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(LW.card, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            Text("Checked sentence by sentence; a sentence that needs another scene to judge is not caught. Nothing in the Codex was changed.")
                .font(.caption).foregroundStyle(LW.text3)
            HStack { Spacer(); Button("Done") { model.aiFlags = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 680, height: 560)
    }
}

// MARK: - The answer, with links to entries

struct AIAnswerSheet: View {
    @EnvironmentObject var model: AppModel
    let r: AIResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(r.failed ? "No answer" : "Answer", systemImage: r.failed ? "exclamationmark.triangle" : "sparkles").font(LW.serif(22, .bold))
                Spacer()
                Text("\(r.provider), on this Mac").font(.caption).foregroundStyle(LW.text3)
            }
            Text(r.question).font(.callout).foregroundStyle(LW.text2).lineLimit(3)
            ScrollView {
                Text(linkedText).font(.system(size: 14, design: .serif)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .background(LW.card, in: RoundedRectangle(cornerRadius: 12))
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "lorewright", let id = url.host { model.aiResult = nil; model.show(entity: id); return .handled }
                return .discarded
            })
            if !r.linked.isEmpty {
                Text("Entries in the answer").font(.caption.weight(.semibold)).foregroundStyle(LW.text3)
                FlowRow(items: r.linked) { id in
                    Button { model.aiResult = nil; model.show(entity: id) } label: {
                        Text(model.entity(id)?.name ?? id).font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(LW.accentBg, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            if !r.failed && r.linked.isEmpty {
                Text("The answer names no Codex entry, so check it against the Codex yourself.").font(.caption).foregroundStyle(LW.danger)
            }
            Text("The model read \(r.given.count) Codex entries for this scene. Answers can be wrong; nothing in the Codex was changed.")
                .font(.caption).foregroundStyle(LW.text3)
            HStack { Spacer(); Button("Done") { model.aiResult = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 640, height: 520)
    }

    /// Codex names in the answer become links that open the entry.
    var linkedText: AttributedString {
        var a = AttributedString(r.answer)
        let ns = r.answer as NSString
        for h in MentionIndex(entities: model.world.entities).scan(ns) {
            guard let range = Range(h.range, in: r.answer), let ar = Range(range, in: a) else { continue }
            a[ar].link = URL(string: "lorewright://\(h.entity)")
            a[ar].foregroundColor = LW.accent
            a[ar].underlineStyle = .single
        }
        _ = ns
        return a
    }
}

// MARK: - Privacy Center settings for AI (MVP D1)

struct AISettingsCard: View {
    @EnvironmentObject var model: AppModel
    @State private var models: [String] = []
    @State private var test = ""

    var body: some View {
        let s = model.aiSettings
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI on this Mac").font(.callout.weight(.semibold))
                        Text("Apple Intelligence, Ollama or LM Studio on this computer. Lorewright refuses any address that is not this Mac.").font(.caption).foregroundStyle(LW.text2)
                    }
                    Spacer()
                    Toggle("", isOn: bind(\.enabled)).toggleStyle(.switch).labelsHidden()
                }
                if s.enabled {
                    Picker("Model runs in", selection: bind(\.provider)) {
                        ForEach(AIProvider.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.frame(maxWidth: 360)
                    if s.provider == .apple {
                        Text(AIClient.appleStatus() ?? "The on-device model is ready.").font(.caption).foregroundStyle(AIClient.appleStatus() == nil ? LW.accent : LW.danger)
                    } else {
                        HStack {
                            TextField("Address", text: bind(\.endpoint), prompt: Text(s.provider.defaultEndpoint)).textFieldStyle(.roundedBorder).frame(width: 220)
                            if models.isEmpty {
                                TextField("Model", text: bind(\.model), prompt: Text(s.provider == .ollama ? "llama3.2" : "model id")).textFieldStyle(.roundedBorder).frame(width: 160)
                            } else {
                                Picker("", selection: bind(\.model)) { ForEach(models, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 200)
                            }
                            Button("Test Connection") { Task { await check() } }.controlSize(.small)
                        }
                        if case .failure(let why) = AIGate.endpoint(s.resolvedEndpoint) { Text(why.description).font(.caption).foregroundStyle(LW.danger) }
                        if !test.isEmpty { Text(test).font(.caption).foregroundStyle(LW.text2) }
                    }
                    if s.provider != .apple {
                        Text("Use a model of 7B or larger for scene checks. Models of 3B and under were not reliable in our tests.").font(.caption).foregroundStyle(LW.text3)
                    }
                    Toggle("Show what is sent before every request", isOn: bind(\.previewBeforeSend)).toggleStyle(.checkbox).font(.caption)
                }
                Divider()
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Confidential project").font(.callout.weight(.semibold))
                        Text("Only AI on this Mac may ever read this world, also in later versions with cloud AI. Saved inside the project.").font(.caption).foregroundStyle(LW.text2)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { model.confidential }, set: { model.confidential = $0 })).toggleStyle(.switch).labelsHidden()
                        .disabled(model.store == nil)
                }
            }
        }
        .task { if s.enabled && s.provider != .apple { models = await AIClient.models(s) } }
    }

    func bind<T>(_ kp: WritableKeyPath<AISettings, T>) -> Binding<T> {
        Binding(get: { model.aiSettings[keyPath: kp] }, set: { v in var s = model.aiSettings; s[keyPath: kp] = v; model.aiSettings = s })
    }

    func check() async {
        let s = model.aiSettings
        let found = await AIClient.models(s)
        models = found
        test = found.isEmpty ? "No \(s.provider.title) answered at \(s.resolvedEndpoint). Is it running?" : "\(s.provider.title) answered with \(found.count) model\(found.count == 1 ? "" : "s")."
        if !found.isEmpty && !found.contains(s.model) { var n = s; n.model = found[0]; model.aiSettings = n }
    }
}

struct SendLogCard: View {
    let records = SendLog.recent()

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label("Requests, last 30 days", systemImage: "network").font(.headline)
                Text("\(records.filter(\.leftThisMac).count) left this Mac").font(LW.serif(26, .bold))
                Text("\(records.filter { !$0.leftThisMac }.count) to AI on this Mac, \(records.filter(\.leftThisMac).count) update check\(records.filter(\.leftThisMac).count == 1 ? "" : "s") to GitHub. No analytics, no cloud AI in this version.")
                    .font(.caption).foregroundStyle(LW.text2)
                ForEach(records.prefix(6)) { r in
                    HStack {
                        Text(r.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(LW.text3).frame(width: 120, alignment: .leading)
                        Text("\(r.provider) · \(r.host) · \(r.purpose) · \(ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file))").font(.caption2)
                    }
                }
            }
        }
    }
}
