---
status: active
---

# Feedback backend implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkboxes for tracking.

**Goal:** Resolve current backend defects using witnessed failures and exact readback, while retaining verified completed work.

**Architecture:** Use existing ownership, outbox, formatting and transaction boundaries. Each canonical ID owns one reviewed deliverable; linked aliases are source records of that consequence. Reproduction and decision gates precede speculative changes.

**Tech stack:** React/TypeScript, Vite/Vitest, IndexedDB, Supabase/Postgres, Deno Edge Functions and Node validation scripts.

**Spec:** [Current register](../../roadmaps/issue-register.md), [full evidence](../../roadmaps/issue-register.json), [browser/production observations](../../audits/2026-10-03-remediation-evidence.md), and `backend` domain evidence under `docs/audits/2026-10-03-*`.

Branch for this plan: `docs/feedback-remediation`. Execution candidate: `fix/feedback-backend` after fresh work inventory. Source pin: `c3df56e`; product-equivalent branch base: `260fc91`.

## Global constraints

- Read all of `AGENTS.md` and the linked evidence before touching product code.
- Fetch real history and run work-inventory on the exact task paths. Reuse active matching work; do not create another copy.
- Never update/delete `sets`, `set_voids` or `session_skips`; correct through the PWA and durable replacement-before-void ordering.
- Bind every cache/queue operation to its initiating owner. Persisted identity is not authorization.
- Never edit applied migrations. New functions preserve owner scope, locks and historical plan integrity. Public definer functions remain uncallable by anon/authenticated.
- Display loads through the existing formatter and preserve typed provenance. Session choices do not become account preferences.
- Unit/mock/browser/installed-phone/provider/coach-client proofs are separate. No production mutation or publishing is authorized by this plan.
- A source-confirmed issue still needs a failing regression before a patch. If the fixture passes on current main, record the newer completion evidence and skip the patch.
- No unknown report is converted into an invented repair. No accepted product behavior is changed without resolving its decision gate.
- Keep one logical change per commit; update register status and evidence in that same commit.

## Review focus

- A different account arrives during async work: the old result must not claim or write the new account's data (auth/queue tasks).
- A write committed but cache or network acknowledgment failed: preserve the exact UUID and a truthful recoverable state (session/platform tasks).
- Equal final-round and unequal-tail supersets: the same counts must distinguish intra-round gap from actual rest (SS-FINAL-REST).
- Cold cache, partial page, and delayed old response: unknown must never masquerade as zero or an older last result (read/pagination tasks).
- Short viewport, keyboard and assistive navigation: every action and its exact saved result remain reachable and named (layout/accessibility tasks).

---
## Completed in code

These checkboxes mark only the exact implementation consequence. Required live/human acceptance remains in the register. Do not rebuild these paths.

<a id="be-001"></a>

- [x] BE-001: Account cascade preserves ordinary logged-history guard. Evidence: `scripts/validate-db.mjs, supabase/migrations/20261002000000_audit_grants_and_cascade_guards.sql`; tests/readback in the register.
<a id="be-002"></a>

- [x] BE-002: Training-max correction permission and historical refusal. Evidence: `scripts/validate-db.mjs, supabase/functions/mcp-server/tools/set_training_max.ts`; tests/readback in the register.
<a id="be-003"></a>

- [x] BE-003: Encryption-key and coach-reservation execution grants. Evidence: `scripts/validate-db.mjs, supabase/migrations/20261002000000_audit_grants_and_cascade_guards.sql`; tests/readback in the register.
<a id="be-004"></a>

- [x] BE-004: Owner-timezone and alternate-tracking SQL semantics. Evidence: `scripts/validate-db.mjs, supabase/migrations/20261002010000_audit_view_fixes.sql`; tests/readback in the register.
<a id="be-009"></a>

- [x] BE-009: SELECT parser and MCP health-column fix. Evidence: `scripts/check-selects.mjs, supabase/functions/mcp-server/lib/health.ts`; tests/readback in the register.
<a id="be-017"></a>

- [x] BE-017: Atomic planned-day replacement and preserved structure. Evidence: `supabase/functions/mcp-server/lib/prescriptions.ts, supabase/functions/mcp-server/tools/update_planned_workout.ts`; tests/readback in the register.
<a id="be-019"></a>

- [x] BE-019: Atomic training-plan replacement. Evidence: `supabase/functions/mcp-server/tools/training_plan.ts, supabase/migrations/20260924190000_atomic_training_plan_replace.sql`; tests/readback in the register.
<a id="be-021"></a>

- [x] BE-021: Shared-exercise actor attribution. Evidence: `supabase/functions/mcp-server/tools/manage_exercises.test.ts, supabase/functions/mcp-server/tools/manage_exercises.ts`; tests/readback in the register.
<a id="be-026"></a>

- [x] BE-026: MCP note/history ID chunking. Evidence: `supabase/functions/mcp-server/lib/chunk.ts, supabase/functions/mcp-server/tools/get_recent_sessions.ts`; tests/readback in the register.
<a id="be-027"></a>

- [x] BE-027: Recent sessions cap preserves newest sets. Evidence: `supabase/functions/mcp-server/tools/get_recent_sessions.ts`; tests/readback in the register.
<a id="be-028"></a>

- [x] BE-028: Candidate ranking and last nonempty session. Evidence: `supabase/functions/mcp-server/lib/lastTime.ts, supabase/functions/mcp-server/tools/resolve_exercises.test.ts`; tests/readback in the register.
<a id="be-029"></a>

- [x] BE-029: Complete paged long-program reads. Evidence: `supabase/functions/mcp-server/tools/get_program.test.ts, supabase/functions/mcp-server/tools/get_program.ts`; tests/readback in the register.
<a id="be-030"></a>

- [x] BE-030: Legacy total-load input is intentional. Evidence: `supabase/functions/mcp-server/lib/prescriptions.test.ts, supabase/functions/mcp-server/lib/prescriptions.ts`; tests/readback in the register.
<a id="be-033"></a>

- [x] BE-033: Exercise ID collision disclosure and non-Latin slug fix. Evidence: `supabase/functions/mcp-server/tools/manage_exercises.test.ts, supabase/functions/mcp-server/tools/manage_exercises.ts`; tests/readback in the register.
<a id="be-034"></a>

- [x] BE-034: Local-date bodyweight bounds. Evidence: `supabase/functions/mcp-server/tools/get_bodyweight.test.ts, supabase/functions/mcp-server/tools/get_bodyweight.ts`; tests/readback in the register.
<a id="be-036"></a>

- [x] BE-036: Ephemeral coach destructive/shared-row guards. Evidence: `supabase/functions/mcp-server/tools/delete_program.ts, supabase/functions/mcp-server/tools/manage_exercises.test.ts`; tests/readback in the register.
<a id="be-045"></a>

- [x] BE-045: Coach recovered answer patches matching turn. Evidence: `pwa/src/components/CoachSheet.recovery.test.tsx, pwa/src/components/CoachSheet.tsx`; tests/readback in the register.
<a id="be-048"></a>

- [x] BE-048: Failed generation usage estimate and daily cap. Evidence: `supabase/functions/coach/index.ts, supabase/functions/coach/usage.ts`; tests/readback in the register.
<a id="be-053"></a>

- [x] BE-053: Coach retry requires reattachment after reload. Evidence: `pwa/src/components/CoachSheet.tsx, pwa/src/lib/coach.test.ts`; tests/readback in the register.
<a id="be-057"></a>

- [x] BE-057: Stored coach context replay removed. Evidence: `supabase/functions/coach/lib/thread.test.ts, supabase/functions/coach/lib/thread.ts`; tests/readback in the register.
<a id="be-060"></a>

- [x] BE-060: Push SSRF endpoint allowlist. Evidence: `supabase/functions/push-alerts/lib/endpoint.ts, supabase/functions/push-alerts/lib/push-to-endpoint.ts`; tests/readback in the register.
<a id="be-063"></a>

- [x] BE-063: Alert sweep gateway and sent-at fixes. Evidence: `.github/workflows/deploy.yml, supabase/config.toml`; tests/readback in the register.
<a id="be-071"></a>

- [x] BE-071: Intervals timestamp normalization. Evidence: `supabase/functions/endurance-sync/normalize.test.ts, supabase/functions/endurance-sync/providers.ts`; tests/readback in the register.
<a id="be-072"></a>

- [x] BE-072: Provider correction refresh preserves owner name. Evidence: `supabase/functions/endurance-sync/index.ts, supabase/functions/endurance-sync/normalize.ts`; tests/readback in the register.
<a id="be-073"></a>

- [x] BE-073: Provider-specific checkpoint and error handling. Evidence: `supabase/functions/endurance-sync/index.ts, supabase/functions/endurance-sync/normalize.ts`; tests/readback in the register.
<a id="be-082"></a>

- [x] BE-082: At-rest endurance encryption is implemented. Evidence: `supabase/functions/endurance-sync/index.ts, supabase/migrations/20260921030000_encrypt_integration_secrets.sql`; tests/readback in the register.
<a id="be-084"></a>

- [x] BE-084: Served PWA SHA comparison is implemented. Evidence: `.github/workflows/deploy.yml, pwa/vite.config.ts`; tests/readback in the register.
<a id="be-085"></a>

- [x] BE-085: OAuth README contradiction corrected. Evidence: `README.md, supabase/config.toml`; tests/readback in the register.
<a id="be-090"></a>

- [x] BE-090: Chat quota/allowlist and missing backend config fail closed. Evidence: `.github/workflows/ci.yml, .github/workflows/deploy.yml`; tests/readback in the register.
<a id="be-092"></a>

- [x] BE-092: Planned versus performed diff and prescription rest exist. Evidence: `supabase/functions/mcp-server/lib/prescriptions.ts, supabase/functions/mcp-server/tools/get_session_diff.test.ts`; tests/readback in the register.
<a id="be-094"></a>

- [x] BE-094: Standing memory supports owned editing and deletion. Evidence: `supabase/functions/mcp-server/tools/memory.test.ts, supabase/functions/mcp-server/tools/memory.ts`; tests/readback in the register.
<a id="be-095"></a>

- [x] BE-095: Session and set notes now feed memory extraction. Evidence: `pwa/src/lib/sync.ts, supabase/functions/coach/index.ts`; tests/readback in the register.
<a id="be-101"></a>

- [x] BE-101: PWA-only release retries pending schema migration. Evidence: `.github/workflows/deploy.yml`; tests/readback in the register.
<a id="be-102"></a>

- [x] BE-102: Browser build rejects privileged Supabase key. Evidence: `scripts/check-pwa-env.mjs`; tests/readback in the register.
<a id="be-103"></a>

- [x] BE-103: Prescription history remains locked after every session reference. Evidence: `scripts/validate-db.mjs, supabase/migrations/20260924045823_session_reference_integrity.sql`; tests/readback in the register.
<a id="be-104"></a>

- [x] BE-104: Late offline sets restore discarded empty sessions. Evidence: `scripts/validate-db.mjs, supabase/migrations/20260924051114_restore_late_set_sessions.sql`; tests/readback in the register.

<a id="be-005"></a>

### BE-005: Composite SET NULL still clears required owner ID

Status: `completed_code`. Sources: `DB-8, G01-F02`.

Files:

- Create: `supabase/migrations/20261003010000_nullable_parent_owner_preservation.sql`.
- Reference: `supabase/migrations/20260921020000_parent_fks_and_nan.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260921020000_parent_fks_and_nan.sql:29 composite ON DELETE SET NULL affects parent id and user_id. /private/tmp/strength-backend-current-probes.log:5 deleting an unused template linked to activity returns 23502 on activities.user_id.

Acceptance assertions:

- Allowed unused-template deletion with retained activity succeeds, clears only planned_workout_id and preserves owner; used training days remain locked..

Implementation boundary: Create the additive migration named below. Rewrite the composite FK delete action to null only the nullable parent column while preserving user_id. Enumerate every affected retained-child relation from replayed catalog. Test permitted unused-template deletion with activity plus same-owner and forbidden used-day cases. Do not alter applied migrations.

- [x] Add regression `BE-005: Composite SET NULL still clears required owner ID` to `scripts/validate-db.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node scripts/validate-db.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node scripts/validate-db.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED replay reproduced all-column composite SET NULL. Author and independent full-chain PostgreSQL/WASM replay passed, including six catalog definitions, allowed unused-template deletion with retained activity, retained child owners and used-day refusal. Exact staged BE005-only script/migration replay also passed.567selects present. Live schema/version17.6 inspected read-only; no live DDL applied. Pending: Refresh service preflight and apply this additive migration in an authorized release, then verify deployed deletion/owner behavior. Existing used training days remain locked.

<a id="be-006"></a>

### BE-006: Remaining cross-owner parent links

Status: `completed_code`. Sources: `DB-9, A-03, A-104`.

Files:

- Create: `supabase/migrations/20261003020000_remaining_owner_scoped_refs.sql`.
- Reference: `supabase/migrations/20260905060000_training_plans.sql`.
- Reference: `supabase/migrations/20260921020000_parent_fks_and_nan.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260905060000_training_plans.sql:89 plan_phases.plan_id remains a single-column FK. /private/tmp/strength-backend-current-probes.log:6 authenticated user A can create own phase naming user B plan. supabase/migrations/20260921020000_parent_fks_and_nan.sql:15 selected training parent refs are hardened, not every table.

Acceptance assertions:

- Owner-role inserts/updates cannot attach foreign parents or reserve their unique positions; legitimate same-owner links still work..

Implementation boundary: Create the additive migration below with owner-matching composite FKs and appropriate unique parent keys for each demonstrated remaining link. Inventory phase/program/activity/pain/check-in/observation refs before changes. Test authenticated A referencing B parent rejects, same-owner succeeds; service-role caller stamping remains required.

- [x] Add regression `BE-006: Remaining cross-owner parent links` to `scripts/validate-db.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node scripts/validate-db.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node scripts/validate-db.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED demonstrated missing owner constraints. Author and independent full-chain replay passed authenticated insert/update rejection and same-owner acceptance, plus service-role observation checks. The separately staged BE006 chain passed all validator checks. Live read-only preflight found zero cross-owner rows on all eight links; no live DDL applied. Pending: Refresh service preflight before an authorized schema release, apply the additive migration, and verify deployed owner constraints. Service-role writes still require caller scoping.

<a id="be-007"></a>

### BE-007: NaN still accepted in goals and activities

Status: `completed_code`. Sources: `DB-10, G01-F03, A-49`.

Files:

- Create: `supabase/migrations/20261003030000_finite_goal_activity_values.sql`.
- Reference: `supabase/migrations/20260825120001_schema.sql`.
- Reference: `supabase/migrations/20260907030000_activities.sql`.
- Reference: `supabase/migrations/20260921020000_parent_fks_and_nan.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260921020000_parent_fks_and_nan.sql:90 finite guards cover selected load/weight fields. supabase/migrations/20260825120001_schema.sql:42 positive-only goal check. supabase/migrations/20260907030000_activities.sql:27 nonnegative-only activity numeric checks. /private/tmp/strength-backend-current-probes.log:2 goal NaN accepted; activity NaN accepted at line 3.

Acceptance assertions:

- NaN/infinite values rejected for goals and all activity numeric measurements; finite allowed bounds still accepted..

Implementation boundary: Create additive CHECK constraints rejecting PostgreSQL numeric NaN and non-finite values for goal/activity measurements. Inspect existing rows read-only before migration and define a reviewed repair path if needed. Never replace invalid values silently. Test each writable numeric column with NaN, infinities and finite bounds.

- [x] Add regression `BE-007: NaN still accepted in goals and activities` to `scripts/validate-db.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node scripts/validate-db.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node scripts/validate-db.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED accepted NaN on the prior chain. Author and independent full-chain replay passed all six column probes, NaN and infinity rejection, finite precision bounds and nullable activity checks. Separately staged BE007 replay passed all validator checks. Read-only live preflight found zero non-finite measurements; no repair or live DDL applied. Pending: Refresh preflight before an authorized schema release and verify the deployed constraints. No live goal or activity values were changed.

