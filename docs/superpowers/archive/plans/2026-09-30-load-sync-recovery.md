---
status: done
---

# Load entry and failed queue recovery, 2026-09-30

## Failure boundary

The September 30 phone report showed five failed queued writes with the
database's authored-load consistency error. A focus load step changes
`entryKg` without clearing the old `enteredLoad`; the outbox then retains a
set whose total and provenance disagree. Cursor PR #14 corrects the display
unit but can generate another disagreement when it rounds a kg prescription
to one decimal lb before writing both values. Existing failed writes remain
on the phone and are not repaired by a new build alone.

## Constraints

- Preserve `sets` as append-only and `load_kg` as total system kg.
- Preserve every queued UUID, owner, timestamp, index, and training value.
  Preserve the original authored value in an exported copy before a reviewed
  repair marks its contradictory provenance unknown. No automatic deletion or
  replay under an unknown identity.
- Do not change production data or deploy without reviewing the phone queue
  and verifying a safe recovery path. Export the queue before any repair.
- Keep the current worktree and `main` intact. Do not merge stale PR #11.

## Implementation slices

1. Make every focus load adjustment clear or recompute authored provenance.
   Files: `pwa/src/components/session/SetEditor.tsx` and its tests. First add
   a failing test for an authored prefill followed by a focus step. Verify the
   emitted draft can form a consistent set.
2. Integrate the relevant Cursor PR #14 unit display and MCP compatibility
   changes. Files: `pwa/src/lib/format.ts`, `pwa/src/screens/Session.tsx`,
   `supabase/functions/coach/prompt.ts`,
   `supabase/functions/mcp-server/lib/prescriptions.ts`, with their focused
   tests. First add a failing case for kg-authored 100 kg viewed in lb and
   logged unchanged. The stored total and entered value must satisfy the
   production trigger, including a per-side case and explicit lb edits.
3. **Done, commit `2939f91` (`Repair eligible failed sets in one batch`).**
   The Outbox offers one reviewed batch repair for all eligible authored-load
   failures in the current queue export. It validates the whole snapshot and
   owner before changing anything, preserves each set UUID and training value,
   and leaves linked voids and notes parked until their parent sets sync.
   The phone requires a current saved export and explicit review; the export
   does not need to be uploaded to us. Other constraint failures remain
   untouched.
4. Reproduce the reported superset overlap at the phone's 402 × 812 viewport
   and fix the card width and small-screen wrapping. Keep the tap targets and
   action row usable at narrower widths.

## Verification and release

Run focused red/green tests for each slice, full PWA tests, typecheck and
build, PGlite validation for the authored-load constraint, and Deno tests for
the touched edge functions. Review the diff against AGENTS.md. Then test the
same kg-to-lb, stepper, per-side, and failed-queue cases in a browser and on
the affected iPhone. Read back the server sets by UUID and the phone's queue
count. A passing CI run alone does not establish recovered phone data.

Rollback: revert the code release with the documented deploy runbook; keep
the exported queue and the original IndexedDB rows. Never clear phone storage
as rollback. No database migration is planned.

## Local verification, 2026-09-30

- Focus load steps now invalidate stale authored provenance. Unit display and
  set payloads use the same visible/typed number; PGlite accepted the new
  total, per-side, and typed-lb examples through the applied load-consistency
  trigger and rejected the old mismatched example.
- A dead set with the exact load-consistency error can be reviewed, exported,
  and retried with its original entered number/unit marked unknown. Its UUID,
  owner, timestamp, index, load total, and other training fields are retained.
  The batch path validates all selected rows against one current export and
  repairs them atomically. Native file sharing is used when available;
  cancellation leaves repair locked. Linked child writes stay parked until
  the parent sets sync. There is no automatic repair path.
- Superset cards overflowed the 402 px page by 13 px in the lb demo. After
  the layout change, the cards end at x=384 and the page scroll width is 402.
  At 320 px, content wraps inside the cards and the actions remain reachable
  by scrolling. Desktop width remains within the viewport.
