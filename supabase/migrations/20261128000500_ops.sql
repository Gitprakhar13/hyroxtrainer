-- Ops: per-user data keys, transactional outbox, job queue, audit log.

-- Envelope encryption. Each user has their own key in the cloud key
-- management service; Postgres stores only a reference to it. Deleting the
-- account destroys that key, which makes their ciphertext in backups and
-- replicas unreadable (crypto-shredding, PRO-4).
create table ops.user_data_keys (
  user_id       uuid primary key references identity.users (id) on delete cascade,
  kms_key_ref   text not null,
  key_version   integer not null default 1,
  created_at    timestamptz not null default now(),
  rotated_at    timestamptz,
  destroyed_at  timestamptz
);

-- Transactional outbox: modules write domain events in the same transaction
-- as their change; a relay publishes them to the queue and the warehouse.
create table ops.outbox (
  id            bigint generated always as identity primary key,
  aggregate     text not null,
  aggregate_id  uuid,
  event_type    text not null,
  payload       jsonb not null default '{}',
  created_at    timestamptz not null default now(),
  published_at  timestamptz
);

create index outbox_unpublished on ops.outbox (id) where published_at is null;

-- Postgres-backed job queue for launch (plan.generate, metrics.recompute_day,
-- rules.evaluate, account.delete, account.export, ...). Workers claim jobs
-- with ops.claim_job, which skips rows other workers have locked.
create table ops.jobs (
  id            uuid primary key default gen_random_uuid(),
  kind          text not null,
  user_id       uuid references identity.users (id) on delete set null,
  payload       jsonb not null default '{}',
  status        text not null default 'queued'
                  check (status in ('queued', 'running', 'succeeded', 'failed', 'dead')),
  attempts      integer not null default 0,
  max_attempts  integer not null default 5,
  run_after     timestamptz not null default now(),
  locked_by     text,
  locked_at     timestamptz,
  last_error    text,
  result        jsonb,
  idempotency_key text unique,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create index jobs_ready on ops.jobs (run_after) where status = 'queued';
create index on ops.jobs (user_id);

create trigger jobs_updated_at
  before update on ops.jobs
  for each row execute function ops.set_updated_at();

create or replace function ops.claim_job(worker text, kinds text[])
returns setof ops.jobs
language sql
set search_path = ''
as $$
  update ops.jobs j
     set status = 'running', locked_by = worker, locked_at = now(),
         attempts = j.attempts + 1
   where j.id = (
     select id from ops.jobs
      where status = 'queued' and run_after <= now() and kind = any (kinds)
      order by run_after
      for update skip locked
      limit 1)
  returning j.*;
$$;

-- Who read health data and why: staff, the engine and the AI step (NFR-1).
create table ops.audit_log (
  id               bigint generated always as identity primary key,
  actor_type       text not null check (actor_type in ('user', 'staff', 'engine', 'ai', 'system')),
  actor_id         text,
  subject_user_id  uuid,
  action           text not null,
  resource         text not null,
  reason           text,
  at               timestamptz not null default now()
);

create index on ops.audit_log (subject_user_id, at);

create trigger audit_log_append_only
  before update or delete on ops.audit_log
  for each row execute function ops.forbid_change();

-- Account creation is a domain event like any other.
create or replace function ops.emit_user_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
  values ('user', new.id, 'user.created', jsonb_build_object('is_guest', new.is_guest));
  return new;
end
$$;

create trigger on_identity_user_created_outbox
  after insert on identity.users
  for each row execute function ops.emit_user_created();

create or replace function ops.emit_user_upgraded()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
  values ('user', new.id, 'user.upgraded', '{}');
  return new;
end
$$;

create trigger on_identity_user_upgraded_outbox
  after update of is_guest on identity.users
  for each row when (old.is_guest and not new.is_guest)
  execute function ops.emit_user_upgraded();

-- Only the service role touches ops; RLS on with no policies blocks everyone else.
alter table ops.user_data_keys enable row level security;
alter table ops.outbox enable row level security;
alter table ops.jobs enable row level security;
alter table ops.audit_log enable row level security;
