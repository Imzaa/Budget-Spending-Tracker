-- BudgetTracking — PowerSync replication role & service_role table privileges
--
-- PowerSync Cloud's automatic Supabase integration creates a dedicated Postgres
-- role (e.g. `powersync_<hash>` or `powersync_role`) and grants SELECT on tables
-- that existed at initial connection time. Tables added in later migrations
-- (`profiles`, `devices`, `consents`) did not receive SELECT automatically,
-- causing PowerSync Sync Streams validation to fail with `permission denied`.
--
-- Also restores DML grants on `public` tables for `service_role` (required by
-- Edge Functions such as `email-webhook`) and sets default privileges for future
-- tables created in `public`.

do $$
declare
  r record;
begin
  for r in
    select rolname
    from pg_roles
    where rolname like 'powersync%'
  loop
    execute format('grant usage on schema public to %I', r.rolname);
    execute format('grant select on all tables in schema public to %I', r.rolname);
    execute format('alter default privileges in schema public grant select on tables to %I', r.rolname);
  end loop;
end $$;

grant usage on schema public to service_role;
grant select, insert, update, delete on all tables in schema public to service_role;
alter default privileges in schema public
  grant select, insert, update, delete on tables to service_role;

alter default privileges in schema public
  grant select, insert, update, delete on tables to authenticated;
