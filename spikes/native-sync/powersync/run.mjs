// Stands up the REAL PowerSync service (Docker image journeyapps/powersync-service)
// against a real Postgres 16 with wal_level=logical, the full migration chain,
// the spike's mutation SQL and the shared fixtures. Returns handles the live
// test uses: a JWT minter, a /sync/stream client, a DB connection, stop().
import { randomBytes, createHmac } from "node:crypto";
import { chmodSync, mkdtempSync, mkdirSync, writeFileSync, readFileSync, copyFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { bootPg, PG_ADMIN, spikeDir } from "../lib/boot.mjs";
import { fixtureSql } from "../lib/fixtures.mjs";
import { SYNCED } from "../lib/manifest.mjs";

const IMAGE = process.env.POWERSYNC_IMAGE ?? "journeyapps/powersync-service:latest";
const b64u = (b) => Buffer.from(b).toString("base64url");

export function dockerAvailable() {
  try {
    execFileSync("docker", ["image", "inspect", IMAGE], { stdio: "ignore" });
    return true;
  } catch { return false; }
}

export async function startPowerSync({ port = 8080, source = "st_ps", storage = "st_ps_storage", extraSql = "", syncConfig = null } = {}) {
  const env = await bootPg(source, { spike: ["00_realtime_shim.sql", "10_mutations.sql"] });
  const db = await env.connect();
  await db.query(fixtureSql());
  if (extraSql) await db.query(extraSql);
  // Replication role: LOGIN, REPLICATION, and (on Supabase) effectively BYPASSRLS.
  // This is the "second boundary": everything below is visible to it.
  await db.query(`do $$ begin
      if not exists (select 1 from pg_roles where rolname = 'powersync_repl') then
        create role powersync_repl with login replication bypassrls;
      end if; end $$;
    grant usage on schema public to powersync_repl;
    grant select on all tables in schema public to powersync_repl;
    drop publication if exists powersync;
    create publication powersync for table ${Object.keys(SYNCED).join(", ")}, exercise_owners;`);
  const pg = (await import("pg")).default;
  const admin = new pg.Client({ connectionString: PG_ADMIN });
  await admin.connect();
  await admin.query(`drop database if exists ${storage} with (force)`);
  await admin.query(`create database ${storage}`);
  await admin.end();

  const secret = randomBytes(32);
  // /var/tmp: the Docker daemon must see the same path (a sandboxed TMPDIR may not be shared)
  mkdirSync("/var/tmp/powersync-spike", { recursive: true });
  const dir = mkdtempSync("/var/tmp/powersync-spike/run-");
  chmodSync(dir, 0o755); // the image runs as a non-root user
  const pgPort = new URL(PG_ADMIN).port || "5432";
  writeFileSync(join(dir, "service.yaml"), readFileSync(join(spikeDir, "powersync", "service.template.yaml"), "utf8")
    .replace("__PGPORT__", pgPort).replace("__PGPORT__", pgPort)
    .replace("__SOURCE_DB__", source).replace("__STORAGE_DB__", storage)
    .replace("__PORT__", String(port)).replace("__JWT_K__", b64u(secret)));
  if (syncConfig) writeFileSync(join(dir, "sync-config.yaml"), syncConfig);
  else copyFileSync(join(spikeDir, "powersync", "sync-config.yaml"), join(dir, "sync-config.yaml"));

  const name = `powersync-spike-${port}`;
  try { execFileSync("docker", ["rm", "-f", name], { stdio: "ignore" }); } catch {}
  // create + cp + start rather than a bind mount: the daemon may not share this
  // filesystem view (it did not in the cloud container this spike ran in).
  execFileSync("docker", ["create", "--name", name, "--network", "host",
    "-e", "POWERSYNC_CONFIG_PATH=/config/service.yaml", IMAGE, "start", "-r", "unified"], { stdio: "ignore" });
  execFileSync("docker", ["cp", `${dir}/.`, `${name}:/config`], { stdio: "ignore" });
  execFileSync("docker", ["start", name], { stdio: "ignore" });

  const base = `http://127.0.0.1:${port}`;
  const jwt = (sub) => {
    const h = b64u(JSON.stringify({ alg: "HS256", kid: "spike", typ: "JWT" }));
    const now = Math.floor(Date.now() / 1000);
    const p = b64u(JSON.stringify({ sub, aud: "powersync-spike", iat: now, exp: now + 3600 }));
    return `${h}.${p}.${b64u(createHmac("sha256", secret).update(`${h}.${p}`).digest())}`;
  };
  const logs = () => { try { return execFileSync("docker", ["logs", "--tail", "40", name], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }); } catch (e) { return String(e.stdout ?? "") + String(e.stderr ?? ""); } };
  for (let i = 0; ; i++) {
    try { const r = await fetch(`${base}/probes/liveness`); if (r.ok) break; } catch {}
    if (i > 120) throw new Error(`PowerSync did not come up:\n${logs()}`);
    await new Promise((r) => setTimeout(r, 500));
  }
  // ready = the initial snapshot is done and a sync config is active
  for (let i = 0; ; i++) {
    const r = await fetch(`${base}/sync/stream`, { method: "POST", headers: { "content-type": "application/json",
      authorization: `Token ${jwt("00000000-0000-4000-8000-0000000000ff")}` }, body: "{}" }).catch(() => null);
    if (r?.ok) { await r.body.cancel(); break; }
    await r?.body?.cancel();
    if (i > 240) throw new Error(`PowerSync never became ready:\n${logs()}`);
    await new Promise((res) => setTimeout(res, 500));
  }
  const stop = async () => {
    await db.end();
    try { execFileSync("docker", ["rm", "-f", name], { stdio: "ignore" }); } catch {}
    // drop the slot the service left behind, or it pins WAL forever (the S10 risk itself)
    const c = new pg.Client({ connectionString: PG_ADMIN }); await c.connect();
    await c.query(`select pg_drop_replication_slot(slot_name) from pg_replication_slots where database = $1 and not active`, [source]);
    await c.end();
  };
  const pause = () => execFileSync("docker", ["stop", name], { stdio: "ignore" });
  const resume = () => execFileSync("docker", ["start", name], { stdio: "ignore" });
  return { base, jwt, db, env, logs, stop, pause, resume, name, source };
}

