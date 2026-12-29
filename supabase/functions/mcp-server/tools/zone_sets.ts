// Running anchors (ST-125, TP-6; spec 4.2-4.5).
//
//   get_zone_sets     the athlete's live anchors (CS, AeT HR, LTHR, CP per
//                     power source), the proposals waiting for them, and the
//                     zones those anchors give.
//   propose_zone_set  an anchor from a test the athlete DESCRIBED in chat (a
//                     lab report, two time trials, a 30-minute TT, a race, a
//                     drift test), written as a PROPOSAL they confirm in the
//                     app. The number is computed in Postgres
//                     (zone_set_resolve), never by the model.
//
// There is no confirm tool, on purpose. zone_sets' trigger accepts a
// confirmation only from the owner's own session, and this server is the
// service role with no auth.uid(), so no MCP caller (the in-app coach or
// Claude Desktop) can confirm an anchor: spec 4.3's "confirm_zone_set is OFF
// for the in-app coach" holds in the database, not just at the connector.
//
// 20261229230000 added by_hand and max_hr: a number the athlete names ("make
// my zone 2 end at 146") lands as a proposal like any other. The app has its
// own editor (set_zone_sets), which no tool can call.
//
// The engine's own methods (training_bests, cp_bests) are not offered here:
// the nightly job proposes those from the athlete's runs (v_anchor_candidates).
//
// #189: a proposal stores how it was made, as an adaptation proposal does
// (TP-9, lib/provenance.ts): the training state's fingerprint and the turn's
// prompt and model, written by the server, never the model. It cites nothing:
// the value is computed from the numbers the athlete gave, frozen in `inputs`.
// The nightly job stores the same fingerprint in SQL, with no prompt or model.
//
// Everything is scoped to db.ownerId in code: the service role bypasses RLS.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { assertIsoDate, todayIso } from "../lib/dates.ts";
import { dbRefusal, guard, jsonResult, OPEN_PROPOSALS_FULL, type RequestContext, ToolError } from "../lib/errors.ts";
import { proposalProvenance } from "../lib/provenance.ts";
import { trimmedText } from "../lib/writeValidation.ts";

export const ANCHORS = ["critical_speed", "aet_hr", "lthr", "critical_power"] as const;
type Anchor = typeof ANCHORS[number];

/** The methods a person brings (spec 4.3), by anchor. */
export const PROPOSABLE_METHODS: Record<Anchor, readonly string[]> = {
  critical_speed: ["time_trials", "race", "by_hand"],
  aet_hr: ["lab", "dfa_a1", "hr_drift", "maf", "by_hand", "max_hr"],
  lthr: ["tt_30min", "race_effort", "by_hand", "max_hr"],
  critical_power: ["cp_efforts", "by_hand"],
};
const METHODS = ["time_trials", "race", "lab", "dfa_a1", "hr_drift", "maf", "tt_30min", "race_effort", "cp_efforts", "by_hand", "max_hr"] as const;

const RO = { readOnlyHint: true, destructiveHint: false, openWorldHint: false } as const;

const ANCHOR_READING =
  "Anchors: critical_speed (m/s, with D' in m), aet_hr and lthr (bpm), " +
  "critical_power (W, with W' in J, per power source; only the athlete's " +
  "designated source counts, in_use). confidence follows the method " +
  "(spec: lab, 2-3 time trials, a 30-min TT, CP efforts are high; training " +
  "bests, DFA-alpha1, a drift test, race efforts are medium; a race plus " +
  "one effort, MAF, a number set by hand, shares of a maximum HR and watch_estimate, the watch's own figure, are low). stale: measured more than 12 weeks ago or " +
  "a 14+ day running gap since; say so before using it. Without a confirmed " +
  "AeT the Z2/Z3 boundary is 0.90 x LTHR, an ESTIMATE: say that too.";

function maybe<T>(res: { data: T | null; error: { message: string } | null }, what: string): T | null {
  if (res.error) throw new Error(`${what}: ${res.error.message}`);
  return res.data;
}

