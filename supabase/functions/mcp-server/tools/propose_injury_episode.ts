import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { assertIsoDate, todayIso } from "../lib/dates.ts";
import {
  trimmedSingleLineName,
  trimmedText,
} from "../lib/writeValidation.ts";
import {
  dbRefusal,
  guard,
  jsonResult,
  OPEN_PROPOSALS_FULL,
  ToolError,
  type RequestContext,
} from "../lib/errors.ts";

/**
 * Write down an injury the athlete described in chat, as a PROPOSAL
 * (`symptom_episodes.proposed_by = 'coach'`, `confirmed_at` null). It is not a
 * fact until the athlete confirms it in the app: v_injury_state and
 * v_symptom_episode_state exclude it, and a trigger refuses any confirmation
 * that does not come from the owner's own session, so this service-role path
 * structurally cannot make it true. That is why the in-app coach may call it.
 *
 * Injury is self-reported, never predicted: this records what the athlete
 * said, with the dates they gave, and nothing else.
 */

const SIDES = ["left", "right", "bilateral", "n/a"] as const;

/** The regions the app's pain check-in offers. A proposal in one of these is
 *  one a later check-in about the same place can file against. */
export const APP_REGIONS = [
  "Knee",
  "Ankle",
  "Shin",
  "Foot",
  "Hip",
  "Thigh",
  "Lower back",
  "Upper back",
  "Shoulder",
  "Elbow",
  "Wrist/hand",
  "Neck",
  "Other",
] as const;

interface EpisodeRow {
  id: string;
  body_region: string;
  side: string | null;
  opened_on: string;
  closed_on: string | null;
  confirmed_at: string | null;
  note: string | null;
}

/**
 * Validate the dates of a proposal against today (the athlete's own calendar
 * day). Pure, exported for the test.
 */
export function assertProposalDates(
  status: "active" | "resolved",
  onset: string,
  resolvedOn: string | undefined,
  today: string,
): void {
  assertIsoDate(onset, "onset");
  if (onset > today) {
    throw new ToolError(
      `onset ${onset} is in the future (today is ${today}). Use the date the ` +
        "athlete gave; for an approximate one use the first of the month or " +
        "year and say so in note.",
    );
  }
  if (status === "active") {
    if (resolvedOn !== undefined) {
      throw new ToolError(
        "resolved_on is only for status 'resolved'. An active episode has no " +
          "end date; only the athlete closes one.",
      );
    }
    return;
  }
  if (resolvedOn === undefined) {
    throw new ToolError(
      "status 'resolved' needs resolved_on, the date the athlete said it " +
        "cleared up (approximate is fine: say so in note).",
    );
  }
  assertIsoDate(resolvedOn, "resolved_on");
  if (resolvedOn < onset) {
    throw new ToolError(`resolved_on ${resolvedOn} is before onset ${onset}.`);
  }
  if (resolvedOn > today) {
    throw new ToolError(
      `resolved_on ${resolvedOn} is in the future (today is ${today}).`,
    );
  }
}

const same = (a: string, b: string) =>
  a.trim().toLowerCase() === b.trim().toLowerCase();

