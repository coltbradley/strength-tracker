// A fake PostgREST client for tool tests. Records what each query asked for
// (table, columns, filters, order, limit) and resolves with fixture rows per
// table. There is no database here, in the spirit of get_volume.test.ts.
import { z } from "zod";
import type { Db } from "./db.ts";
import type { RequestContext } from "./errors.ts";

export const TEST_USER = "00000000-0000-4000-8000-000000000001";

export interface Recorded {
  table: string;
  columns: string;
  filters: string[];
  order: { column: string; ascending: boolean }[];
  limit: number | null;
  /** The payload passed to .insert(), if this call chain used it. */
  insert?: unknown;
  /** The patch passed to .update(), if this call chain used it. */
  update?: unknown;
  /** True if this call chain used .delete(). */
  deleted?: boolean;
  /** The [from, to] passed to .range(), if the chain paged. */
  range?: [number, number];
}

export interface ToolResult {
  isError?: boolean;
  content: { type: string; text: string }[];
}

export interface FakeError {
  code?: string;
  message: string;
  hint?: string;
  details?: string;
}

export interface HarnessOptions {
  /** Resolve EVERY query on this table with a PostgREST-shaped error. */
  errors?: Record<string, FakeError>;
  /**
   * Handlers for `client.rpc(name, args)`; default resolves `{data:null}`,
   * except guardrail_check_*, which default to a clean pass, and
   * guardrail_rules_evidence, which defaults to FAKE_RULE_EVIDENCE per key.
   */
  rpc?: Record<
    string,
    (args: unknown) => { data?: unknown; error?: FakeError | null }
  >;
  /**
   * Rows an `.update()` chain on this table resolves with, instead of its
   * fixture rows: `[]` is a conditional update that matched nothing.
   */
  updates?: Record<string, unknown[]>;
  /**
   * Counts database round trips: queries that wait at the same time are one.
   * Every waiting query is answered together, as if each took equally long.
   */
  rounds?: RoundTrips;
}

export class RoundTrips {
  count = 0;
  private batch: Promise<void> | null = null;
  /** Join the batch being waited for, or open the next one. */
  wait(): Promise<void> {
    if (this.batch === null) {
      this.count += 1;
      this.batch = new Promise((resolve) =>
        setTimeout(() => {
          this.batch = null;
          resolve();
        }, 0)
      );
    }
    return this.batch;
  }
}

/**
 * What the harness answers for each rule guardrail_rules_evidence is asked
 * about, unless a test says otherwise. Obviously fake, so a test that cares
 * about the real labels reads them from Postgres (guardrail-vectors).
 */
export const FAKE_RULE_EVIDENCE = {
  tag: "CONVENTION",
  source: "test source",
  population: "test population",
  risk: "fitness",
} as const;

function defaultRpc(name: string, args: unknown): { data?: unknown; error?: FakeError | null } {
  // The guardrails engine answers "nothing to refuse" unless a test says
  // otherwise; a null answer would (correctly) fail the tool.
  if (name.startsWith("guardrail_check_")) return { data: { refused: false, verdicts: [] } };
  if (name === "guardrail_rules_evidence") {
    const rules = (args as { p_rules?: string[] } | null)?.p_rules ?? [];
    return { data: rules.map((rule) => ({ rule, ...FAKE_RULE_EVIDENCE })) };
  }
  // TP-9: a proposal reads the allowed actions for every side it changes and
  // fingerprints the training state. Nothing allowed, nothing held, and a
  // minimal state, unless a test says otherwise.
  if (name === "guardrail_allowed_actions") {
    const kind = (args as { p_kind?: string } | null)?.p_kind ?? "strength";
    return { data: { kind, on: FAKE_TODAY, actions: [], held: [], not_evaluable: [], evidence: [] } };
  }
  if (name === "coach_state") return { data: FAKE_TRAINING_STATE };
  // #189: propose_phase_change freezes the gate evaluation of the phase it
  // moves from. One gate, not yet passed, unless a test says otherwise.
  if (name === "evaluate_phase_gates") {
    const phase = (args as { p_phase_id?: string } | null)?.p_phase_id ?? null;
    return {
      data: {
        phase_id: phase, found: true, ready: false, at_max: true, proposal: "extend_repeat_or_drop_back",
        all: [{ gate: "time_in_phase", status: "pending", shown: "6 of 6 weeks" }], any: [],
        gate_evidence: { time_in_phase: FAKE_RULE_EVIDENCE },
      },
    };
  }
  return { data: null };
}

