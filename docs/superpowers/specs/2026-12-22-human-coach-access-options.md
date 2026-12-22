---
status: active
---

# Human coach access: options for the owner

- **Branch:** `claude/inspiring-fermat-t2vvdg`
- **Status:** Proposal. Nothing here is built or approved.
- **Question (owner, 2026-12-22):** how can coaches be part of this?

## Today

- The coach has no account. The athlete pastes screenshots of the plan, Claude
  parses them, and the athlete confirms the result.
- A human coach's program is protected: the engine warns about it and never
  rewrites it (adaptive training design, §2).
- Row-level security shows every row to its owner and nobody else.
- The AI coach is separate. It reads activities, wellness, load and fuelling
  through the MCP tools, less anything whose origin may not reach a model.
  GPS routes never reach it.

The September roadmap ruled out shared coaching for the friend beta, so any
option past A reverses that and needs a decision entry.

## Options

| | What the coach gets | What it costs |
| --- | --- | --- |
| **A. Report** | A PDF or page the athlete exports and sends: the week's lifts, runs, notes and signals they tick | Small. No accounts, no new access rules. Goes stale as soon as it is sent |
| **B. Read-only access** | Their own sign-in, seeing the athletes who invited them | Medium. A grants table, and a second allowed reader on every shared table |
| **C. Read, and propose** | B, plus drafting programs that land unconfirmed | Large. B, plus coach-authored drafts in the plan functions |

**Recommended: A now, then B if a real coach asks to log in. C only after B has
been used.** A is quick, and it is the only one that gives
nobody a standing way into the data.

## If B is built, the rules it would follow

1. **The athlete invites and revokes.** Access ends at once on revoke; every
   read is checked against a live grant, never a cached one.
2. **Shared by category, each off by default:** strength log; plan;
   activities; wellness and bodyweight; injuries and pain. REDs screening,
   cycle data and conversations with the AI coach are never shareable.
3. **GPS routes stay owner-only.** Sharing activities does not share where the
   athlete lives and runs.
4. **Reading only.** The training record is written by the athlete's own app.
5. **The boundary is Postgres,** through one `can_read(owner, category)`
   function in the select policies, with `validate-db` tests for: no grant,
   wrong category, revoked, and a coach's other athletes.
6. **A coach's MCP token still reads only the coach's own rows.** The MCP
   server bypasses row-level security, so it is the easiest place to leak.
7. **Garmin data shown to another person** needs Garmin's terms checked first.

## Decisions needed

1. A, B or C?
2. Is there a particular coach in mind, and for lifting, running or both?
3. Are the never-shareable items in rule 2 right?
