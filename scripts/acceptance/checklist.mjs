// One format, shared by generate.mjs (writes it) and record.mjs (reads it).
//
// Every acceptance line is
//
//   - [ ] **<ID>** `<channel>` <title>
//     - Result:
//
// A person ticks the box when the check passed and may write a note after
// "Result:". Writing "fail ..." after Result records a failure whatever the
// box says; "n/a ..." records that the check did not apply this pass. Lines
// below an entry other than "Result:" are generated and are rewritten on
// regeneration; the box and the Result text are carried over.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  SETUP, STATIONS, PASSES, PHONE, RECEIPT, OPERATOR, LAB, DIAGNOSTICS,
} from "./manifest.mjs";

export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
export const registerPath = path.join(root, "docs/roadmaps/issue-register.json");
export const checklistPath = path.join(root, "docs/acceptance/2026-12-phone-checklist.md");

export const CHANNELS = ["phone", "receipt", "operator", "lab", "diagnostic"];
const ENTRY_RE = /^- \[( |x|X)\] \*\*([A-Z0-9][A-Z0-9-]*)\*\* `([a-z]+)`/;
const RESULT_RE = /^ {2}- Result:(.*)$/;

/** Channels that must ALL pass before an item counts as accepted. */
export function requiredChannels(id) {
  const channels = [];
  if (PHONE[id]) channels.push("phone");
  if (RECEIPT[id]) channels.push("receipt");
  if (OPERATOR[id]) channels.push("operator");
  if (LAB[id]) channels.push("lab");
  return channels;
}

/** Throws if the manifest and register disagree in a way that would drop or
 *  invent an acceptance item. */
export function checkCoverage(register) {
  const byId = new Map(register.items.map((item) => [item.canonical_id, item]));
  const problems = [];
  for (const item of register.items) {
    if (item.status !== "completed_code") continue;
    if (requiredChannels(item.canonical_id).length === 0)
      problems.push(`${item.canonical_id} is completed_code but has no acceptance channel in manifest.mjs`);
  }
  for (const [name, map] of Object.entries({ PHONE, RECEIPT, OPERATOR, LAB })) {
    for (const id of Object.keys(map)) {
      const item = byId.get(id);
      if (!item) problems.push(`${name}.${id} is not in the register`);
      else if (item.status !== "completed_code") problems.push(`${name}.${id} is ${item.status}, not completed_code`);
    }
  }
  const stations = new Set(STATIONS.map((s) => s.id));
  for (const [id, entry] of Object.entries(PHONE)) {
    if (!stations.has(entry.station)) problems.push(`PHONE.${id} has unknown station ${entry.station}`);
    if (!entry.do?.length || !entry.expect) problems.push(`PHONE.${id} needs do steps and expect`);
  }
  for (const d of DIAGNOSTICS) {
    if (byId.has(d.id)) problems.push(`diagnostic ${d.id} collides with a register ID`);
    if (!stations.has(d.station)) problems.push(`diagnostic ${d.id} has unknown station ${d.station}`);
  }
  if (problems.length) throw new Error(problems.join("\n"));
}

/** Parses a checklist into Map<"ID channel", {id, channel, checked, result}>. */
export function parseChecklist(text) {
  const entries = new Map();
  let current = null;
  for (const line of text.split("\n")) {
    const entry = ENTRY_RE.exec(line);
    if (entry) {
      const [, box, id, channel] = entry;
      if (!CHANNELS.includes(channel)) throw new Error(`Unknown channel \`${channel}\` for ${id}`);
      const key = `${id} ${channel}`;
      if (entries.has(key)) throw new Error(`Duplicate checklist entry ${key}`);
      current = { id, channel, checked: box !== " ", result: "" };
      entries.set(key, current);
      continue;
    }
    const result = RESULT_RE.exec(line);
    if (result && current) {
      current.result = result[1].trim();
      current = null;
    } else if (/^\S/.test(line)) current = null;
  }
  return entries;
}

/** passed | failed | not_applicable | null (nothing recorded yet). */
export function outcome(entry) {
  const result = entry.result.toLowerCase();
  if (/^fail\b/.test(result)) return "failed";
  if (/^n\/a\b/.test(result)) return "not_applicable";
  return entry.checked ? "passed" : null;
}

const mdText = (s) => String(s).replace(/\s+/g, " ").trim();

function entryLines(id, channel, title, details, previous) {
  const prior = previous.get(`${id} ${channel}`);
  const box = prior?.checked ? "x" : " ";
  return [
    `- [${box}] **${id}** \`${channel}\` ${mdText(title)}`,
    ...details.map((d) => `  ${d}`),
    `  - Result:${prior?.result ? ` ${prior.result}` : ""}`,
  ];
}