- The full PWA, Edge Function, database, selected-column, and release-script
  gates passed locally before the batch-repair commit. The batch repair was
  independently reviewed with no concrete data-integrity defect found; the
  review confirmed nullable provenance is accepted by the trigger and linked
  child retry ordering is preserved. After commit `2939f91`, an independent
  rerun passed `npm run typecheck`, `npm run build`, and
  `npm test -- --configLoader runner --run` (90 test files, 1,074 tests).
  Independent review also passed the focused 69/69 outbox and OutboxSheet
  tests with `npm test -- --configLoader runner src/lib/outbox.test.ts
  src/components/OutboxSheet.test.tsx`. The affected installed iPhone's repair
  and post-replay server readback remain unverified.
  The plate-diagram and next-action complaints lack enough phone context for a
  confirmed fix.

## Affected phone evidence, later on 2026-09-30

The supplied Unsynced Writes screenshot shows **10 failed writes**, rather
than the five visible in the earlier report: seven set inserts with the exact
authored-load mismatch, two set voids refused by `set_voids` row-level
security, and one set note refused by `set_notes` row-level security. Both
policies require the referenced set to belong to the caller and to exist on
the server. The failed parent set inserts are a plausible cause of the three
dependent refusals, but the screenshot does not show set UUIDs. The previously
supplied export confirms the links. Do not treat the three as independent
permission bugs or retry them before the parent sets land.

The previously supplied queue export contains exactly those ten failed writes,
all queued by one owner in one session. Every void/note points to one of the
seven failed set IDs. The split-squat and calf-raise voids each target an
earlier copy in a correction pair, so successful recovery should leave five
of these seven sets live. The stored totals are 65.77, 34.02, 45.36, and
52.16 kg, nearly exactly 145, 75, 100, and 115 lb; their stale entered fields
are rounded kg values. A read-only live database check found the session
under the same owner, ended and not discarded, and found none of the seven set
IDs, their voids, or their note on the server. The phone outbox and saved
export contain those writes until they successfully replay.

## Typed-weight restoration, 2026-10-01 (`fix/queue-repair-typed`)

The user confirmed they typed pounds. Slice 3's repair marked the contradictory
authored pair unknown; it now restores the typed weight when it can be solved
exactly (`solveTypedLoad` / `repairAuthoredLoad` in `lib/setLoad.ts`, rule in
`docs/decisions.md`). The Outbox review shows "145 lb (was saved as 65.8 kg)"
per set before anything is sent. The procedure was rehearsed against the real
schema (`scripts/rehearse-queue-repair.mjs`, PGlite plus the full migration
chain) on the real export: 10 of 10 accepted, 5 live sets, each restored set
145/75/100/115 lb with `load_kg` unchanged, second replay a no-op. The old-build
queue shape (main) was loaded into IndexedDB and repaired end to end through the
real outbox (`outbox.oldQueue.test.ts`). Still NOT RUN: the repair on the phone
and the server readback by set UUID.

## Read-only server confirmation, 2026-09-30

The export SHA-256 is
`2dcec370efabc5530a82cc39890e65496c30b5ebbd960a587121bcc309d1d421`. Its
internal checks found 10 dead writes: seven unique sets, two voids, and one
note, all for one owner/session; every child targets one of the exported sets.
A read-only production query found 0 of the 7 set UUIDs, 0 of the 2 voids, and
0 of the note on the server. It found the corresponding session ended and not
discarded. This confirms the exported writes have not landed; it does not
confirm recovery. Post-replay phone queue count and server readback by UUID:
**NOT RUN**.

## Current phone gate, 2026-09-30

The affected iPhone still reports **10 failed writes**, unchanged from the
earlier screenshot. The previously supplied export has been analyzed. The
batch repair UI requires a current saved queue export and review on the phone;
there is no request to upload that export to us. The count alone does not
establish UUID or payload identity. The old export's pre-replay server query
found none of its seven set UUIDs, two voids, or note. Repair/replay outcome
and post-replay phone count and server UUID readback remain **NOT RUN**.

## Status, 2026-10-01

Deployed 2026-10-01 at `5a6f97c` (`deploy.yml` run 36938114881: migrations,
edge functions and Pages all succeeded). The owner chose to deploy and repair
on the phone (this resolves the open decision in `docs/deploy.md`, "Version D
release"). The owner ran the Outbox repair on the phone after the deploy and
reports the failed writes repaired. Server readback by set UUID
(`v_live_sets` for the session; expect 5 rows with `entered_unit` 'lb' at 145,
75, 100 and 115) is **NOT yet confirmed**, so the data is repaired by the
owner's report only.
