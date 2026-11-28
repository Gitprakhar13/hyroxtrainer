-- Health and consent (INT-1 to INT-9, NFR-1, NFR-2).
-- Health fields are encrypted by the Core API with the user's own data key
-- before they reach Postgres (envelope encryption, see ops.user_data_keys).
-- Postgres only ever sees ciphertext, so these columns are bytea.

-- Consent ledger: three scopes, each granted and revoked on its own.
-- Rows are never deleted or rewritten; the only allowed change is setting
-- revoked_at once.
create table health.consents (
  id              bigint generated always as identity primary key,
  user_id         uuid not null references identity.users (id) on delete cascade,
  scope           text not null check (scope in ('health_data', 'ai_processing', 'friend_sharing')),
  policy_version  text not null,
  granted_at      timestamptz not null default now(),
  revoked_at      timestamptz,
  check (revoked_at is null or revoked_at >= granted_at)
);

-- At most one live grant per scope.
create unique index consents_one_active_per_scope
  on health.consents (user_id, scope) where revoked_at is null;

create or replace function health.consents_only_revoke()
returns trigger
language plpgsql
as $$
begin
  if old.revoked_at is not null
     or new.user_id is distinct from old.user_id
     or new.scope is distinct from old.scope
     or new.policy_version is distinct from old.policy_version
     or new.granted_at is distinct from old.granted_at
     or new.revoked_at is null then
    raise exception 'consent rows can only be revoked once'
      using errcode = 'check_violation';
  end if;
  return new;
end
$$;

create trigger consents_only_revoke
  before update on health.consents
  for each row execute function health.consents_only_revoke();

-- Deletes are allowed only by the account-deletion cascade from identity.users.
create or replace function health.consents_no_direct_delete()
returns trigger
language plpgsql
as $$
begin
  if pg_trigger_depth() = 1 then
    raise exception 'consent rows cannot be deleted'
      using errcode = 'check_violation';
  end if;
  return old;
end
$$;

create trigger consents_no_direct_delete
  before delete on health.consents
  for each row execute function health.consents_no_direct_delete();

create or replace function health.has_consent(uid uuid, consent_scope text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from health.consents c
     where c.user_id = uid and c.scope = consent_scope and c.revoked_at is null
  );
$$;

-- Intake answers: body (height, weight, age), activity, running, experience
-- and past race splits, as one encrypted JSON document. Versioned so each
-- plan records which intake it was built from.
create table health.intake_profiles (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references identity.users (id) on delete cascade,
  version         integer not null check (version > 0),
  payload_enc     bytea not null,
  key_version     integer not null,
  schema_version  integer not null default 1,
  taken_at        timestamptz not null default now(),
  unique (user_id, version)
);

create trigger intake_profiles_append_only
  before update on health.intake_profiles
  for each row execute function ops.forbid_change();

-- Injuries and health conditions, read by the plan guardrails. The area,
-- movements to avoid and intensity cap live inside the encrypted payload;
-- status stays plain so active items can be found without decrypting.
create table health.injuries (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references identity.users (id) on delete cascade,
  status       text not null default 'active' check (status in ('active', 'recovering', 'resolved')),
  payload_enc  bytea not null,
  key_version  integer not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create index on health.injuries (user_id) where status <> 'resolved';

create trigger injuries_updated_at
  before update on health.injuries
  for each row execute function ops.set_updated_at();

create table health.conditions (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references identity.users (id) on delete cascade,
  status       text not null default 'active' check (status in ('active', 'managed', 'resolved')),
  payload_enc  bytea not null,
  key_version  integer not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create index on health.conditions (user_id) where status <> 'resolved';

create trigger conditions_updated_at
  before update on health.conditions
  for each row execute function ops.set_updated_at();

-- RLS: a person can see their own consent history. Health payloads are only
-- read through the Core API, which decrypts them, so clients get no grant.
alter table health.consents enable row level security;
alter table health.intake_profiles enable row level security;
alter table health.injuries enable row level security;
alter table health.conditions enable row level security;

create policy consents_select_own on health.consents
  for select to authenticated using (user_id = (select auth.uid()));

grant select on health.consents to authenticated;
grant execute on function health.has_consent(uuid, text) to service_role;
