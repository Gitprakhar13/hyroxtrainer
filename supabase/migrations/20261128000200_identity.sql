-- Identity: one User row from first launch (ACC-1 to ACC-7).
-- Supabase Auth owns auth.users; its id is the User id everywhere.
-- A guest is an anonymous Supabase user. Linking Apple or Google adds an
-- AuthIdentity row to the same User, never a new User.

create table identity.users (
  id          uuid primary key references auth.users (id) on delete cascade,
  is_guest    boolean not null default true,
  -- Copied from the provider at first link; never writable afterwards
  -- (ACC-7, PRO-3). Apple private relay addresses are stored as is.
  email       extensions.citext,
  created_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

comment on table identity.users is 'One row per person from first launch; guest upgrade keeps the same id';

create table identity.auth_identities (
  id                bigint generated always as identity primary key,
  user_id           uuid not null references identity.users (id) on delete cascade,
  provider          text not null check (provider in ('anonymous', 'apple', 'google')),
  provider_subject  text not null,
  linked_at         timestamptz not null default now(),
  unique (provider, provider_subject),
  unique (user_id, provider)
);

create index on identity.auth_identities (user_id);

-- Email is immutable once set.
create or replace function identity.protect_email()
returns trigger
language plpgsql
as $$
begin
  if old.email is not null and new.email is distinct from old.email then
    raise exception 'email cannot be changed'
      using errcode = 'check_violation';
  end if;
  return new;
end
$$;

create trigger users_protect_email
  before update of email on identity.users
  for each row execute function identity.protect_email();

-- New auth user (guest or direct Apple/Google sign-in) -> User row.
create or replace function identity.handle_auth_user_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  anonymous boolean := coalesce(new.is_anonymous, false);
begin
  insert into identity.users (id, is_guest, email, created_at)
  values (
    new.id,
    anonymous,
    case when anonymous then null else nullif(new.email, '') end,
    coalesce(new.created_at, now())
  )
  on conflict (id) do nothing;

  if anonymous then
    insert into identity.auth_identities (user_id, provider, provider_subject)
    values (new.id, 'anonymous', new.id::text)
    on conflict do nothing;
  end if;

  return new;
end
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function identity.handle_auth_user_created();

-- Auth user upgraded or given an email by the provider -> mirror it.
create or replace function identity.handle_auth_user_updated()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update identity.users u
     set is_guest = coalesce(new.is_anonymous, false),
         email    = coalesce(u.email, nullif(new.email, ''))
   where u.id = new.id
     and (u.is_guest is distinct from coalesce(new.is_anonymous, false)
          or (u.email is null and nullif(new.email, '') is not null));
  return new;
end
$$;

create trigger on_auth_user_updated
  after update of is_anonymous, email on auth.users
  for each row execute function identity.handle_auth_user_updated();

-- Apple or Google identity linked (or used for first sign-in).
create or replace function identity.handle_auth_identity_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.provider not in ('apple', 'google') then
    return new;
  end if;

  insert into identity.auth_identities (user_id, provider, provider_subject)
  values (new.user_id, new.provider, new.provider_id)
  on conflict do nothing;

  update identity.users u
     set is_guest = false,
         email    = coalesce(u.email, nullif(new.identity_data ->> 'email', ''))
   where u.id = new.user_id;

  return new;
end
$$;

create trigger on_auth_identity_created
  after insert on auth.identities
  for each row execute function identity.handle_auth_identity_created();

-- Row-level security: a person can read their own rows. Writes go through
-- the Core API (service role), which bypasses RLS.
alter table identity.users enable row level security;
alter table identity.auth_identities enable row level security;

create policy users_select_own on identity.users
  for select to authenticated using (id = (select auth.uid()));

create policy auth_identities_select_own on identity.auth_identities
  for select to authenticated using (user_id = (select auth.uid()));

grant select on identity.users, identity.auth_identities to authenticated;