<a id="be-008"></a>

### BE-008: Custom exercise creation has a two-request ownership gap

Status: `completed_code`. Sources: `DB-12`.

Files:

- Implementation: `supabase/migrations/20261004130000_atomic_custom_exercise_creation.sql`.

- Modify: `supabase/functions/mcp-server/tools/manage_exercises.ts`.
- Reference: `supabase/migrations/20260827180000_multi_user.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/functions/mcp-server/tools/manage_exercises.ts:227 service-role exercise insert is followed by separate exercise_owners insert. supabase/migrations/20260827180000_multi_user.sql:185 owner insert policy accepts own user_id.

Acceptance assertions:

- Two caller race cannot claim another creator's custom exercise; a failed owner insert leaves no visible orphan..

Investigation boundary: Run synchronized claim-race probe in disposable DB; if reachable, make exercise-plus-owner atomic.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Local PGlite red interleaving allowed the competing owner; green RPC rolls invalid-owner inserts back and refuses competing claims with foreign SELECT empty. Permanent validate-db assertion passes. MCP 272/272 tests and deno check pass. Sequential SQL evidence does not claim overlapping Postgres backend validation. Pending: Hosted migration rollout and disposable real-service acceptance remain pending.

<a id="be-010"></a>

### BE-010: Expand constraint-driven DB verification

Status: `deferred`. Sources: `G01-O01`.

Files:

- Modify: `scripts/validate-db.mjs`.
- Create test: `scripts/validate-db.test.mjs`.

Evidence: scripts/validate-db.mjs:4149 new grant and role regressions exist; NaN/cascade omitted classes remain.

Acceptance assertions:

- Every new FK/finite numeric behavior has owner-role accepted and rejected cases..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: Build a focused invariant matrix as part of BE-005/006/007 fixes, rather than a new broad validation rewrite.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-011"></a>

### BE-011: Public MCP request body has no streamed limit

Status: `completed_code`. Sources: `G07-F01, A-86`.

Files:

- Create: `supabase/functions/mcp-server/lib/requestBody.ts`.
- Create: `supabase/functions/mcp-server/lib/requestBody.test.ts`.
- Modify: `supabase/functions/mcp-server/lib/handler.ts`.
- Create test: `supabase/functions/mcp-server/lib/handler.test.ts`.

Evidence: supabase/functions/mcp-server/lib/handler.ts:254 req.json buffers before SDK/tool schema checks with no byte ceiling.

Acceptance assertions:

- Oversized declared/chunked requests return bounded 413 before transport/tool execution; normal JSON-RPC remains supported..

Implementation boundary: Add lib/requestBody.ts bounded JSON reader shared by MCP handler routes. Signature readBoundedJson(request:Request,maxBytes:number):Promise<unknown>, with a typed 400/413 error. Count actual bytes of streamed chunks; Content-Length alone is insufficient. Pick maxBytes from existing supported MCP payload contract and record it before test. Abort/cancel oversized body before transport.

- [x] Add regression `BE-011: Public MCP request body has no streamed limit` to `supabase/functions/mcp-server/lib/handler.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net handler.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net handler.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Deno RED route requests without truthful length reached parsing/execution instead of413. Further RED valid20MiBdecoded envelope exceeded old24MiB cap, and rejecting cancellation masked413. GREEN23MCP reader/handler/protocol tests +2Coach request tests and both entrypoint typechecks. Overstated length alone does not reject a small actual body; valid large Coach envelope reaches mocked quota refusal with zero model calls. Pending: Deployed Edge HTTP body refusal and valid attachment/JSON-RPC acceptance remain pending; no function was deployed or model request sent.

<a id="be-012"></a>

### BE-012: OAuth resource and permission binding missing locally

Status: `deferred`. Sources: `G07-F02, A-66`.

Files:

- Modify: `supabase/functions/mcp-server/lib/oauth.ts`.
- Extend test: `supabase/functions/mcp-server/lib/oauth.test.ts`.

Evidence: supabase/functions/mcp-server/lib/oauth.ts:60 requires sub/role/client_id but no aud/resource/scope. supabase/functions/mcp-server/lib/oauth.ts:124 auth.getUser verifies issuer acceptance and matching sub only.

Acceptance assertions:

- Only tokens authorized for the MCP resource/permission surface resolve to Caller; revocation still refuses them..

Investigation boundary: Obtain authorized test tokens for correct, other, absent resource and narrow scope; establish issuer contract, then gate Caller construction accordingly.

2026-12-27 (ST-36): the issuer contract is established from Supabase's source and docs. `aud` is now checked; binding to this server or to a scope waits for Supabase to issue a claim that carries it. Evidence and the gate are in the register entry.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `supabase/functions/mcp-server/lib/oauth.test.ts` and an explicit implementation boundary to this task before patching. Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net oauth.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="be-013"></a>

### BE-013: Tunnel child stderr is never drained

Status: `completed_code`. Sources: `G07-F03, A-170`.

Files:

- Modify: `scripts/strength-tunnel-supervisor.mjs`.
- Extend test: `scripts/strength-tunnel-supervisor.test.mjs`.

Evidence: scripts/strength-tunnel-supervisor.mjs:78 both children use stderr pipe; exit loop never consumes stderr.

Acceptance assertions:

- Child can write beyond OS pipe capacity and later exit; supervisor restarts/cleans both processes without secret output..

Implementation boundary: Drain spawned child stderr continuously into a size-bounded redacted diagnostic sink, or configure stdio inherit/ignore according to current supervisor contract. Add a local fixture that writes beyond pipe capacity then exits; assert restart and cleanup.

- [x] Add regression `BE-013: Tunnel child stderr is never drained` to `scripts/strength-tunnel-supervisor.test.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node --test scripts/strength-tunnel-supervisor.test.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node --test scripts/strength-tunnel-supervisor.test.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node 22 subprocess regression writes a marker plus 256 KiB and failed before the fix with no restart. After draining, 3/3 supervisor tests pass, including restart and cleanup of both child pairs with no marker in logs. Pending: Installed tunnel and launch-agent operation remain unverified; no runtime configuration changed.

<a id="be-014"></a>

### BE-014: Relay disconnect does not cancel upstream request

Status: `completed_code`. Sources: `G07-F04, A-32`.

Files:

- Modify: `scripts/strength-mcp-relay.mjs`.
- Extend test: `scripts/strength-mcp-relay.test.mjs`.

Evidence: scripts/strength-mcp-relay.mjs:133 abort controller bounds header wait only; no client close listener or response-body cancellation.

Acceptance assertions:

- Disconnect before headers or during streamed response cancels upstream fixture promptly; completed calls unaffected..

Implementation boundary: Bind downstream request aborted/response close to the upstream AbortController and streamed body cancellation. Remove listeners after completion. Local loopback fixture covers disconnect before headers, during stream and completed request.

- [x] Add regression `BE-014: Relay disconnect does not cancel upstream request` to `scripts/strength-mcp-relay.test.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node --test scripts/strength-mcp-relay.test.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node --test scripts/strength-mcp-relay.test.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 loopback RED6passed2failed: pre-header disconnect did not abort and rawPOST // caused unhandled InvalidURL. GREEN8relay tests pass, including streamed-body cancellation, normal completion and valid request after malformed target. Independent reviewer reran8/8 with authorized loopback. Pending: Installed tunnel relay and hosted MCP service acceptance remain pending; no runtime configuration or deployment changed.

<a id="be-015"></a>

### BE-015: MCP early-route request telemetry absent

Status: `completed_code`. Sources: `G07-F05, A-147`.

Files:

- Modify: `supabase/functions/mcp-server/lib/handler.ts`.
- Modify: `supabase/functions/mcp-server/lib/health.ts`.
- Create test: `supabase/functions/mcp-server/lib/handler.test.ts`.

Evidence: supabase/functions/mcp-server/lib/handler.ts:198 OPTIONS, health and discovery return before request finalizer. supabase/functions/mcp-server/lib/health.ts:36 generic failure log lacks request ID/route.

Acceptance assertions:

- One correlated event per preflight/health/discovery success and failure; no bearer or user content logged..

Implementation boundary: Route public early returns through structured route/status/duration/request-ID logging without credentials.

- [x] Add regression `BE-015: MCP early-route request telemetry absent` to `supabase/functions/mcp-server/lib/handler.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net handler.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net handler.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED four new public-route tests: 0 passed/4 failed because request events were absent. GREEN Deno handler/health/protocol 26/26 including original streamed body-limit regression. Independent Luna review approved and reran26/26; diff check passed. Header/query/ping-error sentinels absent from logs; public requests never resolve credentials. Pending: Deploy and verify hosted Supabase request events and uptime probes at release; current proof is direct-handler tests, no hosted traffic or deployment performed.

<a id="be-016"></a>

### BE-016: Tunnel runtime credentials travel in child environments

Status: `decision`. Sources: `G07-O01, A-31`.

Files:

- Modify: `scripts/strength-tunnel-supervisor.mjs`.
- Extend test: `scripts/strength-tunnel-supervisor.test.mjs`.

Evidence: scripts/strength-tunnel-supervisor.mjs:122 relay bearer and tunnel runtime key passed via child env.

Acceptance assertions:

- Chosen local threat model documented and child credential delivery tested without printing secret values..

Decision boundary: Decide same-user process threat boundary and supported alternate IPC before changing credential handoff.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `scripts/strength-tunnel-supervisor.test.mjs` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-018"></a>

### BE-018: Concurrent phase/same-name program creation still races

Status: `completed_code`. Sources: `G08-F03, G08-F04, A-82, A-83, MCP-15`.

Files:

- Modify: `supabase/functions/mcp-server/tools/repeat_planned_workout.ts`.
- Modify: `supabase/functions/mcp-server/tools/upsert_program.ts`.
- Extend test: `supabase/functions/mcp-server/tools/repeat_planned_workout.test.ts`.

Evidence: supabase/functions/mcp-server/tools/upsert_program.ts:346 phase lookup then separate insert. supabase/functions/mcp-server/tools/upsert_program.ts:389 same-name snapshot then insert/retire old IDs. supabase/functions/mcp-server/tools/repeat_planned_workout.ts:262 reads max day_index then inserts separately.

Acceptance assertions:

- Synchronized writers leave sole live target for phase/same-name policy and allocate noncolliding day indices; retry reports actual accepted target..

Implementation boundary: Coordinate with PL-CREATE-ATOMIC. Under one program/phase lock, find/create/supersede the intended live program and allocate day_index. Repeated operation UUID/date returns the same accepted target. Test synchronized MCP and PWA callers rather than relying on max+1 retries alone.

- [x] Add regression `BE-018: Concurrent phase/same-name program creation still races` to `supabase/functions/mcp-server/tools/repeat_planned_workout.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net repeat_planned_workout.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net repeat_planned_workout.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Focused Node22 plan/recovery tests 17/17 and forced PWA typecheck pass; MCP upsert/repeat 10/10 pass. Permanent full-chain PGlite tests prove default-parent/day/prescription rollback, whole multi-day rollback retaining prior draft, exact replay after template deletion without resurrection, changed UUID requests refused, service-only MCP and receipt ACLs, owner scope, stable parent allocation and repeat lookup before source preflight. Full validate-db passes. SQL execution is sequential PGlite; overlapping real Postgres transactions remain a separate service gate. Pending: Hosted migrations, real concurrent Postgres callers and installed-phone recovery remain pending. MCP ambiguous retries require the caller-supplied stable operation_id; omission creates a fresh operation and cannot promise replay.

<a id="be-020"></a>

### BE-020: Permanent bearer approval flag is an authority decision

Status: `decision`. Sources: `G08-F06, A-55, A-151`.

Files:

- Modify: `supabase/functions/mcp-server/lib/errors.ts`.
- Modify: `supabase/functions/mcp-server/tools/delete_program.ts`.
- Create test: `supabase/functions/mcp-server/lib/errors.test.ts`.

Evidence: supabase/functions/mcp-server/tools/delete_program.ts:67 ephemeral token refused for confirmed deletion; permanent token flag still accepted. supabase/functions/mcp-server/lib/errors.ts:50 ephemeral confirmed-plan gates.

Acceptance assertions:

- Authority policy explicit for permanent bearer/OAuth clients; any approval receipt choice rejects forged flags and remains reviewable..

Decision boundary: Keep coach confirmed-write refusal marked fixed; decide whether trusted permanent client needs independent server-side approval receipt.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `supabase/functions/mcp-server/lib/errors.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-022"></a>

### BE-022: Shared exercise edit policy still permits any permanent account

Status: `completed_code` (2026-12-09, ST-20, option B). Sources: `MCP-1`.

Files:

- Modify: `supabase/functions/mcp-server/tools/manage_exercises.ts`.
- Create: `supabase/functions/mcp-server/lib/libraryEditors.ts`.
- Extend test: `supabase/functions/mcp-server/tools/manage_exercises.test.ts`; new
  `tools/library_editors.test.ts`, `lib/libraryEditors.test.ts`, and the validate-db
  check "ST-20".

Evidence: supabase/functions/mcp-server/tools/manage_exercises.ts:46 non-custom row returns from visibility gate. supabase/functions/mcp-server/tools/manage_exercises.ts:295 permanent caller may patch shared fields; coach is refused.

Acceptance assertions:

- Decision and tests cover seeded update permissions without hiding another account's private exercises..

Decision boundary: Colt chooses open shared edits, operator allowlist, or private copy flow; preserve actor and ownership invariant.

- [x] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria. Done in [the ST-20 options memo](../archive/specs/2026-12-08-st20-shared-exercise-edits-options.md) (2026-12-08).
- [x] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Option B, recorded 2026-12-09 ("Owner decisions, taken as recommended"; implementation entry "Shared exercise edits need a listed library editor", MCP-1, BE-022).
- [x] If behavior changes, specify its failing regression in `supabase/functions/mcp-server/tools/manage_exercises.test.ts` and update this task to an approved implementation boundary. The regressions are in `tools/library_editors.test.ts` (RED witnessed without the gate); `update_exercise` refuses shared rows unless the caller is in `LIBRARY_EDITORS`, which names nobody by default.

<a id="be-023"></a>

### BE-023: Whitespace and write-field bounds remain incomplete

Status: `completed_code`. Sources: `G08-F08, A-89, MCP-16`.

Files:

- Modify: `supabase/functions/mcp-server/tools/coach_observations.ts`.
- Modify: `supabase/functions/mcp-server/tools/manage_exercises.ts`.
- Modify: `supabase/functions/mcp-server/tools/set_goal.ts`.
- Modify: `supabase/functions/mcp-server/tools/training_plan.ts`.
- Extend test: `supabase/functions/mcp-server/tools/coach_observations.test.ts`.

Evidence: supabase/functions/mcp-server/tools/manage_exercises.ts:103 name uses min(1) without trimmed-printable/max schema. supabase/functions/mcp-server/tools/training_plan.ts:35 phase names retain min-before-trim. supabase/functions/mcp-server/tools/set_goal.ts:28 positive value has no finite storage ceiling. supabase/functions/mcp-server/tools/coach_observations.ts:111 evidence JSON/check-back input lacks full bound/date validation.

Acceptance assertions:

- Whitespace/oversize/impossible date inputs return precise ToolError before DB; legitimate multilingual names and finite values accepted..

Implementation boundary: Validate trimmed single-line multilingual names, actual calendar dates, finite DB-compatible numbers and evidence byte count in each named tool schema before mutation. Reuse existing authored-load admission. Limits must reflect existing DB constraints; new arbitrary limits need product contract and explicit tests.

- [x] Add regression `BE-023: Whitespace and write-field bounds remain incomplete` to `supabase/functions/mcp-server/tools/coach_observations.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net coach_observations.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net coach_observations.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Root replayed new tests against archived52545e8 tool source with the new helper available only for direct test imports:42passed5failed (exercise/phase names, goal range/precision, observation blank text/date). Current exact Deno47/47 across four tools, four-tool deno check passed; combined with program bounds/long reads52/52. Existing goal/training calendar guards already passed and were preserved. Pending: Hosted invalid-input responses and disposable valid multilingual/goal writes remain pending. No live tool mutation or migration was performed. A tighter evidence storage quota would require a separate product policy.

