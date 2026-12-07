// The shared-vector encoding (vectors/README.md, pwa/src/lib/vectors/codec.ts)
// read and written from Swift.
//
// A JSON value plus JavaScript's `undefined`, with the codec's tags decoded:
//   {"$undefined":true}                 -> .undefined
//   {"$number":"NaN"|"Infinity"|"-Infinity"|"-0"} -> .number(...)
// `$throws` stays an ordinary object; it only appears in outputs.
//
// Numbers are parsed from their text with Swift's correctly rounded
// `Double(String)`, and `canonical` prints them with `JSNumber.string`, so a
// vector's output and Swift's output are compared as the same canonical text
// the TypeScript compares (sorted keys, no whitespace).

import Foundation
@testable import StrengthCore

indirect enum JSValue: Sendable, Equatable {
    case undefined
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSValue])
    case object([String: JSValue])

    subscript(key: String) -> JSValue {
        if case let .object(o) = self { return o[key] ?? .undefined }
        return .undefined
    }

    /// Absent keys and `undefined` are different inputs, as in the README.
    func has(_ key: String) -> Bool {
        if case let .object(o) = self { return o[key] != nil }
        return false
    }
}

struct AdapterError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

extension JSValue {
    func num() throws -> Double {
        guard case let .number(n) = self else { throw AdapterError("expected a number, got \(canonical(self))") }
        return n
    }

    /// null and undefined are both "no value" here.
    func optNum() throws -> Double? {
        switch self {
        case .null, .undefined: return nil
        default: return try num()
        }
    }

    func int() throws -> Int {
        let n = try num()
        guard n.rounded() == n, Swift.abs(n) < 9.0e15 else { throw AdapterError("expected an integer, got \(n)") }
        return Int(n)
    }

    func str() throws -> String {
        guard case let .string(s) = self else { throw AdapterError("expected a string, got \(canonical(self))") }
        return s
    }

    func optStr() throws -> String? {
        switch self {
        case .null, .undefined: return nil
        default: return try str()
        }
    }

    func bool() throws -> Bool {
        guard case let .bool(b) = self else { throw AdapterError("expected a boolean, got \(canonical(self))") }
        return b
    }

    /// JavaScript truthiness of an optional boolean field (`skipped?`).
    func truthyBool() throws -> Bool {
        switch self {
        case .null, .undefined: return false
        default: return try bool()
        }
    }

    func arr() throws -> [JSValue] {
        guard case let .array(a) = self else { throw AdapterError("expected an array, got \(canonical(self))") }
        return a
    }

    func unit() throws -> LoadUnit {
        let s = try str()
        guard let u = LoadUnit(rawValue: s) else { throw AdapterError("not a unit: \(s)") }
        return u
    }

    func optUnit() throws -> LoadUnit? {
        switch self {
        case .null, .undefined: return nil
        default: return try unit()
        }
    }

    func entry() throws -> LoadEntryMode {
        let s = try str()
        guard let e = LoadEntryMode(rawValue: s) else { throw AdapterError("not a load entry: \(s)") }
        return e
    }

    func optEntry() throws -> LoadEntryMode? {
        switch self {
        case .null, .undefined: return nil
        default: return try entry()
        }
    }

    func setType() throws -> SetType {
        let s = try str()
        guard let t = SetType(rawValue: s) else { throw AdapterError("not a set type: \(s)") }
        return t
    }
}

// MARK: - canonical text

func canonical(_ v: JSValue) -> String {
    var out = ""
    write(v, into: &out)
    return out
}

