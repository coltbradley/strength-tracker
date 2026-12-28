import Testing
import CoreBridge

// The session screen's round decisions (SessionModel.log) all come from
// SupersetRounds, which only feeds SessionFocus (ST-147, audit A-5). AGENTS:
// "A skipped member counts as finished; the in-round gap is not a rest (the
// second member records rest_seconds_actual null); rest starts only after the
// round's last member."

private func members(_ spec: [(String, Int, Int, Bool)]) -> [RoundMember] {
    spec.map { RoundMember(id: $0.0, progress: $0.1, target: $0.2, skipped: $0.3) }
}

/// Plays a workout through `logDecision` the way SessionModel does: log the
/// open member, follow `next`, and record what each log decided.
private func play(_ start: [RoundMember], first: String) -> [(id: String, decision: SupersetRounds.LogDecision)] {
    var state = start
    var open: String? = first
    var out: [(id: String, decision: SupersetRounds.LogDecision)] = []
    while let id = open, out.count < 50 {
        let i = state.firstIndex { $0.id == id }!
        let d = SupersetRounds.logDecision(members: state, mine: i)
        out.append((id, d))
        state[i].progress += 1
        state[i].skipped = false
        open = d.next
    }
    return out
}

@Test func skippingTheMemberTheRoundWaitsForClosesIt() {
    // A1 has done round 2, A2 has not: skipping A2 leaves nobody owing it.
    let pair = members([("A1", 2, 3, false), ("A2", 1, 3, false)])
    #expect(SupersetRounds.skipClosesRound(members: pair, mine: 1))
    #expect(!SupersetRounds.skipClosesRound(members: pair, mine: 0))
    // A3 still owes the round.
    let circuit = members([("A1", 2, 3, false), ("A2", 1, 3, false), ("A3", 1, 3, false)])
    #expect(!SupersetRounds.skipClosesRound(members: circuit, mine: 1))
}

@Test func circuitWithSkippedMiddleMemberRestsOnlyAfterTheLastMember() {
    // A1/A2/A3, three rounds each, A2 skipped.
    let start = members([("A1", 0, 3, false), ("A2", 0, 3, true), ("A3", 0, 3, false)])

    // A1 opens round 1: records its rest, no rest after it, straight to A3
    // (never to the skipped A2).
    let a1 = SupersetRounds.logDecision(members: start, mine: 0)
    #expect(a1 == .init(recordsRest: true, startsRest: false, next: "A3"))

    // A3 closes round 1: A1 is ahead, so the gap is not a rest (null);
    // rest starts now; the next round opens on A1.
    let afterA1 = members([("A1", 1, 3, false), ("A2", 0, 3, true), ("A3", 0, 3, false)])
    let a3 = SupersetRounds.logDecision(members: afterA1, mine: 2)
    #expect(a3 == .init(recordsRest: false, startsRest: true, next: "A1"))

    // The whole workout: A1, A3 three times; rest only after each A3; A3
    // always records null; the superset hands on after the last A3.
    let walk = play(start, first: "A1")
    #expect(walk.map(\.id) == ["A1", "A3", "A1", "A3", "A1", "A3"])
    #expect(walk.map(\.decision.startsRest) == [false, true, false, true, false, true])
    #expect(walk.map(\.decision.recordsRest) == [true, false, true, false, true, false])
    #expect(walk.last?.decision.next == nil)
}

@Test func circuitWithSkippedLastMemberRestsAfterTheRealLastMember() {
    // The audit's failure: with A3 skipped, positional "isLast" never fired
    // for A2, so no rest started and the dock moved to the skipped A3.
    let state = members([("A1", 1, 3, false), ("A2", 0, 3, false), ("A3", 0, 3, true)])
    let a2 = SupersetRounds.logDecision(members: state, mine: 1)
    #expect(a2 == .init(recordsRest: false, startsRest: true, next: "A1"))
}

@Test func circuitWithSkippedFirstMemberRecordsTheRestOnTheRoundsRealFirst() {
    // With A1 skipped, A2 opens every round: its rest is a real rest.
    let state = members([("A1", 0, 3, true), ("A2", 0, 3, false), ("A3", 0, 3, false)])
    let a2 = SupersetRounds.logDecision(members: state, mine: 1)
    #expect(a2 == .init(recordsRest: true, startsRest: false, next: "A3"))
}

@Test func pairWithSkippedPartnerIsAStraightSetUntilFinished() {
    // Audit A-5's check: skip A2, log A1: rest starts and A1 stays open.
    let state = members([("A1", 0, 2, false), ("A2", 0, 2, true)])
    let walk = play(state, first: "A1")
    #expect(walk.map(\.id) == ["A1", "A1"])
    #expect(walk.map(\.decision) == [
        .init(recordsRest: true, startsRest: true, next: "A1"),
        .init(recordsRest: true, startsRest: true, next: nil),
    ])
}

@Test func pairAlternatesAndRestsAfterEachRound() {
    let walk = play(members([("A1", 0, 2, false), ("A2", 0, 2, false)]), first: "A1")
    #expect(walk.map(\.id) == ["A1", "A2", "A1", "A2"])
    #expect(walk.map(\.decision.recordsRest) == [true, false, true, false])
    #expect(walk.map(\.decision.startsRest) == [false, true, false, true])
    #expect(walk.last?.decision.next == nil)
}

@Test func pairWithUnevenTargetsFinishesTheLongerMemberAsATail() {
    // A1 3 sets, A2 2: two rounds, then A1 alone, resting after each set.
    let walk = play(members([("A1", 0, 3, false), ("A2", 0, 2, false)]), first: "A1")
    #expect(walk.map(\.id) == ["A1", "A2", "A1", "A2", "A1"])
    #expect(walk.map(\.decision.startsRest) == [false, true, false, true, true])
    #expect(walk.map(\.decision.recordsRest) == [true, false, true, false, true])
}

