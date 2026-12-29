# MCP server identity and the in-app coach

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## MCP identity

- Identity: the MCP server has NO auth.uid() (it authenticates with a bearer
  token, not a session) and runs as the service role, which bypasses RLS. The
  token IS the identity: `mcp_tokens` maps its SHA-256 to a user, and every
  tool must filter and stamp `db.ownerId` itself. A client that signed in
  instead sends a Supabase OAuth access token; `lib/oauth.ts` accepts it ONLY
  when it carries `client_id` (a plain session JWT is refused, because this
  server bypasses RLS) and its `aud` is `authenticated` or this server's own
  URL (decisions 2026-12-27, ST-36), and verifies it with `auth.getUser`, yielding the same
  `Caller`. Dynamic client registration is open; the gate is the lifter's
  sign-in plus Allow on `/oauth/consent`. Build the `Db` handle per
  request (`dbFor`); NEVER cache it or anything derived from a user id at
  module scope — edge isolates are reused across callers, and that is how one
  person's data reaches another. The connection may be cached; the identity
  may not.

## The per-turn context block

- The per-turn CONTEXT BLOCK carries today in full and THIS WEEK a line at a
  time: state, label, exercise names and the day's id. Names only, no sets or
  loads, because a whole week of prescriptions costs several times as much on
  every turn to answer a question asked once. The id rides along because it is
  unguessable and was the last remaining reason to call `get_program` before
  editing a day. A DRAFT is rendered ahead of every date check so a day nobody
  wrote never reads as one they failed to do, and where completion cannot be
  checked a past day reads PAST rather than MISSED: not knowing is not failing.
  The separator is a field separator, not an envelope, which is what stops an
  exercise name closing anything.
