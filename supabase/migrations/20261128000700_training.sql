-- Training log: what the athlete actually did (LOG-1 to LOG-4).
-- A log points at the plan that was active when it was logged and, when it
-- matches one, the planned session, so plan versus actual always lines up.

create table training.workout_logs (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references identity.users (id) on delete cascade,
  plan_id           uuid references plans.plans (id) on delete set null,
  -- Null for unplanned work (a pickup game, a hike).
  session_id        uuid references plans.sessions (id) on delete set null,
  completed_at      timestamptz not null,
  status            text not null check (status in ('completed', 'partial', 'skipped')),
  kind              text not null check (kind in ('run', 'strength', 'stations', 'recovery', 'rest', 'other')),
  duration_minutes  smallint check (duration_minutes between 0 and 600),
  rpe               smallint check (rpe between 1 and 10),
  avg_hr            smallint check (avg_hr between 30 and 230),
  distance_m        integer check (distance_m >= 0),
  -- Pain or injury reported with this log; fires safety rule S1.
  pain_flag         boolean not null default false,
  notes             text check (char_length(notes) <= 2000),
  source            text not null default 'manual' check (source in ('manual', 'healthkit', 'whoop', 'oura')),
  -- Phone writes carry an Idempotency-Key so offline retries never double-log.
  idempotency_key   text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  unique (user_id, idempotency_key),
  check (status = 'skipped' or duration_minutes is not null)
);

create index on training.workout_logs (user_id, completed_at desc);
create index on training.workout_logs (session_id);

create trigger workout_logs_updated_at
  before update on training.workout_logs
  for each row execute function ops.set_updated_at();

-- Session load = duration in minutes x RPE (architecture doc, "How it is
-- processed"); the engine adds heart-rate load in step 3.
create or replace function training.session_load(duration_minutes integer, rpe integer)
returns integer
language sql
immutable
set search_path = ''
as $$
  select coalesce(duration_minutes, 0) * coalesce(rpe, 0);
$$;

create table training.block_results (
  id            uuid primary key default gen_random_uuid(),
  log_id        uuid not null references training.workout_logs (id) on delete cascade,
  block_id      uuid references plans.blocks (id) on delete set null,
  exercise_id   text references plans.exercises (id),
  reps          integer check (reps >= 0),
  distance_m    integer check (distance_m >= 0),
  duration_s    integer check (duration_s >= 0),
  load_kg       numeric(5, 1) check (load_kg >= 0),
  pace_s_km     smallint check (pace_s_km between 120 and 1200)
);

create index on training.block_results (log_id);

-- A log can only point at the person's own plan and session.
create or replace function training.check_log_refs()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.plan_id is not null and not exists (
       select 1 from plans.plans p where p.id = new.plan_id and p.user_id = new.user_id) then
    raise exception 'plan does not belong to the user' using errcode = 'check_violation';
  end if;
  if new.session_id is not null and not exists (
       select 1 from plans.sessions s join plans.plans p on p.id = s.plan_id
        where s.id = new.session_id and p.user_id = new.user_id) then
    raise exception 'session does not belong to the user' using errcode = 'check_violation';
  end if;
  return new;
end
$$;

create trigger workout_logs_check_refs
  before insert or update of plan_id, session_id on training.workout_logs
  for each row execute function training.check_log_refs();

-- Every new log is an event for the rules engine (rules.evaluate, trigger log).
create or replace function training.emit_log_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
  values ('workout_log', new.id, 'log.created',
          jsonb_build_object('user_id', new.user_id, 'plan_id', new.plan_id,
                             'session_id', new.session_id, 'pain_flag', new.pain_flag));
  return new;
end
$$;

create trigger workout_logs_emit_created
  after insert on training.workout_logs
  for each row execute function training.emit_log_created();

alter table training.workout_logs enable row level security;
alter table training.block_results enable row level security;

create policy workout_logs_read_own on training.workout_logs for select to authenticated
  using (user_id = (select auth.uid()));
create policy block_results_read_own on training.block_results for select to authenticated
  using (exists (select 1 from training.workout_logs l
                  where l.id = log_id and l.user_id = (select auth.uid())));

grant select on training.workout_logs, training.block_results to authenticated;