private func write(_ v: JSValue, into out: inout String) {
    switch v {
    case .undefined: out += #"{"$undefined":true}"#
    case .null: out += "null"
    case let .bool(b): out += b ? "true" : "false"
    case let .number(n):
        if n.isNaN { out += #"{"$number":"NaN"}"# }
        else if n == .infinity { out += #"{"$number":"Infinity"}"# }
        else if n == -.infinity { out += #"{"$number":"-Infinity"}"# }
        else if n == 0 && n.sign == .minus { out += #"{"$number":"-0"}"# }
        else { out += JSNumber.string(n) }
    case let .string(s): out += jsonStringify(s)
    case let .array(a):
        out += "["
        for (i, x) in a.enumerated() {
            if i > 0 { out += "," }
            write(x, into: &out)
        }
        out += "]"
    case let .object(o):
        out += "{"
        // JavaScript sorts keys by UTF-16 code unit order.
        let keys = o.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
        for (i, k) in keys.enumerated() {
            if i > 0 { out += "," }
            out += jsonStringify(k)
            out += ":"
            write(o[k]!, into: &out)
        }
        out += "}"
    }
}

// MARK: - parsing

/// A minimal JSON reader that keeps every number's source text, so a test
/// can check that `JSNumber.string` reprints each one exactly.
struct VectorJSONParser {
    private let bytes: [UInt8]
    private var i = 0
    private(set) var numberTexts: [String] = []
    let collectNumberTexts: Bool

    init(_ data: Data, collectNumberTexts: Bool = false) {
        bytes = [UInt8](data)
        self.collectNumberTexts = collectNumberTexts
    }

    mutating func parseDocument() throws -> JSValue {
        let v = try value()
        skipWS()
        guard i == bytes.count else { throw AdapterError("trailing data at \(i)") }
        return v
    }

    private mutating func skipWS() {
        while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x0D || bytes[i] == 0x09 { i += 1 }
    }

    private mutating func value() throws -> JSValue {
        skipWS()
        guard i < bytes.count else { throw AdapterError("unexpected end") }
        switch bytes[i] {
        case UInt8(ascii: "{"): return try object()
        case UInt8(ascii: "["): return try array()
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): try literal("true"); return .bool(true)
        case UInt8(ascii: "f"): try literal("false"); return .bool(false)
        case UInt8(ascii: "n"): try literal("null"); return .null
        default: return try number()
        }
    }

    private mutating func literal(_ s: String) throws {
        let u = Array(s.utf8)
        guard i + u.count <= bytes.count, Array(bytes[i..<(i + u.count)]) == u else { throw AdapterError("bad literal at \(i)") }
        i += u.count
    }

    private mutating func number() throws -> JSValue {
        let start = i
        while i < bytes.count, "+-0123456789.eE".utf8.contains(bytes[i]) { i += 1 }
        let text = String(decoding: bytes[start..<i], as: UTF8.self)
        guard let d = Double(text) else { throw AdapterError("bad number \(text)") }
        if collectNumberTexts { numberTexts.append(text) }
        return .number(d)
    }

    private mutating func string() throws -> String {
        i += 1 // opening quote
        var scalars = String.UnicodeScalarView()
        var run = i
        func flush(_ end: Int) {
            if end > run { scalars.append(contentsOf: String(decoding: bytes[run..<end], as: UTF8.self).unicodeScalars) }
        }
        while i < bytes.count {
            let c = bytes[i]
            if c == UInt8(ascii: "\"") {
                flush(i)
                i += 1
                return String(scalars)
            }
            if c == UInt8(ascii: "\\") {
                flush(i)
                i += 1
                let e = bytes[i]
                i += 1
                switch e {
                case UInt8(ascii: "\""): scalars.append("\"")
                case UInt8(ascii: "\\"): scalars.append("\\")
                case UInt8(ascii: "/"): scalars.append("/")
                case UInt8(ascii: "b"): scalars.append("\u{08}")
                case UInt8(ascii: "f"): scalars.append("\u{0C}")
                case UInt8(ascii: "n"): scalars.append("\n")
                case UInt8(ascii: "r"): scalars.append("\r")
                case UInt8(ascii: "t"): scalars.append("\t")
                case UInt8(ascii: "u"):
                    var code = try hex4()
                    if code >= 0xD800 && code < 0xDC00, i + 1 < bytes.count, bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") {
                        i += 2
                        let low = try hex4()
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                    }
                    guard let s = Unicode.Scalar(code) else { throw AdapterError("lone surrogate in vector string") }
                    scalars.append(s)
                default: throw AdapterError("bad escape")
                }
                run = i
                continue
            }
            i += 1
        }
        throw AdapterError("unterminated string")
    }

    private mutating func hex4() throws -> UInt32 {
        guard i + 4 <= bytes.count, let v = UInt32(String(decoding: bytes[i..<(i + 4)], as: UTF8.self), radix: 16) else {
            throw AdapterError("bad \\u escape")
        }
        i += 4
        return v
    }

    private mutating func array() throws -> JSValue {
        i += 1
        var out: [JSValue] = []
        skipWS()
        if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
        while true {
            out.append(try value())
            skipWS()
            if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
            if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
            throw AdapterError("bad array at \(i)")
        }
    }

    private mutating func object() throws -> JSValue {
        i += 1
        var out: [String: JSValue] = [:]
        skipWS()
        if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(out) }
        while true {
            skipWS()
            guard bytes[i] == UInt8(ascii: "\"") else { throw AdapterError("bad key at \(i)") }
            let k = try string()
            skipWS()
            guard bytes[i] == UInt8(ascii: ":") else { throw AdapterError("missing colon at \(i)") }
            i += 1
            out[k] = try value()
            skipWS()
            if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
            if bytes[i] == UInt8(ascii: "}") { i += 1; break }
            throw AdapterError("bad object at \(i)")
        }
        return decodeTags(out)
    }

    private func decodeTags(_ o: [String: JSValue]) -> JSValue {
        if o.count == 1, o["$undefined"] != nil { return .undefined }
        if o.count == 1, case let .string(s)? = o["$number"] {
            switch s {
            case "NaN": return .number(.nan)
            case "Infinity": return .number(.infinity)
            case "-Infinity": return .number(-.infinity)
            case "-0": return .number(-0.0)
            default: break
            }
        }
        return .object(o)
    }
}

// MARK: - files

struct VectorFile {
    let module: String
    let count: Int
    let vectors: [Vector]
}

struct Vector {
    let module: String
    let fn: String
    let tag: String
    let input: [JSValue]
    let output: JSValue
}

enum VectorFiles {
    /// The repository's /vectors directory: STRENGTHCORE_VECTORS_DIR, else
    /// found from this file's path (native/StrengthCore/Tests/StrengthCoreTests).
    static var directory: URL {
        if let env = ProcessInfo.processInfo.environment["STRENGTHCORE_VECTORS_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("vectors", isDirectory: true)
    }

    static func moduleNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }
            .sorted()
    }

    static func data(_ module: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent("\(module).json"))
    }

    static func load(_ module: String) throws -> VectorFile {
        var parser = VectorJSONParser(try data(module))
        let doc = try parser.parseDocument()
        let vectors = try doc["vectors"].arr().map { v in
            Vector(
                module: try v["module"].str(),
                fn: try v["fn"].str(),
                tag: try v["tag"].str(),
                input: try v["input"].arr(),
                output: v["output"]
            )
        }
        return VectorFile(module: try doc["module"].str(), count: try doc["count"].int(), vectors: vectors)
    }
}
