// Whether this person has agreed to what the coach sends (coach_consent,
// 20261224000000, ST-172).
//
// The PWA asks before the first turn, but it is not the boundary: an older
// build, the iPhone app and a hand-made request all reach this function, and a
// check-in asks it to read notes without anyone opening the coach at all. So
// every path that would send a person's text to Anthropic asks here first.

export type Consent = "accepted" | "declined" | "unanswered";

export const CONSENT_REFUSAL: Record<Exclude<Consent, "accepted">, string> = {
  declined:
    "You turned the coach off, so nothing was sent. You can turn it on again under Coach in the web app's settings.",
  unanswered:
    "Before the coach's first answer, open Coach in the web app to read what it sends and who can read it. Nothing was sent.",
};

// Only the two reads below, so a test can stand in for the client.
// deno-lint-ignore no-explicit-any
type Db = { from: (table: string) => any };

/**
 * No row is not a yes, with one exception: an account that had already used the
 * coach when this landed keeps working until it answers. It is found by a past
 * TURN, not by any coach_usage row, because an `extraction` row can exist for
 * someone who only ever saved check-ins.
 *
 * A read that fails throws. The caller answers 503: "we could not find out" is
 * neither yes nor no.
 */
export async function coachConsent(db: Db, userId: string): Promise<Consent> {
  const answer = await db
    .from("coach_consent")
    .select("accepted")
    .eq("user_id", userId)
    .maybeSingle();
  if (answer.error) throw new Error(`coach consent: ${answer.error.message}`);
  if (answer.data) return answer.data.accepted === true ? "accepted" : "declined";

  const past = await db
    .from("coach_usage")
    .select("id")
    .eq("user_id", userId)
    .eq("kind", "turn")
    .limit(1);
  if (past.error) throw new Error(`coach consent history: ${past.error.message}`);
  return (past.data ?? []).length > 0 ? "accepted" : "unanswered";
}
