-- People can't find friends who signed up (Prakhar 2026-12-05).
--
-- Search only lists profiles with a username or display name, but sign-up
-- never filled either: the Apple or Google name stays in the auth account's
-- metadata (full_name / name) and the profile's display_name is only set
-- when the person edits their profile. So almost everyone was unsearchable.
--
-- - A profile with no display name takes the sign-in provider's name
--   (name_source 'provider'), now and whenever the auth metadata changes
--   (first sign-in, or a guest linking Apple or Google).
-- - A name the person set themselves is never overwritten.

create or replace function profile.provider_name(meta jsonb)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(left(btrim(coalesce(nullif(btrim(meta ->> 'full_name'), ''), meta ->> 'name')), 50), '');
$$;

create or replace function profile.handle_auth_user_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  name text := profile.provider_name(new.raw_user_meta_data);
begin
  if name is not null then
    update profile.profiles
       set display_name = name, name_source = 'provider'
     where user_id = new.id and display_name is null;
  end if;
  return new;
end
$$;

-- Named to fire after on_auth_user_created (triggers run in name order),
-- which makes the user and profile rows this one fills in.
create trigger on_auth_user_name
  after insert or update of raw_user_meta_data on auth.users
  for each row execute function profile.handle_auth_user_name();

revoke execute on function profile.handle_auth_user_name() from public, anon, authenticated;

-- Everyone who signed up before this.
update profile.profiles p
   set display_name = profile.provider_name(au.raw_user_meta_data), name_source = 'provider'
  from auth.users au
 where au.id = p.user_id
   and p.display_name is null
   and profile.provider_name(au.raw_user_meta_data) is not null;
