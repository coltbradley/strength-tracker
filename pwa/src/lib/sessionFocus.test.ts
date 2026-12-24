import { describe, expect, it } from "vitest";
import type { ExerciseEntry } from "./entries";
import type { ResolvedPrescriptionRow } from "./types";
import {
  focusEntryKey,
  circuitPlacement,
  isFocusEligible,
  pinnedOverviewEntryKey,
  memberFinished,
  memberPlacement,
  nextRoundMember,
  railState,
  roundPartners,
  roundPlacement,
  supersetRoundView,
  remainingProgress,
  supersetGroupEntries,
  twoMemberSuperset,
  transitionPresentation,
} from "./sessionFocus";

function entry(
  key: string,
  sets: number,
  tracking: ResolvedPrescriptionRow["tracking"] = "reps",
): ExerciseEntry {
  const bracket: ResolvedPrescriptionRow = {
    id: `rx-${key}`,
    planned_workout_id: "workout-1",
    exercise_id: key,
    exercise_name: key,
    position: 0,
    sets,
    reps_min: 5,
    reps_max: 5,
    rest_seconds: 60,
    notes: null,
    load_kg: 20,
    load_pct_tm: null,
    tm_kg: null,
    resolved_load_kg: 20,
    plate_load_kg: null,
    superset_group: null,
    tracking,
  };
  return { key, exercise_id: key, name: key, brackets: [bracket] };
}

const entries = [entry("squat", 2), entry("deadlift", 3), entry("press", 1)];
const isDone = (candidate: ExerciseEntry) => candidate.key === "squat";

describe("session focus derivations", () => {
  it("exposes an entire superset group so larger groups can render overview explicitly", () => {
    const a = entry("a", 2);
    const b = entry("b", 2);
    const c = entry("c", 2);
    for (const item of [a, b, c]) item.brackets[0]!.superset_group = 1;
    expect(supersetGroupEntries([a, b, c], "b")).toEqual([a, b, c]);
  });

  it("does not treat a reused separated letter as a valid paired Focus group", () => {
    const a = entry("a", 2);
    const b = entry("b", 2);
    const gap = entry("gap", 2);
    const c = entry("c", 2);
    for (const item of [a, b, c]) item.brackets[0]!.superset_group = 1;

    expect(twoMemberSuperset([a, b, gap, c], "a")).toBeNull();
  });

  it("returns the first incomplete entry when no active entry is restored", () => {
    expect(focusEntryKey(entries, isDone, null)).toBe("deadlift");
  });

  it("keeps the overview selection when entering focus", () => {
    expect(transitionPresentation("overview", "focus", "press", "squat")).toEqual({
      presentation: "focus",
      focusKey: "press",
    });
  });

  it("keeps Details on the corrected entry while a correction is active", () => {
    expect(pinnedOverviewEntryKey("deadlift", "squat")).toBe("squat");
    expect(pinnedOverviewEntryKey("deadlift", null)).toBe("deadlift");
  });

  it("offers focus mode for a timed prescription", () => {
    expect(isFocusEligible([entry("plank", 3, "time")])).toBe(true);
  });

  it("keeps a superset circuit with more than two members in overview", () => {
    const a = entry("a", 2);
    const b = entry("b", 2);
    const c = entry("c", 2);
    for (const item of [a, b, c]) item.brackets[0]!.superset_group = 1;

    expect(isFocusEligible([a, b, c])).toBe(false);
  });

  it("offers focus mode when a later bracket tracks duration", () => {
    const squat = entry("squat", 2);
    squat.brackets.push({ ...squat.brackets[0]!, id: "rx-squat-time", tracking: "time" });

    expect(isFocusEligible([squat])).toBe(true);
  });

  it("counts remaining sets and exercises from incomplete canonical entries", () => {
    expect(remainingProgress(entries, isDone)).toEqual({
      setsRemaining: 4,
      exercisesRemaining: 2,
    });
  });

  it("subtracts a partial entry's canonical progress from its remaining sets", () => {
    expect(
      remainingProgress(entries, isDone, (candidate) =>
        candidate.key === "deadlift" ? 1 : 0,
      ),
    ).toEqual({
      setsRemaining: 3,
      exercisesRemaining: 2,
    });
  });
});

