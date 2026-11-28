-- Foundation behaviour: guest accounts, provider linking, immutable email,
-- profiles, usernames, consent ledger, RLS. Runs inside one transaction that
-- is rolled back. Any failed assertion raises and stops the run.

begin;

create function pg_temp.expect_error(sql text, label text) returns void
language plpgsql as $$
begin
  execute sql;
  raise exception 'expected an error: %', label;
exception
  when raise_exception then raise;
  when others then null;
end
$$;

do $$
declare
  guest uuid := '00000000-0000-0000-0000-00000000000a';
  apple uuid := '00000000-0000-0000-0000-00000000000b';
  u record;
begin
  -- 1. First launch creates an anonymous user -> guest User + profile.
  insert into auth.users (id, is_anonymous) values (guest, true);
  select * into u from identity.users where id = guest;
  assert u.is_guest, 'guest flagged';
  assert u.email is null, 'guest has no email';
  assert exists (select 1 from profile.profiles where user_id = guest), 'profile created';
  assert (select count(*) from identity.auth_identities where user_id = guest and provider = 'anonymous') = 1,
    'anonymous identity row';
  assert exists (select 1 from ops.outbox where aggregate_id = guest and event_type = 'user.created'),
    'user.created event';

  -- 2. Linking Apple onto the guest keeps the same User.
  insert into auth.identities (provider_id, user_id, identity_data, provider)
  values ('apple-sub-1', guest, '{"email":"abc@privaterelay.appleid.com"}', 'apple');
  update auth.users set is_anonymous = false, email = 'abc@privaterelay.appleid.com' where id = guest;
  select * into u from identity.users where id = guest;
  assert not u.is_guest, 'upgraded';
  assert u.email = 'abc@privaterelay.appleid.com', 'email copied from provider';
  assert (select count(*) from identity.users) = 1, 'no second User';
  assert exists (select 1 from identity.auth_identities where user_id = guest and provider = 'apple'
                 and provider_subject = 'apple-sub-1'), 'apple identity row';
  assert exists (select 1 from ops.outbox where aggregate_id = guest and event_type = 'user.upgraded'),
    'user.upgraded event';

  -- 3. Direct Apple sign-in (no guest first).
  insert into auth.users (id, email) values (apple, 'Racer@Example.com');
  insert into auth.identities (provider_id, user_id, identity_data, provider)
  values ('google-sub-2', apple, '{"email":"racer@example.com"}', 'google');
  select * into u from identity.users where id = apple;
  assert not u.is_guest and u.email::text = 'Racer@Example.com', 'direct sign-in user keeps provider email';
  assert (select count(*) from identity.users where email operator(extensions.=) 'racer@example.com'::extensions.citext) = 1, 'email matches ignoring case';

  -- 4. Username: unique ignoring case, format checked.
  update profile.profiles set username = 'Alex_Runs' where user_id = guest;
  assert not profile.username_available('alex_runs'), 'taken ignoring case';
  assert profile.username_available('someone_else'), 'free name';
  assert not profile.username_available('no spaces!'), 'bad format';

  -- 5. Consent ledger.
  insert into health.consents (user_id, scope, policy_version) values (guest, 'health_data', '2026-11');
  assert health.has_consent(guest, 'health_data'), 'consent granted';
  assert not health.has_consent(guest, 'ai_processing'), 'other scope not granted';
  update health.consents set revoked_at = now() where user_id = guest and scope = 'health_data';
  assert not health.has_consent(guest, 'health_data'), 'consent revoked';
  insert into health.consents (user_id, scope, policy_version) values (guest, 'health_data', '2026-12');
  assert health.has_consent(guest, 'health_data'), 'granted again as a new row';
  assert (select count(*) from health.consents where user_id = guest) = 2, 'history kept';
end
$$;

-- Email is immutable once set.
select pg_temp.expect_error(
  $$update identity.users set email = 'new@example.com' where id = '00000000-0000-0000-0000-00000000000a'$$,
  'email change');
-- A second account cannot claim the same Apple identity.
select pg_temp.expect_error(
  $$insert into identity.auth_identities (user_id, provider, provider_subject)
    values ('00000000-0000-0000-0000-00000000000b', 'apple', 'apple-sub-1')$$,
  'duplicate provider identity');
-- Duplicate username in another case.
select pg_temp.expect_error(
  $$update profile.profiles set username = 'ALEX_RUNS' where user_id = '00000000-0000-0000-0000-00000000000b'$$,
  'duplicate username');
-- Bad privacy value.
select pg_temp.expect_error(
  $$update profile.profiles set privacy = '{"goal":"everyone","predicted_time":"friends","adherence":"friends","workouts":"friends"}'
    where user_id = '00000000-0000-0000-0000-00000000000b'$$,
  'privacy value');
-- Consent history cannot be rewritten or deleted.
select pg_temp.expect_error(
  $$update health.consents set policy_version = 'x' where revoked_at is not null$$, 'rewrite consent');
select pg_temp.expect_error(
  $$delete from health.consents$$, 'delete consent');
-- Intake versions are append-only.
insert into health.intake_profiles (user_id, version, payload_enc, key_version)
values ('00000000-0000-0000-0000-00000000000a', 1, '\x00', 1);
select pg_temp.expect_error(
  $$update health.intake_profiles set version = 2$$, 'rewrite intake');
-- Audit log is append-only.
insert into ops.audit_log (actor_type, action, resource) values ('engine', 'read', 'health.intake_profiles');
select pg_temp.expect_error($$delete from ops.audit_log$$, 'delete audit');

-- RLS: a signed-in person sees only their own rows; anon sees nothing.
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
do $$
begin
  assert (select count(*) from identity.users) = 1, 'rls users';
  assert (select count(*) from profile.profiles) = 1, 'rls profiles';
  assert (select count(*) from health.consents) = 2, 'rls consents';
end
$$;
select pg_temp.expect_error($$select * from health.intake_profiles$$, 'no client access to intake');
select pg_temp.expect_error($$select * from ops.jobs$$, 'no client access to ops');
select pg_temp.expect_error($$update profile.profiles set units = 'metric'$$, 'client writes go through the API');
reset role;
set local role anon;
select pg_temp.expect_error($$select * from identity.users$$, 'anon blocked');
reset role;

-- Job queue claim.
insert into ops.jobs (kind, payload) values ('account.export', '{}');
do $$
declare j ops.jobs;
begin
  select * into j from ops.claim_job('worker-1', array['account.export']);
  assert j.status = 'running' and j.attempts = 1, 'job claimed';
  assert not exists (select 1 from ops.claim_job('worker-2', array['account.export'])), 'claimed once';
end
$$;

-- Account deletion: removing the auth user removes everything, consents included.
delete from auth.users where id = '00000000-0000-0000-0000-00000000000a';
do $$
begin
  assert not exists (select 1 from identity.users where id = '00000000-0000-0000-0000-00000000000a'), 'user gone';
  assert not exists (select 1 from profile.profiles where user_id = '00000000-0000-0000-0000-00000000000a'), 'profile gone';
  assert not exists (select 1 from health.consents where user_id = '00000000-0000-0000-0000-00000000000a'), 'consents gone';
  assert not exists (select 1 from health.intake_profiles where user_id = '00000000-0000-0000-0000-00000000000a'), 'intake gone';
end
$$;

rollback;
