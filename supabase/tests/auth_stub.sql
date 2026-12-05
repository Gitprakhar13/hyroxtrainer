-- Minimal stand-in for the parts of Supabase that the migrations touch, so
-- they can be tested on plain Postgres (scripts/test-db.sh, CI). Never run
-- this against a Supabase project: Supabase already provides all of it.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end
$$;

create schema if not exists extensions;
create schema if not exists auth;

create table auth.users (
  id            uuid primary key,
  email         text,
  is_anonymous  boolean not null default false,
  raw_user_meta_data jsonb default '{}'::jsonb,
  created_at    timestamptz default now()
);

create table auth.identities (
  id             uuid primary key default gen_random_uuid(),
  provider_id    text not null,
  user_id        uuid not null references auth.users (id) on delete cascade,
  identity_data  jsonb not null,
  provider       text not null,
  unique (provider_id, provider)
);

create function auth.uid() returns uuid
language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;