<a id="be-024"></a>

### BE-024: Plan read pagination fixed; nested write size unbounded

Status: `completed_code`. Sources: `G08-F09, A-173`.

Files:

- Modify: `supabase/functions/mcp-server/tools/get_program.ts`.
- Modify: `supabase/functions/mcp-server/tools/upsert_program.ts`.
- Create test: `supabase/functions/mcp-server/tools/upsert_program.test.ts`; preserve `get_program.test.ts` long reads.

Evidence: supabase/functions/mcp-server/tools/upsert_program.ts:60 prescriptions array min(1) no max, workouts at 84 same. supabase/functions/mcp-server/tools/get_program.ts:204 prescription reads now chunked and paged.

Acceptance assertions:

- Oversized nested program is rejected before any row written; normal long supported program remains fully readable..

Implementation boundary: Set and document supported maximum days, entries/day and total prescription rows before schema tests. Validate the full nested payload before any DB call; request-byte limit is separate. Reject oversize with specific ToolError; long allowed programs still page fully.

- [x] Add regression `BE-024: Plan read pagination fixed; nested write size unbounded` to `supabase/functions/mcp-server/tools/upsert_program.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net upsert_program.test.ts get_program.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net get_program.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Root isolated52545e8 callback harness RED0pass3fail: old schema admitted each over-limit payload to DB. GREEN exact Deno upsert_program+get_program5/5, combined six suites52/52, tool deno check passed; exact-max payload accepted and existing130-day1040-prescription read remained complete. Pending: Hosted schema rejection and an authorized maximum-size rehearsal remain pending. No live program was written; this is not a limit on stored program size or a fix for concurrent program creation.

<a id="be-025"></a>

### BE-025: Activation and repeat annotations remain understated

Status: `completed_code`. Sources: `G08-F10, A-174`.

Files:

- Modify: `supabase/functions/mcp-server/tools/confirm_program.ts`.
- Modify: `supabase/functions/mcp-server/tools/repeat_planned_workout.ts`.
- Modify: `supabase/functions/mcp-server/tools/training_plan.ts`.
- Extend test: `supabase/functions/mcp-server/lib/protocol.test.ts`.

Evidence: supabase/functions/mcp-server/tools/confirm_program.ts:26 one-way activation destructiveHint false. supabase/functions/mcp-server/tools/repeat_planned_workout.ts:109 live dated addition destructiveHint false. supabase/functions/mcp-server/tools/training_plan.ts:442 replacement already destructiveHint true.

Acceptance assertions:

- Confirmation/live addition are described accurately to clients; harmless drafts/readers remain correctly hinted..

Implementation boundary: Correct each tool annotation according to existing effect: activation and confirmed live creation are consequential. Pin expected annotation inventory in protocol tests. An annotation never replaces approval gates or DB history locks.

- [x] Add regression `BE-025: Activation and repeat annotations remain understated` to `supabase/functions/mcp-server/lib/protocol.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `deno test --allow-env --config supabase/functions/mcp-server/deno.json supabase/functions/mcp-server/lib/protocol.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `deno test --allow-env --config supabase/functions/mcp-server/deno.json supabase/functions/mcp-server/lib/protocol.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual authenticated in-process tools/list regression failed16pass1fail for understated confirm_program metadata. GREEN32protocol/repeat/trainingplan tests passed. Independent review approved3annotationchanges and reran17protocoltests. Full42-tool annotation inventory remains pinned; harmless draft/read effects also asserted. No service/model request was made. Pending: Client-specific confirmation behavior and deployed tool discovery need service acceptance; hints do not create authorization or replace approval gates.

<a id="be-031"></a>

### BE-031: Trained-history lookup still has finite recent window

Status: `completed_code`. Sources: `MCP-7`.

Files:

- Modify: `supabase/functions/mcp-server/tools/resolve_exercises.ts`.
- Extend test: `supabase/functions/mcp-server/tools/resolve_exercises.test.ts`.

Evidence: supabase/functions/mcp-server/tools/resolve_exercises.ts:350 trained-map read capped at 1500; search_exercises recent-set query capped at 400.

Acceptance assertions:

- Older actually trained movement never falsely stated as untrained; window/truncation disclosed..

Implementation boundary: Use exercise-level aggregate or label trained state as recent-window evidence.

- [x] Add regression `BE-031: Trained-history lookup still has finite recent window` to `supabase/functions/mcp-server/tools/resolve_exercises.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net resolve_exercises.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net resolve_exercises.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author cap regressions and trained-top/unknown-runner RED reproduced misleading evidence and clear match. GREEN19resolver/searchtests, combined32retrievaltests, Deno check/fmt passed. Root independent source review and32test rerun approved final ambiguity guard;573selected columns exist. Pending: Hosted MCP service acceptance remains pending. Recent scans are bounded and may return unknown; no all-time training assertion is made from an incomplete sample.

<a id="be-032"></a>

### BE-032: Last-time bounded probing can falsely fall back

Status: `completed_code`. Sources: `MCP-8, FOLLOWUP-LASTTIME-CAP`.

Files:

- Reference: `docs/superpowers/archive/plans/2026-10-01-audit-remediation.md`.
- Modify: `supabase/functions/mcp-server/lib/lastTime.ts`.
- Test: `supabase/functions/mcp-server/lib/lastTime.test.ts`.

Evidence: supabase/functions/mcp-server/lib/lastTime.ts:121 max 10 empty-session probes and per-chunk SET_CAP at 147 can exclude a session. docs/superpowers/archive/plans/2026-10-01-audit-remediation.md:207 integration review leaves this residual. Supabase MCP lastTime.ts SET_CAP per chunk; sets_truncated reported; integration follow-up distinct from PWA getLastActuals.

Acceptance assertions:

- Capped chunk cannot label a trained session empty or claim older session as true last; limits carry explicit unknown..
- Newest session absent due cap is unknown, not empty; do not silently stage older value.

Implementation boundary: Use deterministic paged per-session existence/readback so a capped chunk or ten empty starts yields explicit unknown or continuation, never a falsely older last session. Preserve bounded response and sets_truncated signal until callers migrated.

- [x] Add regression `BE-032: Last-time bounded probing can falsely fall back` to `supabase/functions/mcp-server/lib/lastTime.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net lastTime.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/lib && deno test --allow-env --allow-net lastTime.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author regressions cover bounded empty-session probes, over-cap details, trained days hidden behind recent clones, and capped no-match disclosure. Author and root independent32Deno retrievaltests pass; Deno check/fmt pass and573selected columns exist. Root reviewed owner scoping, cap-plus-one boundaries and refusal before insert. Pending: Hosted PostgREST/MCP acceptance remains pending. The session, set and300-day scans are bounded and are not frozen snapshots during concurrent edits; uncertain days remain explicit.

<a id="be-035"></a>

### BE-035: Similar-day candidates still cap and rank untrained clones first

Status: `completed_code`. Sources: `MCP-14`.

Files:

- Modify: `supabase/functions/mcp-server/tools/find_similar_days.ts`.
- Extend test: `supabase/functions/mcp-server/tools/find_similar_days.test.ts`.

Evidence: supabase/functions/mcp-server/tools/find_similar_days.ts:100 newest scheduled-day query capped at 300; final similarity/date order does not prioritize trained original.

Acceptance assertions:

- Six recent clones cannot hide trained original without an explicit result-limit explanation; days_considered communicates cap..

Implementation boundary: Rank by evidence/trained usefulness and disclose considered-window cap, or page bounded query.

- [x] Add regression `BE-035: Similar-day candidates still cap and rank untrained clones first` to `supabase/functions/mcp-server/tools/find_similar_days.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net find_similar_days.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net find_similar_days.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author regressions cover bounded empty-session probes, over-cap details, trained days hidden behind recent clones, and capped no-match disclosure. Author and root independent32Deno retrievaltests pass; Deno check/fmt pass and573selected columns exist. Root reviewed owner scoping, cap-plus-one boundaries and refusal before insert. Pending: Hosted PostgREST/MCP acceptance remains pending. The session, set and300-day scans are bounded and are not frozen snapshots during concurrent edits; uncertain days remain explicit.

<a id="be-037"></a>

### BE-037: MCP timezone cache lifetime staleness

Status: `completed_code` (2026-12-09, ST-37). Sources: `MCP-18`.

Files:

- Modify: `supabase/functions/mcp-server/lib/dates.ts`.
- Extend test: `supabase/functions/mcp-server/lib/dates.test.ts`.

Evidence: supabase/functions/mcp-server/lib/dates.ts:80 Map keyed by user with no TTL; config refresh on isolate cold start only.

Acceptance assertions:

- Same-user timezone change seen within specified bound; identities remain isolated..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: If timezone edits become product flow, add TTL/invalidation and multi-user regression; retain documented present behavior.

- [x] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior: [`2026-12-09-mcp-tz-cache-and-feedback-idempotency.md`](../archive/plans/2026-12-09-mcp-tz-cache-and-feedback-idempotency.md), Part 1.
- [x] Verify the cited roadmap/activation gate before scheduling product implementation. The owner gave the go on 2026-12-09 (ST-37).
- [x] Interfaces and failing regressions: `appTz(db)` caches per request, keyed by the `Db` handle, with each entry checked against its owner. The bound is the next request. Seven `BE-037:` tests in `dates.test.ts`.

Implementation receipt: RED against the old module-scope map: 11 passed, 2 failed (a changed zone not seen by the next request, and concurrent reads not shared). GREEN: mcp-server `deno check index.ts` and `deno test --allow-env --allow-net` 561 passed, 0 failed; coach 126 passed. Three `evidence_policy.test.ts` assertions that listed every RPC call had passed on main only because an earlier test had cached the zone at module scope. Run alone on origin/main, one of them failed. They now assert the catalogue calls. Pending: hosted acceptance (change a test user's `user_config.tz` and see the next call follow it without a redeploy).

<a id="be-038"></a>

### BE-038: Volume history silently caps at 1000 rows

Status: `completed_code`. Sources: `G09-F02, A-85, A-172`.

Files:

- Modify: `supabase/functions/mcp-server/tools/get_volume.ts`.
- Extend test: `supabase/functions/mcp-server/tools/get_volume.test.ts`.

Evidence: supabase/functions/mcp-server/tools/get_volume.ts:113 limit(1000), metadata count has no truncation/page flag.

Acceptance assertions:

- >1000 exercise-week rows neither vanish silently nor imply full window completion..

Implementation boundary: Page requested bounded volume window deterministically or return explicit incomplete/continuation result. Do not compute derived volume in application code. Test more than 1000 exercise-week rows and equal ordering keys.

- [x] Add regression `BE-038: Volume history silently caps at 1000 rows` to `supabase/functions/mcp-server/tools/get_volume.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net get_volume.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net get_volume.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED8passed3failed reproduced1305requestedrows clippedto1000, missing exact-page followup and misleading successful partial on latererror. GREEN11Deno tests passed, including stable equal-week ties, foreign-owner exclusion, exact1000pageemptyfollowup, per-page filters and laterpageerror. Independent review approved and reran11tests. Pending: Deployed PostgREST/service acceptance remains pending. Offset pagination is not a frozen snapshot during concurrent edits; no derived metrics were calculated in app code and no production volume was queried.

<a id="be-039"></a>

### BE-039: Standing-memory growth/read response unbounded

Status: `completed_code`. Sources: `G09-F03, A-33, A-80`.

Files:

- Modify: `pwa/src/lib/coachContext.ts`.
- Modify: `supabase/functions/mcp-server/tools/memory.ts`.
- Extend test: `pwa/src/lib/coachContext.test.ts`.

Evidence: supabase/functions/mcp-server/tools/memory.ts:48 get_memory has no explicit row/page bound. pwa/src/lib/coachContext.ts:302 standing facts read/injection has no response budget.

Acceptance assertions:

- Large memory returns explicit page/limit and relevant critical facts remain visible; coach context states omitted/unknown coverage..

Implementation boundary: Define bounded complete-memory navigation and model-context selection without silently dropping injuries/constraints.

- [x] Add regression `BE-039: Standing-memory growth/read response unbounded` to `pwa/src/lib/coachContext.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/coachContext.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/coachContext.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author witnessed missing page schema and unbounded context RED regressions. Independent review reproduced anonymous-empty context failure (20 pass/1 fail) and repaired it; arbitrary-offset empty pages cannot claim full coverage. Root final Deno memory suite 9/9, PWA coachContext 21/21, MCP index typecheck passed. Whole PWA typecheck passed before concurrent cleanup test edits. Independent Luna review approved BE023/024/039. Logs /private/tmp/strength-memory-final.log, /private/tmp/strength-memory-pwa-final.log, /private/tmp/strength-memory-type.log. Pending: Hosted PostgREST paging and actual coach/model adherence remain pending. Offset pages are live, not a frozen snapshot. Persistent memory retention or quota requires its own policy and is not silently imposed.

<a id="be-040"></a>

### BE-040: Feedback text size unbounded

Status: `completed_code`. Sources: `G09-F04, A-87`.

Files:

- Modify: `supabase/functions/mcp-server/tools/feedback.ts`.
- Create test: `supabase/functions/mcp-server/tools/feedback.test.ts`.

Evidence: supabase/functions/mcp-server/tools/feedback.ts:66 detail/context strings have no max and list_feedback reads full fields.

Acceptance assertions:

- Oversize detail/context rejected before storage; bounded existing feedback list safe to consume..

Implementation boundary: Add compatible API/DB text bounds and reject oversize content with actionable message.

- [x] Add regression `BE-040: Feedback text size unbounded` to `supabase/functions/mcp-server/tools/feedback.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net feedback.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net feedback.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Task32 author and independent review approved. RED MCP 2 passed/3 failed; GREEN MCP 6/6. Exact Node22 focused PWA 160/160 and typecheck passed. Independent PWA 21/21, local DB replay passed, selected columns 573 passed. Read-only live aggregate: 54 rows, zero beyond new limits. API/PWA count UTF-16 code units, DB char_length counts codepoints, so clients are stricter for astral characters. Pending: Recheck existing device outboxes for oversized historical reports before applying migration; export/edit recovery may be needed. Recheck live data at release, deploy schema before functions/app, and verify connected submissions and phone UI. No live migration or submission performed.

