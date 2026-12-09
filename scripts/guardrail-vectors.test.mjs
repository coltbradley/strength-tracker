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

test("evidence: every overlay entry names a catalogue rule", async () => {
  const [cat, ev] = [await catalogue(), await overlay()];
  for (const key of Object.keys(ev)) {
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

// --- #109: exit gates carry the same four (20261209090000) ------------------------
// The exit gates are a second catalogue, exit_gate_catalogue(); each gate's
// evidence lives in its own entry, and exit_gate_evidence() answers it in
// guardrail_evidence()'s shape. A gate added without all four fails here.

const TAGS = ["STRONG", "MODERATE", "CONVENTION"];
const gates = () => db.query(`select exit_gate_catalogue() as c`).then((r) => r.rows[0].c);

test("exit gate evidence: every exit gate has one code tag, a source, a population and a risk", async () => {
  const cat = await gates();
  assert.ok(Object.keys(cat).length >= 12, "the twelve gates");
  for (const [gate, spec] of Object.entries(cat)) {
    const e = spec.evidence;
    assert.ok(e, `${gate} has no evidence in exit_gate_catalogue(): add {tag, source, population, risk}`);
    assert.deepEqual(Object.keys(e).sort(), ["population", "risk", "source", "tag"], `${gate}: exactly the four`);
    assert.ok(TAGS.includes(e.tag), `${gate}: tag ${e.tag} is one of ${TAGS.join(", ")}`);
    assert.ok(RISKS.includes(e.risk), `${gate}: risk ${e.risk} is one of ${RISKS.join(", ")}`);
    for (const k of ["source", "population"]) {
      assert.ok(typeof e[k] === "string" && e[k].length > 0 && e[k].length <= 140, `${gate}: ${k}`);
      assert.doesNotMatch(e[k], /[\n\r\t]/, `${gate}: ${k} is one line`);
    }
    if (/^Not studied/.test(e.population)) assert.equal(e.tag, "CONVENTION", `${gate}: not studied, so CONVENTION`);
    const answered = (await db.query(`select exit_gate_evidence($1) as e`, [gate])).rows[0].e;
    assert.deepEqual(answered, e, `${gate}: exit_gate_evidence answers the catalogue's four`);
  }
});

test("exit gate evidence: exit_gate_evidence answers in guardrail_evidence's shape, and nothing for an unknown gate", async () => {
  const rule = (await db.query(`select guardrail_evidence('phase_gates') as e`)).rows[0].e;
  const gate = (await db.query(`select exit_gate_evidence('e1rm_gain') as e`)).rows[0].e;
  assert.deepEqual(Object.keys(gate).sort(), Object.keys(rule).sort(), "the same four keys");
  for (const unknown of ["adherence_pct", "phase_gates", "", null]) {
    assert.equal((await db.query(`select exit_gate_evidence($1) as e`, [unknown])).rows[0].e, null, `${unknown}: nothing`);
  }
});

// --- TP-5: the Today verdict's precedence table (20261208170000) -----------------
// vectors/server/training_picture_verdict.json against the pure
// training_picture_verdict(facts): the first matching row wins, and the block
// lead only breaks a tie inside a row. The native Today (TP-14) replays the
// same file.

const verdictFile = JSON.parse(readFileSync(join(root, "vectors", "server", "training_picture_verdict.json"), "utf8"));
const verdictRows = new Set();

for (const [fn, spec] of Object.entries(verdictFile.functions)) {
  for (const c of spec.cases) {
    test(`TP-5 ${c.name}`, async () => {
      assert.equal(c.args.length, spec.args.length, `${fn}: argument count`);
      const placeholders = spec.args.map((t, i) => `$${i + 1}::${t}`).join(", ");
      const call = db.query(`select public.${fn}(${placeholders}) as v`, c.args);
      if (c.throws) {
        await assert.rejects(call, (e) => e.code === c.throws);
        return;
      }
      const v = (await call).rows[0].v;
      assertSubset(v, c.expect);
      verdictRows.add(v.row);
      // Every placeholder is filled.
      assert.doesNotMatch(v.sentence, /[{}]/, "every placeholder is filled");
      // A row that states a rule carries that rule's evidence as the catalogue
      // says it (TP-13); a row that states none carries none.
      if (v.rule) {
        const ev = (await db.query(`select guardrail_evidence($1) as e`, [v.rule])).rows[0].e;
        assert.ok(ev, `${v.rule} is in the catalogue`);
        assert.deepEqual(v.evidence, ev, `${v.rule}: evidence`);
      } else {
        assert.equal(v.evidence, null, "no rule, no evidence");
      }
    });
  }
}

test("TP-5: every row of the precedence table wins at least one vector", () => {
  assert.deepEqual([...verdictRows].sort((a, b) => a - b), [1, 2, 3, 4, 5, 6, 7, 8, 9]);
});
