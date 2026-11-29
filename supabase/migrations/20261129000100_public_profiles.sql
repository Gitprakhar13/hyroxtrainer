-- Profiles are public by default (Prakhar 2026-11-29): anyone signed in can
-- follow right away, so people can find each other and send train-together
-- invites without waiting on approval. Private stays a switch in Privacy.
--
-- - New profiles start public.
-- - Existing profiles switch to public too: until now Private was only the
--   default, and everyone so far is a tester.
-- - When an account goes public, its pending follow requests are accepted,
--   since a public account would have accepted them at once.

alter table profile.profiles alter column is_private set default false;

comment on column profile.profiles.is_private is 'True: followers need approval. False (default): follows are accepted at once';

create or replace function social.accept_pending_when_public() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update social.follows set status = 'accepted', accepted_at = now()
   where followee_id = new.user_id and status = 'pending';
  return new;
end $$;

create trigger profiles_accept_pending_when_public
  after update of is_private on profile.profiles
  for each row when (old.is_private and not new.is_private)
  execute function social.accept_pending_when_public();

revoke execute on function social.accept_pending_when_public() from public, anon, authenticated;

update profile.profiles set is_private = false where is_private;