<a id="be-041"></a>

### BE-041: MCP feedback provenance hardcoded Claude

Status: `completed_code`. Sources: `G09-F05`.

Files:

- Reference: `docs/roadmaps/2026-09-19-consolidated-roadmap.md`.
- Modify: `supabase/functions/mcp-server/tools/feedback.ts`.
- Create test: `supabase/functions/mcp-server/tools/feedback.test.ts`.

Evidence: supabase/functions/mcp-server/tools/feedback.ts:91 source is always claude for OAuth ChatGPT and permanent MCP clients too. docs/roadmaps/2026-09-19-consolidated-roadmap.md:468 says retain old Claude rows but new MCP provenance should be accurate.

Acceptance assertions:

- ChatGPT/MCP submission cannot falsely claim Claude source; existing provenance remains historical..

Implementation boundary: Stamp new feedback from authenticated client provenance using stable vocabulary; do not rewrite existing unknown rows.

- [x] Add regression `BE-041: MCP feedback provenance hardcoded Claude` to `supabase/functions/mcp-server/tools/feedback.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net feedback.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net feedback.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Task32 author and independent review approved. RED MCP 2 passed/3 failed; GREEN MCP 6/6. Exact Node22 focused PWA 160/160 and typecheck passed. Independent PWA 21/21, local DB replay passed, selected columns 573 passed. Read-only live aggregate: 54 rows, zero beyond new limits. API/PWA count UTF-16 code units, DB char_length counts codepoints, so clients are stricter for astral characters. Pending: Recheck existing device outboxes for oversized historical reports before applying migration; export/edit recovery may be needed. Recheck live data at release, deploy schema before functions/app, and verify connected submissions and phone UI. No live migration or submission performed.

<a id="be-042"></a>

### BE-042: Observation resolution links and terminal state unguarded

Status: `completed_code`. Sources: `G09-F06, A-119`.

Files:

- Modify: `supabase/functions/mcp-server/tools/coach_observations.ts`.
- Extend test: `supabase/functions/mcp-server/tools/coach_observations.test.ts`.

Evidence: supabase/functions/mcp-server/tools/coach_observations.ts:194 only shape validation; update scoped by id/owner but no status=open predicate or replacement owner/self/cycle validation.

Acceptance assertions:

- Unknown/foreign/self/cyclic replacement refused; already closed observation cannot be rewritten; normal resolve retains original text..

Implementation boundary: Validate replacement observation is same owner, not self, and cannot form cycle. Resolve only an open row in one guarded transaction; repeated identical resolution is idempotent, different closed-state mutation refused. Preserve original observation/evidence.

- [x] Add regression `BE-042: Observation resolution links and terminal state unguarded` to `supabase/functions/mcp-server/tools/coach_observations.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net coach_observations.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/mcp-server/tools && deno test --allow-env --allow-net coach_observations.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Task42 author and root independent review approved. Deno RED12pass2fail→GREEN15/15 plus check; root reran15/15/check. Exact Node22 full local DB replay passed, owner/link/terminal/replay/evidence/privilege checks passed. Selected columns569 passed. Read-only live aggregate0 rows and0 self/foreign/cycle/inconsistent-open counts. Pending: Apply additive migration before MCP function at authorized release. Recheck live aggregate and prove simultaneous inverse supersession requests against independent PostgreSQL transactions. Current PGlite connection serializes tests; caller Promise.all is not concurrent database proof. No liveDDL/write/deploy.

<a id="be-043"></a>

### BE-043: Feedback retry lacks client idempotency

Status: `completed_code` (2026-12-09, ST-38). Sources: `G09-O01`.

Files:

- Modify: `supabase/functions/mcp-server/tools/feedback.ts`.
- Create test: `supabase/functions/mcp-server/tools/feedback.test.ts`.
- Create migration: `supabase/migrations/20261209200000_feedback_operation_id.sql`.

Evidence: supabase/functions/mcp-server/tools/feedback.ts:82 server-generated insert with no request UUID/dedup receipt.

Acceptance assertions:

- Identical request UUID replay returns same feedback ID; separate intentional reports survive..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: When retries are supported, add explicit request UUID scoped per owner; no fuzzy title suppression.

- [x] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior: [`2026-12-09-mcp-tz-cache-and-feedback-idempotency.md`](../archive/plans/2026-12-09-mcp-tz-cache-and-feedback-idempotency.md), Part 2.
- [x] Verify the cited roadmap/activation gate before scheduling product implementation. The owner gave the go on 2026-12-09 (ST-38).
- [x] Interfaces and failing regressions: `submit_feedback` takes an optional `operation_id` (UUID), backed by `feedback.operation_id` and `unique (user_id, operation_id)`. The insert runs first. A conflict on that constraint replays the owner's own row when the content matches, and is refused when it does not. Ten `BE-043:` tests in `feedback.test.ts`, plus a validate-db constraint check.

Implementation receipt: RED: 9 of the new tests failed against the old insert. GREEN: mcp-server 561 passed, 0 failed. validate-db (Node 22): 684 ok, all checks passed, including "feedback operation_id is unique per owner, NULLs never collide". check-selects: 1247 columns. sync-pull: 28 passed. `feedback` stays in `sync.never_sync`, so there is no `sync.stream_changed`. Pending: the migration on the hosted database, and a live replay with one `operation_id`.

<a id="be-044"></a>

### BE-044: Coach retention and privacy-mode history

Status: `decision`. Sources: `G10-F01, A-154, EDGE-7`.

Files:

- Modify: `supabase/functions/coach/index.ts`.
- Reference: `supabase/migrations/20260831050000_coach_observability.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/functions/coach/index.ts:591 logContent off nulls prompt/response. supabase/functions/coach/index.ts:1012 prior history only rows with prompt/response; client assistant history ignored. supabase/migrations/20260831050000_coach_observability.sql:1 conversation content persists with no retention job.

Acceptance assertions:

- Chosen retention enforced and disclosed; privacy switch cannot unexpectedly remove intended conversation context..

Decision boundary: Choose content retention/erasure and privacy-mode continuity contract, then implement bounded persisted conversation if needed.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `scripts/validate-db.mjs` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-046"></a>

### BE-046: Stop makes partial answer no longer recoverable in UI

Status: `completed_code`. Sources: `G10-F03, A-175`.

Files:

- Modify: `pwa/src/components/CoachSheet.tsx`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/components/CoachSheet.tsx:337 stop aborts client and sets streaming false; reopen recovery requires streaming true at 146, server continues.

Acceptance assertions:

- Stop then reopen can fetch completed same turn without issuing paid duplicate; user can intentionally discard it..

Implementation boundary: Persist stopped/interrupted recovery state with original turnId and a Fetch completed answer action. User stop cancels presentation, not server receipt. Recovery cannot issue a new paid turn; coordinate request ownership and EOF task.

- [x] Add regression `BE-046: Stop makes partial answer no longer recoverable in UI` to `pwa/src/lib/outbox.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed. Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

<a id="be-047"></a>

### BE-047: Clean stream EOF leaves coach busy

Status: `completed_code`. Sources: `G10-F04, A-168`.

Files:

- Modify: `pwa/src/components/CoachSheet.tsx`.
- Modify: `pwa/src/lib/coach.ts`.
- Extend test: `pwa/src/lib/coach.test.ts`.

Evidence: pwa/src/lib/coach.ts:169 EOF exits loop without terminal done/error callback. pwa/src/components/CoachSheet.tsx:282 only done/error callbacks release busy.

Acceptance assertions:

- EOF with text but no done stops spinner and permits recovery; successful done remains once-only..

Implementation boundary: Track terminal SSE done/error receipt separately from socket EOF. EOF without terminal event transitions same turn to interrupted/recoverable, releases busy once and offers recovery. Preserve partial text and do not falsely mark server done.

- [x] Add regression `BE-047: Clean stream EOF leaves coach busy` to `pwa/src/lib/coach.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/coach.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/coach.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed. Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

<a id="be-049"></a>

### BE-049: Check-in extraction quota has no atomic reservation

Status: `completed_code`. Sources: `G10-F06, A-07, EDGE-9, A-18`.

Files:

- Create: `supabase/migrations/20261004090000_atomic_extraction_budget.sql`.
- Modify: `supabase/functions/coach/index.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/index.ts:310 monthlySpentTokens raw rows unpaged. supabase/functions/coach/index.ts:690 independent check then model call; no atomic extraction spend reservation.

Acceptance assertions:

- >1000 usage rows counted fully; concurrent batches cannot collectively exceed allowed reserve; failed reservations never spend..

Implementation boundary: Move extraction quota sum/reservation to owner-scoped SQL aggregate plus per-user row lock. Count beyond response cap. Reserve before batch, finalize/refund using exact operation identity; test synchronized workers and failure before provider request.

- [x] Add regression `BE-049: Check-in extraction quota has no atomic reservation` to `supabase/functions/coach/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval. Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

<a id="be-050"></a>

### BE-050: Extraction claim timestamp strands worker-death sources

Status: `completed_code`. Sources: `G10-F07, A-17`.

Files:

- Create: `supabase/migrations/20261004091000_extraction_source_leases.sql`.
- Modify: `supabase/functions/coach/index.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/index.ts:743 memory_extracted_at stamped before model call; failure catch releases but worker termination cannot. supabase/functions/coach/index.ts:806 set notes and 876 session notes share shape.

Acceptance assertions:

- Killed worker's unprocessed source becomes eligible again after lease; successful extracted source not repeatedly inserted..

Implementation boundary: Separate claimed_until/claim owner from processed timestamp. Recover expired leases; mark processed only after complete durable extraction. Persist fact idempotency per source/operation. Crash probe before and after fact insert must retry without duplicate standing fact.

- [x] Add regression `BE-050: Extraction claim timestamp strands worker-death sources` to `supabase/functions/coach/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval. Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

<a id="be-051"></a>

### BE-051: Mint failure and prior-read error are still unhandled state boundaries

Status: `completed_code`. Sources: `EDGE-10`.

Files:

- Modify: `supabase/functions/coach/index.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/index.ts:1006 destructures prior data only, discards error. supabase/functions/coach/index.ts:1063 mint failure returns after successful reservation without finalizing/releasing it.

Acceptance assertions:

- Token mint failure leaves retryable same turn with truthful quota; history failure cannot silently answer as empty context..

Implementation boundary: Treat prior-turn read error as unknown instead of empty history. On token mint failure finalize/refund reserved turn according to actual provider spend, retain same recoverable turn ID and emit truthful failure. Define expiration for abandoned pre-generation reservations and test it.

- [x] Add regression `BE-051: Mint failure and prior-read error are still unhandled state boundaries` to `supabase/functions/coach/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author route RED reproduced history error continuing and mint failure with no release. Coach Deno suite52/52 and index typecheck passed. Root full localDB replay passed including three new lifecycle/privilege regressions: service-only invoker, exact release/retry versus foreign IDs, and owner-scoped expiration preserving generating/settled/foreign rows. Select checker572columns passed. Independent Luna review approved and reran5route tests+DB replay. Logs /private/tmp/strength-coach-recovery-deno.log, /private/tmp/strength-coach-recovery-db.log, /private/tmp/strength-coach-recovery-type.log, /private/tmp/strength-coach-recovery-selects.log. Pending: Hosted migration and disposable route/concurrent Postgres acceptance remain pending. SQL validator is sequential. A worker dying after the generating marker remains charged as unknown, and extraction quota/lease issues BE049/050 remain separately open; no paid provider call or deployment occurred.

<a id="be-052"></a>

### BE-052: Standing-memory failure represented as no facts

Status: `completed_code`. Sources: `G10-F08, A-81`.

Files:

- Modify: `pwa/src/lib/coachContext.ts`.
- Extend test: `pwa/src/lib/coachContext.test.ts`.

Evidence: pwa/src/lib/coachContext.ts:302 ignores returned PostgREST error, catch returns [].

Acceptance assertions:

- Failed memory read never asserts absence of known constraints; bounded retry/cache provenance explicit..

Implementation boundary: Return known/unknown cached-provenance state from standing-memory read and say constraints could not be loaded in model context. Never send an empty-facts assertion on failure. Define whether existing coach contract refuses constraint-sensitive advice or proceeds with explicit unknown before test.

- [x] Add regression `BE-052: Standing-memory failure represented as no facts` to `pwa/src/lib/coachContext.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/coachContext.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/coachContext.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: REDcontext15pass2fail→GREEN17/17; allthreecontext suites35/35 and charts3/3 combined38/38. Independent review approved and reran affected PWA41/41. Isolatedtypecheck/buildpassed. Successful empty reads and knownfacts remain distinct; no cachedfacts substituted. Pending: Paid/live coach response acceptance remains pending, including model adherence to the retry/constraint clarification instruction. No paid request or connected write performed.

<a id="be-054"></a>

### BE-054: Coach status/error accessibility semantics absent

Status: `completed_code`. Sources: `G10-F10, A-124`.

Files:

- Modify: `pwa/src/components/CoachSheet.tsx`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/components/CoachSheet.tsx:426 message divs; status at 471 lacks role=status/aria-live.

Acceptance assertions:

- Assistive-tech user hears thinking/tool wait/completion/error transitions once with sensible focus..

Implementation boundary: Add one concise live region for thinking/tool wait/completion/error transitions. Do not announce every token; keep readable transcript semantics and focus. Add DOM accessibility tests plus real VoiceOver acceptance.

- [x] Add regression `BE-054: Coach status/error accessibility semantics absent` to `pwa/src/lib/outbox.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed. Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

<a id="be-055"></a>

### BE-055: Coach positive tool allowlist

Status: `completed_code`. Sources: `G10-O01`.

Files:

- Modify: `supabase/functions/coach/index.ts`, `supabase/functions/coach/lib/disabledTools.ts`.
- Extend test: `supabase/functions/coach/index.test.ts`, `supabase/functions/mcp-server/lib/coachSurface.test.ts`.

Evidence: supabase/functions/coach/index.ts:1181 configs disables named tools while new tools are exposed by default.

Acceptance assertions:

- New registered MCP tool is disabled for coach until reviewed/added..

Implementation boundary: ST-39, spec `docs/superpowers/archive/plans/2026-12-09-coach-allowlist-and-grant.md` (branch `fix/coach-allowlist-anon-grant`). The connector toolset is off by default; the 59 reviewed tools are on, each with its reason; the 8 disabled tools are named off. The coach's surface is unchanged.

- [x] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [x] Verify the cited roadmap/activation gate before scheduling product implementation. Owner go, 2026-12-09 (ST-39).
- [x] Add the unlisted-tool regression to `coachSurface.test.ts` and the provider-request assertion to `index.test.ts`; witness RED against the deny-list shape (`default_config` undefined).
- [x] Implement `COACH_ALLOWED_TOOLS` and `coachToolset()`; prove the allowlist equals the deny-list surface (67 registered, 59 offered under both requests).
- [x] Run coach and mcp-server `deno check` and `deno test`; update the register and decisions.md.
- [ ] Observe a turn on the deployed coach and record that it sees the same tools (live acceptance).

Implementation receipt: RED witnessed: the new request test failed against the deny-list toolset (`default_config` undefined). GREEN: coach 126 passed, mcp-server 553 passed. An unlisted probe tool resolves on under origin/main's request and off under the new one. Pending: deployed-coach acceptance.

<a id="be-056"></a>

### BE-056: Eval transcript user ID interpolated into SQL

Status: `completed_code`. Sources: `G10-O02`.

Files:

- Modify: `scripts/coach-eval/fetch-turns.mjs`.
- Create test: `scripts/coach-eval/fetch-turns.test.mjs`.

Evidence: scripts/coach-eval/fetch-turns.mjs:24 --user string interpolated into SQL query without UUID validation.

Acceptance assertions:

- Malformed user string refused before Supabase CLI/query execution, valid scoped UUID query unchanged..

Implementation boundary: Validate argv user ID as UUID before SQL string construction or CLI spawn; reject controls/quotes and non-UUIDs. Preserve explicit transcript consent. Test malformed ID cannot invoke process runner.

- [x] Add regression `BE-056: Eval transcript user ID interpolated into SQL` to `scripts/coach-eval/fetch-turns.test.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node --test scripts/coach-eval/fetch-turns.test.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node --test scripts/coach-eval/fetch-turns.test.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED quote injection reached the fake CLI and exited successfully; GREEN2 subprocess tests reject quote/non-UUID/control input before runner invocation and preserve the valid UUID-scoped query. Independent combined env/deploy/tooling19 tests pass. Only synthetic empty transcripts were written and cleaned up; no real transcript or service query was performed. Pending: Authorized real transcript-export operator acceptance remains pending; transcript access still requires explicit person consent.

