import Foundation

/// Loss-free JSON value. World data is kept as JSON objects so that fields the app does not know
/// yet survive a save unchanged.
public extension String {
    /// "ruledBy" -> "ruled by", for labels and messages.
    var humanized: String {
        var out = ""
        for ch in self {
            if ch.isUppercase, !out.isEmpty { out += " " + ch.lowercased() } else { out.append(ch) }
        }
        return out
    }
}

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n.rounded() == n && abs(n) < 1e15 { try c.encode(Int(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var number: Double? { if case .number(let n) = self { return n }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    public var stringArray: [String] { array?.compactMap(\.string) ?? [] }
}

/// A JSON object with typed accessors. Entities, facts and events are records.
public struct Record: Codable, Equatable, Identifiable, Sendable {
    public var raw: [String: JSONValue]
    public init(_ raw: [String: JSONValue]) { self.raw = raw }
    public init(from decoder: Decoder) throws { raw = try [String: JSONValue](from: decoder) }
    public func encode(to encoder: Encoder) throws { try raw.encode(to: encoder) }

    public subscript(_ key: String) -> String? {
        get { raw[key]?.string }
        set { raw[key] = newValue.map(JSONValue.string) ?? nil }
    }
    public func list(_ key: String) -> [String] { raw[key]?.stringArray ?? [] }
    public mutating func setList(_ key: String, _ v: [String]) { raw[key] = .array(v.map(JSONValue.string)) }

    public var id: String { self["id"] ?? "" }
    public var name: String { self["name"] ?? self["id"] ?? "" }
    public var kind: String { self["kind"] ?? "" }
    public var status: String { self["status"] ?? "canon" }
    public var isCanon: Bool { status == "canon" }
    public var aliases: [String] { list("aliases") }
}
