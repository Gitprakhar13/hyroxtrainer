-- A plan's answers, health answers included, live on the plan. The copy in
-- the job that built it goes once the job is over: now for old jobs, and
-- with every drain of the worker from here on.

create index jobs_finished_request on ops.jobs (id)
  where status in ('succeeded', 'failed', 'dead') and payload ? 'request';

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
  update ops.jobs set payload = payload - 'request'
   where status in ('succeeded', 'failed', 'dead') and payload ? 'request';
  return n;
end
$$;

update ops.jobs set payload = payload - 'request'
 where status in ('succeeded', 'failed', 'dead') and payload ? 'request';