const FAKE_TODAY = new Date().toISOString().slice(0, 10);
/** What coach_state answers unless a test says otherwise: version 1, one rule id as evidence. */
export const FAKE_TRAINING_STATE = {
  state_version: 1,
  as_of: FAKE_TODAY,
  tz: "UTC",
  evidence: [{ id: "detraining", tag: "CONVENTION", risk: "fitness" }],
} as const;

class FakeQuery {
  constructor(
    private readonly rec: Recorded,
    private readonly rows: unknown[],
    private readonly error: FakeError | null = null,
    private readonly updateRows: unknown[] | null = null,
    private readonly rounds: RoundTrips | null = null,
  ) {}
  upsert(row: unknown, _opts?: unknown) {
    this.rec.insert = row;
    return this;
  }
  maybeSingle() {
    this.one = true;
    return this;
  }
  range(from: number, to: number) {
    this.rec.range = [from, to];
    return this;
  }
  select(columns: string) {
    this.rec.columns = columns;
    return this;
  }
  /** Records the payload; resolves with the table's fixture rows, exactly as
   *  a real `.insert(row).select(cols)` returns the inserted row(s) — the
   *  fixture is what the test controls the "returned" row to look like. */
  insert(row: unknown) {
    this.rec.insert = row;
    return this;
  }
  /** Same shape as insert(): records the patch, resolves with fixture rows. */
  update(patch: unknown) {
    this.rec.update = patch;
    return this;
  }
  /** Records the delete; resolves with fixture rows, as `.delete().select()`
   *  returns the deleted row(s). */
  delete() {
    this.rec.deleted = true;
    return this;
  }
  private f(op: string, column: string, value: unknown) {
    this.rec.filters.push(
      `${op}:${column}=${Array.isArray(value) ? value.join(",") : value}`,
    );
    return this;
  }
  eq(c: string, v: unknown) {
    return this.f("eq", c, v);
  }
  is(c: string, v: unknown) {
    return this.f("is", c, v);
  }
  gte(c: string, v: unknown) {
    return this.f("gte", c, v);
  }
  lte(c: string, v: unknown) {
    return this.f("lte", c, v);
  }
  in(c: string, v: unknown[]) {
    // Like the real thing, narrow by the list when the fixture row carries
    // the column. Rows without it are left alone, so older fixtures that
    // never modelled the join column behave as before.
    this.inFilters.push([c, v]);
    return this.f("in", c, v);
  }
  gt(c: string, v: unknown) {
    return this.f("gt", c, v);
  }
  lt(c: string, v: unknown) {
    return this.f("lt", c, v);
  }
  neq(c: string, v: unknown) {
    return this.f("neq", c, v);
  }
  not(c: string, op: string, v: unknown) {
    return this.f(`not.${op}`, c, v);
  }
  or(expr: string) {
    return this.f("or", "", expr);
  }
  contains(c: string, v: unknown[]) {
    return this.f("contains", c, v);
  }
  overlaps(c: string, v: unknown[]) {
    return this.f("overlaps", c, v);
  }
  order(column: string, opts?: { ascending?: boolean }) {
    this.rec.order.push({ column, ascending: opts?.ascending ?? true });
    return this;
  }
  limit(n: number) {
    this.rec.limit = n;
    return this;
  }
  /** `.single()` resolves with the first fixture row rather than the array. */
  single() {
    this.one = true;
    return this;
  }
  private one = false;
  private inFilters: [string, unknown[]][] = [];
  then<R>(resolve: (r: { data: unknown; error: FakeError | null }) => R) {
    if (this.rounds) return this.rounds.wait().then(() => this.answer(resolve));
    return this.answer(resolve);
  }
  private answer<R>(resolve: (r: { data: unknown; error: FakeError | null }) => R) {
    if (this.error) {
      return Promise.resolve({ data: null, error: this.error }).then(resolve);
    }
    let rows = this.rec.update !== undefined && this.updateRows !== null
      ? this.updateRows
      : this.rows;
    for (const [c, v] of this.inFilters) {
      rows = rows.filter((r) => {
        const val = (r as Record<string, unknown>)[c];
        return val === undefined || v.includes(val);
      });
    }
    if (this.rec.range) {
      rows = rows.slice(this.rec.range[0], this.rec.range[1] + 1);
    }
    return Promise.resolve({
      data: this.one ? rows[0] ?? null : rows,
      error: null,
    }).then(resolve);
  }
}

