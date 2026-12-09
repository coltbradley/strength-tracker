// Activity annotations and gear (ST-111).
//
//   propose_activity_annotation  the athlete dictated their post-run log in
//                                chat (what they ate and drank, which shoes,
//                                chest strap or wrist); this writes it as a
//                                PROPOSAL the athlete confirms in one tap.
//   get_gear                     shoes and other kit with mileage from the
//                                activities annotated with them.
//
// An annotation is the athlete's word. This server is the service role with
// no auth.uid(), and the table's trigger refuses a confirmed row from anything
// but the owner's own session, so a proposal is all this tool can make: it is
// invisible to every fact read until the athlete confirms it.
//
// Everything is scoped to db.ownerId in code: the service role bypasses RLS.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import { inChunks, inChunksPaged } from "../lib/chunk.ts";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import {
  dbRefusal,
  guard,
  jsonResult,
  OPEN_PROPOSALS_FULL,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";
import { trimmedText } from "../lib/writeValidation.ts";
import { withheldNote } from "../lib/originPolicy.ts";

const UUID = z.string().guid();
export const HR_SOURCES = ["chest_strap", "wrist", "arm_band", "none"] as const;

function maybe<T>(res: { data: T | null; error: { message: string } | null }, what: string): T | null {
  if (res.error) throw new Error(`${what}: ${res.error.message}`);
  return res.data;
}

export interface AnnotationFields {
  carbs_g: number | null;
  sodium_mg: number | null;
  fluid_ml: number | null;
  gear_id: string | null;
  hr_source: string | null;
  note: string | null;
}

export function sameAnnotation(a: AnnotationFields, b: AnnotationFields): boolean {
  return a.carbs_g === b.carbs_g && a.sodium_mg === b.sodium_mg && a.fluid_ml === b.fluid_ml &&
    a.gear_id === b.gear_id && a.hr_source === b.hr_source && a.note === b.note;
}

export function registerProposeActivityAnnotation(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "propose_activity_annotation",
    {
      title: "Propose activity annotation",
      description:
        "Write the post-activity log the athlete DICTATED to you as a proposal " +
        "they confirm in one tap in the app: fuelling actually taken over the " +
        "whole activity (carbs_g, sodium_mg, fluid_ml, totals not rates), the " +
        "gear worn (gear_id from get_gear), the heart-rate source " +
        "(chest_strap, wrist, arm_band, none) and a note. Every field is " +
        "optional; send only what they said. Never estimate a number they did " +
        "not give (\"two gels\" is not grams unless they told you the grams). " +
        "Until the athlete confirms it, it is not on record. Confirming it " +
        "replaces their earlier annotation of the same activity.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        activity_id: UUID.describe("From get_activities."),
        carbs_g: z.number().int().min(0).max(5000).optional(),
        sodium_mg: z.number().int().min(0).max(50000).optional(),
        fluid_ml: z.number().int().min(0).max(50000).optional(),
        gear_id: UUID.optional().describe("From get_gear; an active (not retired) item."),
        hr_source: z.enum(HR_SOURCES).optional(),
        note: trimmedText(1000, "note").optional(),
      },
    },
    (args) =>
      guard(ctx, "propose_activity_annotation", async () => {
        const fields: AnnotationFields = {
          carbs_g: args.carbs_g ?? null,
          sodium_mg: args.sodium_mg ?? null,
          fluid_ml: args.fluid_ml ?? null,
          gear_id: args.gear_id ?? null,
          hr_source: args.hr_source ?? null,
          note: args.note ?? null,
        };
        if (Object.values(fields).every((v) => v === null)) {
          throw new ToolError("Nothing to record: give at least one of fuelling, gear, hr_source or note.");
        }

        // A duplicate's id resolves to the row that counts.
        const held = maybe(
          await db.client.from("activities").select("id, duplicate_of")
            .eq("user_id", db.ownerId).eq("id", args.activity_id).maybeSingle(),
          "activity",
        ) as unknown as { id: string; duplicate_of: string | null } | null;
        if (!held) throw new ToolError("No activity with that id (get_activities).");
        const activityId = held.duplicate_of ?? held.id;
        const live = maybe(
          await db.client.from("v_live_activities").select("id")
            .eq("user_id", db.ownerId).eq("id", activityId).maybeSingle(),
          "activity",
        );
        if (!live) throw new ToolError("That activity was discarded.");

        if (fields.gear_id) {
          const g = maybe(
            await db.client.from("gear").select("id, retired_at")
              .eq("user_id", db.ownerId).eq("id", fields.gear_id).maybeSingle(),
            "gear",
          ) as unknown as { id: string; retired_at: string | null } | null;
          if (!g) throw new ToolError(`${fields.gear_id} is not one of the athlete's gear (get_gear).`);
          if (g.retired_at) throw new ToolError("That gear is retired; ask which pair they wore.");
        }

        // Pending proposals on ANY copy of this activity: one made before a
        // better copy arrived sits on the old copy but belongs to this one.
        const pending = must(
          await db.client.from("v_activity_annotation_proposals")
            .select("annotation_id, carbs_g, sodium_mg, fluid_ml, gear_id, hr_source, note")
            .eq("user_id", db.ownerId)
            .eq("canonical_activity_id", activityId),
          "pending annotations",
        ) as unknown as (AnnotationFields & { annotation_id: string })[];
        const duplicate = pending.find((p) => sameAnnotation(p, fields));
        const id = duplicate ? duplicate.annotation_id : crypto.randomUUID();
        if (!duplicate) {
          const inserted = await db.client.from("activity_annotations").insert({
            id,
            user_id: db.ownerId,
            activity_id: activityId,
            ...fields,
            proposed_by: "coach",
            confirmed_at: null,
          }).select("id");
          // At the open-proposal cap (#116) the database's own words go back.
          if (inserted.error) throw dbRefusal(inserted.error, "This annotation", [OPEN_PROPOSALS_FULL]);
        }
        return jsonResult({
          data: {
            proposal: { annotation_id: id, status: "proposed_unconfirmed", activity_id: activityId, ...fields },
          },
          metadata: {
            already_proposed: duplicate !== undefined,
            ...(activityId !== args.activity_id ? { resolved_from: args.activity_id } : {}),
            note: "Proposed, NOT confirmed. It is not on record until the athlete confirms it in the app.",
          },
        });
      }),
  );
}

