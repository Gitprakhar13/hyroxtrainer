-- Tighter sharing (Prakhar 2026-12-24).
--
-- - Workouts that come in by themselves from Apple Health are not shown to
--   followers unless the person turns that on (privacy.imports).
-- - Each workout can be hidden from, or shown to, followers on its own.
-- - Workouts can be deleted, and a deleted one is never imported again.
-- - Under-18s start with a private profile.

alter table training.workout_logs add column shared boolean;
comment on column training.workout_logs.shared is
  'The person''s own choice for this workout: true shown to followers, false hidden, null follows their settings';

-- Whether followers may see one workout, given its source, the choice made
-- for it and the owner's privacy settings. A missing "imports" means no.
create or replace function social.shares_log(source text, shared boolean, privacy jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(privacy ->> 'workouts', 'friends') <> 'nobody'
     and coalesce(shared, source = 'manual' or coalesce(privacy ->> 'imports', 'nobody') <> 'nobody');
$$;
revoke execute on function social.shares_log(text, boolean, jsonb) from public, anon;
grant execute on function social.shares_log(text, boolean, jsonb) to authenticated, service_role;

-- Pushes about imported workouts that haven't gone out yet.
delete from notify.messages m
 using training.workout_logs l
 where m.kind = 'social' and m.ref = 'workout:' || l.id and m.status = 'queued' and l.source <> 'manual';

-- The phone's key of each deleted workout, so a retry or a second look at
-- Apple Health doesn't bring it back.
create table training.removed_logs (
  user_id          uuid not null references identity.users (id) on delete cascade,
  idempotency_key  text not null,
  removed_at       timestamptz not null default now(),
  primary key (user_id, idempotency_key)
);
alter table training.removed_logs enable row level security;

alter table profile.profiles
  add column visibility_chosen_at timestamptz,
  add column minor_private_at timestamptz;
comment on column profile.profiles.visibility_chosen_at is 'When the person chose between a public and a private profile';
comment on column profile.profiles.minor_private_at is
  'When the profile was made private because they said they are under 18. Done once, so they can change it after';

-- Under-18s who already gave their age.
update profile.profiles p
   set is_private = true, minor_private_at = now()
 where exists (select 1 from plans.plans pl
                where pl.user_id = p.user_id and jsonb_typeof(pl.request -> 'athlete' -> 'age') = 'number'
                  and (pl.request -> 'athlete' ->> 'age')::numeric < 18);
