// Superset round and rest maths. Port of the pure, data-only part of
// pwa/src/lib/sessionFocus.ts; the functions over `ExerciseEntry[]` with
// predicate callbacks (supersetGroupEntries, focusEntryKey, railState, ...)
// arrive with the Swift entries model.
//
// A two-member superset is done in rounds (A1, A2, A1, A2) and logged ONE
// member at a time. Everything here is arithmetic over how far each member
// has got; it holds no state, so the card, the dock label, the rest decision
// and the recorded rest can never get two answers.

import Foundation

public enum SessionPresentation: String, Sendable, Hashable {
    case focus
    case overview
}

/// Which member of a two-member superset.
public enum SupersetMember: Int, Sendable, Hashable {
    case first = 0
    case second = 1
}

/// How far a member has got, for the display of a round.
public struct RoundMemberProgress: Equatable, Sendable {
    /// working sets logged
    public var progress: Int
    /// the plan's working sets; 0 means by feel (never "met")
    public var target: Int
    /// skipped for today: counts as finished, so the partner can be logged
    public var skipped: Bool

    public init(progress: Int, target: Int, skipped: Bool) {
        self.progress = progress
        self.target = target
        self.skipped = skipped
    }
}

public enum RoundCardState: String, Sendable {
    case now, done, next, skipped
}

public struct SupersetRoundView: Equatable, Sendable {
    /// which member the dock edits and logs right now
    public var nowIndex: SupersetMember
    /// one member is finished while the other goes on: every remaining set
    /// is its own "round" with a rest after it
    public var tail: Bool
    public var states: (RoundCardState, RoundCardState)
    /// 1-based round number and the number of rounds
    public var roundIndex: Int
    public var roundTotal: Int

    public static func == (a: SupersetRoundView, b: SupersetRoundView) -> Bool {
        a.nowIndex == b.nowIndex && a.tail == b.tail && a.states == b.states
            && a.roundIndex == b.roundIndex && a.roundTotal == b.roundTotal
    }
}

/// One side of a logging decision, counted for the KIND of set being logged.
public struct RoundCount: Equatable, Sendable {
    /// sets of this kind already logged
    public var progress: Int
    /// nothing of this kind left to do (met, skipped, or none planned)
    public var finished: Bool
    /// Skipped members are independent tails, even with prior sets.
    public var skipped: Bool

    public init(progress: Int, finished: Bool, skipped: Bool = false) {
        self.progress = progress
        self.finished = finished
        self.skipped = skipped
    }
}

public struct RoundPlacement: Equatable, Sendable {
    /// The partner is already AHEAD this round: the time since its set is the
    /// gap between halves of one round, not a rest, so this set's
    /// `rest_seconds_actual` is null.
    public var secondOfRound: Bool
    /// After this log the partner is still to go this round: no rest yet.
    public var roundOpenAfter: Bool
}

public enum SessionFocus {
    /// A correction's controls must stay with the entry whose set is being fixed.
    public static func pinnedOverviewEntryKey(requestedKey: String?, correctedEntryKey: String?) -> String? {
        correctedEntryKey ?? requestedKey
    }

    public static func transitionPresentation(
        current: SessionPresentation,
        next: SessionPresentation,
        overviewSelection: String?,
        priorFocusKey: String?
    ) -> (presentation: SessionPresentation, focusKey: String?) {
        if current == .overview && next == .focus {
            return (.focus, overviewSelection ?? priorFocusKey)
        }
        return (next, priorFocusKey)
    }

    public static func memberFinished(_ member: RoundMemberProgress) -> Bool {
        member.skipped || (member.target > 0 && member.progress >= member.target)
    }

    /// The state of a live round, or nil when both members are finished.
    /// NOW is the member with fewer sets logged (the first when level); a
    /// finished member is never NOW. `nowOverride` (the lifter tapping the
    /// other card) is honoured only while that member still has work.
    public static func supersetRoundView(
        _ a: RoundMemberProgress,
        _ b: RoundMemberProgress,
        nowOverride: SupersetMember? = nil
    ) -> SupersetRoundView? {
        let members = [a, b]
        let finished = [memberFinished(a), memberFinished(b)]
        if finished[0] && finished[1] { return nil }
        let finishedIndex: Int? = finished[0] ? 0 : finished[1] ? 1 : nil
        let unfinishedIndex = finishedIndex == 0 ? 1 : 0
        let tail = finishedIndex.map {
            members[$0].skipped || members[$0].progress <= members[unfinishedIndex].progress
        } ?? false

        let nowIndex: Int
        if tail {
            nowIndex = finished[0] ? 1 : 0
        } else if let o = nowOverride, !finished[o.rawValue] {
            nowIndex = o.rawValue
        } else {
            nowIndex = a.progress <= b.progress ? 0 : 1
        }

        func cardState(_ i: Int) -> RoundCardState {
            if i == nowIndex { return .now }
            if finished[i] { return members[i].skipped ? .skipped : .done }
            return members[i].progress > members[nowIndex].progress ? .done : .next
        }

        let now = members[nowIndex]
        let roundIndex = tail ? now.progress + 1 : Swift.min(a.progress, b.progress) + 1
        let roundTotal = tail
            ? now.target
            : (a.target > 0 && b.target > 0 ? Swift.min(a.target, b.target) : Swift.max(a.target, b.target))
        return SupersetRoundView(
            nowIndex: SupersetMember(rawValue: nowIndex)!,
            tail: tail,
            states: (cardState(0), cardState(1)),
            roundIndex: roundIndex,
            roundTotal: roundTotal
        )
    }

    /// Where a log of `mine` sits in a two-member round (`partner` nil for a
    /// straight set).
    public static func roundPlacement(mineProgress: Int, partner: RoundCount?) -> RoundPlacement {
        guard let partner else { return RoundPlacement(secondOfRound: false, roundOpenAfter: false) }
        return RoundPlacement(
            secondOfRound: !partner.skipped && partner.progress > mineProgress,
            roundOpenAfter: !partner.finished && partner.progress <= mineProgress
        )
    }

    /// `roundPlacement` for a circuit of three or more members: is anyone
    /// already ahead this round, and does anyone still owe it.
    public static func circuitPlacement(mineProgress: Int, others: [RoundCount]) -> RoundPlacement {
        RoundPlacement(
            secondOfRound: others.contains { !$0.skipped && $0.progress > mineProgress },
            roundOpenAfter: others.contains { !$0.finished && $0.progress <= mineProgress }
        )
    }

    /// Whether skipping a member closes a round that was waiting only for it,
    /// so the rest starts from the set already logged (Session.tsx
    /// startRestAfterSkippedPartner). `others` are the rest of the round.
    public static func skipClosesRound(mineProgress: Int, others: [RoundCount]) -> Bool {
        let isAhead = { (m: RoundCount) in !m.skipped && m.progress > mineProgress }
        return others.contains(where: isAhead) && others.allSatisfy { isAhead($0) || $0.finished }
    }
}
