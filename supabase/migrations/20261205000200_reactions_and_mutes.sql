-- Reactions and muting (Prakhar 2026-12-05): followers get a push when
-- someone they follow finishes a workout, can react to it with an emoji,
-- and can mute those workout pushes per person.
--
-- - Kudos become emoji reactions: one per person per workout, picked from a
--   fixed set (no free text, nothing to moderate). Existing kudos become
--   'clap'. The old /kudos endpoints keep working for older app builds.
-- - A mute stops only the muted person's workout pushes. Their workouts
--   still show in the feed and they are not told.

alter table social.kudos rename to reactions;
alter table social.reactions
  add column emoji text not null default 'clap'
    check (emoji in ('fire', 'muscle', 'clap', 'heart', 'party', 'wow'));
alter table social.reactions alter column emoji drop default;
alter policy kudos_select_own on social.reactions rename to reactions_select_own;

comment on table social.reactions is 'One emoji reaction per person per workout (was kudos)';
comment on column social.reactions.emoji is 'fire, muscle, clap, heart, party or wow; the app draws the emoji';

create table social.mutes (
  user_id     uuid not null references identity.users (id) on delete cascade,
  muted_id    uuid not null references identity.users (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (user_id, muted_id),
  check (user_id <> muted_id)
);
create index on social.mutes (muted_id);

comment on table social.mutes is 'user_id gets no workout pushes from muted_id';

alter table social.mutes enable row level security;
create policy mutes_select_own on social.mutes
  for select to authenticated using (user_id = (select auth.uid()));
grant select on social.mutes to authenticated;
grant all on social.mutes to service_role;
