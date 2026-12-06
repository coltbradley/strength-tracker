// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { E1rmChart } from "./E1rmChart";
import { VolumeChart } from "./VolumeChart";

const state = vi.hoisted(() => ({ unit: "kg" as "kg" | "lb" }));
vi.mock("../../hooks/useUnit", () => ({ useUnit: () => state.unit }));
afterEach(() => { cleanup(); state.unit = "kg"; });

it("exposes every plotted estimate with its date and current display unit", () => {
  const series = [
    { exercise_id: "x", session_id: "a", performed_at: "2026-09-01T12:00:00Z", best_e1rm_kg: 21.25 },
    { exercise_id: "x", session_id: "b", performed_at: "2026-09-02T12:00:00Z", best_e1rm_kg: 100 },
  ];
  const view = render(<E1rmChart series={series} goalKg={110} />);
  fireEvent.click(screen.getByText("View chart data"));
  const table = screen.getByRole("table", { name: "Estimated one-rep max history" });
  expect(within(table).getAllByRole("row")).toHaveLength(3);
  expect(within(table).getByText("21.25 kg")).toBeTruthy();
  expect(within(table).getByText("100 kg")).toBeTruthy();
  expect(table.textContent).toContain("2026");
  expect(screen.getByText("Goal: 110 kg")).toBeTruthy();
  state.unit = "lb";
  view.rerender(<E1rmChart series={series} goalKg={110} />);
  expect(within(table).getByText("46.8 lb")).toBeTruthy();
  expect(within(table).getByText("220.5 lb")).toBeTruthy();
  expect(screen.getByText("Goal: 242.5 lb")).toBeTruthy();
  expect(table.textContent).not.toContain("102.06");
});

it("exposes exactly the displayed sixteen week values, including zero", () => {
  const weeks = Array.from({ length: 18 }, (_, i) => ({
    exercise_id: "x", week_start: `2026-09-${String(i + 1).padStart(2, "0")}`,
    working_sets: i === 2 ? 0 : i, tonnage_kg: 0,
  }));
  render(<VolumeChart weeks={weeks} />);
  fireEvent.click(screen.getByText("View chart data"));
  const table = screen.getByRole("table", { name: "Weekly working sets history" });
  expect(within(table).getAllByRole("row")).toHaveLength(17);
  expect(within(table).queryByText("2026-09-01")).toBeNull();
  expect(within(table).getByText("2026-09-03")).toBeTruthy();
  expect(within(table).getByText("0")).toBeTruthy();
  expect(within(table).getByText("2026-09-18")).toBeTruthy();
  expect(within(table).getByText("17")).toBeTruthy();
});

it("does not invent rows for empty SQL series", () => {
  render(<><E1rmChart series={[]} goalKg={null} /><VolumeChart weeks={[]} /></>);
  expect(screen.queryByRole("table")).toBeNull();
  expect(screen.getByText("No e1RM data yet")).toBeTruthy();
  expect(screen.getByText("No volume data yet")).toBeTruthy();
});
