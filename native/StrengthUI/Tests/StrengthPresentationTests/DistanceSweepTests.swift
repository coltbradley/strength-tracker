// No screen writes a unit of distance by hand. Like the decimals sweeps for
// loads: the source is read, and a " km" or " m" in any text of it outside the
// formatter (Distances.swift) fails here, unless this file says why it may.

import Foundation
import Testing

@Suite("Units by hand")
struct DistanceSweepTests {
    /// File, text, why. Reads and GarminDelivery stay metric and are not swept.
    private static let allowed: [(file: String, text: String, why: String)] = [
        ("PlanImport.swift", "Distance, m", "a step is typed in metres in both, and says so"),
        ("PlanImport.swift", "Write the distance in metres, like 400, or leave it empty.", "the same field"),
        ("SettingsView.swift", "The log keeps kilograms either way.", "says that track reps stay in metres"),
        ("SkiPicture.swift", "km", "compares the setting's stored word"),
        ("RunMap.swift", "km", "a source and a tag of the map's style, never read by a person"),
        ("SkiStyle.swift", "km", "a layer of the map's style"),
        ("RunStatusLine.swift", "m", "the mark of a height in the server's text, which EnduranceText then words"),
        ("RunStatusLine.swift", "km", "the mark of a distance there"),
        ("AreaTrails.swift", "km", "a tag in the map's tiles; MapUnits words it"),
    ]

    private static let native = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardizedFileURL
    private static let folders = ["StrengthUI/Sources/StrengthPresentation", "StrengthUI/Sources/StrengthUI", "StrengthUI/Sources/StrengthStyle",
                                  "App/Sources", "Widgets", "Shared", "Mac/Sources"]

    private static func files() throws -> [URL] {
        try folders.flatMap { folder -> [URL] in
            let all = try #require(FileManager.default.enumerator(at: native.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            return all.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        }
    }

    /// A unit on its own, or after a number, an arrow or a slash.
    private static func hasUnit(_ text: String) -> Bool {
        text.range(of: #"(?<![A-Za-z_’'])(km|kmh|kph|m|mi|mph|ft|metres?|meters?|feet|kilomet(re|er)s?)(?![A-Za-z.=(_:])"#, options: .regularExpression) != nil
    }

    @Test("every distance, height, pace and speed is worded by the formatter")
    func byHand() throws {
        let files = try Self.files()
        #expect(files.count > 150)
        var used = Set<String>()
        for file in files where file.lastPathComponent != "Distances.swift" {
            let name = file.lastPathComponent
            for (line, text) in Literals.of(try String(contentsOf: file, encoding: .utf8)) where Self.hasUnit(text) {
                if let known = Self.allowed.first(where: { $0.file == name && ($0.text == text || $0.text.count > 10 && text.hasPrefix($0.text)) }) {
                    used.insert(known.file + known.text)
                } else {
                    Issue.record("\(name):\(line) writes a unit by hand: \"\(text)\". Use EnduranceText or DistanceUnit (Distances.swift).")
                }
            }
        }
        #expect(used.count == Self.allowed.count, "an allowance nobody needs any more")
    }

    @Test("no other file turns metres a second into kilometres an hour")
    func conversions() throws {
        for file in try Self.files() where file.lastPathComponent != "Distances.swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.range(of: #"[*/] ?(3\.6|1609|0\.3048|3\.28)"#, options: .regularExpression) == nil, "\(file.lastPathComponent)")
        }
    }

    @Test("the sweep reads what it should")
    func literals() {
        let source = "// \" km\"\nlet a = \"\\(x(\"12 m\")) km\" /* \" m\" */\nlet b = \"\"\"\n5 ft\n\"\"\""
        #expect(Literals.of(source).map(\.text) == ["12 m", "\u{1} km", "\n5 ft\n"])
        #expect(["\u{1} m", "/km", "km", "↑ m", "\u{1} km/h", "10 mph", "Raw metres,"].allSatisfy(Self.hasUnit))
        #expect(!["\u{1} min", "I’m", "distance_m", "km=", "mm", "name"].contains(where: Self.hasUnit))
    }
}

/// The texts of a Swift file; what is put into one is read as a text of its own.
private enum Literals {
    static func of(_ source: String) -> [(line: Int, text: String)] {
        let s = Array(source)
        var out: [(line: Int, text: String)] = [], i = 0, line = 1
        func has(_ word: String) -> Bool { i + word.count <= s.count && s[i..<i + word.count].elementsEqual(word) }
        func string() {
            let quote = has("\"\"\"") ? "\"\"\"" : "\"", start = line
            i += quote.count
            var text = ""
            while i < s.count {
                if has(quote) { i += quote.count; break }
                if has("\\(") {
                    i += 2
                    text.append("\u{1}")
                    var depth = 1
                    while i < s.count, depth > 0 {
                        if s[i] == "\"" { string(); continue }
                        if s[i] == "(" { depth += 1 } else if s[i] == ")" { depth -= 1 } else if s[i] == "\n" { line += 1 }
                        i += 1
                    }
                    continue
                }
                if s[i] == "\\", i + 1 < s.count { i += 2; continue }
                if s[i] == "\n" { line += 1 }
                text.append(s[i])
                i += 1
            }
            out.append((start, text))
        }
        while i < s.count {
            if has("//") { while i < s.count, s[i] != "\n" { i += 1 }; continue }
            if has("/*") { while i < s.count, !has("*/") { if s[i] == "\n" { line += 1 }; i += 1 }; i += 2; continue }
            if s[i] == "\"" { string(); continue }
            if s[i] == "\n" { line += 1 }
            i += 1
        }
        return out
    }
}