describe("railState", () => {
  const e = (key: string): ExerciseEntry => ({
    key,
    exercise_id: key,
    name: key,
    brackets: [],
  });
  const railEntries = [e("a"), e("b"), e("c"), e("d")];
  const noneSkipped = () => false;

  it("marks the current entry (or entries, for a live superset pair)", () => {
    expect(
      railState(railEntries, e("b"), new Set(["b"]), noneSkipped, () => false),
    ).toBe("current");
    expect(
      railState(
        railEntries,
        e("c"),
        new Set(["b", "c"]),
        noneSkipped,
        () => false,
      ),
    ).toBe("current");
  });

  it("marks a skipped entry skipped even if it would otherwise be done", () => {
    expect(
      railState(
        railEntries,
        e("a"),
        new Set(),
        (x) => x.key === "a",
        () => true,
      ),
    ).toBe("skipped");
  });

  it("marks a completed, non-current, non-skipped entry done", () => {
    expect(
      railState(
        railEntries,
        e("a"),
        new Set(["b"]),
        noneSkipped,
        (x) => x.key === "a",
      ),
    ).toBe("done");
  });

  it("marks exactly the first not-done, not-skipped, not-current entry next", () => {
    // b is current, a is done, c is the first untouched entry after it
    const isDoneRail = (x: ExerciseEntry) => x.key === "a";
    expect(
      railState(railEntries, e("c"), new Set(["b"]), noneSkipped, isDoneRail),
    ).toBe("next");
    expect(
      railState(railEntries, e("d"), new Set(["b"]), noneSkipped, isDoneRail),
    ).toBe("upcoming");
  });
});

describe("supersetRoundView — member by member", () => {
  const m = (progress: number, target = 3, skipped = false) => ({ progress, target, skipped });

  it("starts on A1: A1 NOW, A2 NEXT, round 1 of 3", () => {
    const view = supersetRoundView(m(0), m(0));
    expect(view).toEqual({
      nowIndex: 0,
      tail: false,
      states: ["now", "next"],
      roundIndex: 1,
      roundTotal: 3,
    });
  });

  it("moves to A2 once A1 is ahead; A1 reads done for this round", () => {
    const view = supersetRoundView(m(1), m(0))!;
    expect(view.nowIndex).toBe(1);
    expect(view.states).toEqual(["done", "now"]);
    expect(view.roundIndex).toBe(1);
  });

  it("returns to A1 for the next round, which is round 2", () => {
    const view = supersetRoundView(m(1), m(1))!;
    expect(view.nowIndex).toBe(0);
    expect(view.states).toEqual(["now", "next"]);
    expect(view.roundIndex).toBe(2);
  });

  it("H1: a skipped A1 is finished, so A2 is NOW and can be logged", () => {
    const view = supersetRoundView(m(0, 3, true), m(0))!;
    expect(view.nowIndex).toBe(1);
    expect(view.tail).toBe(true);
    expect(view.states).toEqual(["skipped", "now"]);
  });

  it("H1: a skipped A2 after A1 logged leaves A1 NOW, not the skipped A2", () => {
    const view = supersetRoundView(m(1), m(0, 3, true))!;
    expect(view.nowIndex).toBe(0);
    expect(view.tail).toBe(true);
    expect(view.states).toEqual(["now", "skipped"]);
    // the tail counts the member that is going on: set 2 of 3
    expect(view.roundIndex).toBe(2);
    expect(view.roundTotal).toBe(3);
  });

  it("is over when both members are finished, skipped or met", () => {
    expect(supersetRoundView(m(3), m(3))).toBeNull();
    expect(supersetRoundView(m(0, 3, true), m(3))).toBeNull();
    expect(supersetRoundView(m(0, 3, true), m(0, 3, true))).toBeNull();
  });

  it("the tail of an unequal pair: the met member is done, the other carries on", () => {
    const view = supersetRoundView(m(3, 3), m(3, 4))!;
    expect(view.tail).toBe(true);
    expect(view.nowIndex).toBe(1);
    expect(view.states).toEqual(["done", "now"]);
    expect(view.roundIndex).toBe(4);
    expect(view.roundTotal).toBe(4);
  });

  it("keeps a completed but ahead member paired with the unfinished final member", () => {
    const view = supersetRoundView(m(2), m(3))!;
    expect(view).toEqual({
      nowIndex: 0,
      tail: false,
      states: ["now", "done"],
      roundIndex: 3,
      roundTotal: 3,
    });
  });

  it("a level pair is not a finished pair just because progress is equal", () => {
    const view = supersetRoundView(m(3, 3), m(3, 4))!;
    expect(view.tail).toBe(true);
  });

  it("honours a tapped partner (log out of order) only while it has work left", () => {
    expect(supersetRoundView(m(0), m(0), 1)!.nowIndex).toBe(1);
    expect(supersetRoundView(m(0), m(0), 1)!.states).toEqual(["next", "now"]);
    // override pointing at a finished member is ignored
    expect(supersetRoundView(m(0), m(3), 1)!.nowIndex).toBe(0);
  });

  it("by-feel members are never met, so the round never ends by itself", () => {
    expect(memberFinished({ progress: 9, target: 0, skipped: false })).toBe(false);
    expect(memberFinished({ progress: 0, target: 0, skipped: true })).toBe(true);
    expect(supersetRoundView(m(2, 0), m(2, 0))!.roundTotal).toBe(0);
  });
});

