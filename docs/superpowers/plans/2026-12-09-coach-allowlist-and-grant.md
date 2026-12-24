---
status: active
---

# Coach tool allowlist and the coach_enabled anon grant (ST-39, ST-55)

- **Branch:** `fix/coach-allowlist-anon-grant`, from `origin/main` at
  `d03bf05`. One PR.
- **Linear:** ST-39 (register BE-055), ST-55 (register BE-100). Both were
  `deferred` security audit items; the owner gave the go on 2026-12-09.
- **Register plan anchors:** `docs/superpowers/plans/2026-10-03-feedback-backend.md`
  `#be-055` and `#be-100`, which ask for "a scoped spec" first. This is it.
- **Inventory (2026-12-09):** `node scripts/work-inventory.mjs` and a
  `git grep` of `docs` on every remote branch found no other work on either
  topic.

## Scope

1. **BE-055.** The in-app coach's MCP tools become a positive allowlist at
   the connector. A tool the MCP server registers later is off for the coach
   until someone adds it to the list with a reason. The coach keeps exactly
   the 59 tools it has today.
2. **BE-100.** `anon` can no longer execute `coach_enabled(uuid)`.
   `authenticated` and `service_role` still can.

Out of scope: changing what any MCP tool does, re-enabling or newly disabling
any tool for the coach, renaming `disabledTools.ts` (its path is cited from
AGENTS.md, the rules, the register and comments in three MCP server files
that other branches are editing), and any other function's grants.

## Part 1: the allowlist (ST-39, BE-055)

### Today

`supabase/functions/coach/index.ts` sends the connector
`{ type: "mcp_toolset", configs: { <8 names>: { enabled: false } } }`. The
connector's default is ON, so the coach gets every registered tool except
those eight. `mcp-server/lib/coachSurface.test.ts` (ST-140) already fails
when a disabled name is not a registered tool, and when a `destructiveHint`
tool is neither disabled nor in `COACH_REVIEWED_DESTRUCTIVE_TOOLS`. A new
non-destructive tool is still ON for the coach without anyone deciding.

### Change

- `coach/lib/disabledTools.ts` gains `COACH_ALLOWED_TOOLS`, a record of tool
  name to the reason it was reviewed in. `COACH_DISABLED_TOOLS` becomes a
  record of name to reason too. `coachToolset(serverName)` builds the
  connector entry:
  `default_config: { enabled: false }`, every allowed tool `enabled: true`,
  and every disabled tool `enabled: false` (redundant under the default, kept
  so the eight stay off even if someone drops `default_config`).
- `index.ts` sends `coachToolset("strength-log")`.
- The connector's documented resolution, a tool's own `configs` entry first,
  then `default_config`, then ON, lives beside them as `connectorEnables` so
  both packages' tests read a toolset the way the provider does.

### Failure behaviour

| Case | Result |
| --- | --- |
| A new tool is registered and nobody lists it | Off for the coach at run time. `coachSurface.test.ts` fails until it is added to one list with a reason, so a tool built for the coach is not silently missing either. |
| The MCP server deploys a new tool before the coach function deploys a new list (the two deploy paths are independent) | Off for the coach until the coach deploys. The safe direction. |
| An allowed name is misspelled | That tool is off for the coach; the test fails (every listed name must be a registered tool). |
| A tool appears in both lists | Test fails. |
| A destructive tool is allowed without review | Test fails unless it is also in `COACH_REVIEWED_DESTRUCTIVE_TOOLS`. |
| `default_config` is dropped from the request | The coach's request test fails; the eight stay off through their explicit entries. |
| The connector config drifts for a destructive or shared-row tool | The code refusal (`refuseIfEphemeral`) still holds; unchanged here and re-tested. |

### The allowlist as reviewed

Registered tools at `d03bf05`: 67. On for the coach: 59. Off: 8. The 59
below are exactly `registered - COACH_DISABLED_TOOLS` at that revision, which
the tests now pin. Every read below is scoped to `db.ownerId`, like every MCP
tool.

**Reads (38).** Each writes nothing.

