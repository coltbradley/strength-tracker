-- A caller under RLS cannot choose another account as the editor. The MCP
-- service-role path has no auth.uid(), so it may supply the token owner, but
-- only when updated_by is explicitly present in its UPDATE.

create or replace function public.mark_exercise_actor_explicit()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if current_user = 'service_role' then
    perform set_config('app.exercise_actor_explicit', 'true', true);
  end if;
  return new;
end
$$;

-- UPDATE OF fires when the writer names the column, including when it writes
-- the same UUID already present. Alphabetical trigger ordering runs this
-- marker before exercises_stamp_edit below.
create trigger exercises_mark_actor_explicit
before update of updated_by on public.exercises
for each row execute function public.mark_exercise_actor_explicit();

create or replace function public.stamp_exercise_edit() returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  explicit_service_actor boolean :=
    coalesce(current_setting('app.exercise_actor_explicit', true), 'false') = 'true';
begin
  -- Clear the per-row marker before any return so it cannot authorize a later
  -- UPDATE in the same transaction or leak across rows of a bulk statement.
  perform set_config('app.exercise_actor_explicit', 'false', true);

  -- The metadata columns themselves are not an edit. This also keeps an
  -- authenticated attempt to change only updated_by/updated_at from creating
  -- an audit event or forging metadata.
  if (to_jsonb(new) - 'updated_at' - 'updated_by')
       is not distinct from
     (to_jsonb(old) - 'updated_at' - 'updated_by') then
    new.updated_at := old.updated_at;
    new.updated_by := old.updated_by;
    return new;
  end if;

  new.updated_at := now();
  if auth.uid() is not null then
    -- A live authenticated identity is authoritative even if a privileged
    -- request also supplied an actor value.
    new.updated_by := auth.uid();
  elsif current_user = 'service_role' and explicit_service_actor then
    -- The MCP caller is conveyed in the explicitly supplied updated_by field.
    null;
  else
    -- No authenticated identity and no trusted explicit service actor.
    new.updated_by := null;
  end if;
  return new;
end
$$;
