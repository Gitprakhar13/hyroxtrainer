-- Deleting an account deletes everything about the person (Prakhar
-- 2026-12-24). Two places were missed because they have no foreign key to
-- the person: the event log (ops.outbox: account id, pain flags, recovery
-- readings) and pushes to other people that carry the person's name.
--
-- Also: guests left behind when someone switches to an account they already
-- have are deleted after 30 days, and events are kept for 90 days.

-- Set when a guest switched to another account; any later use of the guest
-- clears it.
alter table identity.users add column left_at timestamptz;
comment on column identity.users.left_at is
  'Guest whose phone switched to another account; deleted 30 days later (ops.purge_expired)';
create index users_left_at on identity.users (left_at) where left_at is not null;

create index outbox_created_at on ops.outbox (created_at);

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
  -- Pushes to other people about this person, sent or waiting: they carry
  -- the person's name. Before the logs and invites they point at.
  delete from notify.messages m
   where m.data ->> 'user_id' = target::text
      or strpos(m.ref, target::text) > 0
      or m.data ->> 'log_id' in (select l.id::text from training.workout_logs l where l.user_id = target)
      or m.data ->> 'invite_id' in (select i.id::text from social.train_invites i
                                     where i.host_id = target or i.partner_id = target);
  -- Events about the person and their plans.
  delete from ops.outbox o
   where o.payload ->> 'user_id' = target::text
      or o.aggregate_id = target
      or o.aggregate_id in (select p.id from plans.plans p where p.user_id = target);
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

-- Housekeeping, run by the engine on its sweep: guests left behind more than
-- 30 days ago, and events older than 90 days.
create or replace function ops.purge_expired()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  guest uuid;
  n integer := 0;
begin
  for guest in
    select u.id from identity.users u
     where u.left_at < now() - interval '30 days' and u.is_guest
     order by u.left_at limit 20
  loop
    if identity.delete_account(guest) then n := n + 1; end if;
  end loop;
  delete from ops.outbox where created_at < now() - interval '90 days';
  return n;
end
$$;

revoke execute on function identity.delete_account(uuid), ops.purge_expired() from public, anon, authenticated;
grant execute on function identity.delete_account(uuid), ops.purge_expired() to service_role;

-- Clean up after accounts that were already deleted.
delete from ops.outbox o
 where (o.payload ? 'user_id' and not exists (select 1 from identity.users u where u.id::text = o.payload ->> 'user_id'))
    or (o.aggregate = 'user' and not exists (select 1 from identity.users u where u.id = o.aggregate_id))
    or (o.aggregate = 'plan' and not exists (select 1 from plans.plans p where p.id = o.aggregate_id));

delete from notify.messages m
 where m.kind = 'social'
   and ((m.data ? 'user_id' and not exists (select 1 from identity.users u where u.id::text = m.data ->> 'user_id'))
     or (m.data ? 'invite_id' and not exists (select 1 from social.train_invites i where i.id::text = m.data ->> 'invite_id'))
     or (m.ref like 'kudos:%' and not exists (select 1 from identity.users u where u.id::text = split_part(m.ref, ':', 3))));
