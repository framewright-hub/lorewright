import Foundation

/// A scene: one Markdown file with a small front matter block (MVP A2).
public struct Scene: Identifiable, Equatable, Sendable {
    public var meta: [(key: String, value: String)]
    /// Words are counted when the text changes, not on every redraw.
    public var body: String { didSet { wordCount = Scene.countWords(body) } }
    public var fileName: String
    public private(set) var wordCount: Int

    public static func == (a: Scene, b: Scene) -> Bool {
        a.fileName == b.fileName && a.body == b.body && a.meta.map { "\($0.key)=\($0.value)" } == b.meta.map { "\($0.key)=\($0.value)" }
    }

    public subscript(_ key: String) -> String? {
        get { meta.first { $0.key == key }?.value }
        set {
            if let i = meta.firstIndex(where: { $0.key == key }) {
                if let v = newValue { meta[i].value = v } else { meta.remove(at: i) }
            } else if let v = newValue { meta.append((key, v)) }
        }
    }

    public var id: String { self["id"] ?? fileName }
    public var title: String { self["title"] ?? "Untitled Scene" }
    public var book: Int { Int(self["book"] ?? "1") ?? 1 }
    public var chapter: Int { Int(self["chapter"] ?? "1") ?? 1 }
    public var date: String? { self["date"] }
    public var place: String? { self["place"] }
    public var pov: String? { self["pov"] }
    public var present: [String] {
        get { (self["present"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        set { self["present"] = newValue.joined(separator: ", ") }
    }
    /// Position inside the chapter; scenes without it sort by id.
    public var order: Int? {
        get { self["order"].flatMap(Int.init) }
        set { self["order"] = newValue.map(String.init) }
    }

    /// The text without author notes (lines starting with "%% "): what the reader gets.
    public var proseBody: String {
        body.components(separatedBy: "\n").filter { !$0.hasPrefix("%% ") }.joined(separator: "\n")
    }

    static func countWords(_ body: String) -> Int {
        // Author notes ("%% " lines) are not counted.
        let prose = body.components(separatedBy: "\n").filter { !$0.hasPrefix("%% ") }.joined(separator: "\n")
        var n = 0, inWord = false
        for ch in prose.unicodeScalars {
            let letter = CharacterSet.letters.contains(ch) || ch == "'" || ch == "’"
            if letter && !inWord { n += 1 }
            inWord = letter
        }
        return n
    }

    public init(meta: [(key: String, value: String)], body: String, fileName: String) {
        self.meta = meta; self.body = body; self.fileName = fileName; self.wordCount = Scene.countWords(body)
    }

    public static func parse(_ text: String, fileName: String) -> Scene {
        let t = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard t.hasPrefix("---\n"), let end = t.range(of: "\n---\n", range: t.index(t.startIndex, offsetBy: 4)..<t.endIndex) else {
            return Scene(meta: [("id", (fileName as NSString).deletingPathExtension)], body: t, fileName: fileName)
        }
        let head = t[t.index(t.startIndex, offsetBy: 4)..<end.lowerBound]
        var meta: [(key: String, value: String)] = []
        for line in head.split(separator: "\n") {
            guard let c = line.firstIndex(of: ":") else { continue }
            meta.append((line[..<c].trimmingCharacters(in: .whitespaces), line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)))
        }
        var body = String(t[end.upperBound...])
        if body.hasPrefix("\n") { body.removeFirst() }
        return Scene(meta: meta, body: body, fileName: fileName)
    }

    public func serialized() -> String {
        "---\n" + meta.map { "\($0.key): \($0.value)" }.joined(separator: "\n") + "\n---\n\n" + body
    }
}

/// A world on disk: a folder (package) with world.json and manuscript/*.md. Readable without the app.
public final class ProjectStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public var worldURL: URL { url.appendingPathComponent("world.json") }
    public var manuscriptURL: URL { url.appendingPathComponent("manuscript", isDirectory: true) }
    public var snapshotsURL: URL { url.appendingPathComponent("snapshots", isDirectory: true) }

    public func loadWorld() throws -> World { try World.decode(Data(contentsOf: worldURL)) }

    public func loadScenes() throws -> [Scene] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: manuscriptURL.path) else { return [] }
        return try fm.contentsOfDirectory(atPath: manuscriptURL.path).filter { $0.hasSuffix(".md") }.sorted().map {
            Scene.parse(try String(contentsOf: manuscriptURL.appendingPathComponent($0), encoding: .utf8), fileName: $0)
        }
    }

    public func save(world: World) throws {
        try world.encoded().write(to: worldURL, options: .atomic)
    }

    public func save(scene: Scene) throws {
        try FileManager.default.createDirectory(at: manuscriptURL, withIntermediateDirectories: true)
        try Data(scene.serialized().utf8).write(to: manuscriptURL.appendingPathComponent(scene.fileName), options: .atomic)
    }

    /// Scene snapshot before a large change (MVP A4). Kept as plain files next to the manuscript.
    public func snapshot(scene: Scene, label: String) throws {
        let dir = snapshotsURL.appendingPathComponent(scene.id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(f.string(from: Date()))-\(label.replacingOccurrences(of: " ", with: "-")).md"
        try Data(scene.serialized().utf8).write(to: dir.appendingPathComponent(name), options: .atomic)
    }

    public func snapshots(of sceneID: String) -> [URL] {
        let dir = snapshotsURL.appendingPathComponent(sceneID, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".md") }.sorted(by: >).map { dir.appendingPathComponent($0) }
    }

    public static func create(at url: URL, world: World) throws -> ProjectStore {
        let s = ProjectStore(url: url)
        try FileManager.default.createDirectory(at: s.manuscriptURL, withIntermediateDirectories: true)
        try s.save(world: world)
        return s
    }
}

// MARK: removing a world from the Universum

public extension ProjectStore {
    enum TrashError: LocalizedError {
        case notAWorld
        public var errorDescription: String? { "This folder is not a Lorewright world (it has no world.json), so it was left alone." }
    }

    /// Whether two paths name the same world folder, whatever their trailing slash or links (/tmp is /private/tmp).
    static func samePlace(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Moves a whole world folder (manuscript, maps, backups) to the Trash, where it can be put back from.
    /// Only a folder holding a world.json is moved. Returns where it went. `trash` is the system Trash; tests pass their own.
    @discardableResult
    static func moveToTrash(_ url: URL, trash: (URL) throws -> URL? = { u in
        var out: NSURL?
        try FileManager.default.trashItem(at: u, resultingItemURL: &out)
        return out as URL?
    }) throws -> URL? {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue,
              FileManager.default.fileExists(atPath: url.appendingPathComponent("world.json").path) else { throw TrashError.notAWorld }
        return try trash(url)
    }
}
