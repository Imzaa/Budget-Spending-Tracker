-- BudgetTracking — table privileges for the authenticated role.
--
-- RLS policies (0001) control which rows a user may access; these grants
-- give the `authenticated` role permission to use the tables at all.
-- Without them, PowerSync uploads fail with permission denied (42501).

grant select, insert, update, delete on public.accounts to authenticated;
grant select, insert, update, delete on public.transactions to authenticated;
grant select, insert, update, delete on public.budgets to authenticated;
grant select, insert, update, delete on public.savings_goals to authenticated;
grant select, insert, update, delete on public.receipts to authenticated;
grant select, insert, update, delete on public.merchant_rules to authenticated;
grant select, insert, update, delete on public.profiles to authenticated;

-- PowerSync's replication connection reads table definitions and data
-- via the service role; the service_role grant exists by default, but
-- sequence/default usage is needed for inserts with client-generated
-- UUIDs referencing gen_random_uuid defaults.
grant usage on schema public to authenticated;
