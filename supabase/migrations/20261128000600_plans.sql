-- Plans: goals, teams, segment targets and the plan tree
-- Goal -> Plan -> Phase -> Week -> Session -> Block (plan rules doc,
-- "Plan data model"; PLN-1 to PLN-5, INT-7).
-- A plan is versioned: every accepted change writes an immutable
-- PlanVersion, and the phase/week/session/block rows hold the current state.
-- Session ids are stable across versions so logs always line up.

-- Shared exercise catalog. Station 1-8 marks the Hyrox stations.
create table plans.exercises (
  id          text primary key check (id ~ '^[a-z0-9_]+$'),
  name        text not null,
  station     smallint unique check (station between 1 and 8),
  unit        text not null check (unit in ('m', 'reps', 's', 'kg')),
  equipment   text[] not null default '{}',
  body_areas  text[] not null default '{}',
  -- Low-impact or easier swaps, used when an injury rules this one out.
  substitutes text[] not null default '{}'
);

insert into plans.exercises (id, name, station, unit, equipment, body_areas, substitutes) values
  ('skierg',             'SkiErg',             1, 'm',    '{skierg}',          '{shoulders,back,core}',     '{row,bike}'),
  ('sled_push',          'Sled push',          2, 'm',    '{sled}',            '{legs,knees,shoulders}',    '{leg_press,bike}'),
  ('sled_pull',          'Sled pull',          3, 'm',    '{sled,rope}',       '{back,arms,legs}',          '{cable_row,row}'),
  ('burpee_broad_jump',  'Burpee broad jumps', 4, 'm',    '{}',                '{legs,knees,shoulders,wrists}', '{burpee,bike}'),
  ('row',                'Row',                5, 'm',    '{rower}',           '{back,legs,arms}',          '{skierg,bike}'),
  ('farmers_carry',      'Farmers carry',      6, 'm',    '{kettlebell}',      '{grip,back,core}',          '{suitcase_hold}'),
  ('sandbag_lunges',     'Sandbag lunges',     7, 'm',    '{sandbag}',         '{legs,knees,hips}',         '{split_squat,step_up,bike}'),
  ('wall_balls',         'Wall balls',         8, 'reps', '{medicine_ball}',   '{legs,knees,shoulders}',    '{goblet_squat,db_thruster}'),
  ('run',                'Run',             null, 'm',    '{}',                '{legs,knees,ankles,hips}',  '{bike,row}'),
  ('bike',               'Bike',            null, 's',    '{bike}',            '{legs}',                    '{row}'),
  ('back_squat',         'Back squat',      null, 'kg',   '{barbell}',         '{legs,knees,back}',         '{goblet_squat,leg_press}'),
  ('romanian_deadlift',  'Romanian deadlift', null, 'kg', '{barbell}',         '{hamstrings,back}',         '{hip_thrust}'),
  ('goblet_squat',       'Goblet squat',    null, 'kg',   '{kettlebell}',      '{legs,knees}',              '{leg_press}'),
  ('split_squat',        'Split squat',     null, 'kg',   '{dumbbell}',        '{legs,knees}',              '{leg_press}'),
  ('step_up',            'Step up',         null, 'kg',   '{box,dumbbell}',    '{legs,knees}',              '{leg_press}'),
  ('leg_press',          'Leg press',       null, 'kg',   '{leg_press}',       '{legs}',                    '{}'),
  ('hip_thrust',         'Hip thrust',      null, 'kg',   '{barbell}',         '{hips,hamstrings}',         '{}'),
  ('pull_up',            'Pull up',         null, 'reps', '{bar}',             '{back,arms,shoulders}',     '{cable_row}'),
  ('cable_row',          'Cable row',       null, 'kg',   '{cable}',           '{back,arms}',               '{}'),
  ('push_press',         'Push press',      null, 'kg',   '{barbell}',         '{shoulders,legs}',          '{db_press}'),
  ('db_press',           'Dumbbell press',  null, 'kg',   '{dumbbell}',        '{shoulders}',               '{}'),
  ('db_thruster',        'Dumbbell thruster', null, 'kg', '{dumbbell}',        '{legs,shoulders}',          '{goblet_squat}'),
  ('burpee',             'Burpee',          null, 'reps', '{}',                '{legs,shoulders,wrists}',   '{bike}'),
  ('suitcase_hold',      'Suitcase hold',   null, 's',    '{kettlebell}',      '{grip,core}',               '{}'),
  ('plank',              'Plank',           null, 's',    '{}',                '{core}',                    '{}'),
  ('mobility',           'Mobility',        null, 's',    '{}',                '{}',                        '{}');