| Tool | Reason |
| --- | --- |
| `search_exercises` | The library the caller can see; every write needs its ids. |
| `resolve_exercises` | `search_exercises`' matcher, batched, for parsing a coach's screenshot. |
| `get_lift_history` | The lifter's own sets for one exercise. |
| `get_recent_sessions` | The lifter's own sessions. |
| `get_checkins` | The lifter's own check-ins. |
| `get_checkin_buckets` | Check-ins summarised by day and time of day. |
| `get_bodyweight` | Bodyweight through `v_bodyweight`, its one read. |
| `get_activities` | Endurance activities, filtered by the data-origin policy. |
| `get_activity` | One activity in detail, filtered by the data-origin policy. |
| `get_wellness` | Resting HR, HRV and sleep, each mean with its count. |
| `get_injuries` | Injury episodes the athlete confirmed. |
| `get_goal_progress` | Goal progress through `v_goal_progress`. |
| `get_volume` | Weekly volume from the SQL views. |
| `get_training_maxes` | The maxes in effect; needed before writing a %TM program. |
| `get_week_summary` | `v_weekly_summary`'s two counts, never a ratio. |
| `get_strength_status` | Fractional sets, fatigue flags and gate inputs from SQL views. |
| `suggest_trim` | Proposes what to drop from one day when time is short. |
| `get_memory` | Standing memory. |
| `list_programs` | The live programs. |
| `get_trends` | Bodyweight, energy and top-lift trends. |
| `get_session_diff` | The plan against what was logged in one session. |
| `get_program` | The current program; read before any plan edit. |
| `get_exercise_notes` | The lifter's standing movement notes. |
| `get_observations` | The coach's own conclusions. |
| `find_similar_days` | Matching days; runs before `update_planned_workout`. |
| `get_training_plan` | Strategy. The coach reads it and cannot write it. |
| `get_season` | The live season. |
| `get_weekly_continuity` | `v_weekly_continuity`'s counts per week, never a ratio. |
| `get_gear` | The athlete's gear. |
| `get_race_debriefs` | Confirmed race debriefs. |
| `get_adaptation_evidence` | The evidence for adapting training. |
| `get_adaptation_proposals` | Adaptation proposals and their state. |
| `get_guardrails` | Today's guardrails. |
| `calculate_zones` | Arithmetic on test numbers the athlete gives. |
| `get_zone_sets` | Running anchors and pending proposals. |
| `get_training_state` | `coach_state`, the document the per-turn block renders. |
| `get_fuelling` | Fuelling and protein, every figure a model read. |
| `list_feedback` | The lifter's own filed feedback. |

**Additive writes (7).** Each adds or closes the lifter's own row; none
deletes or rewrites another.

| Tool | Reason |
| --- | --- |
| `remember` | Adds one standing fact; cannot remove the fact beside it (ST-140). |
| `upsert_program` | Drafts a new program; it lands unconfirmed and `confirm_program` is off. |
| `add_exercise` | Adds a private custom exercise; the shared library is untouched. |
| `submit_feedback` | Files the lifter's own app feedback, stamped `in_app_coach`. |
| `resolve_feedback` | Marks the lifter's own feedback dealt with; nothing is deleted. |
| `record_observation` | The coach's own conclusion with frozen evidence; the spec's mechanism. |
| `resolve_observation` | Closes or supersedes the coach's own observation; nothing is deleted. |

**Proposals (9).** Each writes an unconfirmed row that only the athlete's own
session can confirm (a trigger refuses any other confirmer).

`propose_injury_episode`, `propose_season`, `propose_phase_change`,
`record_disruption`, `propose_activity_annotation`, `propose_race_debrief`,
`propose_deload`, `propose_adjustment`, `propose_zone_set`.

**Destructive, reviewed to stay on (5).** Unchanged from ST-140's
`COACH_REVIEWED_DESTRUCTIVE_TOOLS`.

| Tool | Reason |
| --- | --- |
| `update_planned_workout` | Edits one day, the coach's job. A day on a confirmed program needs `confirm_change`, which this token cannot set. |
| `repeat_planned_workout` | Schedules a day again. `confirm_change` on a confirmed program is refused for this token. |
| `set_goal` | Replaces the lifter's own goal for one exercise. |
| `set_training_max` | Adds a max; history is kept and a max logged sets used is never overwritten. |
| `set_exercise_note` | Replaces the lifter's own standing note for one movement. |

**Off (8), unchanged:** `delete_program`, `delete_exercise`,
`update_exercise`, `set_training_plan`, `confirm_training_plan`,
`confirm_program`, `forget`, `update_memory`, each for the reason in
`docs/rules/coach-and-mcp.md` § Coach: disabled tools.

### Tests

