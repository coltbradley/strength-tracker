-- ST-82 lints for the Garmin data foundation (20261207020000 to 020400): those
-- migrations were written before scripts/advisor-lints.test.mjs existed, so
-- their foreign keys had no covering index and their policies called
-- auth.uid() per row. Same treatment as 20261207054000: one covering index per
-- foreign key (leading columns equal the key's, in order), and each policy's
-- expression with auth.uid() wrapped as (select auth.uid()). ALTER POLICY keeps
-- the command, roles and mode; the meaning is unchanged. Numbered after
-- 20261207054000 rather than beside 020400 so the advisor-lints equivalence
-- test (which replays the chain before 051000 as its baseline) still compares
-- these policies in their original, unwrapped form.

-- Covering indexes for foreign keys.
create index if not exists activities_origin_idx on public.activities (origin);
create index if not exists activity_laps_activity_user_idx on public.activity_laps (activity_id, user_id);
create index if not exists activity_streams_activity_user_idx on public.activity_streams (activity_id, user_id);
create index if not exists bodyweight_log_origin_idx on public.bodyweight_log (origin);
create index if not exists data_origin_overrides_origin_idx on public.data_origin_overrides (origin);
create index if not exists wellness_daily_origin_idx on public.wellness_daily (origin);

-- Policies: auth.uid() evaluated once per statement.
alter policy activity_laps_select on public.activity_laps
  using ((user_id = (select auth.uid())));
alter policy activity_streams_select on public.activity_streams
  using ((user_id = (select auth.uid())));
alter policy data_origin_overrides_select on public.data_origin_overrides
  using ((user_id = (select auth.uid())));
alter policy integration_status_select on public.integration_status
  using ((user_id = (select auth.uid())));
alter policy wellness_daily_select on public.wellness_daily
  using ((user_id = (select auth.uid())));