<a id="be-058"></a>

### BE-058: Stored conversation has no token budget

Status: `completed_code`. Sources: `EDGE-11`.

Files:

- Modify: `supabase/functions/coach/index.ts`.
- Modify: `supabase/functions/coach/lib/thread.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/index.ts:1015 replays last 20 pairs with unbounded stored response size. supabase/functions/coach/lib/thread.ts:42 no cumulative token/character budget.

Acceptance assertions:

- Large history cannot permanently block new turns; trimmed history described and last prompt retained..

Investigation boundary: Reproduce worst supported history with mocked request and define bounded recent context policy.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `supabase/functions/coach/index.test.ts` and an explicit implementation boundary to this task before patching. Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Synthetic stored history reproduced 720060 prior bytes before the fix. Coach thread regressions prove whole-pair newest-suffix selection, multibyte counting and unchanged current turn. PWA SSE and CoachSheet tests pass 40/40, full coach tests 55/55, deno check and forced PWA typecheck pass. Notice is validated, delivered once, persisted per answer, and stale turn callbacks are ignored. Byte budget does not promise a model token cap. Pending: Hosted coach rollout and real-device conversation acceptance remain pending; existing current-turn/attachment constraints are unchanged.

<a id="be-059"></a>

### BE-059: Coach disabled-tool header still stale

Status: `completed_code`. Sources: `EDGE-15`.

Files:

- Reference: `AGENTS.md`.
- Modify: `supabase/functions/coach/index.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/index.ts:33 header says minus five tools; configs at 1181 disable six. AGENTS.md:852 accurately lists six now.

Acceptance assertions:

- Header, docs and connector inventory agree on disabled surface..

Implementation boundary: Correct remaining header and derive/pin inventory count in test if useful.

- [x] Inspect the current source contracts and identify the specific documentation contradictions. No implementation-mirroring test was added for copy changes.
- [x] Record the source mismatch and current tool/workflow/auth inventory before editing.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Re-check corrected claims against source and run the applicable existing protocol, OAuth, environment and deployment checks cited below.
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Two independent document review passes approved after code-only template and historical-advisor wording corrections. Actual in-process MCP tools/list returned42 tools; architecture inventory matches including update_memory. Protocol/OAuth24tests passed; deployment/env/tool checks19passed. Workflow, Login, owner-local timezone cache, session replay RPC and six disabled tool entries inspected directly. Pending: Dashboard auth/advisor and Actions secret configuration require current service readback before release. BE-037 timezone cache lifetime remains deferred; docs describe its existing behavior, not a code fix. No configuration or deployment was changed.

<a id="be-061"></a>

### BE-061: Push subscription fanout remains unbounded

Status: `completed_code`. Sources: `G11-F01, A-156`.

Files:

- Modify: `supabase/functions/push-alerts/index.ts`.
- Create test: `supabase/functions/push-alerts/index.test.ts`.

Evidence: supabase/functions/push-alerts/index.ts:270 upserts unlimited endpoints per user. supabase/functions/push-alerts/index.ts:465 Promise.all over every active subscription.

Acceptance assertions:

- Many registrations cannot create unbounded outbound work; supported device count receives alert; limit errors visible..

Implementation boundary: Choose supported active device count and route rate budget as an explicit contract before tests. Enforce owner-scoped active subscription bound and bounded send concurrency; reject additional registration visibly without revoking valid devices.

- [x] Add regression `BE-061: Push subscription fanout remains unbounded` to `supabase/functions/push-alerts/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion. Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

<a id="be-062"></a>

### BE-062: Rest alert failure has no retry

Status: `completed_code`. Sources: `G11-F02, A-70`.

Files:

- Modify: `supabase/functions/push-alerts/index.ts`.
- Create test: `supabase/functions/push-alerts/index.test.ts`.

Evidence: supabase/functions/push-alerts/index.ts:532 sweep excludes rest; deliver stamps failure without retry scheduling.

Acceptance assertions:

- Transient 429/5xx retries within useful rest window without late duplicate; permanent/stale failures stop clearly..

Implementation boundary: Retry transient 429/5xx only within the same rest alert's useful deadline/lease. Preserve alert identity and once-per-rest acknowledgment. Permanent failures stop; expired alerts never deliver late. Pin backoff/window contract before tests.

- [x] Add regression `BE-062: Rest alert failure has no retry` to `supabase/functions/push-alerts/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion. Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

<a id="be-064"></a>

### BE-064: Scheduled sweep delivery and monitoring remain unproven

Status: `needs_reproduction`. Sources: `A-137, A-138, A-121`.

Files:

- Reference: `docs/deploy.md`.
- Reference: `supabase/migrations/20260907060000_alert_sweep_cron.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260907060000_alert_sweep_cron.sql:1 guarded cron/net install, missing Vault config can no-op. docs/deploy.md:500 operational sweep proof requires secrets, Vault, cron and response readback.

Acceptance assertions:

- Scheduled sweep actually executes with authenticated success and operator receives failure signal; no secret values exposed..

Investigation boundary: Inspect job command and required configuration names read-only; obtain an authorized disposable scheduled-delivery receipt and define repeated-failure monitoring. Do not recreate existing cron blindly.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="be-065"></a>

### BE-065: Sweep isolates throwing row but concurrent sends still race

Status: `completed_code`. Sources: `EDGE-12, G11-F03, A-20`.

Files:

- Create: `supabase/migrations/20261004110000_push_alert_delivery_claims.sql`.
- Modify: `supabase/functions/push-alerts/index.ts`.
- Modify: `supabase/functions/push-alerts/lib/sweep.ts`.
- Create test: `supabase/functions/push-alerts/index.test.ts`.

Evidence: supabase/functions/push-alerts/lib/sweep.ts:43 each due row catch isolates failures (fixed). supabase/functions/push-alerts/index.ts:527 selects due rows without claim/lease and sendStamp only after network send.

Acceptance assertions:

- One throwing row does not block later rows; synchronized sweeps cannot send same accepted alert twice; crash claim recovery specified..

Implementation boundary: Use atomic alert claim/lease before sending and conditional receipt finalize. Define crash-before-send and crash-after-send tradeoff explicitly; external delivery cannot be assumed exactly-once. Preserve per-row exception isolation. Synchronize two sweeps and kill claim holder.

- [x] Add regression `BE-065: Sweep isolates throwing row but concurrent sends still race` to `supabase/functions/push-alerts/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion. Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

<a id="be-066"></a>

### BE-066: Concurrent arm/schedule cancel each other

Status: `completed_code`. Sources: `EDGE-6, A-20, G11-F04, A-71`.

Files:

- Create: `supabase/migrations/20261004084500_atomic_push_alert_replacement_and_revocation_repair.sql`.
- Modify: `supabase/functions/push-alerts/index.ts`.
- Create test: `supabase/functions/push-alerts/index.test.ts`.

Evidence: supabase/functions/push-alerts/index.ts:395 new alert inserted then cancelOpenAlerts at 411 excluding only own ID; same sequence in schedule. supabase/functions/push-alerts/index.ts:395 insertion precedes cancellation; cancellation throws at 334 and no compensating new-row cancellation.

Acceptance assertions:

- Two synchronized replacements leave one selected live alert, never zero or duplicates; replacement policy deterministic..
- Failed replacement returns error while preserving old alert and leaving no accepted unseen new alert..

Implementation boundary: Replace open per-user/kind alert atomically under lock, chosen policy latest accepted request wins. Share implementation with BE-067, one transaction either cancels old and inserts new or preserves old on failure. Rest/prompt kinds remain separate.

- [x] Add regression `BE-066: Concurrent arm/schedule cancel each other` to `supabase/functions/push-alerts/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: 2026-10-04: author red regressions 0/4 against prior source; root Deno 21/21 push-alert tests passed, author Deno typecheck passed. Root full PostgreSQL-in-WASM migration replay passed including three service privilege, rollback/replay, and failed-revoke recovery assertions. Real concurrent hosted transactions and provider delivery remain pending. Pending: Apply additive migration and paired edge release in an authorized environment; validate concurrent arm/schedule and real 404/410 recovery. Existing PWA calls omit stable request_id, so HTTP replay identity is not claimed. Total database outage cannot guarantee durable revoke admission.

<a id="be-068"></a>

### BE-068: Expired subscription revoke errors ignored

Status: `completed_code`. Sources: `G11-F05, A-72`.

Files:

- Modify: `supabase/functions/push-alerts/index.ts`.
- Create test: `supabase/functions/push-alerts/index.test.ts`.

Evidence: supabase/functions/push-alerts/index.ts:481 404/410 revoke update return error ignored.

Acceptance assertions:

- Failed revoke observable and eventually retried; dead endpoint does not remain active silently..

Implementation boundary: Check expired subscription revoke result and record bounded retry repair. Avoid repeated sends to known invalid endpoint; failure is observable without leaking endpoint secrets.

- [x] Add regression `BE-068: Expired subscription revoke errors ignored` to `supabase/functions/push-alerts/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/push-alerts && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: 2026-10-04: author red regressions 0/4 against prior source; root Deno 21/21 push-alert tests passed, author Deno typecheck passed. Root full PostgreSQL-in-WASM migration replay passed including three service privilege, rollback/replay, and failed-revoke recovery assertions. Real concurrent hosted transactions and provider delivery remain pending. Pending: Apply additive migration and paired edge release in an authorized environment; validate concurrent arm/schedule and real 404/410 recovery. Existing PWA calls omit stable request_id, so HTTP replay identity is not claimed. Total database outage cannot guarantee durable revoke admission.

<a id="be-069"></a>

### BE-069: Push follows redirect after allowlist

Status: `completed_code`. Sources: `EDGE-13`.

Files:

- Modify: `supabase/functions/push-alerts/lib/push-to-endpoint.ts`.
- Extend test: `supabase/functions/push-alerts/lib/push-to-endpoint.test.ts`.

Evidence: supabase/functions/push-alerts/lib/push-to-endpoint.ts:36 fetch has timeout but no redirect:error/manual.

Acceptance assertions:

- 3xx cannot cause fetch to any unapproved destination; normal push service works..

Investigation boundary: Set fail-closed redirect policy and test allowlisted redirect fixture.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `supabase/functions/push-alerts/lib/push-to-endpoint.test.ts` and an explicit implementation boundary to this task before patching. Run `cd supabase/functions/push-alerts/lib && deno test --allow-env --allow-net push-to-endpoint.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion. Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

<a id="be-070"></a>

### BE-070: Lockscreen alert exercise privacy

Status: `decision`. Sources: `G11-F06, A-155`.

Files:

- Modify: `supabase/functions/push-alerts/index.ts`.
- Create test: `supabase/functions/push-alerts/index.test.ts`.

Evidence: supabase/functions/push-alerts/index.ts:payload label/body uses rest exercise label; no generic lockscreen setting found.

Acceptance assertions:

- Lockscreen notification content follows explicit privacy preference; timer identity/cancellation still work..

Decision boundary: Choose default generic versus named rest alert and user consent/copy.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `supabase/functions/push-alerts/index.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-074"></a>

### BE-074: Provider pagination still stops after first 200

Status: `deferred`. Sources: `G12-F01, A-75, EDGE-14`.

Files:

- Modify: `supabase/functions/endurance-sync/index.ts`.
- Modify: `supabase/functions/endurance-sync/providers.ts`.
- Create test: `supabase/functions/endurance-sync/index.test.ts`.

Evidence: supabase/functions/endurance-sync/index.ts:33 PAGE_LIMIT=200 and one fetch call per provider. supabase/functions/endurance-sync/providers.ts:48 one intervals page; Strava single page.

Acceptance assertions:

- 250+ activities across pages imported exactly once; later-page failure cannot claim complete window..

Activation gate: 5

Proposed work: Before Phase 5 enablement, implement provider-specific pagination/checkpoint persistence with explicit incomplete/error states.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-075"></a>

### BE-075: Successful malformed provider body becomes empty sync

Status: `deferred`. Sources: `G12-F05, A-76`.

Files:

- Modify: `supabase/functions/endurance-sync/providers.ts`.
- Create test: `supabase/functions/endurance-sync/providers.test.ts`.

Evidence: supabase/functions/endurance-sync/providers.ts:79 non-array becomes []; Strava follows same pattern.

Acceptance assertions:

- HTTP 200 object/error payload cannot advance success checkpoint or report zero-success silently..

Activation gate: 5

Proposed work: Reject malformed shape as provider failure and validate row rejection counts, before Phase 5.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-076"></a>

### BE-076: Provider reads no deadline and serial

Status: `completed_code` (2026-12-09, ST-43 to ST-46; [spec](../archive/plans/2026-12-09-endurance-sync-hardening.md)). Sources: `G12-F06, A-77`.

Files:

- Modify: `supabase/functions/endurance-sync/index.ts`.
- Modify: `supabase/functions/endurance-sync/providers.ts`.
- Create test: `supabase/functions/endurance-sync/index.test.ts`.

Evidence: supabase/functions/endurance-sync/providers.ts:65 fetch lacks timeout; second provider runs after first at supabase/functions/endurance-sync/index.ts:253.

Acceptance assertions:

- Hanging provider produces bounded retryable failure and does not prevent other provider result..

Activation gate: 5

Proposed work: Bound per-provider fetch and page work; isolate provider timeout and add appropriate concurrency.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-077"></a>

### BE-077: Endurance credential bookkeeping still swallows errors

Status: `completed_code` (2026-12-09, ST-43 to ST-46; [spec](../archive/plans/2026-12-09-endurance-sync-hardening.md)). Sources: `G12-F07, A-22, EDGE-14`.

Files:

- Modify: `supabase/functions/endurance-sync/index.ts`.
- Create test: `supabase/functions/endurance-sync/index.test.ts`.

Evidence: supabase/functions/endurance-sync/index.ts:168 success status update result ignored; failure update at 191 also ignored.

