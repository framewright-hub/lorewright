import AppKit
import CryptoKit
import Security
import SwiftUI
import LorewrightCore

/// Looks for a newer Lorewright on GitHub and installs it on request (same design as Passage).
///
/// Off until the writer turns it on in the Privacy Center. Installing means: download the release zip, compare its
/// SHA-256 with the checksum published next to it, check the Ed25519 signature made with Framewright's release key
/// (the public half is in Info.plist), unpack, check the bundle, then a small helper waits for the app to quit,
/// swaps the bundle and starts the new version. Worlds, backups and settings live outside the app and are kept.
final class Updater: ObservableObject {
    static let shared = Updater()
    static let repository = "framewright-hub/lorewright"
    static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases/latest")! }

    struct Release { let version: String; let notes: String; let zip: URL?; let checksum: URL?; let signature: URL? }
    enum Stage: Equatable { case idle, downloading, verifying, installing, failed(String) }

    @Published var status: String?
    @Published var release: Release?
    @Published var checking = false
    @Published var stage: Stage = .idle
    @Published var autoCheck: Bool = UserDefaults.standard.bool(forKey: "autoUpdateCheck") {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "autoUpdateCheck") }
    }

    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    var busy: Bool { stage == .downloading || stage == .verifying || stage == .installing }
    var lastCheck: Date? {
        let t = UserDefaults.standard.double(forKey: "lastUpdateCheck"); return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Only https downloads from this repository's releases on github.com are accepted, whatever the answer names.
    static func isReleaseAsset(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
            && url.path.hasPrefix("/\(repository)/releases/download/") && !url.path.contains("/../")
    }

    static func fetchLatest(_ done: @escaping (Release?, String?) -> Void) {
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("Lorewright", forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 10
        r.cachePolicy = .reloadIgnoringLocalCacheData
        SendLog.add(SendRecord(provider: "GitHub", host: "api.github.com", bytes: 0, purpose: "update check", world: "", leftThisMac: true))
        URLSession(configuration: .ephemeral).dataTask(with: r) { data, response, error in
            var found: Release?, message: String?
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { message = error.localizedDescription }
            else if code == 404 { message = "No releases published yet." }
            else if code != 200 { message = "GitHub answered with status \(code)." }
            else if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = json["tag_name"] as? String {
                let assets = (json["assets"] as? [[String: Any]]) ?? []
                func asset(_ suffix: String) -> URL? {
                    assets.first { ($0["name"] as? String)?.hasSuffix(suffix) == true }
                        .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:)).flatMap { isReleaseAsset($0) ? $0 : nil }
                }
                found = Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")), notes: (json["body"] as? String) ?? "",
                                zip: asset(".zip"), checksum: asset(".zip.sha256"), signature: asset(".zip.sig"))
            } else { message = "The answer from GitHub could not be read." }
            DispatchQueue.main.async { done(found, message) }
        }.resume()
    }

    func check(manual: Bool) {
        guard !checking else { return }
        checking = true
        if manual { status = "Checking…" }
        Updater.fetchLatest { [weak self] found, error in
            guard let self else { return }
            self.checking = false
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
            if let found, Updater.isNewer(found.version, than: Updater.appVersion) {
                self.release = found
                self.status = "Lorewright \(found.version) is available."
            } else if found != nil {
                self.release = nil
                self.status = "Lorewright \(Updater.appVersion) is the latest version."
            } else if manual {
                self.status = "Could not check for updates. \(error ?? "")"
            }
        }
    }

    /// At most one automatic check a day, and only when the writer turned it on.
    func checkAutomaticallyIfDue() {
        guard autoCheck, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastUpdateCheck") > 24 * 3600 else { return }
        check(manual: false)
    }

    func installAndRelaunch(before: @escaping () -> Void) {
        guard let release, !busy else { return }
        before()
        stage = .downloading
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = Updater.install(release) { s in DispatchQueue.main.async { self.stage = s } }
            DispatchQueue.main.async { if let failure { self.stage = .failed(failure) } else { NSApp.terminate(nil) } }
        }
    }

    /// The public half of the release key, put into Info.plist by scripts/build-app.sh from docs/release-key.pub.
    static var updateKey: String? {
        (Bundle.main.object(forInfoDictionaryKey: "LorewrightUpdateKey") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func ed25519Valid(_ data: Data, signature: String, publicKey: String) -> Bool {
        guard let k = Data(base64Encoded: publicKey.trimmingCharacters(in: .whitespacesAndNewlines)),
              let s = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: k) else { return false }
        return key.isValidSignature(s, for: data)
    }

    /// The whole installation, synchronous. Nil on success, otherwise why it stopped. Nothing is changed before every check passed.
    static func install(_ r: Release, progress: (Stage) -> Void) -> String? {
        let fm = FileManager.default
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else { return "Lorewright is not running from an app bundle." }
        if target.path.contains("/AppTranslocation/") { return "Move Lorewright to the Applications folder first, then update." }
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            return "The folder that holds Lorewright cannot be changed by this account. Download the update from the release page."
        }
        guard let key = updateKey else { return "This copy has no release key (a development build). Download the update from the release page." }
        guard let zipURL = r.zip, let sumURL = r.checksum, let sigURL = r.signature else { return "This release has no signed download for the app." }
        guard let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) else {
            return "Could not create a temporary folder."
        }
        var keepWork = false
        defer { if !keepWork { try? fm.removeItem(at: work) } }

        progress(.downloading)
        guard let zip = fetch(zipURL), let sum = fetch(sumURL), sum.count < 4096, let sumText = String(data: sum, encoding: .utf8),
              let sig = fetch(sigURL), sig.count < 1024, let sigText = String(data: sig, encoding: .utf8) else {
            return "The download failed. Check the connection and try again."
        }
        progress(.verifying)
        let expected = sumText.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init)?.lowercased() ?? ""
        let actual = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
        guard expected.count == 64, expected == actual else { return "The download does not match its checksum." }
        guard ed25519Valid(zip, signature: sigText, publicKey: key) else {
            return "The download is not signed with Framewright's release key, so it was not installed."
        }
        let file = work.appendingPathComponent("update.zip")
        guard (try? zip.write(to: file)) != nil, run("/usr/bin/ditto", ["-x", "-k", file.path, work.path]) == 0 else {
            return "The download could not be unpacked."
        }
        let fresh = work.appendingPathComponent("Lorewright.app")
        let kind = try? fresh.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard kind?.isDirectory == true, kind?.isSymbolicLink != true,
              let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String, isNewer(version, than: appVersion) else {
            return "The download is not a newer Lorewright."
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(fresh as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), nil) == errSecSuccess else {
            return "The app in the download has a broken code signature. Nothing was changed."
        }

        progress(.installing)
        let script = """
        n=0; while kill -0 "$1" 2>/dev/null; do sleep 0.2; n=$((n+1)); [ $n -gt 600 ] && exit 1; done
        rm -rf "$2.previous"
        if mv "$2" "$2.previous" && mv "$3" "$2"; then rm -rf "$2.previous"; else [ -d "$2" ] || mv "$2.previous" "$2"; fi
        rm -rf "$4"
        open "$2"
        exit 0
        """
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), target.path, fresh.path, work.path]
        guard (try? helper.run()) != nil else { return "The installer could not be started." }
        keepWork = true
        return nil
    }

    private static func fetch(_ url: URL) -> Data? {
        var r = URLRequest(url: url)
        r.setValue("Lorewright", forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 120
        var result: Data?
        let done = DispatchSemaphore(value: 0)
        URLSession(configuration: .ephemeral).dataTask(with: r) { data, response, _ in
            // a release zip is a few megabytes; anything near this is not one
            if (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count < 300_000_000 { result = data }
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

/// The update channel in the Privacy Center.
struct UpdatesCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var u = Updater.shared

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check for updates").font(.callout.weight(.semibold))
                        Text("Once a day, asks GitHub (api.github.com) whether a newer Lorewright exists. Sends no world data, only the request. Off until you turn it on.")
                            .font(.caption).foregroundStyle(LW.text2)
                    }
                    Spacer()
                    Toggle("", isOn: $u.autoCheck).toggleStyle(.switch).labelsHidden()
                }
                HStack(spacing: 10) {
                    Button("Check Now") { u.check(manual: true) }.controlSize(.small).disabled(u.checking || u.busy)
                    if let r = u.release {
                        Button("Install \(r.version) and Relaunch") { u.installAndRelaunch { model.flushSaves() } }.controlSize(.small).disabled(u.busy)
                        Button("Release Page") { NSWorkspace.shared.open(Updater.releasesPage) }.controlSize(.small)
                    }
                    if u.busy { ProgressView().controlSize(.small) }
                    Text(stageText ?? u.status ?? u.lastCheck.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "Version \(Updater.appVersion).")
                        .font(.caption).foregroundStyle(LW.text2)
                }
            }
        }
    }

    var stageText: String? {
        switch u.stage {
        case .idle: return nil
        case .downloading: return "Downloading…"
        case .verifying: return "Checking the checksum and Framewright's signature…"
        case .installing: return "Installing; Lorewright will start again."
        case .failed(let why): return why
        }
    }
}
