// This person's answer to what the coach sends and who can read it
// (coach_consent, 20261224000000, ST-172).
//
// The coach function is the boundary: without a yes it sends nothing. This
// decides which screen to show, so unlike coachAccess an uncertain answer is
// not a yes: "we could not ask" opens neither the coach nor the notice.
import { useEffect, useSyncExternalStore } from "react";
import { reportError } from "./errors";
import { supabase } from "./supabase";

/**
 * Which wording was answered. Raise it only when the notice says something
 * materially new: everyone who answered an older one is asked again.
 */
export const COACH_NOTICE_VERSION = 1;

export type CoachConsent =
  | "unknown" // not read yet
  | "failed" // the read did not work: not an answer
  | "unanswered"
  | "accepted"
  | "declined";

let state: { userId: string | null; value: CoachConsent } = {
  userId: null,
  value: "unknown",
};
/** Bumped by every read and save, so a slow read never overwrites an answer. */
let ticket = 0;
const listeners = new Set<() => void>();

function set(userId: string, value: CoachConsent): void {
  state = { userId, value };
  listeners.forEach((fn) => fn());
}

export function coachConsentOf(userId: string | null): CoachConsent {
  return userId !== null && state.userId === userId ? state.value : "unknown";
}

export async function loadCoachConsent(
  userId: string | null,
): Promise<CoachConsent> {
  if (!userId) return "failed";
  const mine = ++ticket;
  let value: CoachConsent;
  try {
    const { data, error } = await supabase
      .from("coach_consent")
      .select("accepted, notice_version")
      .eq("user_id", userId)
      .maybeSingle();
    if (error) throw error;
    value =
      !data || data.notice_version < COACH_NOTICE_VERSION
        ? "unanswered"
        : data.accepted
          ? "accepted"
          : "declined";
  } catch (e) {
    reportError(e, "loadCoachConsent");
    value = "failed";
  }
  // Someone answered, or another read started, while this one was out.
  if (mine !== ticket) return coachConsentOf(userId);
  set(userId, value);
  return value;
}

/** False when it did not save: the notice stays up and nothing changes. */
export async function saveCoachConsent(
  userId: string,
  accepted: boolean,
): Promise<boolean> {
  try {
    const { error } = await supabase.from("coach_consent").upsert(
      {
        user_id: userId,
        accepted,
        notice_version: COACH_NOTICE_VERSION,
      },
      { onConflict: "user_id" },
    );
    if (error) throw error;
  } catch (e) {
    reportError(e, "saveCoachConsent");
    return false;
  }
  ticket++;
  set(userId, accepted ? "accepted" : "declined");
  return true;
}

/** The answer, read once per person and kept in step across the app. */
export function useCoachConsent(userId: string | null): CoachConsent {
  const value = useSyncExternalStore(
    (fn) => {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    () => coachConsentOf(userId),
  );
  useEffect(() => {
    if (userId && coachConsentOf(userId) === "unknown")
      void loadCoachConsent(userId);
  }, [userId]);
  return value;
}

export function resetCoachConsentForTests(): void {
  ticket++;
  state = { userId: null, value: "unknown" };
}
