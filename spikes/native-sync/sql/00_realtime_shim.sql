-- Test-only stand-in for Supabase Realtime's database broadcast API.
-- On Supabase, realtime.send(payload, event, topic, private) inserts into
-- realtime.messages and the Realtime server fans it out AFTER COMMIT, to
-- subscribers whose JWT passes the RLS policy on realtime.messages for that
-- topic. Same signature here so sync.ping() is byte-identical in both places.
-- Never applied to a real Supabase project (it would shadow the real schema).
create schema if not exists realtime;
create table if not exists realtime.messages (
  id bigint generated always as identity primary key,
  topic text not null,
  event text not null,
  payload jsonb not null,
  private boolean not null,
  inserted_at timestamptz not null default now()
);
create or replace function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$
  insert into realtime.messages (topic, event, payload, private) values (topic, event, payload, private);
$$;
