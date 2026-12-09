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
        guard ensureAIConsent() else { return }
        if aiSettings.previewBeforeSend { aiPreview = r } else { send(r, question: question) }
    }

    func send(_ r: AIRequest, question: String) {
        aiPreview = nil
        let s = aiSettings, conf = confidential, name = world.name
        aiBusy = true
        Task { @MainActor in
            do {
                let a = try await AIClient.ask(r, settings: s, confidential: conf, world: name)
                aiResult = AIResult(question: question, answer: a, given: r.entities, linked: AIContext.linked(a, world: world), provider: s.destination)
            } catch {
                aiResult = AIResult(question: question, answer: (error as? AIClient.Failure)?.description ?? error.localizedDescription,
                                    given: r.entities, linked: [], provider: s.destination, failed: true)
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
        guard ensureAIConsent() else { return }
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
                aiFlags = FlagsResult(scene: title, flags: flags, asked: checks.count, provider: s.destination)
            } catch {
                aiFlags = FlagsResult(scene: title, flags: [], asked: checks.count, provider: s.destination,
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
                    Text(s.enabled ? (s.provider.isLocal ? "\(s.provider.title), on this Mac" : s.provider.title) : "Off").font(.caption).foregroundStyle(LW.text3).lineLimit(1)
                }
                if !s.enabled {
                    Text("Ask about this scene with a model on this Mac, your ChatGPT or Claude plan, or an API key. Off until you turn it on.")
                        .font(.caption).foregroundStyle(LW.text2)
                    Button("AI Helper Settings") { SettingsNav.open(.ai) }.controlSize(.small)
                } else {
                    Button { model.checkSceneWithAI() } label: { Label("Check Scene Against Codex", systemImage: "checklist") }
                        .controlSize(.small).disabled(model.aiBusy)
                    HStack {
                        TextField("Ask about this scene…", text: $question).textFieldStyle(.roundedBorder).onSubmit(ask)
                        Button("Ask", action: ask).controlSize(.small).disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || model.aiBusy)
                    }
                    if model.aiBusy { HStack { ProgressView().controlSize(.small); Text(model.aiProgress ?? (s.provider.isLocal ? "Thinking on this Mac…" : "Waiting for \(s.provider.title)…")).font(.caption).foregroundStyle(LW.text2) } }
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
            Text("Sent to \(model.aiSettings.destination). \(r.entities.count) Codex entries, \(ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file)). \(model.aiSettings.provider.isLocal ? "Nothing leaves the Mac." : "This text leaves the Mac.")")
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
            Text("Lorewright asks \(model.aiSettings.destination) about \(checks.count) sentences, one at a time, each with only the Codex entries it names. This is the first question. \(model.aiSettings.provider.isLocal ? "Nothing leaves the Mac." : "These questions leave the Mac.")")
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
                Text(r.provider).font(.caption).foregroundStyle(LW.text3)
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
                Text(r.provider).font(.caption).foregroundStyle(LW.text3)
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

struct SendLogCard: View {
    let records = SendLog.recent()

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label("Requests, last 30 days", systemImage: "network").font(.headline)
                Text("\(records.filter(\.leftThisMac).count) left this Mac").font(LW.serif(26, .bold))
                let updates = records.filter { $0.leftThisMac && $0.purpose == "update check" }.count
                let cloud = records.filter { $0.leftThisMac && $0.purpose != "update check" }.count
                Text("\(records.filter { !$0.leftThisMac }.count) to AI on this Mac, \(cloud) to AI outside it, \(updates) update check\(updates == 1 ? "" : "s") to GitHub. No analytics.")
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