- `mcp-server/lib/coachSurface.test.ts` (extended, not duplicated):
  - the allowed and disabled lists partition the registered tools exactly
    (no overlap, no unlisted tool, no unregistered name), so the allowlist is
    proven to equal today's surface and a new tool forces a decision;
  - every entry carries a non-empty reason;
  - a fake tool appended to the real registered list is not offered by
    `coachToolset`, and neither is any disabled tool, under the connector's
    resolution;
  - the destructive-review test reads the allowlist: a `destructiveHint`
    tool that is allowed must be in `COACH_REVIEWED_DESTRUCTIVE_TOOLS`, which
    must be a subset of the allowlist;
  - every disabled tool that refuses an ephemeral token before touching the
    database is driven through the real handler as the coach and refused
    (`confirm_program`, `confirm_training_plan`, `update_exercise`,
    `delete_exercise`, `forget`, `update_memory`, and `set_training_plan`
    with `confirm_change`). `delete_program` refuses after its lookup and is
    covered by `tools/delete_program.test.ts`.
- `coach/index.test.ts`: the request the provider receives carries
  `default_config: { enabled: false }`, every allowed tool on, every disabled
  tool off, nothing else, and an unlisted name resolves off.
- One-off proof for the PR: the old deny-list resolution and the new
  allowlist resolution over the 67 registered tools give the same 59.

## Part 2: the coach_enabled grant (ST-55, BE-100)

### Today

`20260907020000_coach_access.sql` creates `coach_enabled(uuid)` (SECURITY
INVOKER) and runs `revoke execute ... from anon`. Postgres also grants
EXECUTE to PUBLIC on every new function, and anon inherits PUBLIC, so the
revoke removes only the explicit default-privilege grant. On the replayed
chain in PGlite: ACL `{=X/postgres,postgres=X/postgres,authenticated=X/postgres}`,
`has_function_privilege` true for anon, authenticated and service_role.

Consequence: low. As invoker it reads `coach_access` through RLS, whose only
policy is `to authenticated`, so an anonymous caller learns the default `true`
for any id and nothing real. It is still a callable endpoint with no caller.

**Production:** not checked. This worker has no production credentials. The
query for the owner, read-only:

```sql
select p.proacl,
       has_function_privilege('anon', p.oid, 'execute') as anon,
       has_function_privilege('authenticated', p.oid, 'execute') as authed,
       has_function_privilege('service_role', p.oid, 'execute') as svc
  from pg_proc p where p.oid = 'public.coach_enabled(uuid)'::regprocedure;
```

Expected before the migration: anon true (via PUBLIC). After: anon false,
authenticated and service_role true.

### Who needs it

Nothing in the PWA, the native apps or any Edge Function calls
`coach_enabled`: the PWA (`pwa/src/lib/coachAccess.ts`) and the coach
function read `coach_access` directly. It exists so psql and any
authenticated reader spell the default the same way, and
`scripts/view-perf.mjs` times it as `authenticated`. So authenticated and
service_role keep EXECUTE; anon and PUBLIC lose it.

### Change

New migration `20261209210000_coach_enabled_not_anon.sql`:

```sql
revoke execute on function public.coach_enabled(uuid) from public, anon;
grant execute on function public.coach_enabled(uuid) to authenticated, service_role;
```

The explicit grant matters: with PUBLIC gone, a role that only had EXECUTE
through PUBLIC (service_role in the PGlite harness) would lose it.

### Tests

- `scripts/validate-db.mjs`, in the coach access block:
  `has_function_privilege` is false for anon and true for authenticated and
  service_role, the ACL carries no PUBLIC entry, an anon call is refused, and
  an authenticated call still answers (the existing checks keep the
  behaviour: default on, own row, no leak about someone else).

## Verification

```bash
cd supabase/functions/coach && deno check index.ts && deno test --allow-env
cd supabase/functions/mcp-server && deno check index.ts && deno test --allow-env --allow-net
# Node 22
node scripts/build-exercise-seed.mjs && npm --prefix scripts ci
node scripts/validate-db.mjs
node scripts/check-selects.mjs
node scripts/check-invariants.mjs --base origin/main
node scripts/write-inventory.mjs --check
node scripts/validate-issue-register.mjs
node --test scripts/advisor-lints.test.mjs
```

## Records

- `docs/decisions.md`: the allowlist review and the grant cleanup.
- `AGENTS.md`: the coach line says allowlist (word budget held).
- `docs/rules/coach-and-mcp.md` § Coach: disabled tools and
  `docs/rules/process.md`: the mechanism.
- Register: BE-055 and BE-100 to `completed_code` with evidence; plan
  checkboxes in `2026-10-03-feedback-backend.md`.
