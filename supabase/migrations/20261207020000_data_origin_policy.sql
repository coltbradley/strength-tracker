-- E-B (ST-96): where a measurement came from decides whether the model may
-- see it. Spec: docs/superpowers/specs/2026-12-06-adaptive-training-design.md
-- sections 3.3, 12 and 13; decisions.md 2026-12-06.
--
-- An ORIGIN is the legal path a value took to reach us, not the device that
-- recorded it. The same run on the same watch can arrive as:
--   garmin_api    pulled from Garmin's API (Personal now, Starter later). Garmin
--                 restricts onward transfer, so it stays out of the model until
--                 Garmin answers in writing, per athlete.
--   athlete_file  a file the athlete supplied themselves: USB from the watch,
--                 Export Original, their account archive, a GPX from another
--                 device. Their own data.
--   manual        typed into this app.
--   intervals_icu / strava   the two retired adapters. Rows they wrote stay,
--                 and stay out of the model: intervals.icu relays Garmin data,
--                 and Strava's terms keep its data from AI use.
--
-- The policy is deployment-wide; a per-athlete OVERRIDE records a decision
-- about one person (the owner's own Garmin data may reach the coach,
-- 2026-12-06). The override is a data row an operator inserts, never a
-- migration literal: a user id in a public repository is a needless pointer.

create table data_origin_policy (
  origin          text primary key
                  check (origin ~ '^[a-z][a-z0-9_]{1,39}$'),
  model_eligible  boolean not null,
  -- Shown wherever a value of this origin appears (spec 3.3: attribution with
  -- source and device). Plain text, read by people and by the model.
  attribution     text not null check (length(attribution) between 1 and 200),
  -- Informational for now: no job deletes anything on this basis.
  retention_days  int check (retention_days is null or retention_days > 0),
  note            text
);

comment on table data_origin_policy is
  'origin -> whether a value may reach the model, the attribution to show, and '
  'retention. Read by v_activity_model_eligibility and the MCP read tools. '
  'Per-athlete exceptions live in data_origin_overrides.';

insert into data_origin_policy (origin, model_eligible, attribution, note) values
  ('garmin_api',    false, 'Garmin',
   'Off until Garmin confirms AI use in writing; per-athlete overrides record exceptions.'),
  ('athlete_file',  true,  'Your own file',
   'Uploaded by the athlete (USB, Export Original, archive, another device).'),
  ('manual',        true,  'Entered by you', null),
  ('intervals_icu', false, 'intervals.icu',
   'Retired adapter (2026-12-06). Relayed Garmin data; follows Garmin policy.'),
  ('strava',        false, 'Strava',
   'Retired adapter (2026-12-06). Strava data cannot reach the coach.');

alter table data_origin_policy enable row level security;
-- Everyone may read the policy (the app shows attribution); nobody writes it
-- through PostgREST. A change is a migration or an operator statement.
create policy data_origin_policy_select on data_origin_policy
  for select to authenticated using (true);

create table data_origin_overrides (
  user_id        uuid not null references auth.users (id) on delete cascade,
  origin         text not null references data_origin_policy (origin),
  model_eligible boolean not null,
  -- Why, in words a person can audit later ("owner decision 2026-12-06").
  reason         text not null check (length(reason) between 1 and 300),
  decided_at     timestamptz not null default now(),
  primary key (user_id, origin)
);

comment on table data_origin_overrides is
  'A decision about ONE athlete''s data of one origin, overriding the '
  'deployment default. Written by an operator (service role), readable by its '
  'owner. Example: the owner''s own Garmin data may reach the coach.';

alter table data_origin_overrides enable row level security;
create policy data_origin_overrides_select on data_origin_overrides
  for select to authenticated using (user_id = auth.uid());
-- No insert/update/delete policies: a switch its subject can flip is not a
-- decision about whether a third party's terms allow something.

-- The one answer to "may the model see this person's data of this origin".
-- SECURITY INVOKER: asked as an authenticated user it can only read that
-- user's own override, so asking about somebody else yields the default.
create or replace function origin_model_eligible(p_user uuid, p_origin text)
  returns boolean
  language sql stable
  set search_path = public, pg_temp
  as $$
    select coalesce(
      (select o.model_eligible from data_origin_overrides o
        where o.user_id = p_user and o.origin = p_origin),
      (select p.model_eligible from data_origin_policy p where p.origin = p_origin),
      false)   -- an origin nobody wrote a policy for is not eligible
  $$;

comment on function origin_model_eligible(uuid, text) is
  'Override for this user, else the deployment policy, else false. Unknown '
  'origins are never eligible.';
