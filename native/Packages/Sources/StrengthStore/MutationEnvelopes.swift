// Which server mutation a log entry becomes (pwa/src/lib/mutationOps.ts;
// server: supabase/migrations/20261207010100 and 20261207070100). Pure.
//
// The mapping is deliberately literal, as the PWA's is: the payload the log
// already holds IS the args, field for field. Nothing is defaulted or dropped
// here; a key the server does not know is refused there (`invalid_args`).
// nil means "this write has no mutation yet" (check-ins, symptom episodes, problem reports)
// and the transport writes it directly, as it always has.

import Foundation

public enum MutationEnvelopes {
    /// The version this build sends for each name (MUTATION_VERSIONS).
    public static let versions: [String: Int] = [
        "start_session": 1, "patch_session": 1, "finish_session": 1, "discard_session": 1,
        "log_set": 1, "void_set": 1, "set_set_note": 1, "skip_entries": 1,
        "apply_plan_edit": 1, "swap_day_order": 1, "create_planned_workout": 1,
        "set_exercise_pref": 1,
        "record_pain_check": 1,
        "log_bodyweight": 1, "edit_bodyweight": 1, "delete_bodyweight": 1,
        "rename_activity": 1, "rename_session": 1, "rename_planned_workout": 1,
    ]

    static let patchOnly: Set<String> = ["session_rpe", "bodyweight_kg", "notes"]

    /// The server mutation for this log entry, or nil (direct write).
    /// `replacementSetId` is a correction void's replacement (the set its
    /// `log_set` dependency creates): sent, the server refuses the void until
    /// the replacement is there (`retry/parent_missing`).
    public static func mutation(for m: Mutation, replacementSetId: String?) -> (name: String, args: [String: Any])? {
        guard let a = (try? JSONSerialization.jsonObject(with: m.args)) as? [String: Any] else { return nil }
        switch m.name {
        case .insertSession:
            var args: [String: Any] = ["session_id": a["id"] as Any, "started_at": a["started_at"] as Any]
            args["planned_workout_id"] = a["planned_workout_id"] ?? NSNull()
            return ("start_session", args)
        case .logSet:
            return ("log_set", a)
        case .voidSet:
            var args: [String: Any] = ["set_id": a["set_id"] as Any]
            if let r = replacementSetId { args["replacement_set_id"] = r }
            return ("void_set", args)
        case .setNote:
            // Every note is stamped at enqueue; a legacy one falls back to its queue time.
            return ("set_set_note", ["set_id": a["set_id"] as Any, "note": a["note"] as Any,
                                     "updated_at": (a["updated_at"] as? String) ?? m.createdAt])
        case .patchSession:
            guard let p = try? m.decodeArgs(SessionPatch.self) else { return nil }
            let patch = p.patchFields
            let fields = Set(patch.keys)
            guard !fields.isEmpty else { return nil }
            // The per-field LWW stamps are the queue time, fixed across retries.
            let stamps = Dictionary(uniqueKeysWithValues: fields.map { ($0, m.createdAt) })
            let args: [String: Any] = ["session_id": p.sessionId, "patch": patch, "field_timestamps": stamps]
            if fields.contains("discarded_at") {
                // A discard is only ever its own patch; anything mixed goes direct, never guessed at.
                return fields.count == 1 ? ("discard_session", args.merging(["precondition": "none"]) { $1 }) : nil
            }
            if fields.contains("ended_at") {
                return fields.subtracting(["ended_at"]).isSubset(of: patchOnly)
                    ? ("finish_session", args.merging(["precondition": "none"]) { $1 }) : nil
            }
            return fields.isSubset(of: patchOnly) ? ("patch_session", args) : nil
        case .insertSessionSkip:
            var skip = a
            let session = skip.removeValue(forKey: "session_id")
            return ("skip_entries", ["session_id": session as Any, "skips": [skip]])
        case .insertCheckin, .insertEpisode, .closeEpisode, .sendFeedback,
             .logRunFuel, .addFuelPreset, .retireFuelPreset, .skipFuelPrompt:
            return nil
        case .renameActivity, .renameSession:
            guard let r = try? m.decodeArgs(Rename.self) else { return nil }
            var args: [String: Any] = ["name": NSNull()]
            if let name = r.name { args["name"] = name }
            args[m.name == .renameSession ? "session_id" : "activity_id"] = r.id
            return (m.name.rawValue, args)
        case .applyPlanEdit, .swapDayOrder, .createPlannedWorkout, .renamePlannedWorkout:
            // Held plan edits keep the args they were first sent with.
            return (m.name.rawValue, a)
        case .setExercisePref:
            // The queued upsert IS the args, every column with its nulls
            // (mutationOps.ts: `defined({ ...p })` keeps null). `user_id`
            // must be the caller; the server refuses another account's.
            return ("set_exercise_pref", a)
        case .recordPainCheck:
            // The queued row without its owner: the server takes that from the caller.
            var args = a
            args["user_id"] = nil
            return ("record_pain_check", args)
        case .logBodyweight, .editBodyweight, .deleteBodyweight:
            // The queued row IS the args ({id, measured_at, weight_kg};
            // {id, weight_kg}; {id}), exactly the keys the server allows.
            return (m.name.rawValue, a)
        }
    }

    /// The envelope `apply_mutation` reads, under the entry's wire id. Its
    /// `issued_at` is the queue time: fixed across retries, informational.
    public static func envelope(for m: Mutation, replacementSetId: String?,
                                client: [String: String]) -> [String: Any]? {
        guard let (name, args) = mutation(for: m, replacementSetId: replacementSetId),
              let version = versions[name] else { return nil }
        return ["mutation_id": m.envelopeId, "name": name, "version": version, "client": client,
                "issued_at": m.createdAt, "args": args]
    }

    /// A correction void's replacement set: its `log_set` dependency's row.
    /// A set simply removed waits behind its own `log_set`, which replaces nothing.
    public static func replacementSetId(for m: Mutation, in log: MutationLog) -> String? {
        guard m.name == .voidSet else { return nil }
        return m.dependencies.lazy.compactMap { try? log.mutation($0) }
            .first { $0.name == .logSet && $0.entityId != m.entityId }?.entityId
    }
}
