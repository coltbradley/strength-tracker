import Foundation
import Testing
@testable import ErrorReports

// ST-159: what an error report may carry off the device. The server's rule
// (audit D-7): nothing that identifies a person or quotes what they typed.

private let secret = "Sm1th's Private Press"
private let userId = "0b9d6a4e-2f7c-4f0e-9c1b-8a7d6e5f4c3b"
private let email = "lifter@example.test"

/// Every string an event would send, joined.
private func everything(_ e: ErrorEvent) -> String {
    ([e.kind.rawValue, e.title] + e.tags.keys + e.tags.values + e.fingerprint).joined(separator: "\n")
}

@Suite struct ErrorEventTests {
    @Test func aDeadMutationCarriesItsNameCodeAndStatusAndNothingElse() {
        let e = ErrorEvents.deadMutation(name: "log_set", code: "23514", status: 400, deadKind: "permanent")
        #expect(e.kind == .deadMutation)
        #expect(e.title == "Dead mutation: log_set")
        #expect(e.tags == ["kind": "dead_mutation", "mutation": "log_set", "code": "23514", "status": "400",
                           "dead_kind": "permanent"])
        #expect(e.fingerprint == ["dead_mutation", "log_set", "23514"])
    }

    @Test func nothingFromAPayloadUserOrTypedTextCanRideAlong() {
        // A careless call site passing values where names and codes belong.
        let bad = [secret, userId, email, "log set", "Log_Set", "invalid input syntax for type uuid: \"\(secret)\""]
        for value in bad {
            let dead = ErrorEvents.deadMutation(name: value, code: value, status: 400, deadKind: value)
            let read = ErrorEvents.failedRead(read: value, status: 400, code: value)
            for e in [dead, read] {
                let all = everything(e)
                #expect(!all.contains("Sm1th"), "leaked a value: \(all)")
                #expect(!all.contains(userId), "leaked a user id: \(all)")
                #expect(!all.contains(email), "leaked an address: \(all)")
                #expect(!all.contains(" set"), "leaked free text: \(all)")
            }
        }
    }

    @Test func codesKeepTheirShapes() {
        for code in ["23514", "42501", "PGRST116", "parent_missing", "other_account", "22P02"] {
            #expect(ErrorEvents.deadMutation(name: "void_set", code: code, status: nil).tags["code"] == code)
        }
        #expect(ErrorEvents.deadMutation(name: "void_set", code: nil, status: nil).tags["code"] == nil)
        // a status outside HTTP's range is not sent
        #expect(ErrorEvents.deadMutation(name: "void_set", code: nil, status: 0).tags["status"] == nil)
    }

    @Test func aFailedReadCarriesTheReadsNameNotItsQuery() {
        let e = ErrorEvents.failedRead(read: "history", status: 400, code: "PGRST116")
        #expect(e.title == "Failed read: history")
        #expect(e.tags == ["kind": "failed_read", "read": "history", "status": "400", "code": "PGRST116"])
        // a cache key with ids and dates in it is not a read name
        let keyed = ErrorEvents.failedRead(read: "rx:\(userId)", status: 500, code: nil)
        #expect(keyed.tags["read"] == "other")
        #expect(!everything(keyed).contains(userId))
        #expect(ErrorEvents.failedRead(read: "week", status: 200, code: nil, undecodable: true).tags["undecodable"] == "true")
    }
}

@Suite struct ErrorScrubTests {
    // The server's D-7 cases (supabase/functions/mcp-server/lib/observability.test.ts).
    @Test func aQuotedInputValueNeverSurvives() {
        let cases = [
            "exercise lookup: invalid input syntax for type uuid: \"\(secret)\"",
            "propose season: invalid input value for enum lead: \"\(secret)\"",
            "upsert: could not find '\(secret)' in the schema cache",
            "goals: duplicate key value violates unique constraint \"goals_user_exercise_key\" Key (user_id, name)=(u1, \(secret)) already exists",
            "insert: new row for relation \"sets\" violates check constraint \"sets_reps_check\" Failing row contains (\(secret), 3, 100).",
            "coach: cannot reach \(secret.count) \(email) \"\(secret)\"",
        ]
        for message in cases {
            let out = ErrorScrub.scrubMessage(message)
            #expect(!out.contains("Sm1th"), "leaked the value: \(out)")
            #expect(!out.contains(email), "leaked the address: \(out)")
        }
    }

    @Test func theScrubKeepsWordingAndSchemaNames() {
        let message = "prior history: duplicate key value violates unique constraint \"coach_usage_turn_id_key\" on relation \"coach_usage\" near \"\(secret)\""
        #expect(ErrorScrub.scrubMessage(message)
            == "prior history: duplicate key value violates unique constraint \"coach_usage_turn_id_key\" on relation \"coach_usage\" near \"…\"")
        #expect(ErrorScrub.scrubMessage("plain wording stays") == "plain wording stays")
        #expect(ErrorScrub.scrubMessage(String(repeating: "x", count: 5000)).count <= 300)
    }
}
