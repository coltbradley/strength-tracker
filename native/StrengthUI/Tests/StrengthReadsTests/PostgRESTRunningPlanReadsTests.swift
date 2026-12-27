import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

/// Answers each request through `answer`, and keeps what was asked.
private final class PlanServer: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [URLRequest] = []
    private var answer: (URLRequest) -> (Int, String)
    private var offline = false

    init(_ answer: @escaping (URLRequest) -> (Int, String)) { self.answer = answer }

    func answers(_ next: @escaping (URLRequest) -> (Int, String)) {
        lock.lock(); defer { lock.unlock() }
        answer = next
        offline = false
    }

    func goOffline() {
        lock.lock(); defer { lock.unlock() }
        offline = true
    }

    var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return kept
    }

    func requests(to name: String) -> [URLRequest] { requests.filter { $0.url!.lastPathComponent == name } }

    var send: HTTPSend {
        { [self] req in try self.reply(req) }
    }

    private func reply(_ req: URLRequest) throws -> (Data, Int) {
        lock.lock(); defer { lock.unlock() }
        kept.append(req)
        if offline { throw URLError(.notConnectedToInternet) }
        let (status, body) = answer(req)
        return (Data(body.utf8), status)
    }
}

private final class Reports: ErrorReporter, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [ErrorEvent] = []
    func report(_ event: ErrorEvent) {
        lock.lock(); defer { lock.unlock() }
        kept.append(event)
    }
    var titles: [String] {
        lock.lock(); defer { lock.unlock() }
        return kept.map(\.title)
    }
}

private func planReads(_ server: PlanServer, cache: ReadCacheStore = InMemoryReadCache(), reporter: ErrorReporter = NoErrorReporter(),
                       token: @escaping @Sendable () async throws -> String = { subToken }) -> PostgRESTAnalysisReads {
    PostgRESTAnalysisReads(
        config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
        accessToken: token, cache: cache, send: server.send, now: { Date(timeIntervalSince1970: 1_000) },
        reporter: reporter, skewDelay: .zero
    )
}

private func query(_ req: URLRequest) -> [String: [String]] {
    let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
}

