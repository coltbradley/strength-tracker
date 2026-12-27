// A stored setting before it is parsed: any JSON value. The settings envelope
// keeps every value in this form, so a key this build does not know (a newer
// app's, or the PWA's own) is carried through a save untouched.

import Foundation

public enum SettingJSON: Equatable, Sendable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SettingJSON])
    case object([String: SettingJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([SettingJSON].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: SettingJSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(v): try c.encode(v)
        case let .number(v): try c.encode(v)
        case let .string(v): try c.encode(v)
        case let .array(v): try c.encode(v)
        case let .object(v): try c.encode(v)
        }
    }

    var object: [String: SettingJSON]? {
        if case let .object(o) = self { return o }
        return nil
    }

    /// Finite number inside [min, max], else nil (settings.ts `num`).
    func number(_ min: Double, _ max: Double) -> Double? {
        guard case let .number(n) = self, n.isFinite, n >= min, n <= max else { return nil }
        return n
    }

    /// In range first, then rounded (settings.ts `int`).
    func integer(_ min: Double, _ max: Double) -> Int? {
        number(min, max).map { Int(JSNumber.round($0)) }
    }
}