-- Race catalog.
create table plans.races (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  city        text,
  race_date   date not null,
  created_at  timestamptz not null default now(),
  unique (name, race_date)
);

-- Doubles or Relay team. Each member still has a personal plan.
create table plans.teams (
  id          uuid primary key default gen_random_uuid(),
  race_id     uuid references plans.races (id) on delete set null,
  format      text not null check (format in ('doubles', 'relay')),
  name        text not null,
  created_by  uuid not null references identity.users (id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table plans.team_members (
  team_id           uuid not null references plans.teams (id) on delete cascade,
  user_id           uuid not null references identity.users (id) on delete cascade,
  role              text not null default 'member' check (role in ('captain', 'member')),
  -- Doubles: stations this partner does (1-8). Relay: rounds (1-8).
  assigned_stations smallint[] not null default '{}',
  assigned_rounds   smallint[] not null default '{}',
  -- Doubles share of station work, 0 to 1 (0.5 by default).
  work_split        numeric(3, 2) not null default 0.5 check (work_split > 0 and work_split <= 1),
  joined_at         timestamptz not null default now(),
  primary key (team_id, user_id)
);

-- One goal per plan.
create table plans.goals (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references identity.users (id) on delete cascade,
  race_id         uuid references plans.races (id) on delete set null,
  team_id         uuid references plans.teams (id) on delete set null,
  -- Kept on the goal so a plan works with no catalog race. Null = no race
  -- booked (the generator uses a default block length).
  race_date       date,
  format          text not null default 'singles' check (format in ('singles', 'doubles', 'relay')),
  division        text not null default 'open' check (division in ('open', 'pro')),
  -- Station weights differ by category.
  weight_class    text not null default 'men' check (weight_class in ('women', 'men')),
  type            text not null check (type in ('finish', 'target', 'beat')),
  target_seconds  integer check (target_seconds between 2400 and 14400),
  created_at      timestamptz not null default now(),
  check (type = 'finish' or target_seconds is not null),
  check (format <> 'singles' or team_id is null)
);

create index on plans.goals (user_id);

-- Per-segment budget from the goal-time model.
create table plans.segment_targets (
  goal_id          uuid primary key references plans.goals (id) on delete cascade,
  run_seconds      integer[] not null check (array_length(run_seconds, 1) = 8),
  station_seconds  integer[] not null check (array_length(station_seconds, 1) = 8),
  roxzone_seconds  integer not null check (roxzone_seconds >= 0),
  -- athlete_splits when shares came from the athlete's own past race,
  -- else tier_default.
  split_source     text not null check (split_source in ('athlete_splits', 'tier_default')),
  model_version    text not null,
  computed_at      timestamptz not null default now()
);

create table plans.plans (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references identity.users (id) on delete cascade,
  goal_id            uuid not null references plans.goals (id) on delete restrict,
  intake_profile_id  uuid references health.intake_profiles (id) on delete set null,
  name               text not null check (char_length(name) between 1 and 60),
  tier               text not null check (tier in ('finisher', 'racer')),
  -- draft: generated, waiting for accept. active: the one being tracked.
  status             text not null default 'draft'
                       check (status in ('draft', 'active', 'paused', 'archived')),
  start_date         date not null,
  end_date           date not null,
  current_version    integer not null default 1,
  generator          text not null,
  rules_version      text not null,
  model_version      text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  check (end_date >= start_date)
);

create index on plans.plans (user_id);
-- Exactly one tracked plan per person (PLN-2).
create unique index plans_one_active_per_user on plans.plans (user_id) where status = 'active';

create trigger plans_updated_at
  before update on plans.plans
  for each row execute function ops.set_updated_at();

-- Immutable history: snapshot of the whole tree plus the diff that made it.
create table plans.plan_versions (
  plan_id        uuid not null references plans.plans (id) on delete cascade,
  version        integer not null check (version > 0),
  created_by     text not null check (created_by in ('generator', 'user_edit', 'suggestion')),
  suggestion_id  uuid,
  snapshot       jsonb not null,
  diff           jsonb,
  created_at     timestamptz not null default now(),
  primary key (plan_id, version)
);

create trigger plan_versions_append_only
  before update on plans.plan_versions
  for each row execute function ops.forbid_change();

create table plans.phases (
  id          uuid primary key default gen_random_uuid(),
  plan_id     uuid not null references plans.plans (id) on delete cascade,
  position    smallint not null,
  type        text not null check (type in ('base', 'build', 'peak', 'taper')),
  first_week  smallint not null,
  last_week   smallint not null,
  focus       text,
  unique (plan_id, position),
  check (last_week >= first_week)
);

create table plans.weeks (
  id            uuid primary key default gen_random_uuid(),
  plan_id       uuid not null references plans.plans (id) on delete cascade,
  phase_id      uuid not null references plans.phases (id) on delete cascade,
  number        smallint not null check (number > 0),
  start_date    date not null,
  -- Sum over sessions of minutes x target RPE.
  planned_load  integer not null check (planned_load >= 0),
  is_deload     boolean not null default false,
  unique (plan_id, number)
);

create table plans.sessions (
  id              uuid primary key default gen_random_uuid(),
  plan_id         uuid not null references plans.plans (id) on delete cascade,
  week_id         uuid not null references plans.weeks (id) on delete cascade,
  scheduled_on    date not null,
  type            text not null check (type in (
                    'easy_run', 'long_run', 'intervals', 'tempo', 'compromised_run',
                    'strength', 'station_skill', 'hyrox_sim', 'recovery', 'rest')),
  kind            text not null check (kind in ('run', 'strength', 'stations', 'recovery', 'rest')),
  title           text not null,
  target_minutes  smallint not null check (target_minutes between 0 and 240),
  target_rpe      smallint check (target_rpe between 1 and 10),
  is_key          boolean not null default false,
  source          text not null default 'generated'
                    check (source in ('generated', 'edited', 'custom', 'joint')),
  status          text not null default 'planned'
                    check (status in ('planned', 'skipped', 'removed')),
  rationale       text,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create index on plans.sessions (plan_id, scheduled_on);

create trigger sessions_updated_at
  before update on plans.sessions
  for each row execute function ops.set_updated_at();

create table plans.blocks (
  id                 uuid primary key default gen_random_uuid(),
  session_id         uuid not null references plans.sessions (id) on delete cascade,
  position           smallint not null,
  exercise_id        text references plans.exercises (id),
  label              text not null,
  sets               smallint check (sets > 0),
  reps               smallint check (reps > 0),
  distance_m         integer check (distance_m > 0),
  duration_s         integer check (duration_s > 0),
  load_kg            numeric(5, 1) check (load_kg >= 0),
  target_pace_s_km   smallint check (target_pace_s_km between 120 and 900),
  target_rpe         smallint check (target_rpe between 1 and 10),
  notes              text,
  unique (session_id, position)
);

-- The active plan pointer lives on the profile (architecture doc).
alter table profile.profiles
  add constraint profiles_active_plan_fk
  foreign key (active_plan_id) references plans.plans (id) on delete set null;

-- Keep the pointer and plan statuses in step, and only ever point at the
-- person's own plan.
create or replace function plans.check_active_plan_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.active_plan_id is not null and not exists (
       select 1 from plans.plans p where p.id = new.active_plan_id and p.user_id = new.user_id) then
    raise exception 'active plan must belong to the user' using errcode = 'check_violation';
  end if;
  return new;
end
$$;

create trigger profiles_active_plan_owner
  before insert or update of active_plan_id on profile.profiles
  for each row execute function plans.check_active_plan_owner();

-- Make a plan the tracked one (accept a draft or switch plans, PLN-2/3).
-- The previous active plan is paused, not archived, so it can come back.
create or replace function plans.activate_plan(target uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  owner uuid;
  st text;
begin
  select user_id, status into owner, st from plans.plans where id = target for update;
  if owner is null then
    raise exception 'plan not found' using errcode = 'no_data_found';
  end if;
  if st = 'archived' then
    raise exception 'archived plans cannot be activated' using errcode = 'check_violation';
  end if;
  update plans.plans set status = 'paused'
   where user_id = owner and status = 'active' and id <> target;
  update plans.plans set status = 'active' where id = target;
  update profile.profiles set active_plan_id = target where user_id = owner;
  insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
  values ('plan', target, 'plan.activated', jsonb_build_object('user_id', owner));
end
$$;

-- Archiving the active plan clears the pointer.
create or replace function plans.clear_pointer_on_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status = 'active' and new.status <> 'active' then
    update profile.profiles set active_plan_id = null
     where user_id = new.user_id and active_plan_id = new.id;
  end if;
  return new;
end
$$;

create trigger plans_clear_pointer
  after update of status on plans.plans
  for each row execute function plans.clear_pointer_on_status();

-- RLS: people read their own goals and plan trees. Writes go through the API.
alter table plans.exercises enable row level security;
alter table plans.races enable row level security;
alter table plans.teams enable row level security;
alter table plans.team_members enable row level security;
alter table plans.goals enable row level security;
alter table plans.segment_targets enable row level security;
alter table plans.plans enable row level security;
alter table plans.plan_versions enable row level security;
alter table plans.phases enable row level security;
alter table plans.weeks enable row level security;
alter table plans.sessions enable row level security;
alter table plans.blocks enable row level security;

create policy exercises_read on plans.exercises for select to authenticated using (true);
create policy races_read on plans.races for select to authenticated using (true);

create or replace function plans.is_team_member(team uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from plans.team_members m
                  where m.team_id = team and m.user_id = (select auth.uid()));
$$;

create or replace function plans.owns_plan(plan uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from plans.plans p
                  where p.id = plan and p.user_id = (select auth.uid()));
$$;

grant execute on function plans.is_team_member(uuid), plans.owns_plan(uuid) to authenticated;

create policy teams_read on plans.teams for select to authenticated
  using (created_by = (select auth.uid()) or plans.is_team_member(id));
create policy team_members_read on plans.team_members for select to authenticated
  using (plans.is_team_member(team_id));
create policy goals_read on plans.goals for select to authenticated
  using (user_id = (select auth.uid()));
create policy segment_targets_read on plans.segment_targets for select to authenticated
  using (exists (select 1 from plans.goals g where g.id = goal_id and g.user_id = (select auth.uid())));
create policy plans_read on plans.plans for select to authenticated
  using (user_id = (select auth.uid()));
create policy plan_versions_read on plans.plan_versions for select to authenticated
  using (plans.owns_plan(plan_id));
create policy phases_read on plans.phases for select to authenticated
  using (plans.owns_plan(plan_id));
create policy weeks_read on plans.weeks for select to authenticated
  using (plans.owns_plan(plan_id));
create policy sessions_read on plans.sessions for select to authenticated
  using (plans.owns_plan(plan_id));
create policy blocks_read on plans.blocks for select to authenticated
  using (exists (select 1 from plans.sessions s where s.id = session_id and plans.owns_plan(s.plan_id)));

grant select on all tables in schema plans to authenticated;
