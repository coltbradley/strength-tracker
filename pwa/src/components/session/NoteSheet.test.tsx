// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { SET_NOTE_MAX_CHARS } from "../../lib/setNotes";
import { NoteSheet } from "./NoteSheet";

afterEach(cleanup);

describe("NoteSheet length (ST-59)", () => {
  const open = (initial: string) => {
    const onSave = vi.fn();
    render(<NoteSheet title="Note on set 3" initial={initial} onSave={onSave} onClose={() => undefined} />);
    return {
      onSave,
      box: screen.getByRole<HTMLTextAreaElement>("textbox", { name: "Note on set 3" }),
      save: screen.getByRole<HTMLButtonElement>("button", { name: "Save note" }),
    };
  };

  it("saves a note at the limit, counted in characters", () => {
    const { onSave, box, save } = open("");
    const note = "💪".repeat(SET_NOTE_MAX_CHARS);
    fireEvent.change(box, { target: { value: note } });
    expect(screen.queryByRole("alert")).toBeNull();
    fireEvent.click(save);
    expect(onSave).toHaveBeenCalledWith(note);
  });

  it("says a longer note is too long, keeps every character, and does not save it until it fits", () => {
    const { onSave, box, save } = open("");
    fireEvent.change(box, { target: { value: "x".repeat(SET_NOTE_MAX_CHARS + 1) } });
    expect(screen.getByRole("alert").textContent).toContain("1000 characters");
    expect(box.value).toHaveLength(SET_NOTE_MAX_CHARS + 1);
    fireEvent.click(save);
    expect(onSave).not.toHaveBeenCalled();
    fireEvent.change(box, { target: { value: "shorter" } });
    fireEvent.click(save);
    expect(onSave).toHaveBeenCalledWith("shorter");
  });

  it("a quick phrase that takes the note over the limit is caught too", () => {
    const { save } = open("x".repeat(SET_NOTE_MAX_CHARS));
    expect(save.disabled).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "Belt on" }));
    expect(save.disabled).toBe(true);
  });
});
