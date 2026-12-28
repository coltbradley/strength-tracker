// Superset rounds for the session screen. Every answer comes from
// StrengthCore's SessionFocus, the port of pwa/src/lib/sessionFocus.ts held to
// the shared vectors: whether a member is already ahead this round
// (`secondOfRound`), whether the round is still open after a log
// (`roundOpenAfter`), which member of a pair is NOW (`supersetRoundView`), and
// that a skipped member counts as finished (`memberFinished`). This file only
// finds a superset's members and feeds their counts in, so the app never
// decides a round itself (AGENTS: "the round maths lives in
// lib/sessionFocus.ts only"; audit A-5, ST-147).

import StrengthCore

/// One member of a superset run, as the round maths counts it.
public struct RoundMember: Equatable, Sendable {
    public var id: String
    /// sets logged against this member
    public var progress: Int
    /// the plan's sets; 0 means by feel (never "met")
    public var target: Int
    /// skipped for today: counts as finished, is never NOW, is never "ahead"
    public var skipped: Bool
    /// How "finished" is read for this member. `.byTarget` is
    /// `SessionFocus.memberFinished` (target met, or skipped; 0 = by feel,
    /// never met). The other two are entries.ts answers the target cannot give:
    /// a member owing nothing of this kind (no warmups, or a prescription of
    /// zero sets) is finished; an unprescribed entry is finished after one set
    /// (`entryMet`). Session.tsx passes the same `finished` in its RoundCount.
    public enum Rule: Equatable, Sendable {
        case byTarget, noneOwed, oneSet
    }
    public var rule: Rule

    public init(id: String, progress: Int, target: Int, skipped: Bool, rule: Rule = .byTarget) {
        self.id = id
        self.progress = progress
        self.target = target
        self.skipped = skipped
        self.rule = rule
    }

    var roundProgress: RoundMemberProgress { RoundMemberProgress(progress: progress, target: target, skipped: skipped) }
    /// Nothing left to do today, read by `rule`. Recomputed from `progress`,
    /// so a log's own increment counts.
    public var finished: Bool {
        switch rule {
        case .byTarget: SessionFocus.memberFinished(roundProgress)
        case .noneOwed: true
        case .oneSet: skipped || progress >= 1
        }
    }
    var finishedFromTarget: Bool { rule == .byTarget }
    var roundCount: RoundCount { RoundCount(progress: progress, finished: finished, skipped: skipped) }
}

public enum SupersetRounds {
    /// The consecutive run of entries sharing `groups[index]`'s superset group,
    /// as indices into `groups`; nil for a straight set. A group with one
    /// member has no partner, and a group number reused after a gap is
    /// malformed day structure, never a second superset (`supersetGroupEntries`
    /// in sessionFocus.ts).
    public static func run(groups: [Int?], at index: Int) -> ClosedRange<Int>? {
        guard groups.indices.contains(index), let g = groups[index] else { return nil }
        var start = index
        var end = index
        while start > 0, groups[start - 1] == g { start -= 1 }
        while end < groups.count - 1, groups[end + 1] == g { end += 1 }
        guard end > start, groups.lazy.filter({ $0 == g }).count == end - start + 1 else { return nil }
        return start...end
    }

    /// "A1", "A2", ...: the group's letter and the member's 1-based place in
    /// its run. Positional on purpose: a skip changes what is left to do, not
    /// the name on the card.
    public static func label(group: Int, position: Int) -> String {
        let letter = Character(UnicodeScalar(UInt8(64 + Swift.min(Swift.max(group, 1), 26))))
        return "\(letter)\(position)"
    }

    /// What one log means for its round.
    public struct LogDecision: Equatable, Sendable {
        /// False when another member is already ahead this round: the time
        /// since its set is the gap between the halves of one round, not a
        /// rest, so this set's `rest_seconds_actual` is null.
        public var recordsRest: Bool
        /// The round is complete after this log, so rest begins. False while
        /// any member still owes this round (straight to that member instead).
        public var startsRest: Bool
        /// The member to open next: the one still owing this round, else the
        /// next round's first. Nil when every member is finished after this
        /// log, and the superset hands on to the rest of the workout.
        public var next: String?

        public init(recordsRest: Bool, startsRest: Bool, next: String?) {
            self.recordsRest = recordsRest
            self.startsRest = startsRest
            self.next = next
        }
    }

    /// What logging one set of `members[mine]` means. Counts are from BEFORE
    /// the log. A straight set is a run of one member: it records its rest,
    /// starts a rest, and stays open until it is finished.
    public static func logDecision(members: [RoundMember], mine: Int) -> LogDecision {
        precondition(members.indices.contains(mine), "mine must index members")
        let me = members[mine]
        let others = members.indices.filter { $0 != mine }.map { members[$0].roundCount }
        let placement: RoundPlacement
        switch others.count {
        case 0: placement = SessionFocus.roundPlacement(mineProgress: me.progress, partner: nil)
        case 1: placement = SessionFocus.roundPlacement(mineProgress: me.progress, partner: others[0])
        default: placement = SessionFocus.circuitPlacement(mineProgress: me.progress, others: others)
        }
        var after = members
        after[mine].progress += 1
        // A set logged on a skipped member means it happened after all
        // (Session.tsx un-skips it); the caller clears the skip too.
        after[mine].skipped = false
        return LogDecision(
            recordsRest: !placement.secondOfRound,
            startsRest: !placement.roundOpenAfter,
            next: now(after)
        )
    }

    /// A warmup and a working set are two separate runs (entries.ts
    /// `bracketFor`; Session.tsx counts a log's RoundCount in the KIND being
    /// logged). `members` are counted in the logged set's kind; `working` are
    /// the same members' working counts, which a warmup log does not change.
    /// Once no member owes a round of that kind, the screen goes back to the
    /// working round (#101).
    public static func logDecision(members: [RoundMember], mine: Int, working: [RoundMember]) -> LogDecision {
        var decision = logDecision(members: members, mine: mine)
        if decision.next == nil { decision.next = now(working) }
        return decision
    }

    /// Skipping `members[mine]` closes a round that waited only for it: the
    /// rest starts from the newest set of the members already ahead. Counts
    /// are from before the skip.
    public static func skipClosesRound(members: [RoundMember], mine: Int) -> Bool {
        guard members.indices.contains(mine) else { return false }
        return SessionFocus.skipClosesRound(mineProgress: members[mine].progress,
                                            others: members.indices.filter { $0 != mine }.map { members[$0].roundCount })
    }

    /// The member the screen should hold open (NOW), or nil when every member
    /// is finished. A pair asks `SessionFocus.supersetRoundView`: the member
    /// with fewer sets, the first when level, never a finished one. A circuit
    /// of three or more has no paired view in the PWA (overview only), so the
    /// same rule is applied across all its members; so is a pair whose
    /// caller-given "finished" differs from what its target says, since the
    /// round view can only read targets. For a pair the two rules agree.
    public static func now(_ members: [RoundMember]) -> String? {
        if members.count == 2, members.allSatisfy(\.finishedFromTarget) {
            guard let view = SessionFocus.supersetRoundView(members[0].roundProgress, members[1].roundProgress)
            else { return nil }
            return members[view.nowIndex.rawValue].id
        }
        let open = members.filter { !$0.finished }
        guard let fewest = open.map(\.progress).min() else { return nil }
        return open.first { $0.progress == fewest }?.id
    }
}
