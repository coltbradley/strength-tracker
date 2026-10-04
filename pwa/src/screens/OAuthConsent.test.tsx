// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";

const h = vi.hoisted(() => ({
  getAuthorizationDetails: vi.fn(),
  approveAuthorization: vi.fn(),
  denyAuthorization: vi.fn(),
  signOut: vi.fn(() => Promise.resolve({ error: null })),
  assign: vi.fn(),
}));

vi.mock("../lib/supabase", () => ({
  supabase: {
    auth: {
      signOut: h.signOut,
      oauth: {
        getAuthorizationDetails: h.getAuthorizationDetails,
        approveAuthorization: h.approveAuthorization,
        denyAuthorization: h.denyAuthorization,
      },
    },
  },
  supabaseConfigured: true,
}));
vi.mock("../lib/errors", () => ({ reportError: vi.fn(), toast: vi.fn() }));

import { OAuthConsent } from "./OAuthConsent";

const DETAILS = {
  authorization_id: "auth-1",
  redirect_uri: "https://chatgpt.com/connector_platform_oauth_redirect",
  client: {
    id: "c1",
    name: "ChatGPT",
    uri: "https://chatgpt.com",
    logo_uri: "",
  },
  user: { id: "u1", email: "val@example.com" },
  scope: "openid email",
};

beforeEach(() => {
  window.history.replaceState(
    null,
    "",
    "/oauth/consent?authorization_id=auth-1",
  );
  Object.defineProperty(window, "location", {
    configurable: true,
    value: {
      ...window.location,
      assign: h.assign,
      search: "?authorization_id=auth-1",
    },
  });
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("OAuthConsent", () => {
  it("names the client, the destination host and the account before asking", async () => {
    h.getAuthorizationDetails.mockResolvedValue({ data: DETAILS, error: null });
    render(<OAuthConsent email="val@example.com" />);
    expect(
      await screen.findByText("ChatGPT wants to use your Strength Log"),
    ).toBeTruthy();
    expect(screen.getByText(/chatgpt\.com/)).toBeTruthy();
    expect(screen.getByText(/val@example\.com/)).toBeTruthy();
    expect(screen.getByText(/never change a logged set/i)).toBeTruthy();
  });

  it("PLATFORM-CONSENT-DISCLOSURE: explains plan deletion and shared exercise edits before Allow", async () => {
    h.getAuthorizationDetails.mockResolvedValue({ data: DETAILS, error: null });
    render(<OAuthConsent email="val@example.com" />);
    await screen.findByRole("button", { name: "Allow" });
    expect(screen.getByText(/delete your programs, including confirmed plans/i)).toBeTruthy();
    expect(screen.getByText(/edit shared exercise definitions/i)).toBeTruthy();
    expect(screen.getByText(/delete unused custom exercises you own/i)).toBeTruthy();
    expect(screen.getByText(/never change a logged set/i)).toBeTruthy();
  });

  it("approves and follows the redirect Supabase returns", async () => {
    h.getAuthorizationDetails.mockResolvedValue({ data: DETAILS, error: null });
    h.approveAuthorization.mockResolvedValue({
      data: { redirect_url: "https://chatgpt.com/cb?code=x&state=y" },
      error: null,
    });
    render(<OAuthConsent email="val@example.com" />);
    fireEvent.click(await screen.findByRole("button", { name: "Allow" }));
    await vi.waitFor(() =>
      expect(h.assign).toHaveBeenCalledWith(
        "https://chatgpt.com/cb?code=x&state=y",
      ),
    );
    expect(h.approveAuthorization).toHaveBeenCalledWith("auth-1", {
      skipBrowserRedirect: true,
    });
  });

  it("denies and still returns the lifter to the client", async () => {
    h.getAuthorizationDetails.mockResolvedValue({ data: DETAILS, error: null });
    h.denyAuthorization.mockResolvedValue({
      data: { redirect_url: "https://chatgpt.com/cb?error=access_denied" },
      error: null,
    });
    render(<OAuthConsent email="val@example.com" />);
    fireEvent.click(await screen.findByRole("button", { name: "Deny" }));
    await vi.waitFor(() =>
      expect(h.assign).toHaveBeenCalledWith(
        "https://chatgpt.com/cb?error=access_denied",
      ),
    );
  });

  it("skips the question when consent was already given", async () => {
    h.getAuthorizationDetails.mockResolvedValue({
      data: { redirect_url: "https://chatgpt.com/cb?code=z" },
      error: null,
    });
    render(<OAuthConsent email="val@example.com" />);
    await vi.waitFor(() =>
      expect(h.assign).toHaveBeenCalledWith("https://chatgpt.com/cb?code=z"),
    );
  });

  it("says the request expired instead of showing a broken page", async () => {
    h.getAuthorizationDetails.mockResolvedValue({
      data: null,
      error: { message: "not found" },
    });
    render(<OAuthConsent email="val@example.com" />);
    expect(
      await screen.findByText(/this sign-in request has expired/i),
    ).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Allow" })).toBeNull();
  });

  it("shows the expired state when the OAuth API is absent", async () => {
    // Import supabase to access the mocked object
    const { supabase } = await import("../lib/supabase");
    // Save the original oauth object
    const originalOAuth = (supabase.auth as { oauth?: unknown }).oauth;
    try {
      // Temporarily set oauth to undefined
      (supabase.auth as { oauth?: unknown }).oauth = undefined;
      render(<OAuthConsent email="val@example.com" />);
      // Verify expired message is shown
      expect(
        await screen.findByText(/this sign-in request has expired/i),
      ).toBeTruthy();
      // Verify Allow button doesn't exist
      expect(screen.queryByRole("button", { name: "Allow" })).toBeNull();
      // Verify getAuthorizationDetails was not called
      expect(h.getAuthorizationDetails).not.toHaveBeenCalled();
    } finally {
      // Restore the original oauth object
      (supabase.auth as { oauth?: unknown }).oauth = originalOAuth;
    }
  });
});
