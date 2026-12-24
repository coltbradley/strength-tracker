// One answer of `sync_pull`, checked before any of it can touch the store
// (docs/superpowers/specs/2026-12-08-sync-pull-contract.md, sections 2 and 6).
//
// The page keeps the server's own text. Rows and the cursor are cut out of it
// by SQLite, never decoded and printed again, so a number is stored with the
// digits Postgres sent and a cursor goes back unchanged. What is decoded here
// is only what decides something: is this a page at all, and what kind.

import Foundation

/// The answer was not a page of the contract. Nothing of it was used.
public struct UnreadablePage: Error, Equatable, Sendable {
    public var message: String
}

public struct PullPage: Sendable {
    /// How many rows and tombstones it carries.
    public let changes: Int
    public let done: Bool
    public let reset: Bool
    /// `epoch`, `schema` or `retention`; for logs only, the action is the same.
    public let resetReason: String?
    /// The server's clock when it answered.
    public let at: String
    let text: String

    public init(_ body: Data) throws {
        guard let text = String(data: body, encoding: .utf8) else {
            throw UnreadablePage(message: "not UTF-8")
        }
        let head: Head
        do {
            head = try JSONDecoder().decode(Head.self, from: body)
        } catch {
            throw UnreadablePage(message: Self.reason(error))
        }
        // An empty cursor means "from the start": kept as a watermark it would
        // read the whole history again on every pull, for ever.
        guard head.reset || !head.cursor.isEmpty else {
            throw UnreadablePage(message: "a page without a cursor")
        }
        self.text = text
        changes = head.changes.count
        done = head.done
        reset = head.reset
        resetReason = head.reset_reason
        at = head.at
    }

    /// Where it went wrong, never what the row held.
    private static func reason(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return "not a page" }
        switch error {
        case .keyNotFound(let key, _): return "no \(key.stringValue)"
        case .typeMismatch(_, let c), .valueNotFound(_, let c):
            return "wrong type at \(c.codingPath.map(\.stringValue).joined(separator: "."))"
        default: return "not JSON"
        }
    }

    private struct Head: Decodable {
        var changes: [Change]
        var cursor: Cursor
        var done: Bool
        var reset: Bool
        var reset_reason: String?
        var at: String
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private struct Cursor: Decodable {
        var isEmpty: Bool
        init(from decoder: Decoder) throws {
            isEmpty = try decoder.container(keyedBy: AnyKey.self).allKeys.isEmpty
        }
    }

    /// `r` must be there: null is "delete this row", missing is a broken answer,
    /// and reading the second as the first would delete what it failed to send.
    private struct Change: Decodable {
        enum CodingKeys: String, CodingKey { case t, k, r }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            _ = try c.decode(String.self, forKey: .t)
            _ = try c.decode(String.self, forKey: .k)
            guard c.contains(.r) else {
                throw DecodingError.keyNotFound(CodingKeys.r, .init(codingPath: c.codingPath, debugDescription: ""))
            }
            if try !c.decodeNil(forKey: .r) {
                _ = try c.nestedContainer(keyedBy: AnyKey.self, forKey: .r)
            }
        }
    }
}