export function registerProposeInjuryEpisode(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "propose_injury_episode",
    {
      title: "Propose injury episode",
      description:
        "Propose an injury episode the athlete has TOLD you about — a current " +
        "problem or past history (\"had Achilles trouble in 2021, cleared up " +
        "by autumn\"). It lands as a PROPOSAL the athlete confirms in the " +
        "app; until then it is not a fact: get_injuries lists it under " +
        "pending_proposals and nothing else treats it as an injury. Never " +
        "propose an injury the athlete did not describe, and never infer or " +
        "predict one from training data. Use the athlete's own dates: onset " +
        "may be years back; a resolved history needs resolved_on. For an " +
        "approximate date use the first of the month or year and say so in " +
        "note. Prefer an app region (" + APP_REGIONS.join(", ") + ") " +
        "so later pain check-ins file against it, and put the specific " +
        "structure (Achilles, posterior tibial tendon) in note. One call per " +
        "episode. After calling, tell the athlete in a line what you proposed " +
        "and that it is waiting for them to confirm.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        openWorldHint: false,
      },
      inputSchema: {
        region: trimmedSingleLineName(60, "region").describe(
          "Body region, ideally one of the app's regions listed above.",
        ),
        side: z
          .enum(SIDES)
          .default("n/a")
          .describe("left, right, bilateral, or n/a (midline or unknown)."),
        onset: z
          .string()
          .describe("When it started, YYYY-MM-DD. May be far in the past."),
        status: z
          .enum(["active", "resolved"])
          .describe(
            "'active' if it still bothers them, 'resolved' if they said it " +
              "cleared up.",
          ),
        resolved_on: z
          .string()
          .optional()
          .describe("Required with status 'resolved': when it cleared up."),
        note: trimmedText(500, "note")
          .optional()
          .describe(
            "The specific structure or context in the athlete's words, and " +
              "whether a date is approximate. Not a diagnosis you made.",
          ),
      },
    },
    (args) =>
      guard(ctx, "propose_injury_episode", async () => {
        const today = await todayIso(db);
        assertProposalDates(args.status, args.onset, args.resolved_on, today);
        const side = args.side ?? "n/a";
        const closedOn = args.status === "resolved"
          ? args.resolved_on ?? null
          : null;

        const existing = must(
          await db.client
            .from("symptom_episodes")
            .select(
              "id, body_region, side, opened_on, closed_on, confirmed_at, note",
            )
            .eq("user_id", db.ownerId)
            .is("dismissed_at", null),
          "existing injury episodes",
        ) as EpisodeRow[];
        const sameSpot = existing.filter(
          (e) => same(e.body_region, args.region) && (e.side ?? "n/a") === side,
        );

        // The same proposal twice (a retried turn, a repeated sentence) is one
        // proposal, not two cards for the athlete to dismiss.
        const duplicate = sameSpot.find(
          (e) =>
            e.confirmed_at === null &&
            e.opened_on === args.onset &&
            (e.closed_on ?? null) === closedOn,
        );
        const similar = sameSpot
          .filter((e) => e !== duplicate)
          .map((e) => ({
            episode_id: e.id,
            body_region: e.body_region,
            side: e.side,
            opened_on: e.opened_on,
            closed_on: e.closed_on,
            confirmed: e.confirmed_at !== null,
          }));
        if (duplicate) {
          return jsonResult({
            data: {
              proposal: {
                episode_id: duplicate.id,
                body_region: duplicate.body_region,
                side: duplicate.side,
                opened_on: duplicate.opened_on,
                closed_on: duplicate.closed_on,
                note: duplicate.note,
                status: "proposed_unconfirmed",
              },
            },
            metadata: {
              already_proposed: true,
              similar_existing: similar,
              note:
                "This exact episode is already waiting for the athlete to " +
                "confirm. Nothing new was written.",
            },
          });
        }

        const row = {
          id: crypto.randomUUID(),
          user_id: db.ownerId,
          body_region: args.region,
          side,
          opened_on: args.onset,
          closed_on: closedOn,
          note: args.note ?? null,
          proposed_by: "coach",
          confirmed_at: null,
        };
        const inserted = await db.client.from("symptom_episodes").insert(row).select("id");
        // At the open-proposal cap (ST-183) the database's own words go back.
        if (inserted.error) {
          throw dbRefusal(inserted.error, "This injury proposal", [OPEN_PROPOSALS_FULL]);
        }

        return jsonResult({
          data: {
            proposal: {
              episode_id: row.id,
              body_region: row.body_region,
              side: row.side,
              opened_on: row.opened_on,
              closed_on: row.closed_on,
              note: row.note,
              status: "proposed_unconfirmed",
            },
          },
          metadata: {
            already_proposed: false,
            similar_existing: similar,
            note:
              "Proposed, NOT confirmed. It is not an injury on record until " +
              "the athlete confirms it in the app; do not describe it as " +
              "recorded. If similar_existing lists an episode for the same " +
              "spot, mention it so they can decline a duplicate.",
          },
        });
      }),
  );
}