describe("roundPlacement — what a member log means for rest", () => {
  const count = (progress: number, finished = false) => ({ progress, finished });

  it("A1 first in a round: the partner is level, so A1 carries the real rest and the round stays open", () => {
    expect(roundPlacement({ progress: 0 }, count(0))).toEqual({
      secondOfRound: false,
      roundOpenAfter: true,
    });
  });

  it("H3: A2 after A1 is the SECOND of the round — its gap is not a rest — and closes the round", () => {
    expect(roundPlacement({ progress: 0 }, count(1))).toEqual({
      secondOfRound: true,
      roundOpenAfter: false,
    });
  });

  it("the next round's A1 is a first member again, with a real rest before it", () => {
    expect(roundPlacement({ progress: 1 }, count(1))).toEqual({
      secondOfRound: false,
      roundOpenAfter: true,
    });
  });

  it("uses a finished partner's count, while an absent partner is independent", () => {
    expect(roundPlacement({ progress: 2 }, count(3, true))).toEqual({
      secondOfRound: true,
      roundOpenAfter: false,
    });
    expect(roundPlacement({ progress: 0 }, null)).toEqual({
      secondOfRound: false,
      roundOpenAfter: false,
    });
  });

  it("SS-FINAL-REST: the final equal-target member logs second after the partner finishes", () => {
    // The witnessed state: partner has all 3 sets, this member has 2 of 3.
    expect(roundPlacement({ progress: 2 }, count(3, true))).toEqual({
      secondOfRound: true,
      roundOpenAfter: false,
    });
  });

  it("keeps an unequal completed tail independent when it has no set ahead", () => {
    expect(roundPlacement({ progress: 3 }, count(2, true))).toEqual({
      secondOfRound: false,
      roundOpenAfter: false,
    });
  });

  it("treats a skipped partner as an independent tail even when its count is ahead", () => {
    expect(roundPlacement({ progress: 2 }, { progress: 3, finished: true, skipped: true })).toEqual({
      secondOfRound: false,
      roundOpenAfter: false,
    });
  });

  it("uses unfinished circuit members only to decide whether the round stays open", () => {
    expect(circuitPlacement({ progress: 2 }, [count(3, true), count(2)])).toEqual({
      secondOfRound: true,
      roundOpenAfter: true,
    });
    expect(circuitPlacement({ progress: 2 }, [count(3, true), count(1)])).toEqual({
      secondOfRound: true,
      roundOpenAfter: true,
    });
  });

  it("logging the same member twice in a row keeps the round open", () => {
    expect(roundPlacement({ progress: 2 }, count(1))).toEqual({
      secondOfRound: false,
      roundOpenAfter: true,
    });
  });
});