private func planJSON(_ id: String, revision: Int, confirmed: String = "null", dismissed: String = "null", withdrawn: String = "null") -> String {
    #"""
    {"id":"\#(id)","source_kind":"coach_text","source_label":"Hollis Running","covers_from":"2026-12-07","covers_to":"2026-12-20","revision":\#(revision),
     "unreadable":[{"item":"cut off in the screenshot","on":"2026-12-12"},{"item":"a note"}],"proposed_by":"coach","created_at":"2026-12-06T18:00:00+00:00",
     "confirmed_at":\#(confirmed),"effective_from":\#(confirmed == "null" ? "null" : #""2026-12-07""#),"dismissed_at":\#(dismissed),"withdrawn_at":\#(withdrawn)}
    """#
}

private let confirmedAt = #""2026-12-06T18:05:00+00:00""#
private let run = #"""
"position":0,"planned_on":"2026-12-08","title":"Hill repeats","description":null,"distance_km":null,"duration_min":49.5,"target":null,
"steps":[{"kind":"warm_up","duration_s":900},{"kind":"work","repeats":6,"duration_s":240,"target":"uphill"}],"source_labels":["key"]
"""#

/// The account's day is Sunday 13 December. `newest` and `confirmed` are what
/// the two plan queries find.
private func planAnswers(newest: String?, confirmed: String?, inForce: String = "[]") -> (URLRequest) -> (Int, String) {
    { req in
        let q = query(req)
        if let offset = q["offset"]?.first, offset != "0" { return (200, "[]") }
        switch req.url!.lastPathComponent {
        case "guardrail_today": return (200, #""2026-12-13""#)
        case "external_plans": return (200, "[\((q["confirmed_at"] == nil ? newest : confirmed) ?? "")]")
        case "v_external_plan_sessions": return (200, inForce)
        case "planned_efforts": return (200, "[{\"id\":\"e-1\",\(run)}]")
        case "external_plan_warnings":
            return (200, #"[{"rule":"spike_cap","outcome":"warn","reason":"Past your next step up.","planned_on":"2026-12-13","title":"Long run"},{"outcome":"warn","reason":"Talk to your running coach."}]"#)
        default: return (404, "{}")
        }
    }
}

private func accepted(_ data: String = #"{"id":"x"}"#, replayed: Bool = false) -> (Int, String) {
    (200, #"{"status":"accepted","data":\#(data),"replayed":\#(replayed)}"#)
}

private func object(_ data: Data?) throws -> NSDictionary {
    let bytes = try #require(data)
    return try #require(try JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
}

private func envelope(_ req: URLRequest) throws -> NSDictionary {
    try #require(try object(req.httpBody)["p_envelope"] as? NSDictionary)
}

private func failure(_ act: () async throws -> Void) async -> RunningPlanError? {
    do {
        try await act()
        return nil
    } catch {
        return error as? RunningPlanError
    }
}

private func draftOf(_ n: Int, supersedes: Int? = nil, runs: [RunContent], unreadable: [RunningPlan.Unread] = []) -> PlanDraft {
    PlanDraft(id: "00000000-0000-4000-8000-00000000090\(n)", supersedes: supersedes.map { "00000000-0000-4000-8000-00000000090\($0)" },
              sourceLabel: "Hollis Running", coversFrom: "2099-01-05", coversTo: "2099-01-11", runs: runs, unreadable: unreadable)
}

private func hills(_ labels: [String]) -> RunContent {
    RunContent(plannedOn: "2099-01-06", title: "Hill repeats", description: "Walk back down.",
               steps: [PlanStep(kind: "warm_up", durationS: 900), PlanStep(kind: "work", repeats: 6, durationS: 240, target: "uphill"),
                       PlanStep(kind: "cool_down", distanceM: 1500)], sourceLabels: labels)
}

/// No steps is said by leaving them out: the server refuses an empty list.
private let long = RunContent(plannedOn: "2099-01-11", title: "Long run", distanceKm: 24.5, durationMin: 150, target: "RPE 3", steps: [])

@Suite("PostgREST running plan: reads")
struct PostgRESTRunningPlanReadsTests {
    @Test("the week and the day are the account's, and a waiting draft comes with all its runs and its warnings")
    func reads() async throws {
        let server = PlanServer(planAnswers(
            newest: planJSON("p2", revision: 2), confirmed: planJSON("p1", revision: 1, confirmed: confirmedAt),
            inForce: "[{\"planned_effort_id\":\"e-0\",\"source_label\":\"Hollis Running\",\(run)}]"))
        let got = try #require(await planReads(server).runningPlan(week: 0))
        #expect(got.stale == nil)
        #expect(got.value.today == "2026-12-13" && got.value.weekStart == "2026-12-07")
        #expect(got.value.live?.id == "p1" && got.value.live?.effectiveFrom == "2026-12-07")
        #expect(got.value.runs.map(\.id) == ["e-0"] && got.value.runs.first?.sourceLabel == "Hollis Running")
        #expect(got.value.runs.first?.content.durationMin == 49.5 && got.value.runs.first?.content.steps?.last?.repeats == 6)
        #expect(got.value.draft?.id == "p2")
        #expect(got.value.draft?.unreadable == [.init(item: "cut off in the screenshot", on: "2026-12-12"), .init(item: "a note")])
        #expect(got.value.draftRuns.map(\.id) == ["e-1"] && got.value.draftRuns.first?.sourceLabel == "Hollis Running")
        #expect(got.value.warnings == [PlanWarning(reason: "Past your next step up.", plannedOn: "2026-12-13", title: "Long run"),
                                       PlanWarning(reason: "Talk to your running coach.")])

        #expect(query(server.requests(to: "guardrail_today")[0]) == ["p_user": ["user-1"]])
        #expect(query(server.requests(to: "external_plan_warnings")[0]) == ["p_plan_id": ["p2"]])
        let week = query(server.requests(to: "v_external_plan_sessions")[0])
        #expect(week["planned_on"] == ["gte.2026-12-07", "lte.2026-12-13"])
        #expect(query(server.requests(to: "planned_efforts")[0])["external_plan_id"] == ["eq.p2"])
        let plans = server.requests(to: "external_plans").map(query)
        #expect(plans.count == 2 && plans.allSatisfy { $0["order"] == ["revision.desc"] && $0["limit"] == ["1"] && $0["modality"] == ["eq.running"] })
        #expect(plans.compactMap { $0["confirmed_at"] } == [["not.is.null"]])
    }

    @Test("another week asks for that week's days")
    func offset() async throws {
        let server = PlanServer(planAnswers(newest: nil, confirmed: nil))
        let got = try #require(await planReads(server).runningPlan(week: -1))
        #expect(got.value == RunningPlanState(today: "2026-12-13", weekStart: "2026-11-30"))
        #expect(query(server.requests(to: "v_external_plan_sessions")[0])["planned_on"] == ["gte.2026-11-30", "lte.2026-12-06"])
        #expect(server.requests(to: "planned_efforts").isEmpty && server.requests(to: "external_plan_warnings").isEmpty)
    }

    @Test("a decided newest plan is no draft, and a withdrawn newest confirmed one is no live plan")
    func decided() async throws {
        let withdrawn = planJSON("p1", revision: 1, confirmed: confirmedAt, withdrawn: #""2026-12-10T08:00:00+00:00""#)
        for newest in [withdrawn, planJSON("p2", revision: 2, dismissed: #""2026-12-10T08:00:00+00:00""#)] {
            let got = try #require(await planReads(PlanServer(planAnswers(newest: newest, confirmed: withdrawn))).runningPlan(week: 0))
            #expect(got.value.live == nil && got.value.draft == nil && got.value.draftRuns.isEmpty)
        }
    }

    @Test("a Monday starts its own week and a Sunday ends one", arguments: [
        ("2026-12-07", "2026-12-07"), ("2026-12-13", "2026-12-07"), ("2027-01-01", "2026-12-28"), ("2028-03-01", "2028-02-28"),
    ])
    func weekStart(day: String, monday: String) {
        #expect(PostgRESTAnalysisReads.weekStart(of: day) == monday)
    }

    @Test("offline serves the saved week, and one part refused serves all of it")
    func stale() async throws {
        let server = PlanServer(planAnswers(newest: planJSON("p2", revision: 2), confirmed: nil))
        let reads = planReads(server)
        #expect(await reads.runningPlan(week: 0)?.stale == nil)
        server.goOffline()
        let saved = try #require(await reads.runningPlan(week: 0))
        #expect(saved.stale == .offline && saved.value.draft?.id == "p2")
        #expect(await reads.runningPlan(week: 1) == nil)
        server.answers { req in
            req.url!.lastPathComponent == "external_plan_warnings"
                ? (404, #"{"code":"P0002","message":"no such external plan"}"#)
                : planAnswers(newest: planJSON("p3", revision: 3), confirmed: nil)(req)
        }
        let refused = try #require(await reads.runningPlan(week: 0))
        #expect(refused.stale == .refused("no such external plan") && refused.value.draft?.id == "p2")
    }

    @Test("after a write lands, no week's saved answer from before it is served")
    func afterAWrite() async throws {
        let server = PlanServer(planAnswers(newest: planJSON("p2", revision: 2), confirmed: nil))
        let cache = InMemoryReadCache()
        let reads = planReads(server, cache: cache)
        _ = await reads.runningPlan(week: 0)
        _ = await reads.runningPlan(week: 1)

        // One that did not land changes nothing.
        server.goOffline()
        #expect(await failure { try await reads.confirmPlan(id: "p2") } == .offline)
        #expect(await reads.runningPlan(week: 1)?.stale == .offline)

        server.answers { _ in accepted() }
        try await reads.confirmPlan(id: "p2")
        server.goOffline()
        #expect(await reads.runningPlan(week: 0) == nil)
        #expect(await planReads(server, cache: cache).runningPlan(week: 1) == nil)
    }
}

@Suite("PostgREST running plan: writes")
struct PostgRESTRunningPlanWritesTests {
    /// native/fixtures/running-plan-mutations.json, which
    /// scripts/native-payload-replay.test.mjs applies to the real schema.
    static func fixture() throws -> [NSDictionary] {
        var url = URL(fileURLWithPath: #filePath)
        // StrengthReadsTests, Tests, StrengthUI, native.
        for _ in 0..<4 { url.deleteLastPathComponent() }
        let all = try object(try Data(contentsOf: url.appendingPathComponent("fixtures/running-plan-mutations.json")))
        return try #require(all["mutations"] as? [NSDictionary])
    }

    @Test("each act sends exactly the envelope the server was shown to take")
    func bodies() async throws {
        let server = PlanServer { _ in accepted() }
        let reads = planReads(server)
        let corrected = draftOf(2, supersedes: 1, runs: [hills(["key"]), long],
                                unreadable: [.init(item: "cut off in the screenshot", on: "2099-01-10"), .init(item: "a note at the bottom")])
        try await reads.importPlan(draftOf(1, runs: [hills([]), long]))
        try await reads.correctPlan(corrected)
        try await reads.confirmPlan(id: corrected.id)
        try await reads.withdrawPlan(id: corrected.id)
        try await reads.importPlan(draftOf(3, runs: [long]))
        try await reads.dismissPlan(id: draftOf(3, runs: []).id)

        let wanted = try Self.fixture()
        let sent = server.requests
        #expect(sent.count == wanted.count)
        var ids = Set<String>()
        for (req, want) in zip(sent, wanted) {
            #expect(req.url?.path == "/rest/v1/rpc/apply_mutation" && req.httpMethod == "POST")
            #expect(req.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(req.value(forHTTPHeaderField: "apikey") == "anon-placeholder")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(subToken)")
            #expect(try object(req.httpBody).count == 1)
            let got = try envelope(req)
            #expect(Set(got.allKeys.compactMap { $0 as? String }) == ["mutation_id", "name", "version", "client", "args"])
            #expect(got["name"] as? String == want["name"] as? String)
            #expect(got["version"] as? Int == 1)
            #expect(got["args"] as? NSDictionary == want["args"] as? NSDictionary, "\(String(describing: got["name"]))")
            ids.insert(try #require(got["mutation_id"] as? String))
        }
        #expect(ids.count == wanted.count && ids.allSatisfy { UUID(uuidString: $0) != nil })
    }

    @Test("a retry of one act has the same mutation id; another act, plan or content has its own")
    func mutationIds() async throws {
        let server = PlanServer { _ in accepted() }
        server.goOffline()
        let reads = planReads(server)
        #expect(await failure { try await reads.confirmPlan(id: "p1") } == .offline)
        server.answers { _ in accepted() }
        // As after a relaunch: nothing about the first try is kept.
        try await planReads(server).confirmPlan(id: "p1")
        try await reads.dismissPlan(id: "p1")
        try await reads.confirmPlan(id: "p2")
        var draft = draftOf(1, runs: [long])
        try await reads.importPlan(draft)
        draft.runs[0].title = "Longer run"
        try await reads.importPlan(draft)
        let ids = try server.requests.compactMap { try envelope($0)["mutation_id"] as? String }
        try #require(ids.count == 6)
        #expect(ids[0] == ids[1])
        #expect(Set(ids).count == 5)
        // Version 8, variant 10, whatever the content.
        #expect(ids.allSatisfy { $0.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", options: .regularExpression) != nil })
    }

    @Test("the server's reason is what the athlete reads; a broken table rule is said in other words", arguments: [
        ("that plan is already over", "That plan is already over."),
        ("a newer revision is live; withdraw that one", "A newer revision is live; withdraw that one."),
        (#"new row for relation "planned_efforts" violates check constraint "planned_efforts_title""#,
         "The server did not take one of the names, days or distances. Check them and try again."),
    ])
    func refused(said: String, shown: String) async throws {
        let body = try String(decoding: JSONSerialization.data(withJSONObject: [
            "status": "rejected", "code": "external_plan_refused", "message": said, "replayed": false,
        ] as [String: Any]), as: UTF8.self)
        let reports = Reports()
        let server = PlanServer { _ in (200, body) }
        #expect(await failure { try await planReads(server, reporter: reports).confirmPlan(id: "p1") } == .refused(shown))
        #expect(server.requests.count == 1)
        #expect(reports.titles.isEmpty)
    }

    @Test("a refusal the server only remembers is asked again under the next id")
    func rememberedRefusal() async throws {
        let server = PlanServer { _ in (500, "") }
        let first = try PostgRESTAnalysisReads.planMutationId("confirm_external_plan", JSONEncoder().encode(["id": "p1"]))
        server.answers { req in
            (try? envelope(req)["mutation_id"] as? String) == first
                ? (200, #"{"status":"rejected","code":"external_plan_refused","message":"no","replayed":true}"#) : accepted()
        }
        try await planReads(server).confirmPlan(id: "p1")
        #expect(server.requests.count == 2)
    }

    @Test("a draft id that landed earlier with other content is not reported as saved")
    func landedEarlier() async throws {
        let created = #"{"id":"x","created":false}"#
        let server = PlanServer { _ in accepted(created) }
        let error = await failure { try await planReads(server).importPlan(draftOf(1, runs: [long])) }
        #expect(error == .refused("An earlier version of this draft was already saved. Check it, then make your change again."))
        // The first try's own answer, read again, is a success.
        server.answers { _ in accepted(created, replayed: true) }
        try await planReads(server).importPlan(draftOf(1, runs: [long]))
    }

    @Test("every other answer is a plain sentence, and is reported by name only", arguments: [
        (200, #"{"status":"retry","code":"parent_missing","replayed":false}"#, "That plan is no longer there.", 0),
        (200, #"{"status":"retry","code":"40001","message":"x","replayed":false}"#, PostgRESTAnalysisReads.planServerFault, 1),
        (200, #"{"status":"rejected","code":"invalid_args","message":"unknown key","replayed":false}"#, PostgRESTAnalysisReads.planServerFault, 1),
        (200, #"{"status":"unsupported","code":"unknown_mutation","replayed":false}"#, "This version of the app cannot do that. Check for an update.", 1),
        (503, "", PostgRESTAnalysisReads.planServerFault, 1),
        (200, "[]", "The server gave an answer this version cannot read. Check the plan before you try again.", 1),
    ])
    func otherAnswers(status: Int, body: String, shown: String, reported: Int) async {
        let reports = Reports()
        let server = PlanServer { _ in (status, body) }
        #expect(await failure { try await planReads(server, reporter: reports).withdrawPlan(id: "p1") } == .refused(shown))
        #expect(reports.titles.count == reported)
    }

    @Test("no session, no network and a clock that disagrees")
    func session() async throws {
        let server = PlanServer { _ in (401, #"{"message":"JWT expired"}"#) }
        #expect(await failure { try await planReads(server).confirmPlan(id: "p1") } == .signedOut)
        #expect(server.requests.count == 1)
        #expect(await failure { try await planReads(server, token: { throw TokenUnavailable.signedOut }).confirmPlan(id: "p1") } == .signedOut)
        #expect(await failure { try await planReads(server, token: { throw TokenUnavailable.noAnswer }).confirmPlan(id: "p1") } == .offline)
        #expect(await failure { try await planReads(server, token: { throw URLError(.timedOut) }).confirmPlan(id: "p1") } == .offline)
        #expect(await failure { try await planReads(server, token: { throw TokenUnavailable.refused("No.") }).confirmPlan(id: "p1") } == .refused("No."))
        #expect(server.requests.count == 1, "nothing is sent without a token")
        server.answers { _ in (401, #"{"message":"JWT issued at future"}"#) }
        #expect(await failure { try await planReads(server).confirmPlan(id: "p1") } == .signedOut)
        #expect(server.requests.count == 3, "asked once more")
    }

    @Test("a correction names the draft it replaces, or is not sent")
    func correctionNeedsADraft() async {
        let server = PlanServer { _ in accepted() }
        #expect(await failure { try await planReads(server).correctPlan(draftOf(1, runs: [long])) } == .refused("There is no draft to correct."))
        #expect(server.requests.isEmpty)
    }
}

@Suite("Running plan workout files")
struct RunningPlanFilesTests {
    @Test("the file goes as it is, with its name, and each result comes back as read or why not")
    func files() async throws {
        let server = PlanServer { _ in
            (200, #"""
            {"mode":"plan-files","source_ref":"ab","skipped":0,"results":[
             {"name":"2026-12-08 hills.fit","status":"read","date_in_name":"2026-12-08","unreadable":["the target of step 2"],
              "session":{"title":"Hill repeats","distance_km":8.25,"steps":[{"kind":"work","repeats":6,"duration_s":240}]}},
             {"name":"easy.fit","status":"read","date_in_name":null,"unreadable":[],"session":{"title":"Easy"}},
             {"name":"tuesday.fit","status":"rejected","error":"this is a recorded activity, not a planned workout"},
             {"name":"cut.fit","status":"rejected","error":"FIT file failed its integrity check (CRC or size)"}]}
            """#)
        }
        let got = try await planReads(server).readPlanFiles(name: "Week 50 & more é.zip", data: Data([1, 2, 3]))
        #expect(got == [
            .read(name: "2026-12-08 hills.fit",
                  run: RunContent(plannedOn: "2026-12-08", title: "Hill repeats", distanceKm: 8.25, steps: [PlanStep(kind: "work", repeats: 6, durationS: 240)]),
                  unreadable: ["the target of step 2"]),
            .read(name: "easy.fit", run: RunContent(plannedOn: "", title: "Easy"), unreadable: []),
            .rejected(name: "tuesday.fit", why: "this is a recorded activity, not a planned workout"),
            .rejected(name: "cut.fit", why: "the file is damaged or incomplete"),
        ])
        let req = try #require(server.requests.first)
        #expect(req.httpMethod == "POST" && req.url?.path == "/functions/v1/endurance-sync/plan-files")
        #expect(query(req) == ["name": ["Week 50 & more é.zip"]])
        #expect(req.httpBody == Data([1, 2, 3]))
        #expect(req.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(subToken)")
    }

    @Test("a 422 with results is an answer about each file, not a failure")
    func noneRead() async throws {
        let server = PlanServer { _ in (422, #"{"results":[{"name":"a.fit","status":"rejected","error":"not a workout file"}]}"#) }
        #expect(try await planReads(server).readPlanFiles(name: "a.fit", data: Data([1])) == [.rejected(name: "a.fit", why: "not a workout file")])
    }

    @Test("refusals in the server's words, faults in ours", arguments: [
        (422, #"{"error":"No FIT workout file found."}"#, RunningPlanError.refused("No FIT workout file found.")),
        (429, #"{"error":"Daily limit reached: 60 requests."}"#, .refused("Daily limit reached: 60 requests.")),
        (503, #"{"error":"Could not check today's endurance sync budget."}"#, .refused(PostgRESTAnalysisReads.planServerFault)),
        (404, #"{"error":"Not found"}"#, .refused(PostgRESTAnalysisReads.planServerFault)),
        (401, #"{"error":"Sign in first"}"#, .signedOut),
    ])
    func refusals(status: Int, body: String, error: RunningPlanError) async {
        let server = PlanServer { _ in (status, body) }
        #expect(await failure { _ = try await planReads(server).readPlanFiles(name: "a.fit", data: Data([1])) } == error)
    }

    @Test("an empty or oversized file is not sent, and no answer is offline")
    func notSent() async {
        let server = PlanServer { _ in (200, #"{"results":[]}"#) }
        let reads = planReads(server)
        #expect(await failure { _ = try await reads.readPlanFiles(name: "a.fit", data: Data()) } == .refused("That file is empty."))
        let big = Data(count: PostgRESTAnalysisReads.planFileMaxBytes + 1)
        #expect(await failure { _ = try await reads.readPlanFiles(name: "a.zip", data: big) } == .refused("That file is too big. The most is 25 MB."))
        #expect(server.requests.isEmpty)
        server.goOffline()
        #expect(await failure { _ = try await reads.readPlanFiles(name: "a.fit", data: Data([1])) } == .offline)
    }
}

@Suite("The demo's running plan")
struct FixtureRunningPlanTests {
    @Test("there is a live plan with a run today, whatever day it is", arguments: 0..<7)
    func live(day: Int) async throws {
        let today = try #require(PostgRESTAnalysisReads.day("2026-12-07", plus: day))
        let state = await FixtureRunningPlan(today: today, draft: false).state(week: 0)
        #expect(state.today == today && state.weekStart == "2026-12-07")
        #expect(state.live?.revision == 2 && state.draft == nil && state.warnings.isEmpty)
        #expect(state.runs.contains { $0.content.plannedOn == today })
        let unread = try #require(state.live?.unreadable.first?.on)
        #expect(!state.runs.contains { $0.content.plannedOn == unread })
        #expect(Set(state.runs.map(\.id)).count == state.runs.count)
    }

    @Test("confirming the draft changes the next read from today on, and withdrawing ends it")
    func decide() async throws {
        let plan = FixtureRunningPlan(today: "2026-12-09", draft: true)
        let before = await plan.state(week: 0)
        let draft = try #require(before.draft)
        #expect(before.draftRuns.count == 5 && draft.unreadable.count == 1 && before.warnings.count == 1)

        var fixed = PlanDraft(id: "fixed", supersedes: draft.id, sourceLabel: "Coach H", coversFrom: draft.coversFrom, coversTo: draft.coversTo,
                              runs: before.draftRuns.map(\.content))
        fixed.runs[4].durationMin = 120
        try await plan.add(fixed, sourceKind: nil)
        try await plan.add(fixed, sourceKind: nil)
        let corrected = await plan.state(week: 0)
        #expect(corrected.draft?.id == "fixed" && corrected.draft?.sourceKind == draft.sourceKind && corrected.warnings.isEmpty)
        #expect(await failure { try await plan.confirm(draft.id) } != nil, "the replaced draft is spent")

        try await plan.confirm("fixed")
        let after = await plan.state(week: 0)
        #expect(after.live?.id == "fixed" && after.live?.effectiveFrom == "2026-12-09" && after.draft == nil)
        #expect(after.runs.map(\.sourceLabel) == ["Hollis Running", "Hollis Running", "Coach H", "Coach H", "Coach H"])

        try await plan.withdraw("fixed")
        let gone = await plan.state(week: 0)
        #expect(gone.live == nil && gone.runs.map(\.content.plannedOn) == ["2026-12-07", "2026-12-08"])
        #expect(await plan.state(week: -1).runs.count == 5)
    }

    @Test("one draft waits at a time, and Not this drops it")
    func waiting() async throws {
        let plan = FixtureRunningPlan(today: "2026-12-09", draft: true)
        let new = PlanDraft(id: "new", sourceLabel: "Coach H", coversFrom: "2026-12-14", coversTo: "2026-12-20",
                            runs: [RunContent(plannedOn: "2026-12-15", title: "Easy")])
        #expect(await failure { try await plan.add(new, sourceKind: "fit_workouts") } != nil)
        try await plan.dismiss("fixture-plan-3")
        #expect(await plan.state(week: 0).draft == nil)
        try await plan.add(new, sourceKind: "fit_workouts")
        #expect(await plan.state(week: 0).draft?.sourceKind == "fit_workouts")
    }

    @Test("an offline fixture refuses to write")
    func offline() async {
        #expect(await failure { try await FixtureReads(stale: .offline).confirmPlan(id: "fixture-plan-2") } == .offline)
    }
}
