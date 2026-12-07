// (A) initial sync of the same 30,000-set user through the real PowerSync
// service: time from connect to the first complete checkpoint, bytes on the
// wire, rows delivered, and time for one more session to arrive.
//   node bench/initial-sync-a.mjs   -> results/initial-sync-a.json
// Needs Docker + the PowerSync image + Postgres 16 (wal_level=logical).
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { startPowerSync, syncClient } from "../powersync/run.mjs";
import { spikeDir } from "../lib/boot.mjs";
import { heavyBatches, HEAVY } from "./seed-heavy.mjs";

const t0 = performance.now();
const ps = await startPowerSync({ port: 8083, source: "st_ps_heavy", storage: "st_ps_heavy_storage",
  extraSql: [...heavyBatches()].join("\n") });
const out = { label: "powersync 1.x open edition, postgres 16 source", service_ready_ms: Math.round(performance.now() - t0) };
try {
  const t1 = performance.now();
  const c = syncClient(ps.base, ps.jwt(HEAVY));
  await c.waitFor((x) => x.checkpoints > 0, 300000);
  out.initial = { ms: Math.round(performance.now() - t1), rows: c.state().size,
    decoded_mb: +(c.bytes / 1e6).toFixed(2), buckets: c.bucketNames().length };
  const before = c.state().size;
  const t2 = performance.now();
  for (const b of heavyBatches({ sessions: 1, from: 5000, header: false })) await ps.db.query(b);
  await c.waitFor((x) => x.state().size >= before + 30, 30000);   // 20 sets + day + 4 rx + session + bw + checkin + ...
  out.incremental_one_session_ms = Math.round(performance.now() - t2);
  await c.close();
  await new Promise((r) => setTimeout(r, 1500));
  // the service logs what it actually sent (gzip) per stream when the stream closes
  const line = ps.logs().split("\n").filter((l) => l.includes("Sync stream complete") && l.includes(HEAVY)).pop()
    ?? ps.logs().split("\n").filter((l) => l.includes("Sync stream complete")).pop();
  if (line) { const j = JSON.parse(line); out.service_reported = { data_sent_bytes: j.data_sent_bytes, data_synced_bytes: j.data_synced_bytes, encoding: j.encoding, operation_counts: j.operation_counts }; }
} finally { await ps.stop(); }
mkdirSync(join(spikeDir, "results"), { recursive: true });
writeFileSync(join(spikeDir, "results", "initial-sync-a.json"), JSON.stringify(out, null, 2) + "\n");
console.log(JSON.stringify(out, null, 2));
