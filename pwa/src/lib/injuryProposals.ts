// Injury episodes the coach PROPOSED from chat (ST-108), and the athlete's
// yes or no. Data only: there is no screen for these in the PWA (frozen to
// fixes); native renders them. A proposal is not an injury until confirmed:
// v_injury_state and v_symptom_episode_state leave it out, so nothing else in
// the app treats it as one.
//
// Direct PostgREST under owner RLS and online only, like the Record pin's goal
// write, not the outbox: confirming is a decision made looking at the card,
// and a queued "yes" replayed later under a different account would be the
// wrong person agreeing. The database stamps the time and refuses anyone but
// the owner (`guard_symptom_episode_confirmation`).
import { supabase } from "./supabase";
import { throwIf } from "./data";
import type { InjuryProposal } from "./types";

/** This person's pending proposals, newest first. */
export async function getInjuryProposals(
  ownerId: string,
): Promise<InjuryProposal[]> {
  const { data, error } = await supabase
    .from("v_injury_proposals")
    .select(
      "episode_id, body_region, side, opened_on, closed_on, status, note, proposed_at",
    )
    .eq("user_id", ownerId)
    .order("proposed_at", { ascending: false });
  throwIf(error);
  return (data ?? []) as InjuryProposal[];
}

async function decide(
  episodeId: string,
  column: "confirmed_at" | "dismissed_at",
): Promise<void> {
  const { data, error } = await supabase
    .from("symptom_episodes")
    // The value is replaced by the server's clock; only "not null" matters.
    .update({ [column]: new Date().toISOString() })
    .eq("id", episodeId)
    .is("confirmed_at", null)
    .is("dismissed_at", null)
    .select("id");
  throwIf(error);
  // RLS and the pending filters answer "not yours / already decided" with zero
  // rows, not an error. Say so rather than claiming it worked.
  if (!data || data.length === 0) {
    throw new Error("That injury proposal is no longer waiting for an answer");
  }
}

/** The athlete says yes: the episode becomes part of their injury history. */
export function confirmInjuryProposal(episodeId: string): Promise<void> {
  return decide(episodeId, "confirmed_at");
}

/** The athlete says no: the proposal is kept but never shown again. */
export function dismissInjuryProposal(episodeId: string): Promise<void> {
  return decide(episodeId, "dismissed_at");
}
