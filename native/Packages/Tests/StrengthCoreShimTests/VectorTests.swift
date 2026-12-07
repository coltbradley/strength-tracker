// Replays vectors/*.json (generated from the TypeScript) against the shim's
// functions. Every vector of every shimmed function must pass, unmodified.

import Foundation
import Testing
@testable import StrengthCoreShim

private let vectorsDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // StrengthCoreShimTests
    .deletingLastPathComponent() // Tests
    .deletingLastPathComponent() // Packages
    .deletingLastPathComponent() // native
    .deletingLastPathComponent() // repo
    .appendingPathComponent("vectors")

struct Vector {
    let fn: String
    let input: [Any]
    let output: Any
}

private func load(_ module: String) throws -> [Vector] {
    let data = try Data(contentsOf: vectorsDir.appendingPathComponent("\(module).json"))
    let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    return (root["vectors"] as! [[String: Any]]).map {
        Vector(fn: $0["fn"] as! String, input: $0["input"] as! [Any], output: $0["output"]!)
    }
}

/// Decodes the vector codec: {"$number": "NaN"} etc.; {"$undefined": true} -> nil.
private func num(_ v: Any?) -> Double? {
    if let n = v as? NSNumber { return n.doubleValue }
    if let s = v as? String { return Double(s) }
    if let d = v as? [String: Any] {
        if let s = d["$number"] as? String {
            switch s {
            case "NaN": return .nan
            case "Infinity": return .infinity
            case "-Infinity": return -.infinity
            case "-0": return -0.0
            default: return Double(s)
            }
        }
        return nil
    }
    return nil
}

private func str(_ v: Any?) -> String? { v as? String }

private func same(_ a: Double?, _ b: Any?) -> Bool {
    if b is NSNull || b == nil { return a == nil }
    guard let a, let bn = num(b) else { return false }
    return a == bn
}

@Test func buildSetLoadVectors() throws {
    var failures: [String] = []
    var count = 0
    for v in try load("setLoad") where v.fn == "buildSetLoad" {
        count += 1
        let arg = v.input[0] as! [String: Any]
        let unit = LoadUnit(rawValue: str(arg["typedUnit"]) ?? "")
        let entry = LoadEntryMode(rawValue: str(arg["loadEntry"]) ?? "")
        let out = v.output as! [String: Any]
        if let thrown = out["$throws"] as? [String: Any] {
            guard let unit, let entry else { continue } // enum errors are type-level in Swift
            do {
                _ = try buildSetLoad(typedValue: num(arg["typedValue"]) ?? .nan, typedUnit: unit, loadEntry: entry,
                                     maxTotalKg: num(arg["maxTotalKg"]))
                failures.append("expected throw \(thrown) for \(arg)")
            } catch let e as LoadIntegrityError {
                if e.code != thrown["code"] as? String { failures.append("code \(e.code) != \(thrown) for \(arg)") }
            }
            continue
        }
        guard let unit, let entry else { failures.append("bad enum \(arg)"); continue }
        do {
            let b = try buildSetLoad(typedValue: num(arg["typedValue"])!, typedUnit: unit, loadEntry: entry,
                                     maxTotalKg: num(arg["maxTotalKg"]))
            let ok = same(b.loadKg, out["load_kg"]) && b.loadEntry.rawValue == out["load_entry"] as? String
                && same(b.enteredLoad, out["entered_load"])
                && (b.enteredUnit?.rawValue == out["entered_unit"] as? String)
            if !ok { failures.append("\(arg) -> \(b) expected \(out)") }
        } catch {
            failures.append("\(arg) threw \(error), expected \(out)")
        }
    }
    #expect(count > 2000)
    #expect(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(10))")
}

@Test func isAcceptedAuthoredLoadVectors() throws {
    var failures: [String] = []
    for v in try load("setLoad") where v.fn == "isAcceptedAuthoredLoad" {
        let row = v.input[0] as! [String: Any]
        let table = AuthoredLoadTable(rawValue: (v.input.count > 1 ? v.input[1] as? String : nil) ?? "sets")!
        // A non-string enum value (a number, say) is not representable here.
        if let e = row["load_entry"], !(e is String || e is NSNull || e is [String: Any]) { continue }
        if let e = row["entered_unit"], !(e is String || e is NSNull || e is [String: Any]) { continue }
        let verdict = isAcceptedAuthoredLoad(
            loadKg: num(row["load_kg"]), loadEntry: str(row["load_entry"]),
            enteredLoad: num(row["entered_load"]), enteredUnit: str(row["entered_unit"]),
            loadPctTm: num(row["load_pct_tm"]), table: table)
        let out = v.output as! [String: Any]
        let expected: LoadVerdict = (out["ok"] as! Bool)
            ? .ok : .rejected(code: out["code"] as! String, message: out["message"] as! String)
        if verdict != expected { failures.append("\(row) -> \(verdict) expected \(expected)") }
    }
    #expect(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(10))")
}

@Test func displayVectors() throws {
    var failures: [String] = []
    for v in try load("displayLoad") {
        switch v.fn {
        case "formatLoad", "convertedLoadValue", "formatTyped":
            guard let unit = LoadUnit(rawValue: str(v.input[1]) ?? "") else { continue }
            let kg = num(v.input[0]) ?? .nan
            var typed: TypedValue?
            if v.input.count > 2, let opts = v.input[2] as? [String: Any],
               let t = opts["typed"] as? [String: Any], let tu = LoadUnit(rawValue: str(t["unit"]) ?? ""),
               let tv = num(t["value"]) {
                typed = TypedValue(value: tv, unit: tu)
            }
            switch v.fn {
            case "formatLoad":
                let got = formatLoad(kg, unit, typed: typed)
                if got != v.output as? String { failures.append("formatLoad \(v.input) -> \(got) expected \(v.output)") }
            case "convertedLoadValue":
                let got = convertedLoadValue(kg, unit)
                if !same(got, v.output) { failures.append("converted \(v.input) -> \(got) expected \(v.output)") }
            default:
                let got = formatTyped(kg, unit)
                if got != v.output as? String { failures.append("formatTyped \(v.input) -> \(got) expected \(v.output)") }
            }
        default: continue
        }
    }
    #expect(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(10))")
}

@Test func defaultLoadEntryVectors() throws {
    var failures: [String] = []
    for v in try load("loadEntry") where v.fn == "defaultLoadEntry" {
        let got = defaultLoadEntry(equipment: str(v.input[0]), name: str(v.input[1]) ?? "")
        if got.rawValue != v.output as? String { failures.append("\(v.input) -> \(got) expected \(v.output)") }
    }
    #expect(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(10))")
}

@Test func toTypedDisplayVectors() throws {
    var failures: [String] = []
    var n = 0
    for v in try load("units") where v.fn == "toTypedDisplay" {
        guard let unit = LoadUnit(rawValue: str(v.input[1]) ?? "") else { continue }
        n += 1
        let got = toTypedDisplay(num(v.input[0]) ?? .nan, unit)
        if !same(got, v.output) && !(got.isNaN && num(v.output)?.isNaN == true) {
            failures.append("\(v.input) -> \(got) expected \(v.output)")
        }
    }
    #expect(n > 500)
    #expect(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(10))")
}
