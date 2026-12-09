// @vitest-environment jsdom
// ST-173: sign-up is invite-only. The login screen must never create an
// account, and an email with no account must get a plain answer on the screen
// (ask for an invite), never a silent failure or a generic error toast. The
// errors below are the real auth-js classes, with the status, code and message
// a local GoTrue v2.186 returned for each case.

import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { AuthApiError, AuthRetryableFetchError } from "@supabase/supabase-js";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { signInWithOtp, reportError } = vi.hoisted(() => ({
  signInWithOtp: vi.fn(),
  reportError: vi.fn(),
}));

vi.mock("../lib/supabase", () => ({
  supabase: { auth: { signInWithOtp, verifyOtp: vi.fn() } },
  supabaseConfigured: true,
}));
vi.mock("../lib/errors", () => ({ reportError, toast: vi.fn() }));

import { Login, noAccount } from "./Login";
import { viWaitFor } from "../test-wait";

const NO_ACCOUNT = new AuthApiError(
  "Signups not allowed for otp",
  422,
  "otp_disabled",
);
const NOT_ACCEPTED = new AuthApiError(
  "Signups not allowed for this instance",
  422,
  "signup_disabled",
);

async function requestCode(email: string) {
  render(<Login />);
  fireEvent.change(screen.getByRole("textbox", { name: "EMAIL" }), {
    target: { value: email },
  });
  fireEvent.click(screen.getByRole("button", { name: "Email me a code" }));
  // The request has gone out; wait for the screen to settle on its answer.
  await viWaitFor(() => expect(signInWithOtp).toHaveBeenCalledTimes(1));
  await screen.findByRole("button", { name: /Email me a code|Resend/ });
}

beforeEach(() => {
  signInWithOtp.mockReset();
  reportError.mockReset();
});
afterEach(cleanup);

describe("ST-173: noAccount", () => {
  it("maps the two refusal codes and nothing else", () => {
    expect(noAccount(NO_ACCOUNT)).toBe("unknown");
    expect(noAccount(NOT_ACCEPTED)).toBe("unaccepted");
    expect(noAccount(null)).toBeNull();
    expect(
      noAccount(new AuthApiError("slow down", 429, "over_email_send_rate_limit")),
    ).toBeNull();
    expect(noAccount(new AuthRetryableFetchError("Failed to fetch", 0))).toBeNull();
  });

  it("reads the code, not the message", () => {
    // Same words, no code: an older server or a proxy page. Not our answer to
    // give, so it falls through to reportError like any other failure.
    expect(noAccount({ code: undefined })).toBeNull();
    expect(
      noAccount(new AuthApiError("Signups not allowed for otp", 422, undefined)),
    ).toBeNull();
  });
});

describe("ST-173: Login against invite-only sign-up", () => {
  it("never asks the server to create an account", async () => {
    signInWithOtp.mockResolvedValue({ data: {}, error: null });
    await requestCode("sam@example.com");
    expect(signInWithOtp).toHaveBeenCalledTimes(1);
    expect(signInWithOtp.mock.calls[0][0]).toMatchObject({
      email: "sam@example.com",
      options: { shouldCreateUser: false },
    });
  });

  it("an unknown email is told to ask for an invite, and nothing is reported", async () => {
    signInWithOtp.mockResolvedValue({ data: {}, error: NO_ACCOUNT });
    await requestCode("stranger@example.com");
    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toContain("no account for stranger@example.com");
    expect(alert.textContent).toContain("invite");
    expect(screen.queryByText(/We sent a 6-digit code/)).toBeNull();
    expect(reportError).not.toHaveBeenCalled();
  });

  it("an invite not yet accepted is told to tap the invite link first", async () => {
    signInWithOtp.mockResolvedValue({ data: {}, error: NOT_ACCEPTED });
    await requestCode("invited@example.com");
    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toContain("invited@example.com");
    expect(alert.textContent).toContain("hasn’t been accepted");
    expect(alert.textContent).toContain("link in the invite email");
    expect(screen.queryByText(/We sent a 6-digit code/)).toBeNull();
    expect(reportError).not.toHaveBeenCalled();
  });

  it("an invited email gets the normal check-your-email step", async () => {
    signInWithOtp.mockResolvedValue({ data: {}, error: null });
    await requestCode("friend@example.com");
    expect(
      await screen.findByText(
        /We sent a 6-digit code to friend@example\.com\. Check your email/,
      ),
    ).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
    expect(reportError).not.toHaveBeenCalled();
  });

  it("a network error is still reported the way it was, with no invite copy", async () => {
    signInWithOtp.mockResolvedValue({
      data: {},
      error: new AuthRetryableFetchError("Failed to fetch", 0),
    });
    await requestCode("friend@example.com");
    await viWaitFor(() => expect(reportError).toHaveBeenCalledTimes(1));
    const [err, context] = reportError.mock.calls[0];
    expect(err).toBeInstanceOf(Error);
    expect((err as Error).message).toBe("Failed to fetch");
    expect(context).toBe("sign in");
    expect(screen.queryByRole("alert")).toBeNull();
    expect(screen.queryByText(/We sent a 6-digit code/)).toBeNull();
  });

  it("editing the address clears the answer about the old one", async () => {
    signInWithOtp.mockResolvedValue({ data: {}, error: NO_ACCOUNT });
    await requestCode("frend@example.com");
    expect(await screen.findByRole("alert")).toBeTruthy();
    fireEvent.change(screen.getByRole("textbox", { name: "EMAIL" }), {
      target: { value: "friend@example.com" },
    });
    expect(screen.queryByRole("alert")).toBeNull();
  });
});
