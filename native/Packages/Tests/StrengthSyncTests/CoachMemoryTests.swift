import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthSync

// What the coach remembers (#94): the owner's own reads and writes of coach_memory.

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

private func service(_ s: Script, token: String = "t") -> CoachMemoryService {
    CoachMemoryService(config: config, http: HTTPClient(anonKey: "anon", token: { token }, load: { try await s.load($0) },
                                                        wait: { _ in }))
}

private func row(_ id: String, _ kind: String = "injury", _ fact: String = "Sore knee", source: String = "extracted",
                 updated: String = "2026-12-02T10:00:00.123456+00:00") -> String {
    #"{"id":"\#(id)","kind":"\#(kind)","fact":"\#(fact)","source":"\#(source)","created_at":"2026-12-01T10:00:00+00:00","updated_at":"\#(updated)"}"#
}

private func memory(_ id: String = "m1", kind: CoachMemoryKind? = .injury, fact: String = "Sore knee", source: String? = "extracted",
                    created: String = "2026-12-01T10:00:00+00:00",
                    updated: String = "2026-12-02T10:00:00.123456+00:00") -> CoachMemory {
    CoachMemory(id: id, kind: kind, fact: fact, source: source, createdAt: created, updatedAt: updated)
}

private func query(_ r: URLRequest) -> [String: String] {
    let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

private func body(_ r: URLRequest) throws -> [String: String] {
    let data = try #require(r.httpBody)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
}

private func failure(_ work: () async throws -> Void) async -> CoachMemoryError? {
    do { try await work() } catch { return error as? CoachMemoryError }
    return nil
}

@Suite struct CoachMemoryTests {
    // MARK: reading

    @Test func readsOnlyTheOwnersRows() async throws {
        let s = Script([(200, "[\(row("m1")),\(row("m2", "vibe", "Something new", source: "elsewhere"))]")])
        let read = try await service(s).list(ownerId: "u1")
        #expect(read[0] == memory())
        #expect(read[1].kind == nil)
        #expect(read[1].fact == "Something new")
        #expect(read[1].sourceText == nil)
        let req = try #require(s.requests.first)
        #expect(req.httpMethod == "GET")
        #expect(req.url?.path == "/rest/v1/coach_memory")
        #expect(query(req)["user_id"] == "eq.u1")
        #expect(query(req)["select"] == "id,kind,fact,source,created_at,updated_at")
    }

    @Test func readsEveryPage() async throws {
        let full = (0..<CoachMemoryService.page).map { row("m\($0)") }.joined(separator: ",")
        let s = Script([(200, "[\(full)]"), (200, "[\(row("last"))]")])
        #expect(try await service(s).list(ownerId: "u1").count == CoachMemoryService.page + 1)
        #expect(query(s.requests[1])["offset"] == "\(CoachMemoryService.page)")
    }

    @Test func aFailedPageFailsTheRead() async {
        let full = (0..<CoachMemoryService.page).map { row("m\($0)") }.joined(separator: ",")
        let s = Script([(200, "[\(full)]"), (-1, "")])
        #expect(await failure { _ = try await service(s).list(ownerId: "u1") } == .unreachable)
    }

    @Test func whyAReadDidNotWork() async {
        let s = Script([(-1, ""), (503, "{}"), (200, "<html>"), (401, "{}"), (403, #"{"code":"42501","message":"denied"}"#)])
        for expected in [CoachMemoryError.unreachable, .unreachable, .unreachable, .signedOut, .refused("denied")] {
            #expect(await failure { _ = try await service(s).list(ownerId: "u1") } == expected)
        }
    }

    @Test func anotherAccountsTokenSendsNothing() async {
        let claims = Data(#"{"sub":"u2"}"#.utf8).base64EncodedString()
        let s = Script([])
        #expect(await failure { try await service(s, token: "h.\(claims).s").delete(memory(), ownerId: "u1") } == .signedOut)
        #expect(s.requests.isEmpty)
    }

    // MARK: correcting

    @Test func correctsTheVersionThatWasShown() async throws {
        let s = Script([(200, "[\(row("m1", "constraint", "Home gym only", updated: "2026-12-05T08:00:00+00:00"))]")])
        var draft = CoachMemoryDraft(memory())
        draft.fact = "  Home gym\nonly "
        draft.kind = .constraint
        let now = Date(timeIntervalSince1970: 1_796_457_600)
        let saved = try await service(s).correct(memory(), to: draft, ownerId: "u1", now: now)
        #expect(saved.fact == "Home gym only")
        #expect(saved.kind == .constraint)
        let req = try #require(s.requests.first)
        #expect(req.httpMethod == "PATCH")
        #expect(req.value(forHTTPHeaderField: "Prefer") == "return=representation")
        #expect(query(req)["id"] == "eq.m1")
        #expect(query(req)["user_id"] == "eq.u1")
        #expect(query(req)["updated_at"] == "eq.2026-12-02T10:00:00.123456+00:00")
        // An unescaped + would reach the server as a space.
        #expect(req.url?.absoluteString.contains("123456%2B00:00") == true)
        // Where it came from and whose it is are never written.
        let sent = try body(req)
        #expect(Set(sent.keys) == ["fact", "kind", "updated_at"])
        #expect(sent["fact"] == "Home gym only")
        #expect(sent["kind"] == "constraint")
        #expect(sent["updated_at"] == "2026-12-05T08:00:00.000Z")
    }

    @Test func anUnknownKindIsLeftAlone() async throws {
        let s = Script([(200, "[\(row("m1", "vibe", "New words"))]")])
        let old = memory(kind: nil)
        var draft = CoachMemoryDraft(old)
        draft.fact = "New words"
        _ = try await service(s).correct(old, to: draft, ownerId: "u1")
        #expect(try body(s.requests[0])["kind"] == nil)
    }

    @Test func aCorrectionThatMatchedNothingSaysWhy() async throws {
        var draft = CoachMemoryDraft(memory())
        draft.fact = "Mine"
        let changed = Script([(200, "[]"), (200, "[\(row("m1", "injury", "Theirs"))]")])
        #expect(await failure { _ = try await service(changed).correct(memory(), to: draft, ownerId: "u1") } == .changed(memory(fact: "Theirs")))
        #expect(changed.requests.map(\.httpMethod) == ["PATCH", "GET"])
        let gone = Script([(200, "[]"), (200, "[]")])
        #expect(await failure { _ = try await service(gone).correct(memory(), to: draft, ownerId: "u1") } == .gone)
        // The first try landed and only its answer was lost.
        let landed = Script([(200, "[]"), (200, "[\(row("m1", "injury", "Mine"))]")])
        #expect(try await service(landed).correct(memory(), to: draft, ownerId: "u1").fact == "Mine")
    }

    @Test func offlineIsSaidAndSentOnce() async {
        let s = Script([(-1, ""), (-1, "")])
        #expect(await failure { _ = try await service(s).correct(memory(), to: CoachMemoryDraft(memory()), ownerId: "u1") } == .unreachable)
        #expect(await failure { try await service(s).delete(memory(), ownerId: "u1") } == .unreachable)
        #expect(s.requests.count == 2)
        #expect(CoachMemoryError.unreachable.writeMessage.contains("nothing is kept to send later"))
    }

    // MARK: deleting

    @Test func deletesTheVersionThatWasShown() async throws {
        let s = Script([(200, "[\(row("m1"))]")])
        try await service(s).delete(memory(), ownerId: "u1")
        let req = try #require(s.requests.first)
        #expect(s.requests.count == 1)
        #expect(req.httpMethod == "DELETE")
        #expect(req.httpBody == nil)
        #expect(query(req)["id"] == "eq.m1")
        #expect(query(req)["user_id"] == "eq.u1")
        #expect(query(req)["updated_at"] == "eq.2026-12-02T10:00:00.123456+00:00")
    }

    @Test func alreadyGoneIsDeletedButChangedIsNot() async throws {
        try await service(Script([(200, "[]"), (200, "[]")])).delete(memory(), ownerId: "u1")
        let changed = Script([(200, "[]"), (200, "[\(row("m1", "injury", "Theirs"))]")])
        #expect(await failure { try await service(changed).delete(memory(), ownerId: "u1") } == .changed(memory(fact: "Theirs")))
    }

    // MARK: what the screen holds

    @Test func aFailedReadIsNeverNothingRemembered() {
        var list = CoachMemoryList()
        #expect(list.isLoading && !list.isEmpty)
        list.loaded(.failure(.unreachable))
        #expect(!list.isLoading && !list.isEmpty && list.problem == .unreachable)
        list.loaded(.success([]))
        #expect(list.isEmpty && list.problem == nil)
        // Empty earlier, and unreadable now, is not empty.
        list.loaded(.failure(.unreachable))
        #expect(!list.isEmpty)
    }

    @Test func aFailedRefreshKeepsWhatWasRead() {
        var list = CoachMemoryList()
        list.loaded(.success([memory()]))
        list.loaded(.failure(.refused("denied")))
        #expect(list.items == [memory()])
        #expect(list.problem == .refused("denied"))
    }

    @Test func groupedByKindLatestFirst() {
        var list = CoachMemoryList()
        list.loaded(.success([
            memory("a", kind: .context), memory("b", kind: nil), memory("c", updated: "2026-12-01T10:00:00+00:00"),
            memory("d", updated: "2026-12-03T10:00:00+00:00"),
        ]))
        #expect(list.sections.map(\.title) == ["Injuries", "Context", "Other"])
        #expect(list.sections[0].items.map(\.id) == ["d", "c"])
        list.corrected(memory("c", kind: .preference))
        #expect(list.sections.map(\.title) == ["Injuries", "Preferences", "Context", "Other"])
        list.deleted("a")
        #expect(list.sections.map(\.title) == ["Injuries", "Preferences", "Other"])
    }

    // MARK: words

    @Test func aDraftIsOneLineOfAtMost300() {
        var draft = CoachMemoryDraft(memory())
        #expect(!draft.canSave(over: memory()))
        draft.fact = " Sore  knee\n"
        #expect(!draft.canSave(over: memory()), "only the spacing differs")
        draft.fact = " \n "
        #expect(!draft.canSave(over: memory()))
        draft.fact = "a\u{0}b\u{2028}c"
        #expect(draft.cleaned == "ab c")
        draft.fact = String(repeating: "é", count: 300)
        #expect(draft.canSave(over: memory()))
        draft.fact += "x"
        #expect(draft.tooLong && !draft.canSave(over: memory()))
        draft = CoachMemoryDraft(memory())
        draft.kind = .context
        #expect(draft.canSave(over: memory()))
        // An emoji family is one character on screen and seven to Postgres.
        draft.fact = "👨‍👩‍👧‍👦"
        #expect(draft.length == 7)
        #expect(draft.cleaned == draft.fact)
    }

    @Test func whenItWasSavedAndChanged() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_GB")
        #expect(memory().dateText(calendar, locale: locale) == "Saved 1 Dec 2026, changed 2 Dec 2026")
        #expect(memory(updated: "2026-12-01T11:00:00+00:00").dateText(calendar, locale: locale) == "Saved 1 Dec 2026")
        #expect(memory(created: "?").dateText(calendar, locale: locale) == nil)
    }

    @Test func everySourceTheDatabaseAllowsHasWords() {
        for s in ["coach", "extracted", "checkin", "set_note"] { #expect(memory(source: s).sourceText != nil) }
    }
}

@Suite struct AssistantConnectionTests {
    @Test func theAddressIsThisBuildsServer() {
        #expect(AssistantConnection.address(config) == "https://example.supabase.co/functions/v1/mcp-server")
    }

    @Test func threeStepsEach() {
        #expect(AssistantConnection.clients.map(\.name) == ["Claude", "ChatGPT"])
        for c in AssistantConnection.clients { #expect(c.steps.count == 3) }
    }
}
