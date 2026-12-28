// A coach's answer, parsed into a structure the app draws as native views
// (ST-158). Ported from pwa/src/lib/markdown.ts, whose reasoning holds here:
// the text comes from a model that has just read an uploaded screenshot or CSV,
// so it is never handed to anything that interprets markup. HTML has no meaning
// here; a tag is text.
//
// Beyond the web version: tables, links, headings of any level, and a numbered
// list keeps its first number. A link carries the host it really opens, so the
// view can show it beside the label; anything but http(s) stays literal text.

import Foundation

public enum CoachMarkdown {
    public enum Inline: Equatable, Sendable {
        case text(String)
        case bold(String)
        case italic(String)
        case code(String)
        /// `host` is where `url` goes, in ASCII, whatever the label claims.
        case link(label: String, url: URL, host: String)
    }

    public enum Block: Equatable, Sendable {
        case paragraph([Inline])
        case heading(level: Int, [Inline])
        case bullets([[Inline]])
        case numbered(start: Int, [[Inline]])
        /// Every row has as many cells as the header.
        case table(header: [[Inline]], rows: [[[Inline]]])
        case code(String)
    }

    // MARK: inline

    /// One pass, longest marker first. An unmatched marker stays literal, and
    /// emphasis never starts or ends inside a word, so `3*5 and 4*6` and
    /// `goblet_squat_set` survive.
    public static func inline(_ source: String) -> [Inline] {
        let c = Array(source)
        var out: [Inline] = []
        var text = ""
        var i = 0

        func flush() {
            if !text.isEmpty { out.append(.text(text)); text = "" }
        }
        /// The run between `count` markers at `i`, and the index after it.
        func span(_ marker: Character, _ count: Int, newlines: Bool) -> (String, Int)? {
            guard i + count < c.count, c[i..<(i + count)].allSatisfy({ $0 == marker }) else { return nil }
            var j = i + count
            while j < c.count, c[j] != marker, newlines || c[j] != "\n" { j += 1 }
            guard j > i + count, j + count <= c.count, c[j..<(j + count)].allSatisfy({ $0 == marker }) else { return nil }
            return (String(c[(i + count)..<j]), j + count)
        }
        func standsAlone(_ s: (String, Int)) -> Bool {
            func joins(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || ch == "_" || ch == "*" }
            if i > 0, joins(c[i - 1]) { return false }
            if s.1 < c.count, joins(c[s.1]) { return false }
            return s.0.first?.isWhitespace == false && s.0.last?.isWhitespace == false
        }

        while i < c.count {
            if c[i] == "*" || c[i] == "_" {
                if let s = span(c[i], 2, newlines: true), standsAlone(s) {
                    flush(); out.append(.bold(s.0)); i = s.1; continue
                }
                if let s = span(c[i], 1, newlines: false), standsAlone(s) {
                    flush(); out.append(.italic(s.0)); i = s.1; continue
                }
            } else if c[i] == "`", let s = span("`", 1, newlines: true) {
                flush(); out.append(.code(s.0)); i = s.1; continue
            } else if c[i] == "[", let (link, end) = link(c, at: i) {
                flush(); out.append(link); i = end; continue
            }
            text.append(c[i])
            i += 1
        }
        flush()
        return out
    }

    /// `[label](https://…)` at `start`, or nil when it is not a link we open.
    private static func link(_ c: [Character], at start: Int) -> (Inline, Int)? {
        var j = start + 1
        while j < c.count, c[j] != "]", c[j] != "[", c[j] != "\n" { j += 1 }
        guard j > start + 1, j + 1 < c.count, c[j] == "]", c[j + 1] == "(" else { return nil }
        let label = String(c[(start + 1)..<j])
        let from = j + 2
        var k = from
        while k < c.count, c[k] != ")", c[k] != "(", !c[k].isWhitespace { k += 1 }
        guard k > from, k < c.count, c[k] == ")", let (url, host) = webURL(String(c[from..<k])) else { return nil }
        return (.link(label: label, url: url, host: host), k + 1)
    }

