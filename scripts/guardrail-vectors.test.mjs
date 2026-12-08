// The guardrail shared vectors (vectors/server/guardrails.json) against the REAL
// rule functions: the whole supabase/migrations chain in PGlite, so every
// verdict here is what Postgres says, not what a copy of the rules says.
// One test per vector case, named for the rule it proves (ST-97: every rule
// has a test named for it).
//
//   npm --prefix scripts ci && node --test scripts/guardrail-vectors.test.mjs
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { bootChain, root } from "./lib/pglite-chain.mjs";

const file = JSON.parse(readFileSync(join(root, "vectors", "server", "guardrails.json"), "utf8"));
let db;

before(async () => {
  ({ db } = await bootChain());
});
after(async () => {
  await db?.close();
});

/** `expected` is a subset of `actual`; numbers compare as numbers. */
function assertSubset(actual, expected, path = "$") {
  if (expected === null) {
    assert.equal(actual ?? null, null, `${path}: expected null, got ${JSON.stringify(actual)}`);
    return;
  }
  if (typeof expected === "number") {
    assert.equal(Number(actual), expected, `${path}: expected ${expected}, got ${JSON.stringify(actual)}`);
    return;
  }
  if (Array.isArray(expected)) {
    assert.ok(Array.isArray(actual), `${path}: expected an array, got ${JSON.stringify(actual)}`);
    assert.equal(actual.length, expected.length, `${path}: length`);
    expected.forEach((e, i) => assertSubset(actual[i], e, `${path}[${i}]`));
    return;
  }
  if (typeof expected === "object") {
    assert.ok(actual && typeof actual === "object", `${path}: expected an object, got ${JSON.stringify(actual)}`);
    for (const [k, v] of Object.entries(expected)) assertSubset(actual[k], v, `${path}.${k}`);
    return;
  }
  assert.equal(actual, expected, `${path}`);
}

const catalogue = () => db.query(`select guardrail_catalogue() as c`).then((r) => r.rows[0].c);

for (const [fn, spec] of Object.entries(file.functions)) {
  for (const c of spec.cases) {
    test(c.name, async () => {
      assert.equal(c.args.length, spec.args.length, `${fn}: argument count`);
      const placeholders = spec.args.map((t, i) => `$${i + 1}::${t}`).join(", ");
      const call = db.query(`select public.${fn}(${placeholders}) as v`, c.args.map((a) => (a === null ? null : a)));
      if (c.throws) {
        await assert.rejects(call, (e) => e.code === c.throws);
        return;
      }
      const v = (await call).rows[0].v;
      assertSubset(v, c.expect);
      for (const k of c.absent ?? []) assert.ok(!(k in v), `${fn}: ${k} must not be present`);
      // Every verdict's tag and precedence are the catalogue's, never the
      // caller's: the rule function cannot relabel a STRONG rule.
      if (v && typeof v === "object" && v.rule) {
        const rule = (await catalogue())[v.rule];
        assert.ok(rule, `${v.rule} is in the catalogue`);
        assert.equal(v.tag, rule.tag, `${v.rule}: tag`);
        assert.equal(v.precedence, rule.precedence, `${v.rule}: precedence`);
        // TP-13: and its evidence is the catalogue's {tag, source, population, risk}.
        const ev = (await db.query(`select guardrail_evidence($1) as e`, [v.rule])).rows[0].e;
        assert.deepEqual(v.evidence, ev, `${v.rule}: evidence`);
      }
    });
  }
}

test("catalogue: every rule names a tag, a precedence 1-6 and a source", async () => {
  const cat = await catalogue();
  for (const [key, r] of Object.entries(cat)) {
    assert.ok(["STRONG", "MODERATE", "CONVENTION"].includes(r.tag), `${key}: tag`);
    assert.ok(Number.isInteger(r.precedence) && r.precedence >= 1 && r.precedence <= 6, `${key}: precedence`);
    assert.ok(typeof r.source === "string" && r.source.length > 0, `${key}: source`);
    for (const [p, def] of Object.entries(r.params)) {
      assert.equal(typeof def.default, "number", `${key}.${p}: default`);
      // Only CONVENTION parameters carry override bounds; STRONG and
      // MODERATE ones are fixed and so have none to offer.
      assert.equal("min" in def, r.tag === "CONVENTION", `${key}.${p}: bounds only on CONVENTION`);
      if ("min" in def) assert.ok(def.min <= def.default && def.default <= def.max, `${key}.${p}: default within bounds`);
    }
  }
});

test("catalogue: the spike cap cites Frandsen 2025, not runnersconnect", async () => {
  const cat = await catalogue();
  assert.match(cat.spike_cap.source, /Frandsen 2025/);
  assert.doesNotMatch(JSON.stringify(cat), /runnersconnect/i);
});

