// Which fitness fields Garmin gives this key: `run.sh fields`.
//
// Three read-only requests to Garmin and nothing to our server. It prints field
// NAMES and whether each was there, never a value, a date or a count, so its
// output can be pasted anywhere. The names this sync reads are not in Garmin's
// documentation (garmin.ts); this says whether they are right. All of them were
// there on 2026-12-28; run it again if Garmin's answers change.
import { GarminClient, GarminError, HEART_RATE_ZONES_PATH, parseThreshold, parseVo2Max, VO2MAX_PATH } from "../../supabase/functions/endurance-sync/garmin.ts";

export interface FieldReport {
  what: "vo2max" | "threshold" | "activity list";
  path: string;
  /** "ok", or what kept it from us. */
  answer: string;
  expected: Record<string, boolean>;
  /** Every other name seen, as a path; a list is []. */
  other_names: string[];
  means: string;
}

const NAME = /^[A-Za-z_][A-Za-z0-9_]{0,59}$/;

/** Every field name with something in it, as a path. A key that is not a plain name could be data, and is left out. */
export function names(body: unknown, at = "", out = new Set<string>()): Set<string> {
  if (Array.isArray(body)) for (const x of body) names(x, `${at}[]`, out);
  else if (body !== null && typeof body === "object") {
    for (const [k, v] of Object.entries(body)) {
      if (!NAME.test(k) || v === null) continue;
      const path = at === "" ? k : `${at}.${k}`;
      out.add(path);
      names(v, path, out);
    }
  }
  return out;
}

const refused = "Garmin does not give this to a personal key. The app shows nothing for it and asks once a week.";
const unanswered = "Garmin did not answer. Run this again later.";

export async function fieldReport(client: GarminClient, now = new Date()): Promise<FieldReport[]> {
  const day = (ago: number) => new Date(now.getTime() - ago * 86_400_000).toISOString().slice(0, 10);
  const one = async (
    what: FieldReport["what"], path: string, get: () => Promise<unknown>, wanted: string[], means: (body: unknown, has: (n: string) => boolean) => string,
  ): Promise<FieldReport> => {
    let body: unknown;
    try {
      body = await get();
    } catch (e) {
      if (!(e instanceof GarminError)) throw e;
      return {
        what, path, answer: e.status === null ? "no answer" : `HTTP ${e.status}`, expected: Object.fromEntries(wanted.map((w) => [w, false])),
        other_names: [], means: e.retryable ? unanswered : refused,
      };
    }
    const seen = names(body), has = (n: string) => seen.has(n);
    return {
      what, path, answer: "ok", expected: Object.fromEntries(wanted.map((w) => [w, has(w)])),
      other_names: [...seen].filter((n) => !wanted.includes(n)).sort(), means: means(body, has),
    };
  };
  const changed = "The names are not the ones this sync reads. It stores nothing until parse code in garmin.ts names the right ones.";
  return [
    await one("vo2max", VO2MAX_PATH, () => client.vo2MaxRange(day(365), day(0)),
      ["[].generic.calendarDate", "[].generic.vo2MaxPreciseValue", "[].generic.vo2MaxValue"],
      (b, has) => {
        const read = parseVo2Max(b);
        if (read === null) return changed;
        if (read.length === 0) return "Garmin holds no running VO2 max for the past year. There is nothing to show.";
        return has("[].generic.vo2MaxPreciseValue") ? "Works as built, to a tenth." : "Works, in whole numbers only.";
      }),
    await one("threshold", HEART_RATE_ZONES_PATH, () => client.heartRateZones(),
      ["[].sport", "[].lactateThresholdHeartRateUsed"],
      (b) => {
        const read = parseThreshold(b);
        if (read === null) return changed;
        return read.bpm === null ? "No threshold heart rate is set for running, so none is proposed." : "Works as built: it is proposed, and you decide.";
      }),
    await one("activity list", "/activitylist-service/activities/search/activities", () => client.listActivities(0, 20, day(365), day(0)),
      ["[].vO2MaxValue"],
      (_b, has) => has("[].vO2MaxValue")
        ? "Not used: the daily reading is finer. It could stand in if the first answer above is a refusal."
        : "Not there, and not used."),
  ];
}