interface ZoneVerdict {
  zones?: { zone: number; high: number | null }[];
}
/** One entry of zone_set_timeline. */
interface ZoneChange {
  from: string;
  hr: ZoneVerdict | null;
  speed: ZoneVerdict | null;
  power: ZoneVerdict | null;
  changed: string[];
  anchors: { zone_set_id: string; anchor: string; method: string; value: number; proposed_by: string }[];
}
/** Where zones 1 to 4 end; null without zones. */
const ends = (v: ZoneVerdict | null): number[] | null => v?.zones?.flatMap((z) => (z.high === null ? [] : [z.high])) ?? null;
/** By heart rate, the last beat still in the zone, as the app says it; zone 4 ends at the threshold itself. */
const heartEnds = (v: ZoneVerdict | null): number[] | null =>
  v?.zones?.flatMap((z) => (z.high === null ? [] : [z.zone === 4 ? z.high : z.high - 1])) ?? null;
const EDGE_READING = "A stored HR edge (zones.hr, an aet_hr value) is the first beat of the next zone. The app shows the last beat " +
  "still in the zone, one less: an aet_hr of 151 is \"zone 2 ends at 150\". Say it that way. An lthr is said as it is.";

interface Verdict {
  outcome: string;
  reason: string;
  value?: number | null;
  d_prime_m?: number | null;
  w_prime_j?: number | null;
  confidence?: string;
  zone_floor?: number | null;
  inputs?: Record<string, unknown>;
}

export function registerGetZoneSets(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_zone_sets",
    {
      title: "Get zone sets",
      description:
        "The athlete's running anchors as they stand: the live confirmed CS, " +
        "AeT HR, LTHR and CP (per power source) with method, confidence, when " +
        "measured and whether stale; the proposals waiting for the athlete " +
        "(from you or the nightly engine); their power source; and the HR, " +
        "speed and power zones the live anchors give; and history, every change " +
        "of their zones with the day it counts from and which anchors were new. " +
        "A moved zone is often a better measurement, not fitness. Speed zones are " +
        "shares of critical speed, for threshold and faster: never give speed zone 2 " +
        "as the pace at the top of heart-rate zone 2, which is usually much slower. Read it before " +
        "propose_zone_set. " + ANCHOR_READING,
      annotations: RO,
      inputSchema: {},
    },
    () =>
      guard(ctx, "get_zone_sets", async () => {
        const [live, pending, zones, prefs, timeline] = await Promise.all([
          db.client.from("v_zone_sets").select(
            "zone_set_id, anchor, method, confidence, value, d_prime_m, w_prime_j, power_source, in_use, " +
              "measured_on, age_days, stale, stale_reason, proposed_by, confirmed_at, note",
          ).eq("user_id", db.ownerId).order("anchor", { ascending: true }),
          db.client.from("v_zone_set_proposals").select(
            "zone_set_id, anchor, method, confidence, value, d_prime_m, w_prime_j, power_source, measured_on, " +
              "proposed_by, proposed_at, current_value",
            // The watch's own figure is a third party's reading (data_origin_policy): the model
            // sees it once the athlete has made it their threshold, not while it only waits.
          ).eq("user_id", db.ownerId).neq("method", "watch_estimate").order("proposed_at", { ascending: true }),
          db.client.rpc("zone_set_zones", { p_user: db.ownerId }),
          db.client.from("athlete_training_prefs").select("power_source")
            .eq("user_id", db.ownerId).maybeSingle(),
          db.client.rpc("zone_set_timeline", { p_user: db.ownerId }),
        ]);
        const z = must(zones, "zones") as Record<string, unknown> | null;
        return jsonResult({
          data: {
            anchors: must(live, "anchors"),
            proposals_waiting: must(pending, "proposals"),
            power_source: (maybe(prefs, "training prefs") as { power_source: string | null } | null)?.power_source ?? null,
            zones: z ? { hr: z.hr ?? null, speed: z.speed ?? null, power: z.power ?? null, noise: z.noise ?? null } : null,
            history: ((must(timeline, "history") ?? []) as ZoneChange[]).map((c) => ({
              from: c.from,
              hr_zone_ends_bpm: heartEnds(c.hr),
              speed_zone_ends_mps: ends(c.speed),
              power_zone_ends_w: ends(c.power),
              changed: c.anchors.filter((a) => c.changed.includes(a.zone_set_id))
                .map(({ anchor, method, value, proposed_by }) => ({ anchor, method, value, proposed_by })),
            })),
          },
          metadata: {
            note: ANCHOR_READING + " " + EDGE_READING + " Proposals are NOT anchors until the athlete confirms them in the app.",
          },
        });
      }),
  );
}

