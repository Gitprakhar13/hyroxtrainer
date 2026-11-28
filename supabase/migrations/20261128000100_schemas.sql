-- Foundation: one schema per backend module (architecture doc, "Schemas and
-- entities"). Each module owns its schema so it can be split out later.
-- Tables for plans, training, devices, metrics, engine and social arrive with
-- build steps 2 to 4; the schemas exist now so grants are set up once.

create extension if not exists pgcrypto with schema extensions;
create extension if not exists citext with schema extensions;

create schema if not exists identity;
create schema if not exists profile;
create schema if not exists health;
create schema if not exists plans;
create schema if not exists training;
create schema if not exists devices;
create schema if not exists metrics;
create schema if not exists engine;
create schema if not exists social;
create schema if not exists ops;

comment on schema identity is 'Users, linked sign-in providers, account deletion';
comment on schema profile  is 'Username, display name, units, privacy, home gym';
comment on schema health   is 'Encrypted intake, injuries, conditions, consent ledger';
comment on schema plans    is 'Goals, teams, plans, versions, sessions (build step 2)';
comment on schema training is 'Workout logs and block results (build step 2)';
comment on schema devices  is 'HealthKit, Whoop and Oura ingestion (build step 3)';
comment on schema metrics  is 'Daily metrics, athlete state, benchmarks (build step 3)';
comment on schema engine   is 'Suggestions and rule config (build step 3)';
comment on schema social   is 'Friends, invites, teams view, feed (build step 4)';
comment on schema ops      is 'Outbox, jobs, audit log, per-user data keys';

-- The anon role never reads module schemas. The Core API connects as
-- service_role (or a dedicated login role); "authenticated" gets usage only,
-- so row-level security policies act as a second line behind the API.
do $$
declare
  s text;
begin
  foreach s in array array['identity','profile','health','plans','training',
                           'devices','metrics','engine','social','ops']
  loop
    execute format('revoke all on schema %I from public', s);
    execute format('revoke all on schema %I from anon', s);
    execute format('grant usage on schema %I to authenticated, service_role', s);
    execute format('alter default privileges in schema %I grant all on tables to service_role', s);
    execute format('alter default privileges in schema %I grant all on sequences to service_role', s);
    execute format('alter default privileges in schema %I grant execute on functions to service_role', s);
    execute format('alter default privileges in schema %I revoke execute on functions from public', s);
  end loop;
end
$$;

-- Shared trigger: keep updated_at current.
create or replace function ops.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end
$$;

-- Shared trigger: reject updates and deletes on append-only tables.
create or replace function ops.forbid_change()
returns trigger
language plpgsql
as $$
begin
  raise exception '% is append-only', tg_table_schema || '.' || tg_table_name
    using errcode = 'check_violation';
end
$$;
