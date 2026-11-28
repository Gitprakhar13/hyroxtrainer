-- Profile: username, display name, units, privacy, home gym
-- (PRO-1 to PRO-3, GYM-1, GYM-2).

create table profile.gyms (
  id                 uuid primary key default gen_random_uuid(),
  name               text not null,
  address            text,
  lat                double precision check (lat between -90 and 90),
  lng                double precision check (lng between -180 and 180),
  places_id          text unique,
  missing_equipment  text[] not null default '{}',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

comment on table profile.gyms is 'Cached from a places API; full gym access is assumed unless equipment is listed as missing';

create trigger gyms_updated_at
  before update on profile.gyms
  for each row execute function ops.set_updated_at();

create or replace function profile.valid_privacy(settings jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select jsonb_typeof(settings) = 'object'
     and settings ?& array['goal', 'predicted_time', 'adherence', 'workouts']
     and coalesce((select bool_and(value in ('friends', 'team', 'nobody'))
                     from jsonb_each_text(settings)), false);
$$;

create table profile.profiles (
  user_id         uuid primary key references identity.users (id) on delete cascade,
  -- Unique, case-insensitive tag such as "alex_runs".
  username        extensions.citext unique
                    check (username ~ '^[A-Za-z0-9_]{3,20}$'),
  display_name    text check (char_length(display_name) between 1 and 50),
  -- Where display_name came from: the sign-in provider, the username, or the
  -- phone's name for a guest.
  name_source     text not null default 'device'
                    check (name_source in ('provider', 'username', 'device', 'custom')),
  photo_key       text,
  units           text not null default 'imperial' check (units in ('imperial', 'metric')),
  tier            text check (tier in ('finisher', 'racer')),
  division        text check (division in ('open', 'pro')),
  -- Who sees what. Health profile, injuries, conditions and recovery are
  -- never shared, so they have no setting here.
  privacy         jsonb not null default jsonb_build_object(
                    'goal', 'friends',
                    'predicted_time', 'friends',
                    'adherence', 'friends',
                    'workouts', 'friends'),
  home_gym_id     uuid references profile.gyms (id) on delete set null,
  -- Points at plans.plans; the foreign key is added with the plans tables
  -- in build step 2.
  active_plan_id  uuid,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint privacy_values check (profile.valid_privacy(privacy))
);

create trigger profiles_updated_at
  before update on profile.profiles
  for each row execute function ops.set_updated_at();

-- Every User gets an empty profile straight away.
create or replace function profile.handle_user_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into profile.profiles (user_id) values (new.id)
  on conflict (user_id) do nothing;
  return new;
end
$$;

create trigger on_identity_user_created
  after insert on identity.users
  for each row execute function profile.handle_user_created();

-- Username check for the profile screen (GET /v1/usernames/{tag}/available).
create or replace function profile.username_available(tag text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select tag ~ '^[A-Za-z0-9_]{3,20}$'
     and not exists (
       select 1 from profile.profiles p
        where p.username operator(extensions.=) tag::extensions.citext
     );
$$;

grant execute on function profile.username_available(text) to authenticated, service_role;

alter table profile.gyms enable row level security;
alter table profile.profiles enable row level security;

create policy gyms_select_all on profile.gyms
  for select to authenticated using (true);

-- Own profile only for now; friends' view arrives with social (step 4).
create policy profiles_select_own on profile.profiles
  for select to authenticated using (user_id = (select auth.uid()));

grant select on profile.gyms, profile.profiles to authenticated;
