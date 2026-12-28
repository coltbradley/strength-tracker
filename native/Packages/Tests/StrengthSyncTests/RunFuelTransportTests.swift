import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import StrengthStore
@testable import StrengthSync

private let gel = FuelProduct(id: "gel", label: "Gel", carbsG: 25)

private func transport(_ s: Script) -> PostgRESTTransport {
    PostgRESTTransport(config: SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon"), token: { "t" }, refresh: {},
                       load: { try await s.load($0) }, wait: { _ in })
}

@Suite struct RunFuelTransportTests {
    @Test func anAnswerIsTheFunctionCallAndNeverAnUpsert() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try RunFuelLog.save(log, RunFuelWrite(id: "w", activityId: "a", said: ["carbs_g": 75, "fluid_ml": nil], taps: [FuelTap(product: gel, count: 3)]))
        let s = Script([(204, "")]), queued = try log.all()[0]
        #expect(await transport(s).send(queued) == nil)
        let sent = try #require(s.requests.first)
        #expect(sent.url?.path == "/rest/v1/rpc/log_run_fuel" && sent.httpMethod == "POST")
        #expect(String(decoding: sent.httpBody ?? Data(), as: UTF8.self) == #"{"p_activity_id":"a","p_id":"w","p_said":{"carbs_g":75,"fluid_ml":null}}"#)
    }

    @Test func aServerWithoutTheFunctionHoldsItAndARefusalStays() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try RunFuelLog.save(log, RunFuelWrite(id: "w", activityId: "a", said: ["carbs_g": 75]), newProducts: [gel])
        let all = try log.all()
        let s = Script([(404, #"{"code":"PGRST202","message":"no function"}"#), (400, #"{"code":"PGRST204","message":"no column"}"#),
                        (400, #"{"code":"23514","message":"no"}"#)])
        #expect(await transport(s).send(all[1])?.held != nil)
        #expect(await transport(s).send(all[0])?.held != nil)
        let refused = await transport(s).send(all[1])
        #expect(refused?.held == nil && refused?.code == "23514")
    }

    @Test func productsAndSkipsIgnoreDuplicatesAndARemovalAsksForItsRow() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try RunFuelLog.change(log, retire: "old", add: gel)
        try RunFuelLog.skip(log, activityId: "a")
        let all = try log.all()
        let s = Script([(200, "[]"), (201, ""), (201, "")])
        #expect(await transport(s).send(all[0])?.code == "PGRST116")
        #expect(await transport(s).send(all[1]) == nil)
        #expect(await transport(s).send(all[2]) == nil)
        #expect(s.requests.map { $0.httpMethod } == ["PATCH", "POST", "POST"])
        #expect(s.requests.map { $0.url!.lastPathComponent } == ["fuel_presets", "fuel_presets", "report_prompts"])
        #expect(s.requests[1].value(forHTTPHeaderField: "Prefer")?.contains("ignore-duplicates") == true)
    }

    @Test func anotherAccountsAnswerIsNotSent() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try RunFuelLog.save(log, RunFuelWrite(id: "w", activityId: "a", said: ["carbs_g": 75]))
        let s = Script([])
        await UploadWorker(log: log, transport: transport(s), currentUserId: { "someone-else" }).flush()
        #expect(s.requests.isEmpty)
        #expect(try log.all()[0].state == .pending)
    }
}
