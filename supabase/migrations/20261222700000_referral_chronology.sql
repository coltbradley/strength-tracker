-- ST-58 (BE-114): a referral cannot be acknowledged before it was made.
--
-- red_flags took any three timestamps, so a row could say its referral was
-- acknowledged the day before the referral. Nothing writes these columns yet;
-- the owner's insert and update policies allow it.
--
-- Refused: referral_acknowledged_at earlier than referred_at.
-- Still allowed, on purpose:
--   * referred_at before reported_at. Someone seen last week may record the
--     flag today; reported_at is when the row was written, not the onset.
--   * an acknowledgement with no referral date: the date is unknown, so no
--     order is broken.
--
-- A trigger, not a CHECK. A CHECK, even NOT VALID, is judged on every later
-- update of a row, so an existing bad row would block an edit of its other
-- columns and the ON DELETE SET NULL of its episode. This judges a write only
-- when it sets or changes one of the two times. No column changes, so no
-- sync.stream_changed.

create or replace function public.refuse_referral_ack_before_referral()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE'
     and new.referred_at is not distinct from old.referred_at
     and new.referral_acknowledged_at is not distinct from old.referral_acknowledged_at then
    return new;
  end if;
  if new.referral_acknowledged_at < new.referred_at then
    raise exception 'a referral cannot be acknowledged before it was made'
      using errcode = '23514';
  end if;
  return new;
end
$$;

revoke all on function public.refuse_referral_ack_before_referral() from public, anon, authenticated;

create trigger red_flags_referral_order
  before insert or update on public.red_flags
  for each row execute function public.refuse_referral_ack_before_referral();

comment on function public.refuse_referral_ack_before_referral() is
  'ST-58: refuses referral_acknowledged_at earlier than referred_at. A referral '
  'dated before reported_at is a legitimate late entry and is allowed.';

-- What is already out of order: counted, never changed.
do $$
declare n bigint;
begin
  select count(*) into n from public.red_flags where referral_acknowledged_at < referred_at;
  raise notice 'ST-58: % existing red_flags row(s) acknowledge a referral before it was made', n;
end
$$;
