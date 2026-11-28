-- Clients can call only the functions meant for them.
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

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select pg_temp.expect_error($$select plans.activate_plan(gen_random_uuid())$$, 'activate_plan');
select pg_temp.expect_error($$select health.has_consent(gen_random_uuid(), 'health_data')$$, 'has_consent');
select pg_temp.expect_error($$select * from ops.claim_job('w', array['x'])$$, 'claim_job');
do $$
begin
  assert profile.username_available('free_name'), 'username check allowed';
  assert not plans.owns_plan(gen_random_uuid()), 'owns_plan allowed';
end
$$;
reset role;

set local role anon;
select pg_temp.expect_error($$select profile.username_available('x_y_z')$$, 'anon username check');
reset role;

rollback;
