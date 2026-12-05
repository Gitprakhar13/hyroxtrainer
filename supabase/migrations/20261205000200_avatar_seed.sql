-- Playful generated avatars for everyone (Prakhar 2026-12-05).
--
-- Each profile gets a random avatar seed. The app draws the avatar from it
-- (a gradient and a mascot from the app's palette), so everyone sees the
-- same avatar for a person without storing an image. "Shuffle" in Edit
-- Profile saves a new seed. An account photo, picked or made with Apple
-- Intelligence on the phone, still wins over the drawn avatar.
--
-- A volatile default is evaluated per row, so this also gives every
-- existing profile its own seed.

alter table profile.profiles
  add column avatar_seed integer not null
    default floor(random() * 2147483647)::integer
    check (avatar_seed >= 0);

comment on column profile.profiles.avatar_seed is
  'Seed for the avatar the app draws when there is no account photo; any non-negative integer';
