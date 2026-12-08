---
status: active
---
# Listening and adaptation loop (ST-100)

- **Branch:** `feat/listening-adaptation`
- **Spec:** `docs/superpowers/specs/2026-12-06-adaptive-training-design.md` (listening, adaptation, light-touch wellbeing, §17)
- **Linear:** ST-100

## Scope

1. `adaptation_proposals` table, trigger, RLS, `v_adaptation_proposals`, `v_active_adaptations` (20261207080000).
2. Listening views: `v_strength_session_load`, `v_endurance_session_load` (split for EB-19), `v_weekly_session_load`, `v_training_gaps`, `v_wellbeing_signals`, `v_checkin_tag_counts`, `v_event_ask_today` (20261207080100).
3. MCP tools: `get_adaptation_evidence`, `propose_deload`, `propose_adjustment`, `get_adaptation_proposals`, all owner-scoped.
4. Coach context: an ADAPTATIONS section (names and dates only) in the server-built block, `supabase/functions/coach/context.ts`.
5. validate-db checks, tool tests, context tests, write inventory.

## Seams (not built here)

- ST-97 guardrail engine plugs into `GuardrailEngine`.
- Resting-HR/HRV flag over `wellness_daily` (landed with PR #51): closed by TP-4 (ST-123); the listening evidence reads `v_wellness_signals`.
- Arming `red_flag` / `stage_check` asks; push or native delivery.
- Proposals driven by coach memory extraction.
- Confirm/dismiss surface (`ST-100-CONFIRM`, docs/decisions.md): native app, later release.