- Since ST-88 step 9 the block is built ON THE SERVER, in
  `supabase/functions/coach/context.ts`, from the database, so the native apps
  get the same coach with no PWA. Every read filters `user_id` in code (the
  coach's handle is the service role); `context.test.ts` fails an unscoped
  query. Injuries come only from the confirmed-only views, never
  `symptom_episodes` or `v_injury_proposals`; the season and phase only from
  `v_phase_state`; recent training only as `v_weekly_summary` counts. The block
  is capped (`CONTEXT_CHAR_LIMIT`) and ordered by priority: standing facts,
  injuries, profile, the running session and today's plan first, so a cut costs
  the season, counts, trends, observations and week lines before any of them. A
  section whose read fails says so; it is never rendered as "none". The views
  join `exercises` by id with no visibility check, so every exercise the block
  names passes the `canSeeExercise` rule first (shared rows, or the caller's own
  custom rows); another account's custom exercise is shown as outside their
  library, and a failed check fails the section closed. The client sends only `unit` and `week_starts_on`
  (closed values); an older PWA's own envelope is accepted and stripped
  (`lib/legacyContext.ts`), never trusted or recorded. It is built after the
  quota reservation and FINISHED, under a deadline (`CONTEXT_TIMEOUT_MS`),
  before the turn's token is minted or the provider-start marker written, so a
  worker that dies mid-read leaves only a reclaimable reservation. It is
  attached only to the model's copy of the latest turn,
  so `record()` stores what the lifter typed.
- The block also carries the TRAINING STATE (TP-8): `coach_state(p_user)`,
  the same versioned JSON MCP `get_training_state` returns, one field per
  line in the spec's order. It sits after the prose and before the week lines.
  - Numbers come from the engine. The coach chooses among `allowed_today` and
    never writes outside an action's range.
  - The document withholds what `data_origin_policy` keeps from the model and
    is capped at 4 KB in SQL, with the cut sections named under `truncated`.
  - It never carries the screening answers. `safety` is `coach_safety`
    without them, and in the block it points at the SAFETY section rather
    than repeating it.
  - Exercise ids in it pass `hiddenExerciseIds`, and an entry naming a
    hidden one is dropped: an id is a slug of its name. An outcome naming
    one anywhere in its measures is dropped whole, never edited.
  - `outcomes` is the last three measured adaptations, frozen as the
    check-back job stored them, or `none`. Over 4 KB they go right after the
    citation text, the older ones first (#188).
  - `not_yet` is the athlete's standing Not yet to moving on from a current
    phase, read by the rule Today's row 7 reads (`phase_not_yet_on`), and
    never cut. The coach does not propose advancing from a listed phase
    unless they ask. Where the phase's gate results are withheld, it carries
    the Not yet said in the phase's current run (#206).
  - `fuel` is `coach_fuel`, whole: the last long runs as reported and the
    gut-training target when one is active, read and never recomputed, with
    what the model may not read withheld in SQL. The target's rules join
    `evidence`. Over 4 KB it is cut whole right after the outcomes; its empty
    form is never cut (#205).
  - Both readers refuse a `state_version` they do not know.
  (decisions.md 2026-12-09.)
- Not yet: the spec's live-state payload (sets still queued on the device).
  The block shows the sets that have reached the server and says so. Taking
  set data from the client needs its own validation and bounds; it is a
  follow-up, not a reason to trust a client-built block again.

## resolve_exercises vs search_exercises

- `resolve_exercises` resolves MANY names in one call and `search_exercises`
  explores. One real turn spent 37 seconds on six sequential searches for names
  the model already knew. The batch tool is a wrapper over the search tool's
  matching and ranking, never a second matcher: two tools disagreeing about
  which "incline press" is meant would be worse than the latency. Its one extra
  tier is exact-name-before-alphabet, because naming ONE match is its job.

## coach_memory

- `coach_memory` holds standing facts about the person (injury, constraint,
  preference, context) — not goals, which `goals` measures against real sets.
  It reaches the coach through the per-turn CONTEXT BLOCK, never a tool call:
  memory that must be fetched is memory that gets forgotten. It is deletable,
  unlike the training record, because a fact that stopped being true makes
  every future answer worse — but not by the in-app coach, which reads
  untrusted files (§ Coach: disabled tools).
  It is also WRITTEN off the response path. `remember` still exists, but the
  coach never called it once in a real 13-turn conversation that stated two
  standing facts, and the eval reproduced that with two different models: an
  in-band tool call competing with answering someone at a rack always loses.
  A Haiku pass after the turn does it instead
  (`supabase/functions/coach/memory-extract.ts`), reading the LIFTER's message
  only — never the assistant's words, never an attachment, and never the
  `<current_context>` block, which opens with the memory this pass wrote.
  `source` says which path a row came from and `source_turn_id` which message,
  so the app can show a fact nobody mentioned in chat and offer to delete it;
  `source` carries that one fact and nothing may branch on it for ownership.
- The person sees, corrects and deletes these themselves on the iPhone
  (Settings, What the coach remembers; #94,
  `native/Packages/Sources/StrengthSync/CoachMemory.swift`), directly under
  the owner policies. Online only: never queued, never saved on the phone. A
  write names the `updated_at` that was on screen, so it cannot replace a
  newer wording, and a read that failed is never shown as nothing remembered.

## Who gets the in-app coach

- Who gets the in-app coach is THREE gates and all must pass: the door and the
  switch, which are the operator's, and the person's own yes (next bullet).
  `COACH_ALLOWED_USERS` is the door: an env var, checked before any database
  read, unset returns 503 (the coach is not configured), and it exists so an
  open sign-up cannot mint accounts that spend the deployment owner's
  Anthropic key. Production must set the secret. `coach_access`
  (20260907020000) is the switch: one row per person, NO ROW MEANS ON so it
  changed nothing when it landed, with a `reason` written for the person to
  read. It is not a column on `user_config` because that table has an owner
  UPDATE policy and a switch its subject can flip is not an administrative
  control; it has a select policy for the owner and NO insert/update/delete
  policies, the `push_config` pattern. `coach_enabled(uuid)` is SECURITY
  INVOKER on purpose, so asking about somebody else reads nothing through RLS
  and returns the default rather than their real answer. Only `authenticated`
  and `service_role` may execute it; anon kept EXECUTE through PUBLIC until
  20261209210000 revoked that too (ST-55, BE-100). The PWA reads the switch only
  to hide the chat entrance and treats every uncertain answer as ON, because
  the edge function is the boundary; a read that FAILS there is a 503, never a
  403, since "we could not find out" is not "no". The MCP server is untouched
  by this: a switched-off person still reads and writes their own log from
  Claude Desktop.
- `coach_consent` (20261224000000, ST-172) is the person's own answer to what
  the coach sends to Anthropic and who can read it: one row per account,
  written by them under RLS, no delete policy (taking a yes back is a no). NO
  ROW IS NOT A YES. `coachConsent` (`supabase/functions/coach/lib/consent.ts`)
  is the boundary and every path that would send a person's text asks it: a
  turn without a yes is a 403 with `code: coach_consent_declined` or
  `coach_consent_unanswered` before any quota is reserved, and
  `/coach/checkin-memory` reads nothing. A new path that sends a person's text
  to a model must ask it too. The one exception is an account with a past
  `kind = 'turn'` row and no answer, which keeps working, because iPhone
  builds from before ST-172's screen cannot ask; it goes when those builds have
  expired. The iPhone asks with the same words, version and row
  (`StrengthSync/CoachConsent.swift`; `scripts/coach-notice.test.mjs` compares
  them), reads the answer from the server each time the coach opens and never
  keeps it on the phone. A `coach_consent_*` refusal brings the notice back with
  the message still in the composer. In the PWA a
  failed read of the answer is neither yes nor no: it opens nothing and says
  it couldn't check. The notice (`CoachConsentSheet.tsx`) must stay true:
  sending a new kind of data means new words in both apps and a higher
  `COACH_NOTICE_VERSION`, which asks everyone again.

## The coach (supabase/functions/coach)

### Coach: model and tool surface

- An edge function calling the Anthropic API with `claude-sonnet-5` at effort
  `medium`, giving it
  the EXISTING MCP server as its tool surface via the MCP connector. One
  authorization boundary, not two. The API key is a Supabase secret and never
  reaches the browser; the caller authenticates with their Supabase session.

### Coach: per-turn tokens

- The MCP connector needs a plaintext bearer and `mcp_tokens` stores only
  digests, so the function mints one per turn with a short `expires_at` and
  revokes it in the `finally` rather than leaving a live credential to time
  out; the TTL is the backstop for a function that dies mid-turn. Permanent
  tokens (anything a person pastes into a client) have `expires_at` NULL and
  must keep working untouched.
- The per-turn token also carries the turn's `prompt_version` and `model_id`
  (TP-9). The MCP server reads them with the token and stamps them on any
  proposal the turn makes (an adaptation, a season draft, a phase change or a
  zone set, #189). A long-lived token cannot carry them
  (CHECK `mcp_tokens_provenance_short_lived`), and an OAuth client has none.
  So a proposal from Claude Desktop or any other client stores NULL: the
  server does not know which model is behind it and never guesses.

### Coach: proposal provenance (TP-9)

- A proposal records how it was made, written by the server at insert and
  never by the model:
  - the training state's fingerprint: SHA-256 of `coach_state`'s canonical
    JSON, the raw document. The turn's log line carries the same hash for the
    document its block was built from;
  - the prompt version and the model, from the token;
  - the allowed actions it was checked against and the one it chose;
  - the evidence ids it cites (`evidence_ids`, required). Each is an item id
    from `get_adaptation_evidence`, a rule in its evidence, a rule id the
    training state lists, or a rule bounding the chosen action, and each must
    be present in what the proposal freezes (CHECK `adaptation_evidence_cites`).
- The same record is on every other proposal the server writes (#189):
  `season_proposals` (`propose_season`), `phase_transitions`
  (`propose_phase_change`) and `zone_sets` (`propose_zone_set` and the nightly
  `propose_zone_set_candidates()`) store the fingerprint and the prompt and
  model (`lib/provenance.ts` `proposalProvenance`). A phase change also cites
  `evidence_ids` through the same `checkCitations`: a gate in its frozen gate
  evaluation (`gate_evidence`), a warned rule, or a training-state rule
  (CHECK `phase_change_evidence_cites`). None of the three has an allowed
  action to choose, so none stores `allowed_actions`. The guards pin every
  column once written. An athlete's own phase change or anchor carries none,
  and an engine row carries no prompt or model.
- The nightly job is SQL, so it fingerprints with `state_doc_sha256()`, which
  writes `canonicalJson`'s exact bytes. validate-db imports
  `lib/trainingState.ts` and fails if the two hashes ever differ. Change both
  together, or neither.
- A state that cannot be read refuses the proposal rather than storing it
  without its fingerprint.
- Every proposal is checked against the safety holds on each side it changes
  (`lib/provenance.ts` `allowedActionsEngine`), so the stored `guardrail` is
  the engine's answer, never `not_evaluated`.
- Outcomes reach the model only as frozen rows: the last three in the
  training state (`coach_state`, #188) and every one through
  `get_adaptation_proposals`, with every entry that names a hidden exercise
  dropped. decisions.md 2026-12-09 has the measurement set.

### Coach: disabled tools

- The coach's tools are a POSITIVE allowlist at the connector (ST-39, BE-055;
  decisions.md 2026-12-09). The request's `mcp_toolset` is off by default
  (`default_config: { enabled: false }`), turns on each tool in
  `COACH_ALLOWED_TOOLS` and names each one below off too. A tool the MCP
  server registers later is off for the coach until someone adds it with a
  reason; Claude Desktop gets it at once. Before 2026-12-09 this was a
  deny-list and a new tool was on for the coach unless somebody remembered
  to turn it off, which is how `forget` was found on.
- `delete_program`, `delete_exercise` and `update_exercise` are disabled for
  the coach at the connector layer. Claude Desktop keeps them. Also off for the
  coach: `set_training_plan`, `confirm_training_plan` (strategy is a desk
  decision) and `confirm_program` (the coach drafts; a person confirms outside
  the in-app coach). `upsert_program` stays on, since drafts land unconfirmed.
  The destructive and shared-row tools also refuse ephemeral coach tokens in
  code, not only at the connector. The first two
  are destructive; the third writes OTHER PEOPLE's data, because the library is
  SHARED and renaming a seeded row puts that name in every other account's
  model context — and a screenshot the coach is asked to parse is exactly the
  untrusted input that would ask for it. Turning a tool off converts "the
  prompt says ask first" into something an injected instruction cannot reach.
  `upsert_program` stays, because drafting a plan is the job and unconfirmed is
  a real gate, if a softer one.
- `forget` and `update_memory` are off too, and refuse ephemeral tokens in
  code (ST-140). Every later answer reads standing memory, so deleting or
  rewording an injury is the same harm as deleting a program, and injected
  text could ask for either. `remember` stays on: it only adds a line, which
  cannot remove the fact beside it. The lifter's in-chat correction lands
  additively (`remember`, and the extraction pass); the stale fact is deleted
  by the person on the iPhone's memory screen (#94) or by a client with a
  long-lived token. That screen is no reason to turn either tool on.
- `set_race` is on, and is reviewed as destructive only because `confirm_change`
  replaces a value (2026-12-28). It writes the athlete's own `events` row, a
  plain fact as `set_goal`'s is: it deletes nothing, reaches no other account,
  and a value told before changes only after they were shown was and now. Its
  strategy sibling `set_training_plan` stays off.
- Spec 4.3 of the training picture turns `confirm_zone_set` off for the coach.
  No such tool exists: `zone_sets` accepts a confirmation only from the
  athlete's own session, so `propose_zone_set` stays on and only proposes
  (TP-6; `coachSurface.test.ts` fails if a zone-set confirm tool appears).
- Both lists live in `supabase/functions/coach/lib/disabledTools.ts` (the
  name predates the allowlist), each entry with its reason.
  `mcp-server/lib/coachSurface.test.ts` fails when a registered tool is in
  neither list or in both, when a listed name is not a registered tool (the
  connector ignores an unknown name), when an allowed destructive tool is not
  in `COACH_REVIEWED_DESTRUCTIVE_TOOLS`, and when a tool the allowlist does
  not name would be offered. So a new tool forces a decision in CI, and until
  the coach function deploys with it listed the connector default keeps it
  off (the MCP server and the coach deploy separately).

### Coach: uploads and rendering

- Uploaded files are JSON-encoded with their provenance, never wrapped in a
  concatenated delimiter a CSV could close from the inside. Model output is
  rendered to ELEMENTS, never `dangerouslySetInnerHTML` — that path would turn
  prompt injection into script injection.

### Coach: turns, quota and record()

- A turn is completed and RECORDED whether or not the client is still
  listening, against a client-chosen `turn_id`, so closing the app mid-answer
  loses nothing. Quota is reserved up front via `reserve_coach_turn` (a
  placeholder row with that `turn_id`); `record()` updates that row in a
  `finally`, or an aborted turn is still billed against the reservation. A turn
  must not spend tokens until reservation succeeds. supabase-js returns a
  PostgREST error rather than throwing, so a failed final `record()` update was
  invisible and left caps wrong. The error is read now, a malformed `turn_id`
  is a 400 before any tokens are spent, a reused one is a 409, and a failed
  `record()` update is logged to Sentry without dropping the answer the lifter
  already read. Nothing the client sends is trusted by the checks that depend
  on its shape — `unit` is
  whitelisted to kg or lb before it reaches the SYSTEM prompt, attachment
  shapes are validated before their sizes are measured, and an over-length turn
  is a 413 rather than being dropped from the array.

### Coach: coach_usage logs content

- `coach_usage` records tokens, cost, latency, tools AND the prompt and
  response text. That last part is a product decision, not a technical detail:
  whoever runs the deployment can read the conversation. `COACH_LOG_CONTENT=off`
  disables it.

### Coach: memory extraction pass

- A second, cheap pass follows every turn: memory extraction on
  `claude-haiku-4-5-20251001` (`memory-extract.ts`). It runs in the same
  `finally`, AFTER `record()` and BEFORE `controller.close()` — after, because
  the turn's row is the quota and the client's way of recovering an answer and
  neither may wait behind another model call; before, because once the response
  body ends the platform may freeze the isolate and work started then may
  simply not happen. The UI clears on the `done` event, not on the close, so
  none of it is visible to the lifter. Every failure inside is caught, logged
  and sent to Sentry: an extraction that throws must never turn a good answer
  into an error, and must never fail invisibly to the operator either.
  Its tokens get their OWN `coach_usage` row, `kind = 'extraction'`. They count
  against the monthly TOKEN cap, which is right, and must not count against the
  daily MESSAGE cap, which is why `overLimit` filters the day window on
  `kind = 'turn'` — without that, shipping the pass halves everyone's
  allowance. `turn_id` stays null there (the unique index and the 409 check
  both belong to the turn's row). `COACH_MEMORY_EXTRACT=off` switches the pass
  off; `COACH_LOG_CONTENT=off` nulls its stored `response` exactly as it does a
  turn's, while the facts themselves still reach `coach_memory` — that switch
  is about what the OPERATOR can read, not about whether the lifter gets a
  memory.