// TP-1 (ST-120): the training-picture rows landed as placeholders, before the
// owner confirmed their numbers (ST-181), so that the build would not wait for
// that review. Each one says so in its source. A confirming migration drops
// the marker from a row and that row's key from this list, with a decision
// entry. A placeholder is only ever CONVENTION: a number nobody has confirmed
// is never fixed out of the athlete's reach.
const PLACEHOLDER = /^Unconfirmed placeholder \(ST-181\): /;
const UNCONFIRMED = [
  "load.coverage", "load.estimate", "load.usual",
  "progression.add", "progression.double", "progression.hold", "progression.unrated", "progression.back_off",
  "fuel.gut_training", "fuel.under_fuelling",
  "zones.change_threshold", "zones.aet_bands",
];

test("catalogue: the training-picture rows are CONVENTION and marked unconfirmed until ST-181", async () => {
  const cat = await catalogue();
  for (const key of UNCONFIRMED) {
    assert.ok(cat[key], `${key} is in the catalogue`);
    assert.equal(cat[key].tag, "CONVENTION", `${key}: tag`);
    assert.match(cat[key].source, PLACEHOLDER, `${key}: source marks it unconfirmed`);
  }
  for (const [key, r] of Object.entries(cat)) {
    if (PLACEHOLDER.test(r.source)) {
      assert.ok(UNCONFIRMED.includes(key), `${key} is marked unconfirmed, so it is listed here`);
    }
  }
});

test("catalogue: every rule in the catalogue has at least one vector or an evaluation test", async () => {
  const cat = await catalogue();
  const named = new Set(
    Object.values(file.functions).flatMap((s) => s.cases.map((c) => c.name.split(":")[0])),
  );
  // Rules evaluated over data rather than as a pure function are proven by
  // scripts/validate-db.mjs, whose check names list the rule keys after
  // "ST-97 " (separated by " / ").
  const validate = readFileSync(join(root, "scripts", "validate-db.mjs"), "utf8");
  for (const m of validate.matchAll(/check\("ST-97 ([^:"]+):/g)) for (const k of m[1].split(" / ")) named.add(k.trim());
  for (const key of Object.keys(cat)) assert.ok(named.has(key), `${key} has a test named for it`);
});

// --- TP-13: the evidence policy (20261208130000) ---------------------------------
// Spec section 7: every rule carries {tag, source, population, risk}. tag and
// source live in the catalogue; population and risk in its overlay,
// guardrail_catalogue_evidence(), joined by guardrail_evidence().

const RISKS = ["fitness", "tissue", "health", "race"];
const overlay = () => db.query(`select guardrail_catalogue_evidence() as e`).then((r) => r.rows[0].e);

// The overlay was written ahead of TP-1's twelve catalogue rows (PR #92, branch
// feat/tp1-catalogue-rows), so the two changes compose in either merge order.
// Once those rows are in the catalogue this list must be deleted: the second
// test below fails until it is.
const AWAITING_CATALOGUE = new Set([
  "load.coverage", "load.estimate", "load.usual",
  "progression.add", "progression.double", "progression.hold", "progression.unrated", "progression.back_off",
  "fuel.gut_training", "fuel.under_fuelling", "zones.change_threshold", "zones.aet_bands",
]);

test("evidence: every catalogue rule has a population and a risk in the closed vocabulary", async () => {
  const [cat, ev] = [await catalogue(), await overlay()];
  for (const key of Object.keys(cat)) {
    const e = ev[key];
    assert.ok(e, `${key} has no evidence entry in guardrail_catalogue_evidence(): add one (population, risk)`);
    assert.ok(typeof e.population === "string" && e.population.length > 0 && e.population.length <= 140, `${key}: population`);
    assert.doesNotMatch(e.population, /[\n\r\t]/, `${key}: population is one line`);
    assert.ok(RISKS.includes(e.risk), `${key}: risk ${e.risk} is one of ${RISKS.join(", ")}`);
    assert.deepEqual(Object.keys(e).sort(), ["population", "risk"], `${key}: only population and risk`);
    const joined = (await db.query(`select guardrail_evidence($1) as e`, [key])).rows[0].e;
    assert.deepEqual(joined, { tag: cat[key].tag, source: cat[key].source, population: e.population, risk: e.risk },
      `${key}: guardrail_evidence joins the four`);
  }
});

test("evidence: every overlay entry names a catalogue rule (TP-1's rows excepted until they land)", async () => {
  const [cat, ev] = [await catalogue(), await overlay()];
  for (const key of Object.keys(ev)) {
    if (AWAITING_CATALOGUE.has(key)) {
      assert.ok(!(key in cat),
        `${key} is in the catalogue now: delete AWAITING_CATALOGUE from scripts/guardrail-vectors.test.mjs (TP-1 has landed)`);
      continue;
    }
    assert.ok(key in cat, `${key} has evidence but no catalogue rule`);
  }
});

test("evidence: a practice-only rule is never labelled as studied in a population it was not", async () => {
  // The cheap, checkable half of "never upgrade a tag in prose": a STRONG or
  // MODERATE rule's population never says "Not studied", and a rule whose
  // population says "Not studied" is CONVENTION.
  const [cat, ev] = [await catalogue(), await overlay()];
  for (const key of Object.keys(cat)) {
    if (/^Not studied/.test(ev[key].population)) assert.equal(cat[key].tag, "CONVENTION", `${key}: not studied, so CONVENTION`);
  }
});