interface GearRow {
  gear_id: string;
  kind: string;
  name: string;
  initial_km: number;
  retire_at_km: number | null;
  retired_at: string | null;
  activities: number;
  activities_without_distance: number;
  distance_km: number;
  retire_due: boolean;
  last_used_at: string | null;
}

export function registerGetGear(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_gear",
    {
      title: "Get gear",
      description:
        "The athlete's shoes and other gear, with distance: the starting " +
        "distance they entered plus every activity whose confirmed annotation " +
        "names it. activities_without_distance makes the total a floor (a run " +
        "with no distance is unknown, not zero). retire_due compares with the " +
        "athlete's OWN threshold (retire_at_km); with none set there is no " +
        "verdict, and shoe lifespan figures are convention, not evidence. " +
        "Retired gear is left out unless include_retired.",
      inputSchema: {
        include_retired: z.boolean().optional(),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    (args) =>
      guard(ctx, "get_gear", async () => {
        let q = db.client.from("v_gear_mileage")
          .select("gear_id, kind, name, initial_km, retire_at_km, retired_at, activities, " +
            "activities_without_distance, distance_km, retire_due, last_used_at")
          .eq("user_id", db.ownerId);
        if (!args.include_retired) q = q.is("retired_at", null);
        const rows = must(await q.order("name", { ascending: true }), "gear") as unknown as GearRow[];

        // Distance is a sum of activity measurements: a piece of gear worn on
        // an activity the model may not see has its distance withheld.
        const used = rows.filter((r) => r.activities > 0).map((r) => r.gear_id);
        const withheldByGear = new Map<string, number>();
        if (used.length > 0) {
          // Paged and batched: a link cut off by the row cap would leave a
          // withheld activity's distance inside the total.
          const annotated = await inChunksPaged<{ activity_id: string; gear_id: string }>(
            used,
            "annotated activities",
            (part, from, to) =>
              db.client.from("v_activity_annotations").select("activity_id, gear_id")
                .eq("user_id", db.ownerId).in("gear_id", part)
                .order("activity_id", { ascending: true })
                .range(from, to),
          );
          const ids = [...new Set(annotated.map((a) => a.activity_id))];
          const eligible = new Set(
            (await inChunks<{ activity_id: string; model_eligible: boolean }>(
              ids,
              "activity eligibility",
              (part) =>
                db.client.from("v_activity_model_eligibility").select("activity_id, model_eligible")
                  .eq("user_id", db.ownerId).in("activity_id", part),
            )).filter((e) => e.model_eligible).map((e) => e.activity_id),
          );
          for (const a of annotated) {
            if (!eligible.has(a.activity_id)) withheldByGear.set(a.gear_id, (withheldByGear.get(a.gear_id) ?? 0) + 1);
          }
        }
        const gear = rows.map((r) => {
          const withheld = withheldByGear.get(r.gear_id) ?? 0;
          return withheld > 0
            ? { ...r, distance_km: null, retire_due: null, withheld_activities: withheld }
            : { ...r, withheld_activities: 0 };
        });
        const withheld = gear.reduce((n, g) => n + g.withheld_activities, 0);
        return jsonResult({
          data: { gear },
          metadata: {
            count: gear.length,
            ...(withheld ? { withheld_activities: withheld, note: withheldNote(withheld) } : {}),
            ...(gear.length === 0 ? { note: "No gear on record. The athlete adds shoes in the app." } : {}),
          },
        });
      }),
  );
}
