-- ST-164 (B-11): the re-pull decision for synced-table changes that merged
-- on main before the sync migrations deploy.
--
-- 20261208130000_evidence_policy added guardrail_overrides.basis (stream
-- my_plan) with a constant default. In production that migration applies
-- before the sync migrations (deploy pushes with --include-all), so the
-- initial registry already sees the column and no device holds a cursor from
-- before it: no re-pull. A fresh database replays the chain in file order,
-- sync first, and the recorded my_plan shape is stale until this runs;
-- validate-db fails while any stream's shape is undecided.
--
-- Dated after 20261208130000 on purpose: a decision runs after the change it
-- decides. From here on, a migration that changes a synced table's columns
-- ends with its own sync.stream_changed (AGENTS.md; sync contract §9).
select sync.stream_changed('my_plan', false,
  'guardrail_overrides.basis (20261208130000) applied before sync in production; no cursor predates it');