/** Minimal /sync/stream client: holds bucket state like the SDK's core does
 *  and resolves each time a checkpoint completes. */
export function syncClient(base, token) {
  const buckets = new Map();                 // bucket -> Map(type|id -> data)
  const listeners = new Set();
  let checkpoints = 0, lastCheckpointAt = 0, bytes = 0, aborted = false, ended = false;
  const ctrl = new AbortController();
  const done = (async () => {
    const res = await fetch(`${base}/sync/stream`, {
      method: "POST", signal: ctrl.signal,
      headers: { "content-type": "application/json", authorization: `Token ${token}` },
      body: JSON.stringify({ buckets: [], include_checksum: true, raw_data: true, client_id: "spike",
                             streams: { include_defaults: true, subscriptions: [] } }),
    });
    if (!res.ok) throw new Error(`sync/stream ${res.status}: ${await res.text()}`);
    const dec = new TextDecoder(); let buf = "";
    for await (const chunk of res.body) {
      bytes += chunk.length;
      buf += dec.decode(chunk, { stream: true });
      let nl;
      while ((nl = buf.indexOf("\n")) >= 0) {
        const line = buf.slice(0, nl); buf = buf.slice(nl + 1);
        if (!line.trim()) continue;
        const m = JSON.parse(line);
        if (m.data) {
          const b = buckets.get(m.data.bucket) ?? new Map(); buckets.set(m.data.bucket, b);
          for (const op of m.data.data) {
            const k = `${op.object_type}\u0000${op.object_id}`;
            if (op.op === "PUT") b.set(k, typeof op.data === "string" ? JSON.parse(op.data) : op.data);
            else if (op.op === "REMOVE") b.delete(k);
            else if (op.op === "CLEAR") b.clear();
          }
        } else if (m.checkpoint_diff) {
          for (const r of m.checkpoint_diff.removed_buckets ?? []) buckets.delete(r);
        } else if (m.checkpoint) {
          const keep = new Set(m.checkpoint.buckets.map((x) => x.bucket));
          for (const k of buckets.keys()) if (!keep.has(k)) buckets.delete(k);
        } else if (m.checkpoint_complete) {
          checkpoints++; lastCheckpointAt = performance.now();
          for (const l of listeners) l();
        }
      }
    }
  })().catch((e) => { if (!aborted) throw e; }).finally(() => { ended = true; });
  return {
    state() {                                  // union over buckets, keyed table:id
      const s = new Map();
      for (const b of buckets.values()) for (const [k, v] of b) s.set(k, v);
      return s;
    },
    waitFor(pred, ms = 15000) {
      return new Promise((resolve, reject) => {
        const t = setTimeout(() => { listeners.delete(check); reject(new Error("timeout waiting for checkpoint")); }, ms);
        const check = () => { if (pred(this)) { clearTimeout(t); listeners.delete(check); resolve(); } };
        listeners.add(check); check();
      });
    },
    get checkpoints() { return checkpoints; },
    get lastCheckpointAt() { return lastCheckpointAt; },
    get bytes() { return bytes; },
    get ended() { return ended; },          // the service closed the stream; the SDK would reconnect
    bucketNames: () => [...buckets.keys()],
    close() { aborted = true; ctrl.abort(); return done.catch(() => {}); },
  };
}
