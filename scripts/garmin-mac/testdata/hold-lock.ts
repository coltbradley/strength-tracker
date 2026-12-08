// A stand-in pull for lock.test.ts: takes the lock at Deno.args[0] the way
// pull.ts does, prints JSON lines, and holds it for Deno.args[1] ms (or until
// killed). Real processes, so the test exercises real PIDs, `ps`, flock and
// signals. No network, no Keychain.
import { withLock } from "../lock.ts";

const [path, holdMs = "600000"] = Deno.args;
const log = (fields: Record<string, unknown>) => console.log(JSON.stringify({ pid: Deno.pid, ...fields }));
const r = await withLock({ path, mode: "test", log }, async () => {
  log({ event: "acquired" });
  await new Promise((res) => setTimeout(res, Number(holdMs)));
  return 0;
});
if (r.ran) log({ event: "released" });
