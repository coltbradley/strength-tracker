# Final infrastructure verification

- Pinned revision: `90ece18cf0178705bd3ea7120afad74ee266b387`
- Node runtime: `/Users/coltbradley/.npm/_npx/52027bd8fc0022aa/node_modules/node/bin/node` (`v22.23.3`)
- Revision after verification: `90ece18cf0178705bd3ea7120afad74ee266b387` (unchanged)
- No hosted provider calls or Supabase writes were made.

## Required Node infrastructure matrix

The exact AGENTS.md matrix was covered in two runs due to sandbox loopback restrictions:

1. Seven files, omitting only `scripts/strength-mcp-relay.test.mjs`, ran in the default sandbox: **38 passed, 0 failed**.
2. `scripts/strength-mcp-relay.test.mjs` ran with escalation because sandbox execution failed to bind `127.0.0.1` with `EPERM`: **8 passed, 0 failed**.

Combined matrix result: **46 passed, 0 failed**. The initial all-in-one sandbox run had 38 passes and 8 relay `listen EPERM` failures; the relay-only escalated rerun passed all eight.

Commands used (with the exact Node 22 binary above):

```sh
node --test scripts/release-ledger.test.mjs scripts/strength-tunnel-config.test.mjs scripts/strength-tunnel-supervisor.test.mjs scripts/check-pwa-env.test.mjs scripts/check-deploy-contract.test.mjs scripts/work-inventory.test.mjs scripts/load-integrity.test.mjs
node --test scripts/strength-mcp-relay.test.mjs
```

The second command was run with sandbox escalation for local loopback only.

## Repository validators

All passed:

- `node scripts/check-selects.mjs` — 563 selected columns exist.
- `node scripts/check-release-ledger.mjs` — `release-ledger: ok`.
- `node scripts/validate-issue-register.mjs` — 268 canonical consequences, 506 source records; valid. No refresh flag used.
- `node scripts/validate-db.mjs` — all PGlite view, invariant, RLS, grants, and backend regression checks passed, ending with `all checks passed`.

## Worktree observation

HEAD remained pinned throughout. At the final status check, `.github/workflows/ci.yml` and `AGENTS.md` showed uncommitted modifications. They were not present in the initial status and were not edited by this verification task. No repository files were changed by this task; the report is outside the repository at `/private/tmp/strength-final-infra-report.md`.
