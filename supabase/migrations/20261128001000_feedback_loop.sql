-- Activity feedback loop (architecture doc, "Activity tracking and feedback
-- into plans"): daily body signals from the phone, one AthleteState per user
-- per day, coach-tunable rule config, and suggestions the athlete accepts or
-- declines. Nothing changes a plan without an accept (Prakhar, 2026-11-28).

-- A separate consent for uploading the daily health summary, shown with its
-- own terms screen (Prakhar, 2026-11-28).
alter table health.consents drop constraint consents_scope_check;
alter table health.consents add constraint consents_scope_check
  check (scope in ('health_data', 'ai_processing', 'friend_sharing', 'health_sync'));

-- The plan.generate request each plan was built from, so a program change
-- can rebuild the weeks ahead with the same goal and limits.
alter table plans.plans add column request jsonb;
update plans.plans p
   set request = j.payload -> 'request'
  from ops.jobs j
 where j.kind = 'plan.generate' and j.result ->> 'plan_id' = p.id::text and p.request is null;

-- Daily body signals, one row per user per local date. Uploaded by the
-- phone (Apple Health today; Whoop and Oura later write the same row).
create table metrics.daily_metrics (
  user_id             uuid not null references identity.users (id) on delete cascade,
  day                 date not null,
  resting_hr          smallint check (resting_hr between 30 and 120),
  hrv_ms              numeric(5, 1) check (hrv_ms between 5 and 300),
  sleep_minutes       smallint check (sleep_minutes between 0 and 1080),
  vo2max              numeric(4, 1) check (vo2max between 10 and 90),
  active_energy_kcal  smallint check (active_energy_kcal between 0 and 10000),
  sources             text[] not null default '{}',
  uploaded_at         timestamptz not null default now(),
  primary key (user_id, day)
);

-- What the engine believes about the athlete on a day. A new row each day,
-- so the history is kept for the learned model.
create table metrics.athlete_state (
  user_id              uuid not null references identity.users (id) on delete cascade,
  day                  date not null,
  plan_id              uuid references plans.plans (id) on delete set null,
  -- Fatigue: session load = minutes x RPE.
  acute_load           integer not null default 0,  -- last 7 days
  chronic_load         integer not null default 0,  -- weekly average over 28 days
  load_ratio           numeric(4, 2),               -- acute / chronic
  planned_load_7d      integer,
  -- Readiness from today's HRV and resting heart rate against 7-day baselines.
  readiness            text check (readiness in ('green', 'amber', 'red')),
  hrv_vs_baseline_pct  numeric(5, 1),
  rhr_vs_baseline_bpm  numeric(4, 1),
  low_recovery_days_14d smallint not null default 0,
  -- Adherence: done / planned, non-rest sessions.
  adherence_2w         numeric(3, 2),
  adherence_4w         numeric(3, 2),
  rpe_delta_wk1        numeric(3, 1),  -- avg logged minus target RPE, last 7 days
  rpe_delta_wk2        numeric(3, 1),  -- the 7 days before that
  -- Endurance: speed per heartbeat on runs, last 2 weeks against the 2 before.
  endurance_trend      text check (endurance_trend in ('building', 'steady', 'stalling')),
  endurance_change_pct numeric(5, 1),
  pain_flags_14d       smallint not null default 0,
  computed_with        text not null,
  computed_at          timestamptz not null default now(),
  primary key (user_id, day)
);

-- Thresholds, versioned so a coach can tune them without an app release
-- (NFR-6). The engine uses the newest active row, else its built-in default.
create table engine.rule_config (
  version      text primary key,
  thresholds   jsonb not null,
  reviewed_by  text,
  active_from  timestamptz not null default now(),
  created_at   timestamptz not null default now()
);

create table engine.suggestions (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references identity.users (id) on delete cascade,
  plan_id         uuid not null references plans.plans (id) on delete cascade,
  rule_id         text not null,
  rule_group      text not null check (rule_group in ('safety', 'goal', 'adherence', 'progress')),
  scope           text not null check (scope in ('today', 'week', 'program')),
  trigger         text not null check (trigger in ('log', 'daily', 'weekly', 'benchmark')),
  title           text not null,
  reason          text not null,
  evidence        jsonb not null default '{}',
  change          jsonb not null,
  affects_from    date not null,
  affects_to      date,
  affects_sessions smallint not null default 0,
  status          text not null default 'pending'
                    check (status in ('pending', 'applying', 'accepted', 'declined', 'expired')),
  decline_reason  text check (char_length(decline_reason) <= 200),
  rules_version   text not null,
  plan_version    integer not null,  -- the version the change was computed against
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null,
  resolved_at     timestamptz
);

create index on engine.suggestions (user_id, created_at desc);
-- One open suggestion per rule per plan, so the same advice is not repeated.
create unique index suggestions_one_open_per_rule
  on engine.suggestions (plan_id, rule_id) where status in ('pending', 'applying');

alter table plans.plan_versions
  add constraint plan_versions_suggestion_fk
  foreign key (suggestion_id) references engine.suggestions (id) on delete set null;

-- Every decision is an event for the learning log.
create or replace function engine.emit_suggestion_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
    values ('suggestion', new.id, 'suggestion.created',
            jsonb_build_object('user_id', new.user_id, 'plan_id', new.plan_id, 'rule_id', new.rule_id,
                               'rules_version', new.rules_version, 'evidence', new.evidence,
                               'change', new.change));
  elsif new.status is distinct from old.status and new.status in ('accepted', 'declined', 'expired') then
    insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
    values ('suggestion', new.id, 'suggestion.resolved',
            jsonb_build_object('user_id', new.user_id, 'rule_id', new.rule_id, 'status', new.status,
                               'decline_reason', new.decline_reason,
                               'seconds_to_decide', extract(epoch from now() - new.created_at)::integer));
  end if;
  return new;
end
$$;

create trigger suggestions_emit_event
  after insert or update of status on engine.suggestions
  for each row execute function engine.emit_suggestion_event();

-- RLS: people read their own rows; all writes go through the Core API and
-- the engine (service role).
alter table metrics.daily_metrics enable row level security;
alter table metrics.athlete_state enable row level security;
alter table engine.rule_config enable row level security;
alter table engine.suggestions enable row level security;

create policy daily_metrics_read_own on metrics.daily_metrics for select to authenticated
  using (user_id = (select auth.uid()));
create policy athlete_state_read_own on metrics.athlete_state for select to authenticated
  using (user_id = (select auth.uid()));
create policy suggestions_read_own on engine.suggestions for select to authenticated
  using (user_id = (select auth.uid()));

grant select on metrics.daily_metrics, metrics.athlete_state, engine.suggestions to authenticated;

revoke execute on all functions in schema engine from public, anon, authenticated;
grant execute on all functions in schema engine to service_role;
