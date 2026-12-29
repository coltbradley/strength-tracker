import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import SwiftUI

/// What a workout's lifts are read against: each lift's past, and the other
/// sessions of the same day of the plan. The finish and the workout's page in
/// the Record both read it here, so what they say of a workout is the same.
struct WorkoutPast {
    /// Each lift's earlier sets; none for one that could not be read.
    var lifts: [String: LiftPast] = [:]
    /// What each lift's bests are judged by.
    var histories: [String: LiftHistory] = [:]
    /// The other sessions of this day of the plan.
    var sameWorkout: Set<String> = []

    /// The reps each lift was the most ever for, as it stood that day.
    @MainActor
    func bests(_ rows: [SetRow], isHandHeld: @MainActor (String) -> Bool) -> [String: [Int]] {
        histories.reduce(into: [:]) { all, h in
            all[h.key] = Bests.standing(session: rows.filter { $0.exerciseId == h.key }.compactMap { PastSet($0) }, history: h.value,
                                        isHandHeld: isHandHeld(h.key))
        }
    }

    /// Every lift of `rows` against its last time.
    @MainActor
    func against(_ rows: [SetRow], unit: LoadUnit, today: String, isHandHeld: @MainActor (String) -> Bool) -> [String: LastTime.Answer] {
        Dictionary(grouping: rows, by: \.exerciseId).reduce(into: [:]) { all, lift in
            all[lift.key] = LastTime.read(lift.value.compactMap { RecordSet($0) }, past: lifts[lift.key], sameWorkout: sameWorkout,
                                          isHandHeld: isHandHeld(lift.key), unit: unit, today: today, timeZone: .current)
        }
    }

    /// One lift's past, from the reads its own page is made of.
    static func read(_ lift: String, besides session: String, records: any RecordSource, log: [Mutation]) async -> (LiftPast, LiftHistory?)? {
        guard let read = await records.liftSets(exerciseId: lift) else { return nil }
        return (LiftPast(read, exerciseId: lift, log: log),
                await records.history(of: lift, from: read, besides: session, log: log))
    }

    /// The sessions of the same day of the plan, among the newest that did any of these lifts.
    @MainActor
    static func others(_ account: Account, online: Bool, of day: String?, session: String, startedAt: String?, among did: Set<String>) async -> Set<String> {
        guard let day else { return [] }
        let rows = await account.localRows(refreshing: false, online: online)
        // A page opened from long ago is read against what came before it.
        let began = startedAt.flatMap(ISOTime.date) ?? Date()
        let near = await account.sessions(rows).filter { s in
            did.contains(s.id) && s.id != session && s.plannedWorkoutId != nil && (ISOTime.date(s.startedAt) ?? began) < began
        }.prefix(30)
        guard !near.isEmpty else { return [] }
        let days = Set(near.compactMap(\.plannedWorkoutId) + [day]).sorted()
        // With no answer, the last session that has the lift is still there to read against.
        return SessionHistory.sameWorkout(as: day, in: Array(near), days: await account.reads.plannedWorkouts(ids: days)?.value ?? [])
    }
}

/// The workout against last time, in a line of counts. Nothing where nothing was compared.
struct WorkoutSummaryLine: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text).font(Words.strong).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("workout-summary")
        }
    }
}