// deno-lint-ignore no-explicit-any
type Register = (server: any, db: Db, ctx: RequestContext) => void;

export function toolHarness(
  register: Register,
  name: string,
  fixtures: Record<string, unknown[]> = {},
  ownerId: string = TEST_USER,
  ctx: RequestContext = { requestId: "test-request" },
  opts: HarnessOptions = {},
) {
  const calls: Recorded[] = [];
  const rpcCalls: { name: string; args: unknown }[] = [];
  const client = {
    rpc(name: string, args: unknown) {
      rpcCalls.push({ name, args });
      const r = opts.rpc?.[name]?.(args) ?? defaultRpc(name, args);
      return Promise.resolve({ data: r.data ?? null, error: r.error ?? null });
    },
    from(table: string) {
      const rec: Recorded = {
        table,
        columns: "",
        filters: [],
        order: [],
        limit: null,
      };
      calls.push(rec);
      return new FakeQuery(
        rec,
        fixtures[table] ?? [],
        opts.errors?.[table] ?? null,
        opts.updates?.[table] ?? null,
        opts.rounds ?? null,
      );
    },
  };
  const db = { client, ownerId } as unknown as Db;
  let schema: z.ZodTypeAny | null = null;
  let handler: ((args: Record<string, unknown>) => Promise<ToolResult>) | null =
    null;
  const meta = {
    description: "",
    readOnly: undefined as boolean | undefined,
    destructive: undefined as boolean | undefined,
  };
  const server = {
    registerTool(
      toolName: string,
      config: {
        inputSchema: z.ZodRawShape;
        description?: string;
        annotations?: { readOnlyHint?: boolean; destructiveHint?: boolean };
      },
      fn: (args: Record<string, unknown>) => Promise<ToolResult>,
    ) {
      if (toolName !== name) return;
      schema = z.object(config.inputSchema);
      handler = fn;
      meta.description = config.description ?? "";
      meta.readOnly = config.annotations?.readOnlyHint;
      meta.destructive = config.annotations?.destructiveHint;
    },
  };
  register(server, db, ctx);
  if (schema === null || handler === null)
    throw new Error(`${name} did not register`);
  const parse = schema as z.ZodTypeAny;
  const call = handler as (
    args: Record<string, unknown>,
  ) => Promise<ToolResult>;
  return {
    calls,
    rpcCalls,
    db,
    meta,
    run: async (args: Record<string, unknown>) =>
      await call(parse.parse(args) as Record<string, unknown>),
  };
}

/** The JSON body of a tool result (jsonResult puts it in the last text part). */
// deno-lint-ignore no-explicit-any
export function payload(res: ToolResult): any {
  return JSON.parse(res.content[res.content.length - 1].text);
}

/** A fake Db alone, for helpers in lib/ that take a Db rather than a tool. */
export function fakeDb(
  fixtures: Record<string, unknown[]> = {},
  opts: HarnessOptions = {},
) {
  const t = toolHarness(
    (server, _db, _ctx) => {
      server.registerTool("noop", { inputSchema: {} }, () => ({}));
    },
    "noop",
    fixtures,
    TEST_USER,
    undefined,
    opts,
  );
  return { db: t.db, calls: t.calls };
}

/**
 * Run `fn` with one environment variable set to `value` (undefined unsets it),
 * then put back whatever was there before, even if `fn` throws. For secrets a
 * tool reads at call time, such as LIBRARY_EDITORS.
 */
export async function withEnv<T>(
  name: string,
  value: string | undefined,
  fn: () => Promise<T>,
): Promise<T> {
  const before = Deno.env.get(name);
  const put = (v: string | undefined) =>
    v === undefined ? Deno.env.delete(name) : Deno.env.set(name, v);
  put(value);
  try {
    return await fn();
  } finally {
    put(before);
  }
}
