-- E-B (ST-96, ST-109): passive wellness and scale bodyweight.
--
-- wellness_daily is three measurements a day from the watch: resting heart
-- rate, overnight HRV, sleep duration. NEVER a composite: no sleep score, no
-- body battery, no readiness. Subjective and objective recovery signals move
-- independently, and a composite hides which one moved (AGENTS.md, subjective
-- capture). A flag that wants them reads the columns.

create table wellness_daily (
  user_id      uuid not null references auth.users (id) on delete cascade,
  -- The athlete's calendar day as the SOURCE dated it (Garmin's calendarDate).
  day          date not null,
  source       text not null check (source in ('garmin')),
  origin       text not null references data_origin_policy (origin),
  resting_hr   smallint check (resting_hr between 20 and 250),
  -- Overnight average RMSSD, ms, as the watch reports it.
  hrv_overnight_ms numeric(6,1) check (hrv_overnight_ms > 0 and hrv_overnight_ms < 1000),
  sleep_s      int check (sleep_s between 0 and 86400),
  source_device text check (source_device is null or length(source_device) <= 120),
  fetched_at   timestamptz not null default now(),
  primary key (user_id, day, source)
);

comment on table wellness_daily is
  'Resting HR, overnight HRV and sleep duration per day, from the watch. '
  'Measurements, each nullable (unknown, never zero). Never a composite score.';

alter table wellness_daily enable row level security;
create policy wellness_daily_select on wellness_daily
  for select to authenticated using (user_id = auth.uid());
-- Written by the sync only.

-- Scale bodyweight goes through the bodyweight PATH, not a new home: the
-- existing table gains provenance, and v_bodyweight stays the one read (ST-109:
-- "never a third home"). A weigh-in typed in the app is origin 'manual' with
-- no external id, exactly what every existing row already is.
alter table bodyweight_log
  add column origin text not null default 'manual' references data_origin_policy (origin),
  add column source_device text check (source_device is null or length(source_device) <= 120),
  -- The source's own sample id: the idempotency key for a re-sync.
  add column external_id text check (external_id is null or length(external_id) <= 80);

-- A full constraint, not a partial index: the sync's upsert names only the
-- columns (ON CONFLICT (user_id, origin, external_id)), and Postgres cannot
-- infer a partial index from that. NULLs stay distinct, so every typed row
-- (external_id null) is still legal.
alter table bodyweight_log
  add constraint uq_bodyweight_external unique (user_id, origin, external_id);

comment on column bodyweight_log.origin is
  'manual for a weigh-in typed in the app; garmin_api for a scale reading the '
  'sync imported. Provenance is not editable by the client.';

-- The client may keep writing exactly what it writes today, and may still fix
-- or delete a reading (a mistyped 700 kg, or a scale that weighed the dog).
-- It may not claim a reading came from a scale. Deleting an imported reading
-- is allowed and the next sync will bring it back: fix it on the scale's side.
create or replace function bodyweight_client_provenance() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if auth.uid() is null then
      return new;   -- the sync (service role)
    end if;
    if tg_op = 'INSERT' then
      if new.origin <> 'manual' or new.external_id is not null or new.source_device is not null then
        raise exception using errcode = 'insufficient_privilege',
          message = 'imported bodyweight comes from the sync';
      end if;
    elsif new.origin is distinct from old.origin
       or new.external_id is distinct from old.external_id
       or new.source_device is distinct from old.source_device then
      raise exception using errcode = 'insufficient_privilege',
        message = 'bodyweight provenance is not editable';
    end if;
    return new;
  end
  $$;

create trigger bodyweight_log_provenance
  before insert or update on bodyweight_log
  for each row execute function bodyweight_client_provenance();

-- Same five columns in the same order (dependent views keep working), two
-- appended: where the figure came from and on what.
create or replace view v_bodyweight with (security_invoker = true) as
select b.user_id, b.measured_at, b.weight_kg, 'log'::text as source, b.id as source_id,
       b.origin, b.source_device
from bodyweight_log b
union all
select s.user_id, coalesce(s.ended_at, s.started_at), s.bodyweight_kg, 'session'::text, s.id,
       'manual'::text, null::text
from sessions s
where s.bodyweight_kg is not null
  and s.discarded_at is null;

comment on view v_bodyweight is
  'Every bodyweight figure: the standalone log (typed or imported from a '
  'scale, told apart by origin) and sessions. source says which table, origin '
  'which path, source_device which scale. The one read for bodyweight.';

-- The model sees only readings whose origin is model-eligible for that athlete
-- (20261207020000). v_bodyweight stays the owner's complete read; this is the
-- model-facing subset, and every model-facing digest reads it instead.
create or replace view v_bodyweight_model with (security_invoker = true) as
select v.*
from v_bodyweight v
where origin_model_eligible(v.user_id, v.origin);

comment on view v_bodyweight_model is
  'v_bodyweight restricted to origins the athlete''s model may use. Feeds '
  'v_trend_digest (get_trends, the coach''s TRENDS line). A Garmin scale '
  'reading is here only after an override clears garmin_api.';

-- v_trend_digest's bodyweight CTEs (users, bw_latest, bw_7d, bw_28d) read
-- v_bodyweight. Rewritten from pg_get_viewdef so nothing else in the view
-- moves: every reference to v_bodyweight becomes v_bodyweight_model.
do $$
declare
  def text := pg_get_viewdef('public.v_trend_digest'::regclass, false);
  fixed text;
begin
  fixed := regexp_replace(def, '\mv_bodyweight\M', 'v_bodyweight_model', 'g');
  if fixed = def then
    raise exception 'v_trend_digest no longer reads v_bodyweight; revisit this migration';
  end if;
  execute 'create or replace view public.v_trend_digest with (security_invoker = true) as ' || fixed;
end
$$;