Acceptance assertions:

- Failed status write never presents fully successful sync; retained imports not duplicated on retry..

Activation gate: 5

Proposed work: Check bookkeeping write results and report partial data-versus-status outcome with repair retry.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-078"></a>

### BE-078: Endurance request size/malformed JSON/default routes

Status: `completed_code` (2026-12-09, ST-43 to ST-46; [spec](../archive/plans/2026-12-09-endurance-sync-hardening.md)). Sources: `G12-F08, G12-F11, A-142`.

Files:

- Modify: `supabase/functions/endurance-sync/index.ts`.
- Create test: `supabase/functions/endurance-sync/index.test.ts`.

Evidence: supabase/functions/endurance-sync/index.ts:207 every POST except suffix backfill becomes poll; req.json unbounded and malformed body catch ignored at 211.

Acceptance assertions:

- Unknown POST path returns 404; malformed/oversized backfill returns 400/413 before fetch; bodyless poll supported..

Activation gate: 5

Proposed work: Bound body reader, whitelist routes, validate optional JSON and explicit backfill dates before provider work.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-079"></a>

### BE-079: Endurance backfill window and request frequency unbounded

Status: `completed_code` (2026-12-09, ST-43 to ST-46; [spec](../archive/plans/2026-12-09-endurance-sync-hardening.md)). Sources: `G12-F09, A-157`.

Files:

- Modify: `supabase/functions/endurance-sync/index.ts`.
- Create test: `supabase/functions/endurance-sync/index.test.ts`.

Evidence: supabase/functions/endurance-sync/index.ts:225 arbitrary parsed past/future since accepted; no per-user lock/rate budget.

Acceptance assertions:

- Out-of-range since refused and synchronized repeats cannot exhaust provider quota; authorized bounded backfill works..

Activation gate: 5

Proposed work: Clamp historical/future window and reserve per-user sync budget with overlap dedup before Phase 5.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-080"></a>

### BE-080: Strava credential expiry lacks refresh flow

Status: `deferred`. Sources: `G12-F10, A-193`.

Files:

- Modify: `supabase/functions/endurance-sync/providers.ts`.
- Create test: `supabase/functions/endurance-sync/providers.test.ts`.

Evidence: supabase/functions/endurance-sync/providers.ts:fetchStrava uses stored access_token only; 401 classified nonretryable, no refresh_token exchange.

Acceptance assertions:

- Expired valid connection refreshes safely, permanent rejection asks reconnect, revocation stops access..

Activation gate: 5

Proposed work: Build consented credential lifecycle, refresh rotation and visible reconnect/revoke flow in Phase 5.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-081"></a>

### BE-081: Phase 5 connection, schedule, sync URL and failure visibility

Status: `deferred`. Sources: `G12-O01, G12-O02, G12-O03, A-139, A-140, A-141, A-78`.

Files:

- Modify: `.github/workflows/deploy.yml`.
- Reference: `docs/roadmaps/2026-09-19-consolidated-roadmap.md`.
- Modify: `pwa/src/components/ConnectedApps.tsx`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/components/ConnectedApps.tsx:10 manages MCP OAuth grants, not provider endurance credentials. .github/workflows/deploy.yml:127 deploys sync but no scheduler. docs/roadmaps/2026-09-19-consolidated-roadmap.md:421 Phase 5 sequence.

Acceptance assertions:

- Endurance has safe lifecycle and scheduled/manual recovery, strength works with absent/down provider; unknown remains unknown..

Activation gate: 5

Proposed work: Keep provider product activation behind acceptance gates: connect/revoke, refresh, schedule/manual trigger, pagination, unknown/partial state.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-083"></a>

### BE-083: Deploy still does not require backend CI

Status: `decision`. Sources: `G13-F01, A-134`.

Files:

- Modify: `.github/workflows/deploy.yml`.
- Test: `scripts/check-deploy-contract.test.mjs`.

Evidence: .github/workflows/deploy.yml:10 documented no CI dependency; Pages runs PWA tests at 171 but backend mutation at 105 precedes no Deno/DB validation gate. scripts/check-deploy-contract.test.mjs:8 explicitly asserts no CI wait.

Acceptance assertions:

- Intentionally failing required DB/Deno validation prevents backend/Pages mutation, or accepted exception records exact manual gate and receipts..

Decision boundary: Inspect actual billing/rules and choose deploy validation gate or durable accepted operator exception; avoid implying full CI is release gate.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `scripts/check-deploy-contract.test.mjs` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-086"></a>

### BE-086: Malformed relay target still outside catch

Status: `completed_code`. Sources: `INFRA-4`.

Files:

- Modify: `scripts/strength-mcp-relay.mjs`.
- Extend test: `scripts/strength-mcp-relay.test.mjs`.

Evidence: scripts/strength-mcp-relay.mjs:110 new URL executes outside try and before host/origin validation.

Acceptance assertions:

- Raw POST // target cannot reject async handler or crash relay; next valid request succeeds..

Implementation boundary: Catch malformed raw relay request target before constructing URL/dispatch; return 400 and keep server alive. Raw-socket fixture POST // followed by valid request must work.

- [x] Add regression `BE-086: Malformed relay target still outside catch` to `scripts/strength-mcp-relay.test.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node --test scripts/strength-mcp-relay.test.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node --test scripts/strength-mcp-relay.test.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 loopback RED6passed2failed: pre-header disconnect did not abort and rawPOST // caused unhandled InvalidURL. GREEN8relay tests pass, including streamed-body cancellation, normal completion and valid request after malformed target. Independent reviewer reran8/8 with authorized loopback. Pending: Installed tunnel relay and hosted MCP service acceptance remain pending; no runtime configuration or deployment changed.

<a id="be-087"></a>

### BE-087: Workflow action/CLI and permissions hygiene

Status: `deferred`. Sources: `INFRA-5, A-35`.

Files:

- Modify: `.github/workflows/deploy.yml`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: .github/workflows/deploy.yml:29 contents:write workflow-wide; actions tagged at 45 and CLI latest at 100; CI similarly tags actions.

Acceptance assertions:

- Changes/Supabase jobs lack unused content write permission; dependency versions pinned and intentional upgrades verified..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: Pin actions/CLI, scope permissions per job and review update process in a small infra slice.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-088"></a>

### BE-088: Build version/time metadata still misleading

Status: `completed_code`. Sources: `INFRA-6`.

Files:

- Modify: `.github/workflows/deploy.yml`.
- Extend test: `scripts/check-deploy-contract.test.mjs`.

Evidence: .github/workflows/deploy.yml:168 VITE_APP_VERSION github.ref_name always main; BUILD_TIME uses repo updated_at.

Acceptance assertions:

- About/feedback metadata names actual source and build time for push and workflow_dispatch..

Implementation boundary: Emit actual ISO UTC build timestamp at build execution and full source SHA for push/workflow_dispatch. Keep displayed release identifier separate from repository package version; test generated build.json and feedback metadata readback.

- [x] Add regression `BE-088: Build version/time metadata still misleading` to `scripts/check-deploy-contract.test.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node --test scripts/build-metadata.test.mjs scripts/check-deploy-contract.test.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node --test scripts/build-metadata.test.mjs scripts/check-deploy-contract.test.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED workflow9pass1fail and report3pass1fail; GREEN metadata/deploy12/12, PWAreport/errors21/21. Independent Luna review approved and reran these checks. Isolated production build/typecheck passed; generated build.json exactly matched fullfixtureSHA,package_version0.1.0,built_at2026-10-04T07:20:00.000Z. Demo report explicitly shows unknown source/time for an unstamped local dev build; no report sent. Pending: Authorized release must verify push and workflow_dispatch served build.json/About/report metadata against the actual release. No deploy or production report performed.

<a id="be-089"></a>

### BE-089: CI dependency freeze and eval-suite coverage gaps

Status: `deferred`. Sources: `INFRA-7, A-144`.

Files:

- Modify: `.github/workflows/ci.yml`.
- Test: `scripts/coach-eval/stack.test.mjs`.

Evidence: .github/workflows/ci.yml:1 Deno checks lack --frozen and no concurrency. scripts/coach-eval/stack.test.mjs:1 not in CI node test line.

Acceptance assertions:

- Locks cannot drift in CI, pure stack tests run where documented, work-in-progress validation is bounded..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: Add frozen lock checks and justified pure eval suite coverage; define CI concurrency without cancelling releases.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-091"></a>

### BE-091: Bodyweight and energy trend context exists; body-image acceptance partial

Status: `needs_reproduction`. Sources: `60d99b24-baee-4b37-a187-5b02cf72a258`.

Files:

- Test: `pwa/src/lib/coachContextTrends.test.ts`.
- Modify: `supabase/functions/mcp-server/tools/get_bodyweight.ts`.
- Reference: `supabase/migrations/20261002010000_audit_view_fixes.sql`.

Evidence: supabase/migrations/20261002010000_audit_view_fixes.sql:134 v_trend_digest joins bodyweight/energy with coverage counts. pwa/src/lib/coachContextTrends.test.ts:48 bodyweight means/counts and energy context tests. supabase/functions/mcp-server/tools/get_bodyweight.ts:1 existing measurement reader.

Acceptance assertions:

- Coach accurately relates bodyweight/energy with dates, source counts and user-stated feelings while distinguishing missing data..

Investigation boundary: Verify lifter's intended trend question using actual consented data and free-text context; no extra mandatory form.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/lib/coachContextTrends.test.ts` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/lib/coachContextTrends.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="be-096"></a>

### BE-096: Block review, role/fatigue/progression/objective proposals

Status: `deferred`. Sources: `90a45b60-574b-461a-bb2b-fe9eb322d666, 677542cd-65f1-4ea2-8fe6-4698fa8914a3, 0e31f73d-34fa-4136-b088-b8a1e9f20f11, 11da8253-ba31-4fc9-bd59-e80680b6541b, f74c9734-546b-4cd6-ba6d-2f09fca59e6a, 99cd0ce5-c3d5-44da-af6a-b25fff7cd1e3`.

Files:

- Reference: `docs/roadmaps/2026-09-19-consolidated-roadmap.md`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: docs/roadmaps/2026-09-19-consolidated-roadmap.md:173 Phase 4 candidates define block review, qualitative cost, roles, non-e1RM progression and objective priorities; existing phase primary_exercise_ids is not per-set priority.

Acceptance assertions:

- Review names exact evidence window/missingness and proposes rather than applies; role/cost/priority labels enable visible decision and never invent physiology..

Activation gate: 4

Proposed work: Refine only after beta evidence; keep qualitative coach context and proposal/confirmation boundary.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-097"></a>

### BE-097: Protected coach plan and cross-modality/endurance dashboard

Status: `deferred`. Sources: `983889a0-5991-40fe-aacd-a53e5cecba30, 369bef22-d33d-40c4-8678-313efc69e158, 87c85831-6dfa-4af5-8674-05ace6fff4a4`.

Files:

- Reference: `docs/roadmaps/2026-09-19-consolidated-roadmap.md`.
- Modify: `supabase/functions/endurance-sync/index.ts`.
- Create test: `supabase/functions/endurance-sync/index.test.ts`.

Evidence: docs/roadmaps/2026-09-19-consolidated-roadmap.md:178 Phase 5 cross-modality/context and protected external source plan. supabase/functions/endurance-sync/index.ts:1 E0 import scaffold exists but BE-074 through BE-081 prerequisites remain.

Acceptance assertions:

- Reliable consented imports with corrections/revocation and failure state; assistant cannot silently rewrite protected running coach source; no invented composite readiness score..

Activation gate: 5

Proposed work: Keep Phase 5 gated after strength beta; import external plan as read-only provenance source and show modality components separately.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="be-098"></a>

### BE-098: Invalid user timezone still reaches SQL

Status: `completed_code`. Sources: `A-43`.

Files:

- Create: `supabase/migrations/20261004010000_validate_user_timezones.sql`.
- Reference: `supabase/migrations/20260827180000_multi_user.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260827180000_multi_user.sql:17 user_config tz free text; views invoke app_tz without DB timezone validation.

Acceptance assertions:

- Invalid timezone rejected before persist; valid IANA zone still buckets owner consistently..

Implementation boundary: Validate timezone against supported IANA zones at owner write boundary, additive DB protection where feasible. Query existing bad values read-only; repair only a reviewed explicit list. Views continue bucketing by row owner.

- [x] Add regression `BE-098: Invalid user timezone still reaches SQL` to `scripts/validate-db.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node scripts/validate-db.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node scripts/validate-db.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED: invalid timezone persisted and legacy value broke AT TIME ZONE. GREEN: exact Node 22 scripts/validate-db.mjs passed the full migration chain, including owner-local date and invalid-default UTC fallback; scripts/check-selects.mjs passed 569 column checks. Read-only live preflight found zero invalid override/default rows. Pending: Migration deployment, hosted owner-local date readback, and any explicitly reviewed legacy repair remain pending. No live DDL or row repair was performed.

<a id="be-099"></a>

### BE-099: Phase overlap trigger races on direct owner writes

Status: `completed_code`. Sources: `A-44`.

Files:

- Reference: `supabase/migrations/20260905060000_training_plans.sql`.
- Reference: `supabase/migrations/20260924190000_atomic_training_plan_replace.sql`.
- Create: `supabase/migrations/20261222200000_phase_writes_serialized.sql`.
- Create: `supabase/migrations/20261222800100_phase_owner_lock_order.sql` (follow-up #257: one lock order for many-phase edits).
- Extend test: `scripts/plan-confirm-race.test.mjs`.

Evidence: supabase/migrations/20260905060000_training_plans.sql:149 invoker overlap trigger reads phases without locking parent. supabase/migrations/20260924190000_atomic_training_plan_replace.sql:1 whole-plan RPC has lock, direct RLS writes still separate.

Acceptance assertions:

- Concurrent direct owner phase writes cannot overlap dates; whole replacement semantics unaffected..

Implementation boundary: ST-54, branch `fix/activity-and-phase-races`. Original investigation boundary: Run synchronized owner phase insert/update reproduction; guard direct DML with parent lock/exclusion invariant if race persists.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] Reproduced on real Postgres (two connections), which PGlite cannot do; the regression is in `scripts/plan-confirm-race.test.mjs`, seen to fail before the fix.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-54 (2026-12-22, fix/activity-and-phase-races): nothing had landed (no commit names ST-54 or BE-099 but the import of this register). Reproduced on real Postgres at af5024b6: two owner inserts, two owner updates, and a training_plans.lead change beside a phase write each both committed, leaving an overlap or two leads in one block. supabase/migrations/20261222200000_phase_writes_serialized.sql adds plan_phases_lock_plan, which locks the plan row FOR NO KEY UPDATE before both rules read the other phases. ST-54 (2026-12-22): scripts/plan-confirm-race.test.mjs, four "ST-54" cases on a throwaway Postgres (inserts, updates, lead change against a phase write in both orders, and a mixed stress run with replace_training_plan). RED before the migration: the first three. GREEN after: the second writer waits, then gets 23P01; no deadlock.

<a id="be-100"></a>

### BE-100: coach_enabled anonymous execution grant residue

Status: `completed_code`. Sources: `A-48`.

Files:

