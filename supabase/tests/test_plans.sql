-- Plans and training log: one active plan, switching, ownership checks,
-- version history, RLS. Rolled back at the end.

begin;

create function pg_temp.expect_error(sql text, label text) returns void
language plpgsql as $$
begin
  execute sql;
  raise exception 'expected an error: %', label;
exception
  when raise_exception then raise;
  when others then null;
end
$$;

insert into auth.users (id, is_anonymous) values
  ('00000000-0000-0000-0000-0000000000a1', true),
  ('00000000-0000-0000-0000-0000000000b2', true);

-- Two plans for A, one for B.
insert into plans.goals (id, user_id, race_date, type, target_seconds) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '2027-03-01', 'target', 5400),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', null, 'finish', null),
  ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000000b2', '2027-03-01', 'target', 6000);

insert into plans.plans (id, user_id, goal_id, name, tier, start_date, end_date, generator, rules_version) values
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000001', 'Chicago', 'racer', '2026-12-01', '2027-03-01', 'template', 'r1'),
  ('20000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000002', 'Base block', 'finisher', '2026-12-01', '2027-02-22', 'template', 'r1'),
  ('20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000000b2', '10000000-0000-0000-0000-000000000003', 'B plan', 'racer', '2026-12-01', '2027-03-01', 'template', 'r1');

insert into plans.phases (id, plan_id, position, type, first_week, last_week) values
  ('30000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', 1, 'base', 1, 4);
insert into plans.weeks (id, plan_id, phase_id, number, start_date, planned_load) values
  ('40000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000001', 1, '2026-12-01', 1500);
insert into plans.sessions (id, plan_id, week_id, scheduled_on, type, kind, title, target_minutes, target_rpe) values
  ('50000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', '2026-12-01', 'easy_run', 'run', 'Easy run', 45, 4);
insert into plans.blocks (session_id, position, exercise_id, label, distance_m, target_pace_s_km) values
  ('50000000-0000-0000-0000-000000000001', 1, 'run', 'Easy run', 8000, 400);
insert into plans.plan_versions (plan_id, version, created_by, snapshot) values
  ('20000000-0000-0000-0000-000000000001', 1, 'generator', '{}');

do $$
begin
  -- Activate A's first plan.
  perform plans.activate_plan('20000000-0000-0000-0000-000000000001');
  assert (select status from plans.plans where id = '20000000-0000-0000-0000-000000000001') = 'active', 'activated';
  assert (select active_plan_id from profile.profiles where user_id = '00000000-0000-0000-0000-0000000000a1')
         = '20000000-0000-0000-0000-000000000001', 'pointer set';

  -- Switch to the second plan: first one pauses, pointer moves.
  perform plans.activate_plan('20000000-0000-0000-0000-000000000002');
  assert (select status from plans.plans where id = '20000000-0000-0000-0000-000000000001') = 'paused', 'old plan paused';
  assert (select status from plans.plans where id = '20000000-0000-0000-0000-000000000002') = 'active', 'new plan active';
  assert (select active_plan_id from profile.profiles where user_id = '00000000-0000-0000-0000-0000000000a1')
         = '20000000-0000-0000-0000-000000000002', 'pointer moved';
  assert (select count(*) from plans.plans where user_id = '00000000-0000-0000-0000-0000000000a1' and status = 'active') = 1,
         'one active plan';
  assert exists (select 1 from ops.outbox where event_type = 'plan.activated'), 'activation event';

  -- Archiving the active plan clears the pointer.
  update plans.plans set status = 'archived' where id = '20000000-0000-0000-0000-000000000002';
  assert (select active_plan_id from profile.profiles where user_id = '00000000-0000-0000-0000-0000000000a1') is null,
         'pointer cleared on archive';

  -- Logs: a planned session and an unplanned workout.
  insert into training.workout_logs (user_id, plan_id, session_id, completed_at, status, kind, duration_minutes, rpe, idempotency_key)
  values ('00000000-0000-0000-0000-0000000000a1', '20000000-0000-0000-0000-000000000001',
          '50000000-0000-0000-0000-000000000001', now(), 'completed', 'run', 47, 5, 'k1');
  insert into training.workout_logs (user_id, completed_at, status, kind, duration_minutes, rpe, pain_flag)
  values ('00000000-0000-0000-0000-0000000000a1', now(), 'completed', 'other', 60, 6, true);
  assert (select count(*) from ops.outbox where event_type = 'log.created') = 2, 'log events';
  assert training.session_load(47, 5) = 235, 'session load';
