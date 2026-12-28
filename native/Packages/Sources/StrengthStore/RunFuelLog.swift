// Fuel taken during runs, in the mutation log. Four writes, all sent straight
// to PostgREST as check-ins are (none has a server mutation):
//   log_run_fuel         rpc log_run_fuel (20261228100000): changes only the
//                        fields it names, and a replay changes nothing. Never
//                        an insert into activity_annotations: replayed, that
//                        withdraws the run's own answer.
//   add_fuel_preset      fuel_presets upsert on id, ignore duplicates
//   retire_fuel_preset   fuel_presets update of retired_at
//   skip_fuel_prompt     report_prompts upsert on id, ignore duplicates
// The counts per product stay in `log_run_fuel`'s args: the server has no
// place for them.

import Foundation

public enum RunFuelLog {
    static let names: [MutationName] = [.logRunFuel, .addFuelPreset, .retireFuelPreset, .skipFuelPrompt]

    private static func newId() -> String { UUID().uuidString.lowercased() }
    private static func isUnsent(_ m: Mutation) -> Bool { [.pending, .sending, .held].contains(m.state) }

    /// One answer, the products it used for the first time, and the skip when
    /// it leaves the question open, in one transaction.
    ///
    /// Answers about one run land in order: each waits behind those not yet
    /// sent. A refused one is asked again as this answer, so that a later
    /// "Retry" cannot put older words over newer ones. `replaces` are the
    /// refused answers this one was written over; one refused since is kept
    /// under it.
    public static func save(_ log: MutationLog, _ write: RunFuelWrite, replaces: Set<String> = [], newProducts: [FuelProduct] = [],
                            skipsAsk: Bool = false, now: Date = Date()) throws {
        let mine = try log.named([.logRunFuel]).filter { $0.entityId == write.activityId }
        let dead = mine.filter { $0.state == .dead }
        var write = write
        for old in dead.reversed().compactMap({ try? $0.decodeArgs(RunFuelWrite.self) }) where !replaces.contains(old.id) {
            write.said.merge(old.said) { new, _ in new }
        }
        var new = try newProducts.map { try add($0, log) }
        if skipsAsk { new.append(try skip(write.activityId, log, now)) }
        new.append(try NewMutation(name: .logRunFuel, payload: write, dependsOn: mine.filter(isUnsent).map(\.mutationId),
                                   sessionId: nil, entityId: write.activityId))
        try log.append(new, now: now)
        // The new answer is safe by now, and lands last whatever these do. An
        // id of their own: under its id they would make it a replay.
        for row in dead {
            var same = write
            same.id = newId()
            try log.replaceArgs(row.mutationId, args: jsonEncoder.encode(same))
        }
        try log.requeue(dead.map(\.mutationId))
    }

    /// Puts one product away, adds one, or both (a change), in one transaction.
    public static func change(_ log: MutationLog, retire: String?, add product: FuelProduct?, now: Date = Date()) throws {
        var new: [NewMutation] = []
        if let retire {
            let parents = try log.named([.addFuelPreset]).filter { $0.entityId == retire && isUnsent($0) }.map(\.mutationId)
            new.append(try NewMutation(name: .retireFuelPreset, payload: FuelProductRetire(id: retire), dependsOn: parents, sessionId: nil, entityId: retire))
        }
        if let product { new.append(try add(product, log)) }
        try log.append(new, now: now)
    }

    /// "Don't ask about this run."
    public static func skip(_ log: MutationLog, activityId: String, now: Date = Date()) throws {
        try log.append([try skip(activityId, log, now)], now: now)
    }

    private static func add(_ product: FuelProduct, _ log: MutationLog) throws -> NewMutation {
        try NewMutation(name: .addFuelPreset, payload: FuelProductInsert(product: product, userId: log.ownerId), sessionId: nil, entityId: product.id)
    }

    private static func skip(_ activityId: String, _ log: MutationLog, _ now: Date) throws -> NewMutation {
        let row = FuelPromptSkip(id: newId(), userId: log.ownerId, scheduledFor: ISOTime.string(now), activityId: activityId)
        return try NewMutation(name: .skipFuelPrompt, payload: row, sessionId: nil, entityId: activityId)
    }

    /// What this phone holds, for the views to lay over what they read.
    public static func book(_ log: MutationLog) throws -> FuelBook {
        var book = FuelBook()
        for m in try log.named(names) {
            let at = m.ackedAt.flatMap(ISOTime.date), why = m.lastErrorMessage ?? "The server refused it."
            switch m.name {
            case .logRunFuel:
                guard let write = try? m.decodeArgs(RunFuelWrite.self) else { continue }
                var state = FuelLocal.State.waiting
                if m.state == .dead { state = .refused(why) } else if let at { state = .sent(at) }
                book.answers.append(FuelLocal(write: write, state: state))
            case .addFuelPreset:
                guard let row = try? m.decodeArgs(FuelProductInsert.self) else { continue }
                if m.state == .dead { book.refused = why } else { book.added.append(.init(product: row.product, at: at)) }
            case .retireFuelPreset:
                guard let row = try? m.decodeArgs(FuelProductRetire.self) else { continue }
                if m.state == .dead { book.refused = why } else { book.retired.insert(row.id) }
            case .skipFuelPrompt:
                // Refused, it is still this phone's own answer to being asked.
                if let run = m.entityId { book.skipped.insert(run) }
            default: continue
            }
        }
        return book
    }
}