    /// http(s) with a real host and no user part: `https://bank.com@evil.com`
    /// reads as one site and opens another.
    static func webURL(_ raw: String) -> (URL, String)? {
        guard let url = URL(string: raw), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              parts.user == nil, parts.password == nil,
              let host = parts.encodedHost?.lowercased(), !host.isEmpty, host.allSatisfy(\.isASCII) else { return nil }
        return (url, host)
    }

    // MARK: blocks

    public static func parse(_ source: String) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [Block] = []
        var para: [String] = []

        func flushPara() {
            guard !para.isEmpty else { return }
            blocks.append(.paragraph(inline(para.joined(separator: " "))))
            para = []
        }

        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            i += 1
            // Verbatim, and closed by the end of the text if nothing else does.
            if line.hasPrefix("```") {
                flushPara()
                var body: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[i])
                    i += 1
                }
                i += 1
                blocks.append(.code(body.joined(separator: "\n")))
            } else if line.isEmpty {
                flushPara()
            } else if let (level, title) = heading(line) {
                flushPara()
                blocks.append(.heading(level: level, inline(title)))
            } else if line.contains("|"), i < lines.count, isTableRule(lines[i], columns: cells(line).count) {
                flushPara()
                var rows = [cells(line)]
                i += 1
                while i < lines.count, lines[i].contains("|") {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                // A row longer than the header widens the table: no cell is dropped.
                let width = rows.map(\.count).max() ?? 0
                let full = rows.map { r in (r + Array(repeating: "", count: width - r.count)).map(inline) }
                blocks.append(.table(header: full[0], rows: Array(full.dropFirst())))
            } else if let item = bullet(line) {
                flushPara()
                if case .bullets(let items)? = blocks.last {
                    blocks[blocks.count - 1] = .bullets(items + [inline(item)])
                } else {
                    blocks.append(.bullets([inline(item)]))
                }
            } else if let (n, item) = number(line) {
                flushPara()
                if case .numbered(let start, let items)? = blocks.last {
                    blocks[blocks.count - 1] = .numbered(start: start, items + [inline(item)])
                } else {
                    blocks.append(.numbered(start: n, [inline(item)]))
                }
            } else {
                para.append(line)
            }
        }
        flushPara()
        return blocks
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), let title = afterSpace(line.dropFirst(level)) else { return nil }
        return (level, title)
    }

    private static func bullet(_ line: String) -> String? {
        guard let m = line.first, "-*+".contains(m) else { return nil }
        return afterSpace(line.dropFirst())
    }

    private static func number(_ line: String) -> (Int, String)? {
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        guard let n = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.first == "." || rest.first == ")", let item = afterSpace(rest.dropFirst()) else { return nil }
        return (n, item)
    }

    /// The text after a marker, which must be followed by white space.
    private static func afterSpace(_ s: Substring) -> String? {
        guard s.first?.isWhitespace == true else { return nil }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func cells(_ line: String) -> [String] {
        var out: [String] = []
        var cell = ""
        var escaped = false
        for ch in line.trimmingCharacters(in: .whitespaces) {
            if ch == "|", !escaped { out.append(cell); cell = ""; continue }
            if ch == "|" { cell.removeLast() } // the backslash that escaped it
            cell.append(ch)
            escaped = ch == "\\"
        }
        out.append(cell)
        out = out.map { $0.trimmingCharacters(in: .whitespaces) }
        if out.count > 1, out.first == "" { out.removeFirst() }
        if out.count > 1, out.last == "" { out.removeLast() }
        return out
    }

    /// `| --- | :--: |`, with as many columns as the header above it.
    private static func isTableRule(_ line: String, columns: Int) -> Bool {
        guard line.contains("|") else { return false }
        let rule = cells(line)
        return rule.count == columns && rule.allSatisfy { $0.contains("-") && $0.allSatisfy { "-:".contains($0) } }
    }
}
