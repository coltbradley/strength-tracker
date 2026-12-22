-- ST-118 item 3: the mutation ledger keeps no bodyweight.
--
-- edit_bodyweight returned {id, measured_at, weight_kg}, and a result is
-- stored in client_mutations for 400 days. Deleting the weigh-in left its
-- weight there. The result is now {id, updated: true}: ids and status only,
-- like every other mutation. No client reads the old fields (the PWA edits a
-- weigh-in directly; the native transport reads only the status).
--
-- Rows already in the ledger are counted below and not touched. A replay of
-- one still answers with the weight it stored, to its owner. What to do with
-- them is the owner's decision: docs/decisions.md 2026-12-22, "Gaps in the
-- write contract".
--
-- Starts from 20261207070100, the live definition. Owner and grants are kept.

create or replace function mutations.edit_bodyweight_v1(p_mutation_id uuid, p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  perform mutations.check_keys(p_args, array['id', 'weight_kg'], array[]::text[]);
  v_id := mutations.arg_uuid(p_args, 'id');
  if jsonb_typeof(p_args -> 'weight_kg') <> 'number' then
    perform mutations.invalid_args('weight_kg must be a number');
  end if;
  update public.bodyweight_log b set weight_kg = (p_args ->> 'weight_kg')::numeric
   where b.id = v_id and b.user_id = v_uid;
  if not found then
    perform mutations.parent_missing('weigh-in');
  end if;
  return jsonb_build_object('id', v_id, 'updated', true);
end
$$;

do $$
declare n bigint;
begin
  select count(*) into n from public.client_mutations
   where name = 'edit_bodyweight' and result ? 'weight_kg';
  raise notice 'ST-118: % ledger row(s) hold a bodyweight from edit_bodyweight; left as they are', n;
end
$$;