- Reference: `supabase/migrations/20260907020000_coach_access.sql`.
- Create: `supabase/migrations/20261209210000_coach_enabled_not_anon.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260907020000_coach_access.sql:75 SECURITY INVOKER function; anon revoke at 94 does not remove inherited PUBLIC execute.

Acceptance assertions:

- Unneeded anon execute removed without preventing intended authenticated visibility..

Implementation boundary: ST-55, spec `docs/superpowers/archive/plans/2026-12-09-coach-allowlist-and-grant.md` part 2 (branch `fix/coach-allowlist-anon-grant`). Revoke EXECUTE from public and anon; grant authenticated and service_role explicitly.

- [x] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [x] Verify the cited roadmap/activation gate before scheduling product implementation. Owner go, 2026-12-09 (ST-55).
- [x] Add the BE-100 checks to `scripts/validate-db.mjs`; witness RED on the chain without the migration (anon true through PUBLIC; anon refused only at the table).
- [x] Add `20261209210000_coach_enabled_not_anon.sql`; run validate-db and check-selects under Node 22.
- [ ] Run the plan's read-only `has_function_privilege` query on production after deploy (no production credentials on the branch).

Implementation receipt: replayed chain before: ACL `{=X/postgres,postgres=X/postgres,authenticated=X/postgres}`, anon/authenticated/service_role all true. RED: 2 validate-db failures without the migration. GREEN: all checks passed (686 ok). Pending: the hosted privilege read.

<a id="be-105"></a>

### BE-105: Seed input remains mutable and required by CI

Status: `completed_code`. Sources: `A-27, A-145`.

Files:

- Modify: `.github/workflows/ci.yml`.
- Modify: `scripts/build-exercise-seed.mjs`.
- Create test: `scripts/build-exercise-seed.test.mjs`.

Evidence: scripts/build-exercise-seed.mjs:10 reads raw GitHub main exercises.json; fetch at 25. .github/workflows/ci.yml:20 regenerates seed from network.

Acceptance assertions:

- Offline or upstream outage does not block pure validation; same pinned input produces identical seed; upstream changes require review..

Implementation boundary: Pin source revision/checksum and provide reviewable cached fixture or seed artifact; separate intentional seed refresh.

- [x] Add regression `BE-105: Seed input remains mutable and required by CI` to `scripts/build-exercise-seed.test.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node --test scripts/build-exercise-seed.test.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node --test scripts/build-exercise-seed.test.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Node 22 offline subprocess regression failed against the original network-dependent builder (network forbidden). New tests pass 4/4: network disabled and deterministic bytes, corrupt fixture, missing fixture and invalid mutable revision refused before output. Independent Luna review confirmed manifest SHA and unchanged SQL body. Full local database replay passed. Logs: /private/tmp/strength-seed-red.log, /private/tmp/strength-seed-green.log, /private/tmp/strength-seed-db.log. Pending: Hosted CI execution and any deliberate future upstream refresh or seed application remain separate. This commit does not apply a seed to production.

<a id="be-106"></a>

### BE-106: Test dependency vulnerability claim requires fresh advisory check

Status: `completed_code`. Sources: `A-34`.

Files:

- Reference: `docs/audits/2026-09-19-system-audit.md`.
- Verify: fresh npm advisory audit, supported dependency install, full PWA suite and build.
- Fixture: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: pwa/package-lock.json:1 current dependency lock. docs/audits/2026-09-19-system-audit.md:301 historical moderate advisory is not current proof.

Acceptance assertions:

- Current dependency/advisory versions documented, vulnerable reachable test path removed or explicitly accepted; production dependency result separate..

Implementation boundary: The fresh advisory audit confirms affected development dependencies. Install supported patched Vitest4.1.11 and compatible transitive patches in an isolated checkout. Verify the full suite and build; keep production audit separate. Do not add an unrelated outbox regression for a development dependency.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `pwa/src/lib/outbox.test.ts` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/lib/outbox.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Fresh npm audit baseline: 4 affected packages (2 high,2 moderate); official maintainer advisory GHSA-82fw-gwwq-j7x9 names4.1.11 first maintained patched version and Node22/Vite6 peers supported. Isolated patched npm audit: zero; production-only audit: zero. Node22 patched full PWA155files2236tests pass and production build passes. Initial patched run exposed25 old Session focus fixture failures; explicit per-case pendingSets reset then full green. Artifacts docs/audits/artifacts/2026-10-04-dependency-audit-before.json and -after.json; logs /private/tmp/strength-dependency-patch-tests-v2.log, /private/tmp/strength-dependency-build.log. Pending: Hosted CI install/test/build with patched lockfile; no installed phone acceptance required for the test-runner upgrade. Shared local node_modules is still the prior runner while in-flight agents finish; final clean install is isolated.

<a id="be-107"></a>

### BE-107: Cross-source activity duplicate detection is not serialized

Status: `completed_code`. Sources: `A-45`.

Files:

- Reference: `supabase/migrations/20260907030000_activities.sql`.
- Create: `supabase/migrations/20261222200200_attach_activity_file.sql`.
- Create: `supabase/migrations/20261222400000_keep_corrected_sport.sql` (follow-up: a corrected sport survives the attach).
- Create: `supabase/migrations/20261222800000_activity_owner_lock_order.sql` (follow-up #254: one lock order with the owner's edits).
- Extend test: `scripts/plan-confirm-race.test.mjs`, `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260907030000_activities.sql:147 trigger selects existing cross-source activity without shared per-owner/time lock.

Acceptance assertions:

- Concurrent equivalent activities leave one live canonical entry, preserve source records and never suppress distinct nearby activities..

Implementation boundary: ST-56, branch `fix/activity-and-phase-races`. Original investigation boundary: Reproduce synchronized same-activity provider inserts in disposable Postgres; design deterministic canonical/duplicate allocation before Phase 5.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] Insert/insert already fixed on main; the attach path reproduced on real Postgres. The regression is in `scripts/plan-confirm-race.test.mjs`, seen to fail before the fix.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-56 (2026-12-22, fix/activity-and-phase-races): the insert/insert race is already fixed on main by the per-athlete advisory lock in mark_duplicate_activity (supabase/migrations/20261207020100_activities_canonical_fidelity.sql). A second path was not: endurance-sync's attachFile rewrote a held summary's start, duration, FIT file id and fidelity in place, with no lock and no match, so one run could stay live twice. supabase/migrations/20261222200200_attach_activity_file.sql makes that update one transaction: the same lock, the measurements, then the match. ST-56 (2026-12-22): scripts/plan-confirm-race.test.mjs, four "ST-56" cases on a throwaway Postgres (two sources at once in both orders, distinct efforts and another athlete, attach against insert in both orders, a stress run). On main the insert case passes and the attach case fails (two live rows); with the lock removed from mark_duplicate_activity all four fail. scripts/validate-db.mjs "ST-56" checks cover grouping, fidelity, the owner's annotations, splits, ownership and grants; supabase/functions/endurance-sync/store.test.ts covers the call.

<a id="be-108"></a>

### BE-108: Direct client can forge exercise editor audit stamp

Status: `completed_code`. Sources: `A-47`.

Files:

- Create: `supabase/migrations/20261004020000_guard_exercise_editor_actor.sql`.

- Reference: `supabase/migrations/20260905020000_exercise_name_bounds.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260905020000_exercise_name_bounds.sql:117 explicitly supplied changed updated_by bypasses auth.uid stamp.

Acceptance assertions:

- Authenticated edit cannot attribute edit to another UUID; MCP permanent token correctly stamps its caller..

Implementation boundary: Force caller identity for authenticated direct writes, permit explicit service-role actor stamping only through trusted path.

- [x] Add regression `BE-108: Direct client can forge exercise editor audit stamp` to `scripts/validate-db.mjs`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `node scripts/validate-db.mjs` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `node scripts/validate-db.mjs` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED: authenticated metadata-only update forged another actor and timestamp. GREEN: exact Node 22 scripts/validate-db.mjs passed full replay with metadata-only, authenticated content edit, service explicit/repeated/omitted actor, and authenticated service cases; scripts/check-selects.mjs passed 569 checks. Read-only live preflight found zero stamped exercise rows. Pending: Deploy the additive migration and verify direct authenticated and MCP exercise edits in an authorized disposable account. No hosted DDL or exercise write was performed.

<a id="be-109"></a>

### BE-109: Push and prompt retention needs product policy

Status: `decision`. Sources: `A-50`.

Files:

- Reference: `docs/audits/2026-09-19-system-audit.md`.
- Reference: `supabase/migrations/20260907040000_subjective_capture.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260907040000_subjective_capture.sql:382 report_prompts retains historical rows. docs/audits/2026-09-19-system-audit.md:439 original retention finding.

Acceptance assertions:

- Chosen cleanup preserves pending delivery and necessary historical context, and account erasure works..

Decision boundary: Choose retention, deletion and support evidence needs; inspect actual scheduled cleanup before adding one.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `scripts/validate-db.mjs` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-110"></a>

### BE-110: Deployment and login documentation still inconsistent

Status: `completed_code`. Sources: `A-53, A-54, A-56, A-57`.

Files:

- Reference: `docs/deploy.md`.
- Reference: `docs/security.md`.
- Reference: `docs/setup.md`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: docs/deploy.md:572 settings list omits VITE runtime variables; at 597 falsely infers no destructive statements from append-only migration files. docs/setup.md:350 says magic link despite deployed email-code UI. docs/security.md:18 claims no project refs/IDs/emails.

Acceptance assertions:

- Following docs produces working build/sign-in; safety claims match checked-in schema/config and deployment workflow..

Implementation boundary: Update active operator docs to validated variables, code-only sign-in, actual migration review and public identifier policy.

- [x] Inspect the current source contracts and identify the specific documentation contradictions. No implementation-mirroring test was added for copy changes.
- [x] Record the source mismatch and current tool/workflow/auth inventory before editing.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Re-check corrected claims against source and run the applicable existing protocol, OAuth, environment and deployment checks cited below.
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Two independent document review passes approved after code-only template and historical-advisor wording corrections. Actual in-process MCP tools/list returned42 tools; architecture inventory matches including update_memory. Protocol/OAuth24tests passed; deployment/env/tool checks19passed. Workflow, Login, owner-local timezone cache, session replay RPC and six disabled tool entries inspected directly. Pending: Dashboard auth/advisor and Actions secret configuration require current service readback before release. BE-037 timezone cache lifetime remains deferred; docs describe its existing behavior, not a code fix. No configuration or deployment was changed.

<a id="be-111"></a>

### BE-111: Extraction fact insert and processed stamp remain separate commits

Status: `completed_code`. Sources: `A-79`.

Files:

- Modify: `supabase/functions/coach/index.ts`.
- Modify: `supabase/functions/coach/memory-extract.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/memory-extract.ts:558 inserts facts, then stampProcessed at 575; stamp error throws at 623. supabase/functions/coach/index.ts:769 releases claim on handled failure.

Acceptance assertions:

- Retry after partial commit adds no duplicate facts and leaves source eligible until durable processing receipt..

Investigation boundary: Inject processed-stamp failure after successful fact insert; verify semantic dedupe prevents duplicate retry or replace with atomic source receipt/fact bundle.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `supabase/functions/coach/index.test.ts` and an explicit implementation boundary to this task before patching. Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval. Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

<a id="be-112"></a>

### BE-112: Set ordinal uniqueness conflicts with append-only corrections

Status: `decision`. Sources: `A-93`.

Files:

- Modify: `pwa/src/lib/corrections.ts`.
- Reference: `supabase/migrations/20260825120001_schema.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260825120001_schema.sql:115 set_index nonnegative, UUID only. pwa/src/lib/corrections.ts:1 intentional replacement retains same ordinal while void persists.

Acceptance assertions:

- Concurrent ordinary logs remain distinguishable, correction still retains original ordinal and append-only history; no offline set lost..

Decision boundary: Specify multi-device ordinal/conflict semantics and verify correction constraints before adding uniqueness.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `scripts/validate-db.mjs` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="be-113"></a>

### BE-113: Activity measurement cross-field consistency

Status: `completed_code`. Sources: `A-100`.

Files:

- Reference: `supabase/migrations/20260907030000_activities.sql`.
- Create: `supabase/migrations/20261222200100_activity_measurement_conflicts.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260907030000_activities.sql:27 independent numeric bounds; normalization tests only current helper cases.

Acceptance assertions:

- Impossible declared combinations rejected or clearly marked uncertain without manufacturing a current metric..

Implementation boundary: ST-57, branch `fix/activity-and-phase-races`. Original investigation boundary: Probe contradictory distance/time/pace and moving/elapsed pairs in disposable DB; define provider versus derived measurement contract before Phase 5.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] The chain without the migration stored both probed contradictions as given; the regression is in `scripts/validate-db.mjs`.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-57 (2026-12-22, fix/activity-and-phase-races): main stores moving_s above elapsed_s, avg_hr above max_hr, and distance in zero moving time as given. supabase/migrations/20261222200100_activity_measurement_conflicts.sql withholds the contradictory value (NULL) in a BEFORE trigger and keeps what was reported in activities.measurement_conflicts. No CHECK, so no import can fail on it; held rows are moved the same way, losslessly. ST-57 (2026-12-22): scripts/validate-db.mjs, five "ST-57" checks (each contradiction, rows stored as sent, order before the matcher and on attach, an athlete's typed row and the edit guard, the backfill). supabase/functions/endurance-sync/store.test.ts: the values reach Postgres as reported.

<a id="be-114"></a>

### BE-114: Referral timestamp chronology

Status: `completed_code`. Sources: `A-102`.

Files:

- Reference: `supabase/migrations/20260907040000_subjective_capture.sql`.
- Extend test: `scripts/validate-db.mjs`.
- Create: `supabase/migrations/20261222700000_referral_chronology.sql`.

Evidence: supabase/migrations/20260907040000_subjective_capture.sql:357 referred_at/referral_acknowledged_at columns.

Acceptance assertions:

- Impossible acknowledgement chronology refused; legitimate backfilled referral dates allowed..

Implementation boundary: ST-58, branch `fix/small-data-bugs`. Original investigation boundary: Probe ack-before-referral and referral-before-report under owner role; add chronology guards only after valid delayed-entry cases specified.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-58 (2026-12-22, fix/small-data-bugs): supabase/migrations/20261222700000_referral_chronology.sql adds red_flags_referral_order, which refuses referral_acknowledged_at earlier than referred_at on a write that sets either time. A referral dated before the report (a late entry) and an acknowledgement with no referral date stay legal. Reproduced at 5f8a3065: the owner's own insert of an acknowledgement a day before its referral was accepted. No client writes these columns yet. ST-58 (2026-12-22): scripts/validate-db.mjs, three "ST-58" checks (insert, update of either time, late entries, a row already out of order). RED without the migration: the refusal and the existing-row check. GREEN with it.

<a id="be-115"></a>

### BE-115: Unused dated day conversion into a template

Status: `completed_code`. Sources: `A-103`.

Files:

- Reference: `docs/audits/2026-09-19-system-audit.md`.
- Reference: `supabase/migrations/20260924045823_session_reference_integrity.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260924045823_session_reference_integrity.sql:59 guards historical day structural columns. docs/audits/2026-09-19-system-audit.md:805 original is_template semantic claim.

Acceptance assertions:

- No historical day can leave calendar through template conversion; legal unused template edit follows dateless invariant..

Investigation boundary: Probe direct is_template/date conversion on unused and historically referenced day; include omitted trigger-column check.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Full-chain owner-authenticated PGlite reproductions and permanent validate-db cases: flag-only dated conversion fails23514, unused flag+date-clear succeeds, open/ended referenced conversion fails55000. Full validate-db passes on the integrated source. Pending: Reopen the same canonical ID if a hosted referenced day converts despite these guards; local proof does not establish real-service acceptance.

<a id="be-116"></a>

### BE-116: PWA last-actual scan caps and timestamp boundary

Status: `completed_code`. Sources: `A-108, A-109`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Extend test: `pwa/src/lib/data.test.ts`.

Evidence: pwa/src/lib/data.ts:1603 scanLastActuals uses capped helper; performed_at-only lt cursor at 1611 explicitly notes tied rows can be skipped.

Acceptance assertions:

- Latest set for every returned exercise is correct across timestamp ties and >scan cap; incomplete result cannot masquerade as exhaustive..

Implementation boundary: Coordinate PWA data owner, use stable timestamp+ID pagination with bounded explicit completeness and synthetic tied/capped fixtures.

- [x] Add regression `BE-116: PWA last-actual scan caps and timestamp boundary` to `pwa/src/lib/data.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED reproduced three old timestamp/cap failures. Root reviewed composite PostgREST filter and scanner, and final data/data.lastActuals/db tests90/90 passed. New integration calls actual getLastActuals with 1,001 tied rows and asserts exact cursor/order/cache key; tests cover20k full-tail rejection and incomplete-error cache bypass. PWA typecheck passed in author and root notes batch. Log /private/tmp/strength-lastactual-final.log. Pending: Hosted PostgREST composite-filter and phone prefill acceptance remain pending. Concurrent appends/voids are not a frozen history snapshot. The 20,000-row cap now follows the existing explicit failure path rather than silently using an incomplete result.

<a id="be-117"></a>

### BE-117: Coach JSON size guard trusts declared Content-Length

Status: `completed_code`. Sources: `A-116`.

Files:

- Modify: `supabase/functions/coach/index.ts`.
- Create test: `supabase/functions/coach/index.test.ts`.

Evidence: supabase/functions/coach/index.ts:965 header check before unbounded req.json at 975.

Acceptance assertions:

- Actual bytes over limit rejected 413 before parsing or model spend even without truthful Content-Length..

Implementation boundary: Use bounded streamed body reader before JSON parse and apply same contract to malformed/missing/false length.

- [x] Add regression `BE-117: Coach JSON size guard trusts declared Content-Length` to `supabase/functions/coach/index.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `cd supabase/functions/coach && deno test --allow-env --allow-net index.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Deno RED route requests without truthful length reached parsing/execution instead of413. Further RED valid20MiBdecoded envelope exceeded old24MiB cap, and rejecting cancellation masked413. GREEN23MCP reader/handler/protocol tests +2Coach request tests and both entrypoint typechecks. Overstated length alone does not reject a small actual body; valid large Coach envelope reaches mocked quota refusal with zero model calls. Pending: Deployed Edge HTTP body refusal and valid attachment/JSON-RPC acceptance remain pending; no function was deployed or model request sent.

<a id="be-118"></a>

### BE-118: Set-note recency and input bounds need current path check

Status: `decision`. Sources: `A-117, A-118`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Reference: `supabase/migrations/20260826150000_supersets_set_notes.sql`.
- Reference: `supabase/migrations/20260917020000_note_memory.sql`.
- Extend test: `scripts/validate-db.mjs`.
- Create: `supabase/migrations/20261222700100_set_note_length.sql`.
- Create: `pwa/src/components/session/NoteSheet.test.tsx`.

Evidence: supabase/migrations/20260826150000_supersets_set_notes.sql:33 note table updated_at default without automatic stamp. supabase/migrations/20260917020000_note_memory.sql:20 editing resets extraction eligibility. pwa/src/lib/data.ts:1875 note reads.

Acceptance assertions:

- Recent edit appears as recent context and extraction input; oversized note refused visibly without breaking original set save..

Decision boundary: Owner choice: should the memory pass read a note again after it is edited? It spends coach tokens per edit and can leave the fact from the old text beside the new one. Until chosen, an edited note is read once only. Original investigation boundary: Trace every note upsert and coach recent-note selector; reproduce edited-old note and oversized note, then add bounded storage and trustworthy mutation timestamp if absent.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-59 (2026-12-22, fix/small-data-bugs): Checked at 5f8a3065. (1) Recency (A-117) does not reproduce: the outbox stamps updated_at when the note is saved, set_notes_lww keeps the newest, and search_exercises orders by it; an edit to a 40 day old note through apply_mutation became recent. (2) Size (A-118) reproduced: a 200,000 character note was stored through apply_mutation. supabase/migrations/20261222700100_set_note_length.sql refuses new text over 1000 characters (the check-in note's limit) and the note sheet says so before saving. (3) Not changed: a note edited AFTER the coach's memory pass read it keeps memory_extracted_at, so the pass never reads the edit. 20260917020000 left that policy open. ST-59 (2026-12-22): scripts/validate-db.mjs, three "ST-59" checks (limit on both write paths with the set kept, a longer existing note with its replay, stamp and edit, recency of an edited note). RED without the migration: the first two. pwa/src/components/session/NoteSheet.test.tsx covers the sheet.

<a id="be-119"></a>

### BE-119: Sentry operation context is still dropped

Status: `completed_code`. Sources: `A-146`.

Files:

- Modify: `pwa/src/lib/errors.ts`.
- Extend test: `pwa/src/lib/errors.test.ts`.

Evidence: pwa/src/lib/errors.ts:339 captureException(err) receives no context despite console prefix and recentErrors entry carrying it.

Acceptance assertions:

- Remote error records operation name without including private training text; console/toast behavior remains unchanged..

Implementation boundary: Attach sanitized operation context to Sentry capture scope and unit-test the emitted envelope.

- [x] Add regression `BE-119: Sentry operation context is still dropped` to `pwa/src/lib/errors.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/errors.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/errors.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED2capture-context assertions failed, GREEN14errors tests; integrated53UI tests and full PWA typecheck passed. Installed Sentry capture-context signature inspected. No live DSN enabled or remote exception submitted. Pending: Actual Sentry event-envelope and operator readback acceptance remains pending.

<a id="be-120"></a>

### BE-120: Bug-report diagnostics disclosure needs acceptance

Status: `needs_reproduction`. Sources: `A-153`.

Files:

- Modify: `pwa/src/components/ReportBugSheet.tsx`.
- Modify: `pwa/src/lib/errors.ts`.
- Extend test: `pwa/src/lib/errors.test.ts`.

Evidence: pwa/src/components/ReportBugSheet.tsx:134 says nothing written/logged included. pwa/src/lib/errors.ts:231 diagnostic Signed in as and recentErrors can include operation message.

Acceptance assertions:

- User previews account/browser/operation details and any private error text before report; disclosure matches stored payload..

Investigation boundary: Audit exact diagnostic envelope with representative sensitive failure, update visible consent to match data actually sent.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/lib/errors.test.ts` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/lib/errors.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="be-121"></a>

### BE-121: Simultaneous open sessions lack database exclusion

Status: `needs_reproduction`. Sources: `A-176`.

Files:

- Reference: `supabase/migrations/20260825120001_schema.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260825120001_schema.sql:97 sessions schema allows multiple open rows; PWA lifecycle reconciles individually.

Acceptance assertions:

- Chosen concurrent-session rule enforced without dropping offline sets or falsely finishing another device live session..

Investigation boundary: Run synchronized owner starts from two devices in disposable fixture; decide whether concurrent distinct workouts are allowed before restricting.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="be-122"></a>

### BE-122: Notification destination and badge count remain incomplete

Status: `completed_code`. Sources: `A-191, A-192`.

Files:

- Modify: `pwa/src/sw.ts`.
- Create test: `pwa/src/sw.test.ts`.

Evidence: pwa/src/sw.ts:161 click focuses/opens root instead of target health action; badge at 140 defaults to one when server count absent.

Acceptance assertions:

- Health alert opens intended action, badge matches waiting count and clears only under chosen read/answer semantics..

Implementation boundary: Use validated kind-specific destination and canonical pending count, test push/click payload contract and phone acceptance.

- [x] Add regression `BE-122: Notification destination and badge count remain incomplete` to `pwa/src/sw.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/sw.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/sw.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Node 22 local worker/browser regression tests: sw.test.ts 4/4 and App.route.test.tsx 13/13 pass; old worker baseline failed all four new worker assertions. Full PWA TypeScript build passes. Local 402x812 demo cold URL opened Check in and removed the one-shot query; screenshot docs/audits/artifacts/2026-10-04-health-notification-local.jpg. No notification permission/provider/installed-phone test. Pending: Deploy matching worker/PWA and test real health push, click with an active staged workout, unread badge replacement and foreground read-all on installed iPhone.

<a id="be-123"></a>

### BE-123: Session terminal lifecycle residual direct writes

Status: `decision` (partial guards implemented). Sources: `A-200`.

Files:

- Implementation: `supabase/migrations/20261004140000_session_lifecycle_boundaries.sql`.

- Reference: `supabase/migrations/20260825120001_schema.sql`.
- Reference: `supabase/migrations/20260924045823_session_reference_integrity.sql`.
- Reference: `supabase/migrations/20260924051114_restore_late_set_sessions.sql`.
- Extend test: `scripts/validate-db.mjs`.

Evidence: supabase/migrations/20260825120001_schema.sql:107 ended_at chronological check only. supabase/migrations/20260924045823_session_reference_integrity.sql:13 nonnull plan pointer retarget refused. supabase/migrations/20260924051114_restore_late_set_sessions.sql:8 deliberate restoration exception.

Acceptance assertions:

- Direct lifecycle edits cannot rewrite completed history; sanctioned late-set restore remains possible and repeated finish idempotent..

Investigation boundary: Probe direct reopen/retimestamp/dual-terminal mutations and define immutable terminal fields with explicit late-set restore exception.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implemented boundary: `20261004140000_session_lifecycle_boundaries.sql` prevents reopening a finished session, retimestamping a terminal start, raw end-only rewrites and ordinary discard clearing. Same-value Finish and newer per-field Finish stamps remain accepted. History may discard a completed empty session, so `ended_at` and `discarded_at` are intentionally orthogonal facts. Late-set restoration still clears discard at the existing nested trigger path.

- [ ] Decide whether an owner-authored newer end watermark is the accepted boundary, or require RPC-only timestamp updates with a privilege redesign. Current owner table grants allow a direct update of both end and watermark; the permanent SQL regression preserves this explicit residual rather than claiming it is fixed.

Verification: Full-chain PGlite red/green probe and permanent validate-db assertions pass. Independent Luna review approved the narrowed guard. Hosted acceptance remains pending.

<a id="be-124"></a>

### BE-124: Confirmed strategy history and phase parent-date enforcement

Status: `decision`. Sources: `A-201, A-202`.

Files:

- Reference: `supabase/migrations/20260905060000_training_plans.sql`.
- Reference: `supabase/migrations/20260924190000_atomic_training_plan_replace.sql`.
- Extend test: `scripts/validate-db.mjs`.
- Create: `supabase/migrations/20261222700200_plan_dates_and_history.sql`.

Evidence: supabase/migrations/20260905060000_training_plans.sql:176 owner update policies; phase check at 80 only internal date ordering. supabase/migrations/20260924190000_atomic_training_plan_replace.sql:1 MCP revision atomic but direct owner DML remains separate.

Acceptance assertions:

- Confirmed strategy changes land as revision, phases fit parent dates on every writer, permitted confirmation/supersession flows work..

Decision boundary: Owner choice: is a confirmed live plan locked, so every change is a new plan, or editable in place, and if so which fields? Original investigation boundary: Probe owner direct confirmed-strategy mutation and phase outside parent interval; add database guards matching revision contract and parent lock.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `scripts/validate-db.mjs` and an explicit implementation boundary to this task before patching. Run `node scripts/validate-db.mjs` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-62 (2026-12-22, fix/small-data-bugs): Reproduced at 5f8a3065 as the owner, through RLS: a phase a year outside its plan, a plan pulled in past its phase, a superseded plan's objective and phase rewritten, a phase added to it, and the plan made live again were all accepted. supabase/migrations/20261222700200_plan_dates_and_history.sql refuses each of them on every writer, under the plan row lock. Not changed: a confirmed plan that is still live can be edited in place by its owner. docs/rules/plans.md says a revision is a new row, but 20260905060000 kept the owner's update policy for a later editor and training_plans.lead is changed that way by design (#199). ST-62 (2026-12-22): scripts/validate-db.mjs, three "ST-62" checks (dates on insert, update and plan change; a phase already outside; a superseded plan as owner and as service role), RED without the migration. scripts/plan-confirm-race.test.mjs "ST-62": five interleavings on a throwaway Postgres. Two older fixtures in validate-db.mjs had a phase after its plan's end; their plans were lengthened, their assertions are unchanged.

<a id="be-125"></a>

### BE-125: Push OFF can conceal server revocation failure

Status: `completed_code`. Sources: `A-209`.

Files:

- Modify: `pwa/src/lib/push.ts`.
- Extend test: `pwa/src/lib/push.test.ts`.

Evidence: pwa/src/lib/push.ts:206 unsubscribe catches server failure then drops browser subscription and returns local pushState at 225.

Acceptance assertions:

- Failed server revoke leaves truthful local-off/pending-server state and retries; already revoked/expired endpoint settles safely..

Implementation boundary: Represent device off and pending server revocation separately or queue idempotent revocation retry; avoid false server acknowledgement.

- [x] Add regression `BE-125: Push OFF can conceal server revocation failure` to `pwa/src/lib/push.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/push.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/push.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED8 failures with17 baseline passes. GREEN: exact Node22 push.test.ts27 + SettingsSheet.test.tsx17, 44/44; fullPWA tsc -b --force passed. Tests cover reopen/focus/visibility permission, actual subscription under denied permission, browser read failure, server500, browserfalse, reload retry, storage failure and held/foreign cleanup. Pending: Installed-browser permission change, physical unsubscribe, hosted revoke readback and retry after reload remain pending. Cross-tab storage concurrency is unverified. No permission prompt, physical unsubscribe or live push write was performed.

<a id="coach-stream-owner"></a>

### COACH-STREAM-OWNER: Buffered stopped stream can patch a following turn

Status: `completed_code`. Sources: `A-62`.

Files:

- Modify: `pwa/src/components/CoachSheet.tsx`.
- Modify: `pwa/src/lib/coach.ts`.
- Test: `pwa/src/lib/coach.test.ts`.
- Test: `pwa/src/components/CoachSheet.recovery.test.tsx`.

Evidence: CoachSheet.tsx:254 patchLast ignores turnId; coach.ts:148/170 buffered events do not test signal.aborted; Stop makes busy false immediately

Acceptance assertions:

- Stop A, send B, deliver late A text/tool/done: only A may change and B stays busy/unchanged.
- Unmount/abort drops buffered callbacks; valid stream completes once.

Implementation boundary: Replace patchLast with patchTurn(turnId, transform) and keep active request generation; callbacks from stale request cannot change busy, planWrite or PlanReady. Check abort before decoding each buffered block and cancel/release reader on abort. Reuse original turnId for recovery. Test stop/new-send with deferred mocked events and final buffered data.

- [x] Add regression `COACH-STREAM-OWNER: Buffered stopped stream can patch a following turn` to `pwa/src/lib/coach.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/coach.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/coach.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.
Implementation receipt: Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed. Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.
