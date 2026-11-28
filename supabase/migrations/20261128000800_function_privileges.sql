-- Lock down functions in the module schemas.
-- Postgres grants EXECUTE on new functions to PUBLIC, and a per-schema
-- "alter default privileges ... revoke" (as in the first migration) cannot
-- remove that global default. So revoke explicitly here, then grant back only
-- what clients need. Security-definer helpers such as plans.activate_plan and
-- health.has_consent must only be called by the Core API (service role).
-- Later migrations that add functions should end with the same revoke.

do $$
declare
  s text;
begin
  foreach s in array array['identity','profile','health','plans','training',
                           'devices','metrics','engine','social','ops']
  loop
    execute format('revoke execute on all functions in schema %I from public, anon, authenticated', s);
    execute format('grant execute on all functions in schema %I to service_role', s);
  end loop;
end
$$;

-- Used by the profile screen and by row-level security policies.
grant execute on function profile.username_available(text) to authenticated;
grant execute on function plans.is_team_member(uuid) to authenticated;
grant execute on function plans.owns_plan(uuid) to authenticated;