const distanceEffort = z.object({
  distance_m: z.number().positive().max(100_000),
  seconds: z.number().positive().max(86_400),
});
const powerEffort = z.object({
  watts: z.number().positive().max(2000),
  seconds: z.number().positive().max(86_400),
});

/** The resolve input for a method, from the tool's arguments; null when a required part is missing. */
export function resolveInput(method: string, a: Record<string, unknown>): Record<string, unknown> | null {
  const has = (...keys: string[]) => keys.every((k) => a[k] !== undefined);
  switch (method) {
    case "time_trials":
      return has("trials") ? { trials: a.trials } : null;
    case "race":
      return has("efforts") ? { efforts: a.efforts } : null;
    case "tt_30min":
      return has("tt_minutes", "avg_hr_last_20") ? { tt_minutes: a.tt_minutes, avg_hr_last_20: a.avg_hr_last_20 } : null;
    case "race_effort":
      return has("race_minutes", "avg_hr") ? { races: [{ minutes: a.race_minutes, avg_hr: a.avg_hr }] } : null;
    case "lab":
    case "dfa_a1":
      return has("bpm") ? { bpm: a.bpm, ...(a.source_detail ? { source_detail: a.source_detail } : {}) } : null;
    case "hr_drift":
      return has("start_hr", "drift", "test_minutes")
        ? { runs: [{ start_hr: a.start_hr, drift: a.drift, minutes: a.test_minutes }] }
        : null;
    case "maf":
      return has("age") ? { age: a.age } : null;
    case "cp_efforts":
      return has("power_efforts") ? { efforts: a.power_efforts } : null;
    case "max_hr":
      return has("max_bpm") ? { max_bpm: a.max_bpm } : null;
    case "by_hand":
      switch (a.anchor) {
        case "critical_speed":
          return has("pace_s_per_km") ? { speed_mps: Math.round(1e6 / (a.pace_s_per_km as number)) / 1000 } : null;
        case "critical_power":
          return has("watts") ? { watts: a.watts } : null;
        default:
          // The athlete names the last beat in zone 2; the edge kept is the beat after it.
          return has("bpm") ? { bpm: (a.bpm as number) + (a.anchor === "aet_hr" ? 1 : 0), ...(a.zone_floor === undefined ? {} : { zone_floor: a.zone_floor }) } : null;
      }
    default:
      return null;
  }
}

const NEEDS: Record<string, string> = {
  time_trials: "trials (2 or 3: distance_m and seconds, one of about 2-5 min and one of 9-12 min)",
  race: "efforts (the race and a second effort: distance_m and seconds)",
  tt_30min: "tt_minutes and avg_hr_last_20",
  race_effort: "race_minutes (30-60) and avg_hr",
  lab: "bpm (the VT1/LT1 heart rate from the report)",
  dfa_a1: "bpm (the heart rate where DFA-alpha1 crossed 0.75)",
  hr_drift: "start_hr, drift (Pa:Hr drift, percent) and test_minutes",
  maf: "age",
  cp_efforts: "power_efforts (2 or 3: watts and seconds, 3-12 min each, one power source)",
  max_hr: "max_bpm (the highest heart rate they have seen)",
  by_hand: "the athlete's own number: bpm (aet_hr, lthr), pace_s_per_km (critical_speed) or watts (critical_power)",
};

interface PendingRow {
  zone_set_id: string;
  method: string;
  value: number;
  power_source: string | null;
}

