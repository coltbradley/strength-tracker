-- ST-87 spike, S3 server part: the mutation path's server half, minimal.
-- SPIKE CODE. Never merged as-is; the real thing is a numbered migration with a
-- decisions.md entry (spec §4 "The grants problem and its fix").
--
--   * app_mutator: NOLOGIN, not BYPASSRLS, owns no table. Owns the mutation
--     functions, so they run as definer WITHOUT bypassing RLS.
--   * mutations schema: not public, so the empty public-definer allowlist that
--     validate-db asserts stays empty.
--   * client_mutations: the ledger. Final results only. Commits in the SAME
--     transaction as the data, so a synced ledger row proves the data synced.
--   * sets.replaces_set_id: correction lineage (additive).

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'app_mutator') then
    create role app_mutator nologin;
  end if;
end $$;
alter role app_mutator nologin inherit nobypassrls;  -- roles are cluster-wide: pin the attributes
-- Finding: every existing policy is written `to authenticated`. A definer
-- function runs as its owner, so for RLS to apply AT ALL (rather than default
-- deny every row) app_mutator must be in the policies' role set. Policy
-- matching follows privilege INHERITANCE: with NOINHERIT the policies do not
-- apply and every write is refused (tried; test/mutations.test.mjs). So the
-- spike makes app_mutator an inheriting member of authenticated, which also
-- hands it authenticated's table grants until "Closing the old doors" revokes
-- them. Production should instead name app_mutator in each policy's TO list
-- (one migration) and give it only the grants it needs. See FINDINGS.md.
grant authenticated to app_mutator with inherit true;  -- PG16+: INHERIT is per grant

create schema if not exists mutations;
revoke all on schema mutations from public;
grant usage on schema mutations to authenticated;
grant usage on schema public, auth to app_mutator;
grant execute on function auth.uid() to app_mutator;

alter table sets add column if not exists replaces_set_id uuid references sets (id);

create table if not exists public.client_mutations (
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  mutation_id   uuid not null,
  name          text not null,
  version       int  not null,
  result        text not null check (result in ('accepted', 'rejected')),
  error_code    text,
  error_message text,
  created_at    timestamptz not null default now(),
  primary key (user_id, mutation_id)
);
alter table client_mutations enable row level security;
create policy client_mutations_select on client_mutations for select to authenticated
  using (user_id = auth.uid());
create policy client_mutations_insert on client_mutations for insert to authenticated
  with check (user_id = auth.uid());
-- authenticated may READ its ledger (it syncs down); only app_mutator writes.
grant select on client_mutations to authenticated;
revoke insert, update, delete on client_mutations from authenticated;

grant select, insert on client_mutations, sessions, sets, set_voids to app_mutator;

-- One entry point, one mutation per request. Returns
--   {"status": "accepted" | "duplicate" | "rejected", "code": ...}
-- Retryable failures RAISE (the client retries; nothing is cached).
create or replace function mutations.apply(envelope jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  uid  uuid := auth.uid();
  mid  uuid := (envelope->>'mutation_id')::uuid;
  nm   text := envelope->>'name';
  ver  int  := coalesce((envelope->>'version')::int, 1);
  a    jsonb := coalesce(envelope->'args', '{}'::jsonb);
  prior record;
  st   text;
  msg  text;
begin
  if uid is null then raise exception 'no identity' using errcode = '28000'; end if;

  select result, error_code into prior from client_mutations where user_id = uid and mutation_id = mid;
  if found then
    return jsonb_build_object('status', case when prior.result = 'accepted' then 'duplicate' else 'rejected' end,
                              'code', prior.error_code, 'replayed', true);
  end if;

  begin  -- subtransaction: a refusal rolls back the data, then we record it
    if nm = 'start_session' then
      insert into sessions (id, user_id, started_at, planned_workout_id)
      values ((a->>'id')::uuid, uid, coalesce((a->>'started_at')::timestamptz, now()), (a->>'planned_workout_id')::uuid);
    elsif nm = 'log_set' then
      insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps,
                        performed_at, entered_load, entered_unit, load_entry, rpe)
      values ((a->>'id')::uuid, coalesce((a->>'user_id')::uuid, uid), (a->>'session_id')::uuid, a->>'exercise_id',
              (a->>'set_index')::int, coalesce(a->>'set_type', 'working')::set_type, (a->>'load_kg')::numeric,
              (a->>'reps')::int, coalesce((a->>'performed_at')::timestamptz, now()),
              (a->>'entered_load')::numeric, (a->>'entered_unit')::load_unit, (a->>'load_entry')::load_entry_mode, (a->>'rpe')::numeric);
    elsif nm = 'correct_set' then
      -- Lock: SELECT ... FOR UPDATE is impossible here (RLS checks the UPDATE
      -- policy for row locks and `sets` deliberately has none). The void's
      -- primary key (set_voids.set_id) is the lock instead: a second device's
      -- correction blocks on the index entry, then fails 23505 once the first
      -- commits. That is exactly `already_corrected`.
      begin
        insert into set_voids (set_id, user_id) values ((a->>'target_set_id')::uuid, uid);
      exception when unique_violation then
        raise exception 'already_corrected' using errcode = 'P0409';
      end;
      insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps,
                        performed_at, entered_load, entered_unit, load_entry, rpe, replaces_set_id)
      select (a->>'id')::uuid, uid, s.session_id, s.exercise_id, s.set_index,
             coalesce((a->>'set_type')::set_type, s.set_type), (a->>'load_kg')::numeric, (a->>'reps')::int,
             s.performed_at, (a->>'entered_load')::numeric, (a->>'entered_unit')::load_unit, (a->>'load_entry')::load_entry_mode,
             (a->>'rpe')::numeric, s.id
      from sets s where s.id = (a->>'target_set_id')::uuid;
      if not found then raise exception 'target not visible' using errcode = 'P0404'; end if;
    else
      raise exception 'unknown mutation %', nm using errcode = 'P0400';
    end if;
  exception when others then
    get stacked diagnostics st = returned_sqlstate, msg = message_text;
    -- class 22 data, 23 integrity, 42501 RLS refusal, P04xx our own: final.
    if left(st, 2) in ('22', '23') or st = '42501' or st like 'P04%' then
      insert into client_mutations (user_id, mutation_id, name, version, result, error_code, error_message)
      values (uid, mid, nm, ver, 'rejected', case when st = 'P0409' then 'already_corrected' else st end, msg);
      return jsonb_build_object('status', 'rejected', 'code', case when st = 'P0409' then 'already_corrected' else st end);
    end if;
    raise;  -- anything else is retryable and never cached
  end;

  insert into client_mutations (user_id, mutation_id, name, version, result)
  values (uid, mid, nm, ver, 'accepted');
  return jsonb_build_object('status', 'accepted');
end $$;

alter function mutations.apply(jsonb) owner to app_mutator;
revoke all on function mutations.apply(jsonb) from public;
grant execute on function mutations.apply(jsonb) to authenticated;
