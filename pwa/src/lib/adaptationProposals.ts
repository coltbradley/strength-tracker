// Adaptations the coach PROPOSED (ST-100), and the athlete's yes or no. Data
// only, like injuryProposals.ts: there is no screen for these in the PWA
// (frozen to fixes); native renders them. A proposal changes nothing until
// confirmed: v_active_adaptations lists confirmed rows only.
//
// Direct PostgREST under owner RLS and online only, not the outbox: confirming
// is a decision made looking at the card, and a queued "yes" replayed later
// under a different account would be the wrong person agreeing. The database
// stamps the time, refuses anyone but the owner, and refuses to confirm a
// proposal whose window has ended (`guard_adaptation_proposal`): that one can
// only be dismissed.
import { supabase } from "./supabase";
import { throwIf } from "./data";
import type { AdaptationProposal } from "./types";

const PENDING_COLUMNS =
  "proposal_id, kind, modality, exercise_id, starts_on, ends_on, change, explanation, proposed_at, stale";

/** This person's pending adaptation proposals, newest first. */
export async function getAdaptationProposals(
  ownerId: string,
): Promise<AdaptationProposal[]> {
  const { data, error } = await supabase
    .from("v_adaptation_proposals")
    .select(PENDING_COLUMNS)
    .eq("user_id", ownerId)
    .order("proposed_at", { ascending: false });
  throwIf(error);
  return (data ?? []) as AdaptationProposal[];
}

async function decide(
  proposalId: string,
  column: "confirmed_at" | "dismissed_at",
): Promise<void> {
  const { data, error } = await supabase
    .from("adaptation_proposals")
    // The value is replaced by the server's clock; only "not null" matters.
    .update({ [column]: new Date().toISOString() })
    .eq("id", proposalId)
    .is("confirmed_at", null)
    .is("dismissed_at", null)
    .select("id");
  throwIf(error);
  // RLS and the pending filters answer "not yours / already decided" with zero
  // rows, not an error. Say so rather than claiming it worked.
  if (!data || data.length === 0) {
    throw new Error("That adaptation proposal is no longer waiting for an answer");
  }
}

/** The athlete says yes. A stale proposal (window over) is refused by the server. */
export function confirmAdaptationProposal(proposalId: string): Promise<void> {
  return decide(proposalId, "confirmed_at");
}

/** The athlete says no: the proposal is kept, never shown as pending again. */
export function dismissAdaptationProposal(proposalId: string): Promise<void> {
  return decide(proposalId, "dismissed_at");
}