export function registerProposeZoneSet(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "propose_zone_set",
    {
      title: "Propose zone set",
      description:
        "Propose a running anchor from a test the athlete DESCRIBED to you, as " +
        "a proposal they confirm in the app. Pick the anchor and the method " +
        "that matches what they did, and pass only their numbers: " +
        "critical_speed by time_trials (2-3 trials, one of about 2-5 min and " +
        "one of 9-12 min) or race (a race plus a second effort); lthr by " +
        "tt_30min (the average HR of the last 20 min of a 30-min trial) or " +
        "race_effort (a 30-60 min race's average HR); aet_hr by lab (VT1/LT1 " +
        "from a report), dfa_a1 (from a DFA-alpha1 analysis they ran), " +
        "hr_drift (a 40-60 min steady run: its starting HR and Pa:Hr drift, " +
        "under 5% means that HR is at or below AeT) or maf (180 - age, only " +
        "when they have no LTHR); critical_power by cp_efforts (2-3 efforts of " +
        "3-12 min from ONE power source). When they want to SET a zone " +
        "themselves, use by_hand with the number they name (aet_hr: the last beat " +
        "in zone 2, and the server keeps the next one as the edge; lthr where zone 4 ends; zone_floor is where that zone " +
        "starts, only if they say), or max_hr for both heart-rate anchors from " +
        "their highest heart rate (a rough guide; say so). They can also edit " +
        "their zones in the app, under Running, Your zones. The value is computed by the " +
        "server, never by you. Never estimate a number they did not give. " +
        "Until the athlete confirms it, it is not their anchor; confirming " +
        "replaces the current one of that kind. Training bests are proposed " +
        "nightly from their runs; do not re-propose those.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        anchor: z.enum(ANCHORS),
        method: z.enum(METHODS),
        trials: z.array(distanceEffort).min(2).max(3).optional().describe("time_trials."),
        efforts: z.array(distanceEffort).min(2).max(3).optional().describe("race: the race and a second effort."),
        power_efforts: z.array(powerEffort).min(2).max(3).optional().describe("cp_efforts."),
        tt_minutes: z.number().positive().max(120).optional().describe("tt_30min: the trial's length."),
        avg_hr_last_20: z.number().positive().max(250).optional().describe("tt_30min."),
        race_minutes: z.number().positive().max(600).optional().describe("race_effort."),
        avg_hr: z.number().positive().max(250).optional().describe("race_effort: the race's average HR."),
        bpm: z.number().positive().max(250).optional().describe("lab, dfa_a1, by_hand."),
        zone_floor: z.number().positive().max(250).optional().describe("by_hand, aet_hr or lthr: where that zone starts, only if they said."),
        max_bpm: z.number().positive().max(250).optional().describe("max_hr."),
        pace_s_per_km: z.number().min(125).max(1000).optional().describe("by_hand, critical_speed: seconds per kilometre."),
        watts: z.number().positive().max(800).optional().describe("by_hand, critical_power."),
        source_detail: trimmedText(200, "source_detail").optional().describe(
          "lab, dfa_a1: where the number came from (the lab, the app), as they said it.",
        ),
        start_hr: z.number().positive().max(250).optional().describe("hr_drift: the first half's HR."),
        drift: z.number().min(-50).max(50).optional().describe("hr_drift: Pa:Hr drift, percent."),
        test_minutes: z.number().positive().max(300).optional().describe("hr_drift: the steady part's minutes."),
        age: z.number().int().min(14).max(90).optional().describe("maf."),
        power_source: z.enum(["native", "developer"]).optional().describe(
          "critical_power: 'native' (the watch) or 'developer' (e.g. Stryd). Defaults to the athlete's designated source.",
        ),
        measured_on: z.string().optional().describe("YYYY-MM-DD, the day of the test. Defaults to today."),
        note: trimmedText(500, "note").optional(),
      },
    },
    (args) =>
      guard(ctx, "propose_zone_set", async () => {
        const anchor = args.anchor as Anchor;
        if (!PROPOSABLE_METHODS[anchor].includes(args.method)) {
          throw new ToolError(
            `${args.method} is not a method for ${anchor}; use one of ${PROPOSABLE_METHODS[anchor].join(", ")}.`,
          );
        }
        const input = resolveInput(args.method, args as Record<string, unknown>);
        if (input === null) throw new ToolError(`${args.method} needs ${NEEDS[args.method]}.`);

        let powerSource: string | null = null;
        if (anchor === "critical_power") {
          const prefs = maybe(
            await db.client.from("athlete_training_prefs").select("power_source")
              .eq("user_id", db.ownerId).maybeSingle(),
            "training prefs",
          ) as { power_source: string | null } | null;
          powerSource = args.power_source ?? prefs?.power_source ?? null;
          if (powerSource === null) {
            throw new ToolError(
              "Which power source were these efforts from: the watch (native) or a Connect IQ field such as Stryd (developer)? " +
                "CP is never mixed across sources.",
            );
          }
        }

        const today = await todayIso(db);
        const measuredOn = args.measured_on === undefined ? today : assertIsoDate(args.measured_on, "measured_on");
        if (measuredOn > today) throw new ToolError(`measured_on ${measuredOn} is in the future (today is ${today}).`);

        const verdict = must(
          await db.client.rpc("zone_set_resolve", { p_anchor: anchor, p_method: args.method, p_input: input }),
          "resolve",
        ) as Verdict | null;
        if (!verdict) throw new Error("resolve: no verdict");
        if (verdict.outcome !== "ok") throw new ToolError(`Not proposed: ${verdict.reason}`);

        // #189: how the proposal was made. A state that cannot be read
        // refuses it (NULL means written before #189, never "could not read").
        const provenance = await proposalProvenance(db, ctx);

        let pendingQuery = db.client.from("v_zone_set_proposals")
          .select("zone_set_id, method, value, power_source")
          .eq("user_id", db.ownerId).eq("anchor", anchor);
        pendingQuery = powerSource === null ? pendingQuery.is("power_source", null) : pendingQuery.eq("power_source", powerSource);
        const pending = must(await pendingQuery, "waiting proposals") as unknown as PendingRow[];
        const duplicate = pending.find((p) => p.method === args.method && Number(p.value) === Number(verdict.value));

        const id = duplicate ? duplicate.zone_set_id : crypto.randomUUID();
        if (!duplicate) {
          const inserted = await db.client.from("zone_sets").insert({
            id,
            user_id: db.ownerId,
            anchor,
            method: args.method,
            value: verdict.value,
            d_prime_m: verdict.d_prime_m ?? null,
            w_prime_j: verdict.w_prime_j ?? null,
            zone_floor: verdict.zone_floor ?? null,
            power_source: powerSource,
            measured_on: measuredOn,
            inputs: input,
            note: args.note ?? null,
            proposed_by: "coach",
            confirmed_at: null,
            // #189 provenance, every key on every row (the bulk-insert rule).
            ...provenance.columns,
          }).select("id");
          if (inserted.error) {
            throw dbRefusal(inserted.error, "This zone set proposal", [OPEN_PROPOSALS_FULL, "23514"]);
          }
        }

        let currentQuery = db.client.from("v_zone_sets")
          .select("zone_set_id, method, confidence, value, measured_on, stale")
          .eq("user_id", db.ownerId).eq("anchor", anchor);
        currentQuery = powerSource === null ? currentQuery.is("power_source", null) : currentQuery.eq("power_source", powerSource);
        const current = maybe(await currentQuery.maybeSingle(), "current anchor");

        return jsonResult({
          data: {
            proposal: {
              zone_set_id: id,
              status: "proposed_unconfirmed",
              anchor,
              method: args.method,
              confidence: verdict.confidence ?? null,
              value: verdict.value ?? null,
              d_prime_m: verdict.d_prime_m ?? null,
              w_prime_j: verdict.w_prime_j ?? null,
              power_source: powerSource,
              measured_on: measuredOn,
            },
            current_anchor: current,
          },
          metadata: {
            already_proposed: duplicate !== undefined,
            provenance_note: duplicate
              ? "The identical proposal already waiting keeps the provenance it was stored with."
              : provenance.note,
            note: (anchor === "aet_hr" ? EDGE_READING + " " : "") + "Proposed, NOT confirmed. It is not the athlete's anchor until they confirm it in the app; " +
              "confirming replaces current_anchor. You cannot confirm it.",
          },
        });
      }),
  );
}