describe("#100: a timed or done member is a round member like a reps member", () => {
  /** A1 push-ups for reps, then an A2 tracked by `tracking`, as one superset. */
  const mixedPair = (tracking: "time" | "done") => {
    const a1 = entry("push-up", 3);
    const a2 = entry(tracking === "time" ? "plank" : "carry", 3, tracking);
    for (const item of [a1, a2]) item.brackets[0]!.superset_group = 1;
    return [a1, a2] as const;
  };
  /** What Session's logSet asks: this member's placement against every other
   *  member of its run, from the working sets each has logged so far. */
  const placementOf = (
    run: readonly ExerciseEntry[],
    key: string,
    progress: Record<string, number>,
  ) =>
    memberPlacement(
      { progress: progress[key] ?? 0 },
      roundPartners(run, key).map((other) => ({
        progress: progress[other.key] ?? 0,
        finished: (progress[other.key] ?? 0) >= 3,
      })),
    );

  for (const tracking of ["time", "done"] as const) {
    describe(`reps + ${tracking}`, () => {
      it("each member's round partner is the other, while the paired round UI stays reps-only", () => {
        const [a1, a2] = mixedPair(tracking);
        expect(roundPartners([a1, a2], a1.key)).toEqual([a2]);
        expect(roundPartners([a1, a2], a2.key)).toEqual([a1]);
        // the paired round UI's eligibility is unchanged (#100 constraint)
        expect(twoMemberSuperset([a1, a2], a1.key)).toBeNull();
      });

      it("A1 first in a round carries the real rest and leaves the round open: no rest yet", () => {
        const run = mixedPair(tracking);
        expect(placementOf(run, run[0].key, {})).toEqual({
          secondOfRound: false,
          roundOpenAfter: true,
        });
      });

      it("H3: A2 after A1 is the second of the round (its gap is not a rest) and closes it", () => {
        const run = mixedPair(tracking);
        expect(placementOf(run, run[1].key, { [run[0].key]: 1 })).toEqual({
          secondOfRound: true,
          roundOpenAfter: false,
        });
      });

      it("the next round's A1 is a first member again, with a real rest before it", () => {
        const run = mixedPair(tracking);
        expect(
          placementOf(run, run[0].key, { [run[0].key]: 1, [run[1].key]: 1 }),
        ).toEqual({ secondOfRound: false, roundOpenAfter: true });
      });

      it(`the same answer when the ${tracking} member comes first`, () => {
        const [a1, a2] = mixedPair(tracking);
        const swapped = [a2, a1] as const;
        expect(placementOf(swapped, a1.key, { [a2.key]: 1 })).toEqual({
          secondOfRound: true,
          roundOpenAfter: false,
        });
      });
    });
  }

  it("has no partners for a straight set, a group of one, or a reused letter after a gap", () => {
    const solo = entry("solo", 3);
    const lone = entry("lone", 3, "time");
    lone.brackets[0]!.superset_group = 2;
    expect(roundPartners([solo, lone], solo.key)).toEqual([]);
    expect(roundPartners([solo, lone], lone.key)).toEqual([]);
    expect(roundPartners([solo], null)).toEqual([]);

    const a = entry("a", 2);
    const b = entry("b", 2, "time");
    const gap = entry("gap", 2);
    const c = entry("c", 2, "done");
    for (const item of [a, b, c]) item.brackets[0]!.superset_group = 1;
    expect(roundPartners([a, b, gap, c], a.key)).toEqual([]);
  });

  it("counts a circuit's timed and done stations too", () => {
    const a = entry("a", 2);
    const b = entry("b", 2, "time");
    const c = entry("c", 2, "done");
    for (const item of [a, b, c]) item.brackets[0]!.superset_group = 1;
    expect(roundPartners([a, b, c], b.key)).toEqual([a, c]);
  });

  it("memberPlacement is roundPlacement for one partner, circuitPlacement for more, a straight set for none", () => {
    const count = (progress: number, finished = false) => ({ progress, finished });
    for (const mine of [0, 1, 2]) {
      for (const partner of [count(0), count(1), count(2, true), count(3, true)]) {
        expect(memberPlacement({ progress: mine }, [partner])).toEqual(
          roundPlacement({ progress: mine }, partner),
        );
        const circuit = [partner, count(1)];
        expect(memberPlacement({ progress: mine }, circuit)).toEqual(
          circuitPlacement({ progress: mine }, circuit),
        );
      }
      expect(memberPlacement({ progress: mine }, [])).toEqual(
        roundPlacement({ progress: mine }, null),
      );
    }
  });
});

describe("nextRoundMember — #190", () => {
  const m = (progress: number, target = 3, skipped = false) => ({ progress, target, skipped });

  it("names the member still owing the round, and the first member once the round closes", () => {
    // two members: A1 done this round, A2 owes it; then level again
    expect(nextRoundMember([m(1), m(0)])).toBe(1);
    expect(nextRoundMember([m(1), m(1)])).toBe(0);
    // a circuit of three, station by station
    expect(nextRoundMember([m(0), m(0), m(0)])).toBe(0);
    expect(nextRoundMember([m(1), m(0), m(0)])).toBe(1);
    expect(nextRoundMember([m(1), m(1), m(0)])).toBe(2);
    expect(nextRoundMember([m(1), m(1), m(1)])).toBe(0);
  });

  it("agrees with the paired round's NOW member", () => {
    for (let a = 0; a <= 3; a++)
      for (let b = 0; b <= 3; b++) {
        const view = supersetRoundView(m(a, 4), m(b, 4));
        expect(nextRoundMember([m(a, 4), m(b, 4)])).toBe(view?.nowIndex ?? null);
      }
  });

  it("passes over finished and skipped members, and is null once all are", () => {
    expect(nextRoundMember([m(2, 2), m(1), m(1)])).toBe(1);
    expect(nextRoundMember([m(1), m(0, 3, true), m(1)])).toBe(0);
    expect(nextRoundMember([m(2, 2), m(0, 2, true)])).toBeNull();
    expect(nextRoundMember([])).toBeNull();
  });

  it("an unequal tail goes to the member that is left", () => {
    expect(nextRoundMember([m(2, 2), m(1, 3)])).toBe(1);
  });
});
