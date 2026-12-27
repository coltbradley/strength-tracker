// JSON as it came: a Garmin summary goes on to the server unread, and Garmin's
// answers have no documented shape, so nothing here assumes one.

import Foundation

enum JSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null } else if let v = try? c.decode(Bool.self) { self = .bool(v) } else if let v = try? c.decode(Double.self) { self = .number(v) } else if let v = try? c.decode(String.self) { self = .string(v) } else if let v = try? c.decode([JSON].self) { self = .array(v) } else { self = .object(try c.decode([String: JSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): if let whole { try c.encode(whole) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    static func parse(_ data: Data) -> JSON? { try? JSONDecoder().decode(JSON.self, from: data) }
    static func text(_ v: String?) -> JSON { v.map(JSON.string) ?? .null }
    static func int(_ v: Int?) -> JSON { v.map { .number(Double($0)) } ?? .null }

    subscript(_ key: String) -> JSON? { if case .object(let o) = self { o[key] } else { nil } }
    var object: [String: JSON]? { if case .object(let o) = self { o } else { nil } }
    var array: [JSON] { if case .array(let a) = self { a } else { [] } }
    var string: String? { if case .string(let s) = self { s } else { nil } }
    var number: Double? { if case .number(let n) = self { n } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    /// The number when it has no fraction and a Double holds it exactly.
    var whole: Int? { number.flatMap { $0 == $0.rounded() && abs($0) < 9_007_199_254_740_992 ? Int($0) : nil } }
    /// An id, which Garmin sends as a number or as text.
    var id: String? { string ?? whole.map(String.init) }
}
