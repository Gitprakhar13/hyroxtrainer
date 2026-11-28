-- Account: profile photo, and deleting an account from the app
-- (PRO-1 to PRO-3; App Store guideline 5.1.1(v)).

-- The photo the person picks in the app, resized on the phone to a small
-- square JPEG. Kept in the database so it goes when the account goes.
create table profile.avatars (
  user_id       uuid primary key references identity.users (id) on delete cascade,
  image         bytea not null check (octet_length(image) between 1 and 262144),
  content_type  text not null check (content_type in ('image/jpeg', 'image/png')),
  updated_at    timestamptz not null default now()
);

comment on table profile.avatars is 'Account photo chosen in the app (at most 256 KB); profiles.photo_key changes with each upload';

alter table profile.avatars enable row level security;
-- No client policies: only the Core API reads and writes photos.

-- Delete the person and everything that is theirs, now. Removing the
-- Supabase auth user cascades to identity.users and from there to the
-- profile, health data, consents, plans, logs, metrics and suggestions.
-- Queued jobs are removed too (their payloads can hold health answers).
-- The audit log keeps only that an account with this id was deleted.
create or replace function identity.delete_account(target uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  existed boolean;
begin
  select exists (select 1 from identity.users where id = target) into existed;
  if not existed then
    return false;
  end if;
  delete from ops.jobs where user_id = target;
  -- Logs before plans (their check objects to a plan that disappears under
  -- them), plans before goals (plans.plans restricts deleting its goal) and
  -- before suggestions (plan versions point at the suggestion they applied).
  delete from training.workout_logs where user_id = target;
  update profile.profiles set active_plan_id = null where user_id = target;
  delete from plans.plans where user_id = target;
  delete from engine.suggestions where user_id = target;
  delete from auth.users where id = target;
  delete from identity.users where id = target;
  insert into ops.audit_log (actor_type, actor_id, subject_user_id, action, resource)
  values ('user', target::text, target, 'delete', 'account');
  return true;
end
$$;

revoke execute on function identity.delete_account(uuid) from public, anon, authenticated;
grant execute on function identity.delete_account(uuid) to service_role;
