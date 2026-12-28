import Foundation
import Testing
@testable import StrengthStore

// Fuel on a run, in the log (scripts/validate-db.mjs proves the server's half).

private let owner = "00000000-0000-4000-8000-0000000000a1"
private let gel = FuelProduct(id: "gel", label: "Gel", carbsG: 25)
private func answer(_ id: String, _ said: [String: Int?], run: String = "run") -> RunFuelWrite {
    RunFuelWrite(id: id, activityId: run, said: said, taps: [FuelTap(product: gel, count: 3)])
}
private let refusal = MutationError(message: "no", code: "23514", status: 400)

@Suite struct RunFuelLogTests {
    @Test func anAnswerItsNewProductAndTheSkipAreOneTransaction() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try RunFuelLog.save(log, answer("w1", ["carbs_g": 75]), newProducts: [gel], skipsAsk: true)
        let all = try log.all()
        #expect(all.map(\.name) == [.addFuelPreset, .skipFuelPrompt, .logRunFuel])
        #expect(all.allSatisfy { $0.ownerId == owner && $0.state == .pending })
        #expect(try all[0].decodeArgs(FuelProductInsert.self).userId == owner)
        #expect(all.allSatisfy { MutationEnvelopes.envelope(for: $0, replacementSetId: nil, client: [:]) == nil }, "sent directly, like a check-in")
        let book = try RunFuelLog.book(log)
        #expect(book.answers == [FuelLocal(write: answer("w1", ["carbs_g": 75]), state: .waiting)])
        #expect(book.added == [.init(product: gel, at: nil)] && book.skipped == ["run"] && book.refused == nil)
    }

    @Test func answersAboutOneRunLandInOrderAndOtherRunsDoNotWait() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try RunFuelLog.save(log, answer("w1", ["carbs_g": 75]))
        try RunFuelLog.save(log, answer("w2", ["carbs_g": 100]))
        try RunFuelLog.save(log, answer("w3", ["carbs_g": 10], run: "other"))
        let all = try log.all()
        #expect(all[1].dependencies == [all[0].mutationId] && all[2].dependencies.isEmpty)
        try log.markAcked(all[0].mutationId)
        try log.markAcked(all[1].mutationId)
        try RunFuelLog.save(log, answer("w4", ["carbs_g": 5]))
        #expect(try log.all()[3].dependencies.isEmpty)
        guard case .sent = try RunFuelLog.book(log).answers[0].state else { Issue.record("sent"); return }
    }

    @Test func aNewAnswerTakesTheRefusedOnesPlace() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try RunFuelLog.save(log, answer("w1", ["carbs_g": 9_999, "fluid_ml": 500]))
        let first = try log.all()[0].mutationId
        try log.markDead(first, error: refusal)
        #expect(try RunFuelLog.book(log).answers.map(\.state) == [.refused("no")])

        // Written over it: only the new words are left, whichever is retried.
        try RunFuelLog.save(log, answer("w2", ["carbs_g": 75]), replaces: ["w1"])
        let writes = try log.all().map { try $0.decodeArgs(RunFuelWrite.self) }
        #expect(writes.map(\.said) == [["carbs_g": 75], ["carbs_g": 75]])
        #expect(Set(writes.map(\.id)).count == 2 && writes[1].id == "w2", "neither is a replay of the other")
        #expect(try log.all().allSatisfy { $0.state == .pending })
    }

    @Test func anAnswerRefusedWhileTheSheetWasOpenIsNotLost() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try RunFuelLog.save(log, answer("w1", ["carbs_g": 75, "fluid_ml": 500]))
        try log.markDead(try log.all()[0].mutationId, error: refusal)
        // The sheet took w1 for waiting, so it names only what it changed.
        try RunFuelLog.save(log, answer("w2", ["fluid_ml": nil, "gi_symptoms": 1]))
        #expect(try log.all()[1].decodeArgs(RunFuelWrite.self).said == ["carbs_g": 75, "fluid_ml": nil, "gi_symptoms": 1])
    }

    @Test func aChangedProductIsPutAwayAndAddedTogether() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try RunFuelLog.change(log, retire: nil, add: gel)
        let bigger = FuelProduct(id: "gel-2", label: "Gel", carbsG: 40)
        try RunFuelLog.change(log, retire: "gel", add: bigger)
        let all = try log.all()
        #expect(all.map(\.name) == [.addFuelPreset, .retireFuelPreset, .addFuelPreset])
        #expect(all[1].dependencies == [all[0].mutationId], "never put away before it is there")
        var book = try RunFuelLog.book(log)
        #expect(book.retired == ["gel"] && book.added.map(\.product) == [gel, bigger])
        try log.markDead(all[1].mutationId, error: refusal)
        book = try RunFuelLog.book(log)
        #expect(book.retired.isEmpty && book.refused == "no")
    }
}
