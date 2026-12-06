// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { NewExerciseSheet } from "./NewExerciseSheet";

const { addCustomExercise } = vi.hoisted(() => ({ addCustomExercise: vi.fn() }));
vi.mock("../lib/data", () => ({ addCustomExercise }));
vi.mock("../lib/errors", () => ({ reportError: vi.fn(), toast: vi.fn() }));

afterEach(cleanup);
beforeEach(() => {
  vi.clearAllMocks();
  addCustomExercise.mockResolvedValue({ id: "new-exercise", name: "My movement" });
});

const show = () => render(<NewExerciseSheet initialName="My movement" exercises={[]}
  onPickExisting={vi.fn()} onCreated={vi.fn()} onClose={vi.fn()} />);

describe("New exercise equipment", () => {
  it("PL-EXERCISE-EQUIPMENT: requires an explicit choice before saving", () => {
    show();
    const save = screen.getByRole("button", { name: "Add to library" });
    expect((save as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(save);
    expect(addCustomExercise).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: "DUMBBELL" }).getAttribute("aria-pressed")).toBe("false");
  });

  it.each([
    ["DUMBBELL", "dumbbell"], ["BARBELL", "barbell"],
    ["BODY ONLY", "body only"], ["MACHINE", "machine"], ["OTHER", null],
  ])("saves the chosen %s equipment", async (label, equipment) => {
    show();
    fireEvent.click(screen.getByRole("button", { name: label! }));
    expect(screen.getByRole("button", { name: label! }).getAttribute("aria-pressed")).toBe("true");
    fireEvent.click(screen.getByRole("button", { name: "Add to library" }));
    await waitFor(() => expect(addCustomExercise).toHaveBeenCalledWith(expect.objectContaining({ equipment })));
  });
});
