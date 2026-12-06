-- The PWA must use the same account-local day as v_coach_spend_daily.
-- This one-row read exposes no other owner's clock and changes no billing cap.
create view public.v_coach_spend_clock with (security_invoker = true) as
select auth.uid() as user_id,
       (now() at time zone public.app_tz(auth.uid()))::date as day
where auth.uid() is not null;

grant select on public.v_coach_spend_clock to authenticated;
comment on view public.v_coach_spend_clock is
  'Current authenticated account day, using the timezone of the spend rollup.';
