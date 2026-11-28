-- Coach notifications (Prakhar 2026-11-28): a push when the coach suggests a
-- plan change, when the weekly review is ready, and "great work" notes after
-- workouts and streaks. The phone registers its APNs token; the engine
-- queues messages and sends them, with quiet hours and daily limits.

create schema if not exists notify;
comment on schema notify is 'Push notification tokens and the coach messages sent to them';
revoke all on schema notify from public;
revoke all on schema notify from anon;
grant usage on schema notify to authenticated, service_role;
alter default privileges in schema notify grant all on tables to service_role;

-- One row per phone. The token is Apple's device token (hex). A phone that
-- signs in as someone else moves to that person.
create table notify.devices (
  token        text primary key check (token ~ '^[0-9a-f]{64,200}$'),
  user_id      uuid not null references identity.users (id) on delete cascade,
  environment  text not null check (environment in ('sandbox', 'production')),
  -- IANA zone from the phone, for quiet hours (9 PM to 8 AM local).
  timezone     text not null default 'America/New_York' check (char_length(timezone) between 1 and 64),
  updated_at   timestamptz not null default now()
);
create index on notify.devices (user_id);

comment on table notify.devices is 'APNs device tokens; deleted on sign-out, on Apple saying the token is gone, or with the account';

-- Every message, queued and sent. One per (user, kind, ref), so the same
-- suggestion or the same day's note is never sent twice.
create table notify.messages (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references identity.users (id) on delete cascade,
  kind        text not null check (kind in ('suggestion', 'weekly_review', 'great_work', 'streak')),
  ref         text not null check (char_length(ref) <= 80),
  title       text not null check (char_length(title) between 1 and 80),
  body        text not null check (char_length(body) between 1 and 240),
  data        jsonb not null default '{}'::jsonb,
  send_after  timestamptz not null default now(),
  status      text not null default 'queued' check (status in ('queued', 'sent', 'skipped', 'failed')),
  error       text check (char_length(error) <= 300),
  sent_at     timestamptz,
  created_at  timestamptz not null default now(),
  unique (user_id, kind, ref)
);
create index messages_due on notify.messages (send_after) where status = 'queued';
create index on notify.messages (user_id, created_at desc);

alter table notify.devices enable row level security;
alter table notify.messages enable row level security;
-- No client policies: the Core API writes tokens and the engine sends.
grant all on notify.devices, notify.messages to service_role;