@Test func loggingASkippedMemberCountsItAsBackInTheRound() {
    // A2 was skipped after round 1 had started; the lifter logs it anyway.
    let state = members([("A1", 1, 3, false), ("A2", 0, 3, true)])
    let a2 = SupersetRounds.logDecision(members: state, mine: 1)
    // A skipped partner is never "ahead", but A2's own skip does not hide
    // that A1 already did this round.
    #expect(a2 == .init(recordsRest: false, startsRest: true, next: "A1"))
}

@Test func straightSetRecordsRestRestsAndStaysOpenUntilFinished() {
    let walk = play(members([("Squat", 0, 2, false)]), first: "Squat")
    #expect(walk.map(\.decision) == [
        .init(recordsRest: true, startsRest: true, next: "Squat"),
        .init(recordsRest: true, startsRest: true, next: nil),
    ])
    // By feel (no target): never finished, so it stays open.
    let byFeel = SupersetRounds.logDecision(members: members([("Extra", 4, 0, false)]), mine: 0)
    #expect(byFeel.next == "Extra")
}

@Test func runIsTheConsecutiveGroupAndRefusesMalformedStructure() {
    #expect(SupersetRounds.run(groups: [nil, 1, 1, 1, nil], at: 2) == 1...3)
    #expect(SupersetRounds.run(groups: [nil, 1, 1, 1, nil], at: 0) == nil)
    // a group of one has no partner
    #expect(SupersetRounds.run(groups: [1, nil, 2], at: 0) == nil)
    // a group number reused after a gap is not a second superset
    #expect(SupersetRounds.run(groups: [1, 1, nil, 1, 1], at: 0) == nil)
    #expect(SupersetRounds.run(groups: [1, 1, nil, 1, 1], at: 4) == nil)
    #expect(SupersetRounds.run(groups: [1, 1, 2, 2], at: 3) == 2...3)
    #expect(SupersetRounds.run(groups: [1, 1], at: 5) == nil)
}

@Test func labelIsLetterAndPosition() {
    #expect(SupersetRounds.label(group: 1, position: 1) == "A1")
    #expect(SupersetRounds.label(group: 2, position: 3) == "B3")
    #expect(SupersetRounds.label(group: 0, position: 1) == "A1")
    #expect(SupersetRounds.label(group: 40, position: 2) == "Z2")
}

// #101: a warmup and a working set are two separate runs. A log is placed in
// its own kind's round (Session.tsx's RoundCount for the kind being logged);
// once no member owes that kind, the screen goes back to the working round.

@Test func aWarmupOnOneMemberRestsAndStaysOnThatMember() {
    // A1: 1 warmup + 3 working; A2: 3 working, no warmups.
    let warmups = [RoundMember(id: "A1", progress: 0, target: 1, skipped: false),
                   RoundMember(id: "A2", progress: 0, target: 0, skipped: false, rule: .noneOwed)]
    let working = members([("A1", 0, 3, false), ("A2", 0, 3, false)])
    let d = SupersetRounds.logDecision(members: warmups, mine: 0, working: working)
    // A2 owes no warmup, so the warmup round closes at once: A1 records its
    // rest, rest starts, and the working round opens on A1.
    #expect(d == .init(recordsRest: true, startsRest: true, next: "A1"))
}

@Test func warmupsOnBothMembersAreTheirOwnRoundThenTheWorkingRoundOpens() {
    let working = members([("A1", 0, 3, false), ("A2", 0, 3, false)])
    let a1 = SupersetRounds.logDecision(
        members: [RoundMember(id: "A1", progress: 0, target: 1, skipped: false),
                  RoundMember(id: "A2", progress: 0, target: 1, skipped: false)],
        mine: 0, working: working)
    #expect(a1 == .init(recordsRest: true, startsRest: false, next: "A2"))
    let a2 = SupersetRounds.logDecision(
        members: [RoundMember(id: "A1", progress: 1, target: 1, skipped: false),
                  RoundMember(id: "A2", progress: 0, target: 1, skipped: false)],
        mine: 1, working: working)
    // A2's warmup is the second half of the warmup round: null rest; then the
    // working round opens on A1.
    #expect(a2 == .init(recordsRest: false, startsRest: true, next: "A1"))
}

@Test func warmupsNeverAdvanceTheWorkingRound() {
    // The old count put A1's warmup in its working progress, so A1 looked a
    // round ahead and the dock went to A2 with no rest.
    let working = members([("A1", 0, 3, false), ("A2", 0, 3, false)])
    let d = SupersetRounds.logDecision(
        members: [RoundMember(id: "A1", progress: 0, target: 2, skipped: false),
                  RoundMember(id: "A2", progress: 0, target: 0, skipped: false, rule: .noneOwed)],
        mine: 0, working: working)
    // A1 still owes a second warmup: rest after the round (A2 owes none), A1 again.
    #expect(d == .init(recordsRest: true, startsRest: true, next: "A1"))
}

@Test func anUnprescribedMemberIsFinishedAfterOneSet() {
    // entries.ts entryMet: an entry with no plan is done once one set is in.
    let m = RoundMember(id: "X", progress: 0, target: 0, skipped: false, rule: .oneSet)
    #expect(!m.finished)
    var after = m
    after.progress = 1
    #expect(after.finished)
    // A pair with one: NOW is the other, by the general rule.
    #expect(SupersetRounds.now([after, RoundMember(id: "A2", progress: 1, target: 3, skipped: false)]) == "A2")
}
