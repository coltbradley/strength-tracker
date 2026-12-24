-- #99 (ST-137 follow-up): a guessed custom exercise id answers the same
-- whether another account owns it or nobody does.
--
-- Custom ids were name slugs ('Secret_Lift'), so they could be guessed. ST-137
-- (20261208020000) closed the tables that REFERENCE an exercise. Three direct
-- writes by an authenticated caller B still told a stranger's private slug from
-- a missing one (probed on the replayed chain, A owning 'Secret_Lift'):
--
--   statement (as B)                                    A's slug   missing slug
--   insert into exercise_owners (exercise_id, user_id)  23505      23503
--   insert into exercises (id, ..., source 'custom')    23505      accepted
--   update exercises set id = '<slug>' (no WHERE; B     23505      23503
--     owns one custom row)
--
-- (A filtered re-key, `... where id = '<B's row>'`, was already 42501 for both:
-- reading a column makes the update check exercises_read on the new row.)
--
-- The owner's decision (docs/decisions.md, 2026-12-09 "Owner decisions, taken
-- as recommended", #99): new custom exercises get a server-made id that cannot
-- be guessed, created and claimed in one function; a direct exercise_owners
-- insert may claim only a row the caller just created; every "not yours or not
-- there" answer is the same; existing ids are unchanged. The reasoning is in
-- the decision entry "2026-12-09: Custom exercise ids are server-made; one
-- answer for not-yours and not-there (#99)".
--
-- What changes, in order:
--
-- 1. claim_custom_exercise runs as the table owner (SECURITY DEFINER). It is the
--    one place a row is claimed for an authenticated caller, and the row it
--    claims is NEW, the row that caller's own insert just made. Nothing else
--    about it changes (body from pg_get_functiondef of the replayed chain; the
--    table name is now schema-qualified, as a definer function should be).
--    EXECUTE is revoked from everyone: a trigger function fires without an
--    EXECUTE check, cannot be called directly, and validate-db DB-13 stays
--    green (sync.cap_exercise_owners is the same pattern, 20261208010000).
-- 2. exercise_owners_insert is dropped. With the claim inside the trigger, no
--    client needs to insert an ownership row, and with no insert policy every
--    direct insert is refused by RLS with 42501 before the primary key or the
--    foreign key is consulted: one answer for a stranger's id, a missing id and
--    a fresh one. That is the strictest reading of "may claim only a row the
--    caller just created": the only claim left is the trigger's, of the row
--    just created. The policy could not have said "just created" itself: it
--    runs as the caller, and the caller cannot see an unclaimed custom row
--    (exercises_read), so any check on `exercises` was false for exactly the
--    row it had to allow. exercise_owners keeps one policy, select.
-- 3. exercises_insert_custom admits only the server id shape:
--    `<slug>-<16 lowercase hex>`, the slug 1 to 48 of [0-9A-Za-z_]. RLS checks
--    WITH CHECK before the primary key, so a guessed old-style slug is 42501
--    whether it exists or not. The PWA's ids and the MCP's derived ids never
--    contained a '-' (only an explicit MCP id ending in '-' and 16 hex digits
--    could have this shape; that row, if one exists, still answers 23505 to
--    someone who guesses all of it: accepted, see the decision entry), so an
--    existing slug id cannot be reached by name. A client that
--    hand-picks a suffix gains nothing: it cannot hit another account's id
--    without already knowing it, and a row it makes is still claimed for it.
-- 4. exercises_update_own_custom gets a WITH CHECK equal to its USING. Its old
--    check (`source = 'custom'`) let an owner re-key their own row with an
--    update that reads no column: a stranger's id hit the primary key (23505)
--    and a missing one reached the foreign key from exercise_owners (23503).
--    Now the NEW id must carry the caller's own ownership row, which only the
--    unchanged id does, so any re-key is 42501 before either constraint,
--    whatever the statement's shape. Ordinary edits of an owned row are
--    unchanged.
-- 5. add_custom_exercise makes the id. The old signature took a client id
--    (p_id) and was service-only; it is dropped, not overloaded, so no caller
--    can keep choosing ids. The new one is still SECURITY INVOKER and is
--    callable by authenticated as well as service_role:
--      * authenticated (the PWA, the native app): the owner is auth.uid();
--        p_owner_id must be null or the caller. The insert passes the policies
--        above as the caller, the trigger claims, and the function checks the
--        claim landed before returning, so it never hands back an id nobody
--        owns.
--      * service_role (MCP add_exercise): no auth.uid(), so p_owner_id names
--        the token's user and the function writes the ownership row itself,
--        in the same transaction as before (BE-008).
--    The id is the name folded to ASCII (NFKD, combining marks dropped, the
--    rest of [^0-9A-Za-z] collapsed to '_'), cut to 48 characters, or
--    'Exercise' when nothing is left, then '-' and 16 hex characters from
--    md5 of gen_random_uuid() (pg_strong_random, 64 bits). It returns the id.
--    It cannot use INSERT ... RETURNING: as the caller, RETURNING applies
--    exercises_read to the new row before the AFTER trigger has claimed it.
--
-- Existing rows: untouched. No statement here reads or writes exercises or
-- exercise_owners rows; policies do not run over stored data. Old slug ids
-- keep working everywhere they are referenced, read, updated and deleted.
--
-- Sync: no column or registration changes, so no sync.stream_changed. The
-- exercise_owners zz_sync_* triggers still fire for the trigger's claim.
-- Rollout: an old PWA or MCP build that still sends its own id is refused
-- (42501 on the direct insert, "function not found" for the dropped
-- signature) until the matching build ships; nothing half-creates.

-- 1. the claim, as the table owner ---------------------------------------------
CREATE OR REPLACE FUNCTION public.claim_custom_exercise()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  begin
    if new.source = 'custom' and auth.uid() is not null then
      insert into public.exercise_owners (exercise_id, user_id)
      values (new.id, auth.uid())
      on conflict (exercise_id) do nothing;
    end if;
    return new;
  end
  $function$;

revoke all on function public.claim_custom_exercise() from public, anon, authenticated, service_role;

comment on function public.claim_custom_exercise() is
  'Claims a custom exercise for the authenticated caller who just inserted it (#99). '
  'SECURITY DEFINER because no client may insert into exercise_owners; EXECUTE is '
  'revoked from every client role and a trigger function cannot be called directly.';

-- 2. no client claims a row by hand --------------------------------------------
drop policy exercise_owners_insert on public.exercise_owners;

-- 3. a client-side custom insert must carry the server id shape ---------------
alter policy exercises_insert_custom on public.exercises
  with check (((source = 'custom'::text) AND (id ~ '^[0-9A-Za-z_]{1,48}-[0-9a-f]{16}$'::text)));

-- 4. an owner cannot re-key their row onto another id --------------------------
alter policy exercises_update_own_custom on public.exercises
  using (((source = 'custom'::text) AND (EXISTS ( SELECT 1
   FROM exercise_owners o
  WHERE ((o.exercise_id = exercises.id) AND (o.user_id = (select auth.uid())))))))
  with check (((source = 'custom'::text) AND (EXISTS ( SELECT 1
   FROM exercise_owners o
  WHERE ((o.exercise_id = exercises.id) AND (o.user_id = (select auth.uid())))))));

-- 5. the server makes the id ----------------------------------------------------
drop function public.add_custom_exercise(
  uuid,text,text,text[],text[],text,text,text,text,text,text[]
);

CREATE FUNCTION public.add_custom_exercise(
  p_owner_id uuid,
  p_name text,
  p_primary_muscles text[],
  p_secondary_muscles text[],
  p_equipment text,
  p_mechanic text,
  p_force text,
  p_category text,
  p_level text,
  p_instructions text[]
)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
  v_slug text;
  v_id text;
begin
  if v_uid is not null then
    if p_owner_id is not null and p_owner_id <> v_uid then
      raise exception 'add_custom_exercise: a custom exercise belongs to the caller'
        using errcode = '42501';
    end if;
    v_owner := v_uid;
  elsif p_owner_id is null then
    raise exception 'add_custom_exercise: p_owner_id is required without an authenticated caller'
      using errcode = '22004';
  else
    v_owner := p_owner_id;
  end if;

  v_slug := regexp_replace(normalize(coalesce(p_name, ''), NFKD), '[̀-ͯ]', '', 'g');
  v_slug := btrim(regexp_replace(v_slug, '[^0-9A-Za-z]+', '_', 'g'), '_');
  v_slug := rtrim(left(v_slug, 48), '_');
  if v_slug = '' then
    v_slug := 'Exercise';
  end if;
  v_id := v_slug || '-' || left(md5(gen_random_uuid()::text), 16);

  insert into public.exercises (
    id, name, primary_muscles, secondary_muscles, equipment,
    mechanic, force, category, level, instructions, source
  ) values (
    v_id, p_name, coalesce(p_primary_muscles, '{}'), coalesce(p_secondary_muscles, '{}'), p_equipment,
    p_mechanic, p_force, p_category, p_level, coalesce(p_instructions, '{}'), 'custom'
  );

  if v_uid is null then
    insert into public.exercise_owners (exercise_id, user_id)
    values (v_id, v_owner);
  elsif not exists (
    select 1 from public.exercise_owners o
     where o.exercise_id = v_id and o.user_id = v_owner
  ) then
    raise exception 'add_custom_exercise: % was not claimed for its creator', v_id
      using errcode = 'P0001';
  end if;

  return v_id;
end;
$function$;

revoke all on function public.add_custom_exercise(
  uuid,text,text[],text[],text,text,text,text,text,text[]
) from public, anon;
grant execute on function public.add_custom_exercise(
  uuid,text,text[],text[],text,text,text,text,text,text[]
) to authenticated, service_role;

comment on function public.add_custom_exercise(
  uuid,text,text[],text[],text,text,text,text,text,text[]
) is
  'The one way to create a custom exercise (#99): makes the id (<slug>-<16 hex>), '
  'inserts the row and claims it in one transaction, and returns the id. '
  'Authenticated callers own what they create; the service role names p_owner_id.';