end
$$;

-- Only one active plan per person, even bypassing the function.
select pg_temp.expect_error(
  $$update plans.plans set status = 'active' where user_id = '00000000-0000-0000-0000-0000000000a1'$$,
  'two active plans');
-- Archived plans stay archived.
select pg_temp.expect_error(
  $$select plans.activate_plan('20000000-0000-0000-0000-000000000002')$$, 'activate archived');
-- The pointer can't reference someone else's plan.
select pg_temp.expect_error(
  $$update profile.profiles set active_plan_id = '20000000-0000-0000-0000-000000000003'
    where user_id = '00000000-0000-0000-0000-0000000000a1'$$, 'foreign active plan');
-- Logs can't reference someone else's session or plan.
select pg_temp.expect_error(
  $$insert into training.workout_logs (user_id, plan_id, completed_at, status, kind, duration_minutes)
    values ('00000000-0000-0000-0000-0000000000b2', '20000000-0000-0000-0000-000000000001', now(), 'completed', 'run', 30)$$,
  'foreign plan on log');
select pg_temp.expect_error(
  $$insert into training.workout_logs (user_id, session_id, completed_at, status, kind, duration_minutes)
    values ('00000000-0000-0000-0000-0000000000b2', '50000000-0000-0000-0000-000000000001', now(), 'completed', 'run', 30)$$,
  'foreign session on log');
-- Offline retry with the same idempotency key is rejected.
select pg_temp.expect_error(
  $$insert into training.workout_logs (user_id, completed_at, status, kind, duration_minutes, idempotency_key)
    values ('00000000-0000-0000-0000-0000000000a1', now(), 'completed', 'run', 47, 'k1')$$,
  'duplicate idempotency key');
-- Plan versions are immutable; a target goal needs a time; segment arrays have 8 entries.
select pg_temp.expect_error(
  $$update plans.plan_versions set diff = '{}'$$, 'rewrite version');
select pg_temp.expect_error(
  $$insert into plans.goals (user_id, type) values ('00000000-0000-0000-0000-0000000000a1', 'target')$$,
  'target without time');
select pg_temp.expect_error(
  $$insert into plans.segment_targets (goal_id, run_seconds, station_seconds, roxzone_seconds, split_source, model_version)
    values ('10000000-0000-0000-0000-000000000001', '{1,2,3}', '{1,2,3,4,5,6,7,8}', 400, 'tier_default', 'm1')$$,
  'short run array');

-- RLS: A sees only A's plans, sessions and blocks; B sees none of them.
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
do $$
begin
  assert (select count(*) from plans.plans) = 2, 'A sees own plans';
  assert (select count(*) from plans.sessions) = 1, 'A sees own sessions';
  assert (select count(*) from plans.blocks) = 1, 'A sees own blocks';
  assert (select count(*) from training.workout_logs) = 2, 'A sees own logs';
  assert (select count(*) from plans.exercises) >= 8, 'catalog readable';
end
$$;
select pg_temp.expect_error($$select plans.activate_plan('20000000-0000-0000-0000-000000000001')$$,
  'clients cannot call activate directly');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b2';
do $$
begin
  assert (select count(*) from plans.plans) = 1, 'B sees only own plan';
  assert (select count(*) from plans.sessions) = 0, 'B sees no sessions of A';
  assert (select count(*) from training.workout_logs) = 0, 'B sees no logs of A';
end
$$;
reset role;

-- Deleting the account removes plans and logs.
delete from auth.users where id = '00000000-0000-0000-0000-0000000000a1';
do $$
begin
  assert not exists (select 1 from plans.plans where user_id = '00000000-0000-0000-0000-0000000000a1'), 'plans gone';
  assert not exists (select 1 from training.workout_logs where user_id = '00000000-0000-0000-0000-0000000000a1'), 'logs gone';
end
$$;

rollback;
