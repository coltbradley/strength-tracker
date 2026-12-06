// @vitest-environment jsdom
import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { NumberPad } from "./NumberPad";

function pad(allowDecimal: boolean) {
  const onCommit = vi.fn();
  render(<NumberPad req={{ label: "Set reps", action: "SET REPS", initial: "5", allowDecimal, onCommit, onCancel: vi.fn() }} />);
  return onCommit;
}

describe("NumberPad decimal availability", () => {
  it("UI-NUMBERPAD-DISABLED-DECIMAL: unavailable decimal is a native disabled control", () => {
    const onCommit = pad(false);
    const dot = screen.getByRole("button", { name: "." });
    expect(dot.hasAttribute("disabled")).toBe(true);
    dot.focus();
    expect(document.activeElement).not.toBe(dot);
    fireEvent.click(dot);
    fireEvent.keyDown(dot, { key: "Enter" });
    fireEvent.click(screen.getByRole("button", { name: "2" }));
    fireEvent.click(screen.getByRole("button", { name: "SET REPS" }));
    expect(onCommit).toHaveBeenCalledWith(2);
  });

  it("allows one decimal and makes the duplicate unavailable", () => {
    const onCommit = pad(true);
    const dot = screen.getByRole("button", { name: "." });
    expect(dot.hasAttribute("disabled")).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "2" }));
    fireEvent.click(dot);
    expect(dot.hasAttribute("disabled")).toBe(true);
    fireEvent.click(dot);
    fireEvent.click(screen.getByRole("button", { name: "5" }));
    fireEvent.click(screen.getByRole("button", { name: "SET REPS" }));
    expect(onCommit).toHaveBeenCalledWith(2.5);
  });
});
