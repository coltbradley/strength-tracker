// The shared vectors (vectors/README.md) replayed against StrengthCore.
//
// Every file in /vectors is read unmodified and every vector in it is run:
// none is skipped, and a function with no Swift adapter is a failure. The
// comparison is the TypeScript's own: canonical text (sorted keys, no
// whitespace, the codec's tags), so -0 vs 0, an absent key vs null, and
// 1 vs 1.0000000000000002 are all mismatches.

import Foundation
import Testing
@testable import StrengthCore

/// The modules the TypeScript registry covers (pwa/src/lib/vectors/registry.ts).
let vectorModules = [
    "corrections", "displayLoad", "e1rm", "entries", "format", "fuzzy", "loadEntry", "loadStyle",
    "plates", "rpe", "sections", "sessionFocus", "sessionOrder", "setLoad", "setReceipt", "settings", "units",
]

@Suite("Shared vectors")
struct SharedVectorTests {
    @Test("every vector file has a Swift module and vice versa")
    func filesMatchRegistry() throws {
        #expect(try VectorFiles.moduleNames() == vectorModules.sorted())
        #expect(Set(vectorAdapters.keys) == Set(vectorModules))
    }

    @Test("replay", arguments: vectorModules)
    func replay(_ module: String) throws {
        let file = try VectorFiles.load(module)
        #expect(file.module == module)
        #expect(file.count == file.vectors.count, "the header's count must match the vectors")
        #expect(!file.vectors.isEmpty)

        var failures = 0
        var byFn: [String: Int] = [:]
        for (index, v) in file.vectors.enumerated() {
            byFn[v.fn, default: 0] += 1
            let expected = canonical(v.output)
            let actual: String
            do {
                guard let adapter = vectorAdapters[module]?[v.fn] else {
                    throw AdapterError("no Swift adapter for \(module).\(v.fn)")
                }
                actual = canonical(try adapter(v.input))
            } catch {
                actual = "adapter error: \(error)"
            }
            if actual != expected {
                failures += 1
                if failures <= 25 {
                    Issue.record("""
                        \(module).\(v.fn) #\(index) [\(v.tag)]
                          input:    \(canonical(.array(v.input)))
                          expected: \(expected)
                          actual:   \(actual)
                        """)
                }
            }
        }
        #expect(failures == 0, "\(failures) of \(file.vectors.count) \(module) vectors diverge (first 25 recorded above)")
        // Every function in the file was exercised.
        #expect(Set(byFn.keys).isSubset(of: Set(vectorAdapters[module]?.keys.map { $0 } ?? [])))
    }

    @Test("the codec's tags encode as the TypeScript encodes them")
    func codecTags() throws {
        #expect(canonical(.number(-0.0)) == #"{"$number":"-0"}"#)
        #expect(canonical(.number(.nan)) == #"{"$number":"NaN"}"#)
        #expect(canonical(.number(-.infinity)) == #"{"$number":"-Infinity"}"#)
        #expect(canonical(.undefined) == #"{"$undefined":true}"#)
        #expect(canonical(.object(["b": .null, "a": .number(1)])) == #"{"a":1,"b":null}"#)
        var p = VectorJSONParser(Data(#"[{"$number":"-0"},{"$undefined":true},{"$throws":{"name":"E"}}]"#.utf8))
        let v = try p.parseDocument()
        guard case let .array(items) = v, items.count == 3, case let .number(z) = items[0] else {
            Issue.record("parse failed: \(canonical(v))")
            return
        }
        #expect(z == 0 && z.sign == .minus)
        #expect(items[1] == .undefined)
        #expect(canonical(items[2]) == #"{"$throws":{"name":"E"}}"#)
    }

    @Test("JSNumber.string reprints every number in the vectors exactly", arguments: vectorModules)
    func numberText(_ module: String) throws {
        var parser = VectorJSONParser(try VectorFiles.data(module), collectNumberTexts: true)
        _ = try parser.parseDocument()
        var bad: [String] = []
        for text in parser.numberTexts {
            let d = Double(text)!
            if JSNumber.string(d) != text { bad.append("\(text) -> \(JSNumber.string(d))") }
        }
        #expect(!parser.numberTexts.isEmpty)
        #expect(bad.isEmpty, "\(bad.count) numbers print differently, e.g. \(bad.prefix(10))")
    }
}
