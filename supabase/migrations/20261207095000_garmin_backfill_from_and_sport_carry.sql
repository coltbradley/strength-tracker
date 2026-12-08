-- E-B review round 4, as a new migration (the two it amends are applied).

-- A repeated wellness backfill must not restart a range already in flight: the
-- first day as asked for is kept beside the next day still to fetch. A request
-- whose start is on or after it keeps the checkpoint; only an earlier start
-- widens the range.
alter table integration_status add column if not exists wellness_backfill_from date;
comment on column integration_status.wellness_backfill_from is
  'First day of the pending wellness backfill as asked for; null when none is '
  'pending. A repeated request starting on or after it keeps wellness_backfill_next.';

-- Sport the owner corrected before canonical_sport() existed. Before
-- 20261207020100 `sport` held the source label and the owner could edit it;
-- the old matcher grouped rows only when their labels matched
-- case-insensitively, so inside a group a member whose label differs from the
-- canonical row's was edited after matching: the owner's correction. The
-- re-rank recomputed the canonical row's sport from its sport_raw and dropped
-- it. Carry it back, but only onto a canonical row whose sport is still the
-- mapped one (n.sport = canonical_sport(n.sport_raw)), so a correction made
-- since is never overwritten. Safe to run again: the second pass finds nothing.
-- sport-carry:begin (validate-db EB-28 runs this block against seeded rows)
with src as (
  select distinct on (n.id) n.id as canonical_id, h.sport as carried
    from activities n
    join activities h on h.duplicate_of = n.id and h.user_id = n.user_id
   where n.duplicate_of is null
     and n.discarded_at is null
     and lower(h.sport_raw) is distinct from lower(n.sport_raw)
     and h.sport is distinct from n.sport
     and n.sport is not distinct from canonical_sport(n.sport_raw)
   order by n.id, h.created_at, h.id
)
update activities n
   set sport = s.carried
  from src s
 where n.id = s.canonical_id;
-- sport-carry:end
