-- Social (Prakhar 2026-11-28): find people by name or username, follow them,
-- a feed of their workouts with kudos, and inviting a training partner to a
-- session. Spec SOC-2, SOC-3, SOC-5, SOC-6; plan doc "Social: follow, feed
-- and train together".
--
-- Defaults:
-- - Accounts are private: following needs the person's approval. Turning
--   Private off makes follows instant.
-- - Anyone signed in (not a guest) can find anyone else signed in, and sees
--   only their photo, name and @username until they follow them.
-- - Followers see what profiles.privacy allows ('friends' means accepted
--   followers). Heart rate, effort, pain, notes and health data are never
--   shared.
-- - A block hides both people from each other everywhere and ends follows
--   and open invites both ways.
-- - Train together needs a mutual follow.

alter table profile.profiles
  add column is_private boolean not null default true;

comment on column profile.profiles.is_private is 'Followers need approval (default). False: follows are accepted at once';

-- Name search: prefix on the username, word start in the display name.
create index profiles_username_lower on profile.profiles (lower(username::text) text_pattern_ops);
create index profiles_display_name_lower on profile.profiles (lower(display_name) text_pattern_ops);

create table social.follows (
  follower_id  uuid not null references identity.users (id) on delete cascade,
  followee_id  uuid not null references identity.users (id) on delete cascade,
  status       text not null check (status in ('pending', 'accepted')),
  created_at   timestamptz not null default now(),
  accepted_at  timestamptz,
  primary key (follower_id, followee_id),
  check (follower_id <> followee_id),
  check ((status = 'accepted') = (accepted_at is not null))
);
create index on social.follows (followee_id, status);

comment on table social.follows is 'Who follows whom; pending until a private account approves';

create table social.blocks (
  blocker_id  uuid not null references identity.users (id) on delete cascade,
  blocked_id  uuid not null references identity.users (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index on social.blocks (blocked_id);

-- One kudos per person per workout. Goes with the workout or the giver.
create table social.kudos (
  log_id      uuid not null references training.workout_logs (id) on delete cascade,
  user_id     uuid not null references identity.users (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (log_id, user_id)
);
create index on social.kudos (user_id);

-- Train together: the host invites a partner to a time and place, usually
-- for one of the host's planned sessions. Neither plan changes; the app
-- shows the joint session beside the planned one.
create table social.train_invites (
  id          uuid primary key default gen_random_uuid(),
  host_id     uuid not null references identity.users (id) on delete cascade,
  partner_id  uuid not null references identity.users (id) on delete cascade,
  session_id  uuid references plans.sessions (id) on delete set null,
  title       text not null check (char_length(title) between 1 and 60),
  starts_at   timestamptz not null,
  place       text check (char_length(place) between 1 and 80),
  note        text check (char_length(note) between 1 and 200),
  status      text not null default 'pending'
                check (status in ('pending', 'accepted', 'declined', 'cancelled')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  check (host_id <> partner_id)
);
create index on social.train_invites (host_id, starts_at);
create index on social.train_invites (partner_id, starts_at);

create trigger train_invites_updated_at
  before update on social.train_invites
  for each row execute function ops.set_updated_at();

-- Reports for review (App Store guideline 1.2). Read by people, not the app.
create table social.reports (
  id           uuid primary key default gen_random_uuid(),
  reporter_id  uuid not null references identity.users (id) on delete cascade,
  reported_id  uuid not null references identity.users (id) on delete cascade,
  reason       text not null check (reason in ('spam', 'harassment', 'inappropriate', 'impersonation', 'other')),
  details      text check (char_length(details) <= 500),
  status       text not null default 'open' check (status in ('open', 'reviewed')),
  created_at   timestamptz not null default now(),
  check (reporter_id <> reported_id)
);
create index on social.reports (status, created_at);

-- Is either person blocking the other?
create or replace function social.blocked(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from social.blocks
     where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a));
$$;

-- May `viewer` see `owner`'s `field` (goal, predicted_time, adherence,
-- workouts)? Yes for yourself; otherwise only an accepted follower, with
-- no block either way, and only when the owner has not set it to nobody.
create or replace function social.can_see(viewer uuid, owner uuid, field text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select viewer = owner or (
    not social.blocked(viewer, owner)
    and exists (select 1 from social.follows f
                 where f.follower_id = viewer and f.followee_id = owner and f.status = 'accepted')
    and coalesce((select p.privacy ->> field from profile.profiles p where p.user_id = owner), 'friends')
        in ('friends', 'team'));
$$;

-- Mutual accepted follows, no block: who can train together.
create or replace function social.partners(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not social.blocked(a, b)
     and exists (select 1 from social.follows where follower_id = a and followee_id = b and status = 'accepted')
     and exists (select 1 from social.follows where follower_id = b and followee_id = a and status = 'accepted');
$$;

revoke execute on function social.blocked(uuid, uuid) from public, anon;
revoke execute on function social.can_see(uuid, uuid, text) from public, anon;
revoke execute on function social.partners(uuid, uuid) from public, anon;
grant execute on function social.blocked(uuid, uuid) to authenticated, service_role;
grant execute on function social.can_see(uuid, uuid, text) to authenticated, service_role;
grant execute on function social.partners(uuid, uuid) to authenticated, service_role;

-- Social pushes (new follower, request, accepted, kudos, invites) go through
-- the coach notification queue.
alter table notify.messages drop constraint messages_kind_check;
alter table notify.messages add constraint messages_kind_check
  check (kind in ('suggestion', 'weekly_review', 'great_work', 'streak', 'social'));

-- Row-level security: a second line behind the Core API. People read only
-- rows they are part of; every write goes through the API.
alter table social.follows enable row level security;
alter table social.blocks enable row level security;
alter table social.kudos enable row level security;
alter table social.train_invites enable row level security;
alter table social.reports enable row level security;

create policy follows_select_own on social.follows
  for select to authenticated
  using (follower_id = (select auth.uid()) or followee_id = (select auth.uid()));
create policy blocks_select_own on social.blocks
  for select to authenticated using (blocker_id = (select auth.uid()));
create policy kudos_select_own on social.kudos
  for select to authenticated using (user_id = (select auth.uid()));
create policy train_invites_select_own on social.train_invites
  for select to authenticated
  using (host_id = (select auth.uid()) or partner_id = (select auth.uid()));
-- Reports: no client policy.

grant select on social.follows, social.blocks, social.kudos, social.train_invites to authenticated;
grant all on social.follows, social.blocks, social.kudos, social.train_invites, social.reports to service_role;

-- When a social push may go out: now, or 8 AM in the person's newest phone's
-- time zone if it is quiet hours there (9 PM to 8 AM), like the coach's.
create or replace function notify.social_send_after(target uuid)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  with z as (
    select coalesce((select d.timezone from notify.devices d where d.user_id = target
                      order by d.updated_at desc limit 1), 'America/New_York') as tz
  ), l as (
    select tz, now() at time zone tz as lt from z
  )
  select case
           when extract(hour from lt) >= 8 and extract(hour from lt) < 21 then now()
           when extract(hour from lt) < 8 then (date_trunc('day', lt) + interval '8 hours') at time zone tz
           else (date_trunc('day', lt) + interval '1 day 8 hours') at time zone tz
         end
    from l;
$$;

revoke execute on function notify.social_send_after(uuid) from public, anon, authenticated;
grant execute on function notify.social_send_after(uuid) to service_role;