/** Builds the whole checklist. `previous` carries ticks and results over. */
export function renderChecklist(register, previous = new Map()) {
  checkCoverage(register);
  const items = new Map(register.items.map((item) => [item.canonical_id, item]));
  const stationIndex = new Map(STATIONS.map((s, i) => [s.id, i]));
  const phoneIds = Object.keys(PHONE).sort((a, b) =>
    stationIndex.get(PHONE[a].station) - stationIndex.get(PHONE[b].station));
  const passOf = (id) => PHONE[id].integrity ? 1 : STATIONS[stationIndex.get(PHONE[id].station)].pass;

  const completed = register.items.filter((i) => i.status === "completed_code").length;
  const out = [
    "# Phone acceptance checklist, 2026-12",
    "",
    "<!-- Generated by scripts/acceptance/generate.mjs from docs/roadmaps/issue-register.json and scripts/acceptance/manifest.mjs.",
    "     Edit only the [ ] boxes and the text after \"Result:\". Regenerating keeps both. -->",
    "",
    `Covers the ${completed} \`completed_code\` items in the [issue register](../roadmaps/issue-register.md) (ST-76, unblocks ST-3 to ST-6), plus two diagnostics (ST-113, ST-114).`,
    "",
    "How to use it:",
    "",
    "- Work top to bottom. Pass 1 is every data-integrity item (a wrong result loses, misfiles or misattributes training data), in the order you meet them: one short workout, then the plan editor, then the second-device and second-account checks. Pass 2 is the rest of a workout, pass 3 one planning session.",
    "- Tick the box when what you saw matches **Expect**. Write `fail` and what you saw after `Result:` when it does not; `n/a` and why when you could not do it. A note after a ticked box is fine.",
    "- **Register** is the canonical acceptance text from the register; **Expect** is the same thing in plain words. If they seem to disagree, the register wins: write it up as a fail with the detail.",
    "- When done: `node scripts/acceptance/record.mjs --by <name> --build <sha from Settings>` writes the results into the register (see docs/acceptance/README.md). A failure stays recorded against the same ID; nothing is ever filed twice.",
    "",
    "## Before you start",
    "",
    ...SETUP.map((s) => s.startsWith("  ") ? `  ${s.trim().replace(/^- /, "- ")}` : `- ${s}`),
    "",
  ];

  const diagnosticsFor = (station) => DIAGNOSTICS.filter((d) => d.station === station);
  const phoneEntry = (id) => {
    const item = items.get(id);
    const p = PHONE[id];
    return entryLines(id, "phone", item.title, [
      `- Do: ${p.do.map(mdText).join(" ")}`,
      `- Expect: ${mdText(p.expect)}`,
      `- Register: ${item.acceptance.map(mdText).join(" / ")}`,
    ], previous);
  };

  for (const pass of [1, 2, 3]) {
    out.push(`## ${PASSES[pass]}`, "");
    if (pass === 1) out.push(
      "Use account A and the seeded day. Keep Safari Web Inspector open for the ST-113 and ST-114 diagnostics, which ride along with this pass.",
      "");
    for (const station of STATIONS) {
      const ids = phoneIds.filter((id) => PHONE[id].station === station.id && passOf(id) === pass);
      const diags = pass === 1 ? diagnosticsFor(station.id) : [];
      if (!ids.length && !diags.length) continue;
      out.push(`### ${station.title}`, "");
      for (const d of diags) {
        out.push(...entryLines(d.id, "diagnostic", `Diagnostic: ${d.title}`, [
          `- Do: ${d.do.map(mdText).join(" ")}`,
          `- Record: ${mdText(d.expect)}`,
        ], previous), "");
      }
      for (const id of ids) out.push(...phoneEntry(id), "");
    }
  }

  out.push(
    "## Not on the phone",
    "",
    "These have no phone step. Receipts come from `node scripts/acceptance/receipts.mjs` and are recorded with `record.mjs --receipts <file>`, not by ticking. Operator items are a one-off readback; tick them here with the evidence in Result. Lab items need fault injection or volume a person cannot produce by hand: they stay pending until a lab rig exists, and are listed so they stay visible.",
    "",
  );
  for (const [channel, map, heading] of [
    ["receipt", RECEIPT, "Scripted receipts"],
    ["operator", OPERATOR, "Operator readback"],
    ["lab", LAB, "Lab only"],
  ]) {
    out.push(`### ${heading}`, "");
    for (const id of Object.keys(map).sort()) {
      const item = items.get(id);
      const how = channel === "receipt" ? `- Checks: ${map[id].map((c) => `\`${c}\``).join(", ")}` : `- How: ${mdText(map[id])}`;
      out.push(...entryLines(id, channel, item.title, [how, `- Register: ${item.acceptance.map(mdText).join(" / ")}`], previous), "");
    }
  }
  return out.join("\n").replace(/\n+$/, "\n");
}

export function readRegister(file = registerPath) {
  return JSON.parse(fs.readFileSync(file, "utf8"));
}
