-- Is a hosted project ready for real people? Changes nothing. Run it in the SQL
-- editor (or psql) before launch and after every deployment. Every row must say
-- ok, except what docs/LAUNCH.md says may wait.
select x.ok, x.what, x.detail from (values
  (1, 'row security is forced on every table',
     (select count(*) = 0 from pg_class c where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace)
        and c.relkind in ('r', 'p') and not c.relispartition and not (c.relrowsecurity and c.relforcerowsecurity)), null),
  (2, 'signed-out visitors reach no table and no function',
     (select count(*) = 0 from pg_class c where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace) and c.relkind in ('r', 'p', 'v', 'm')
        and has_table_privilege('anon', c.oid, 'select, insert, update, delete'))
     and (select count(*) = 0 from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and has_function_privilege('anon', p.oid, 'execute')), null),
  (3, 'passwords change only through our functions',
     exists (select 1 from pg_trigger t where t.tgname = 'guard_auth_user' and t.tgrelid = 'auth.users'::regclass and t.tgenabled = 'O'), null),
  (4, 'migrations carry the versions of the files',
     (select count(*) > 0 and bool_and(m.version ~ '^20[0-9]{12}$') from supabase_migrations.schema_migrations m),
     (select count(*) || ', last ' || max(m.version) from supabase_migrations.schema_migrations m)),
  (5, 'background jobs are on and did not fail in the last day',
     (select count(*) >= 12 from cron.job j where j.active)
     and not exists (select 1 from cron.job_run_details d where d.status = 'failed' and d.start_time > now() - interval '1 day'),
     (select count(*) || ' jobs' from cron.job j where j.active)),
  (6, 'the background checks found nothing for 7 days',
     not exists (select 1 from private.job_problems p where p.at > now() - interval '7 days'),
     (select string_agg(distinct p.job || ': ' || p.detail, '; ') from private.job_problems p where p.at > now() - interval '7 days')),
  (7, 'every admin changed the first password and has a second step',
     (select count(*) > 0 and bool_and(not a.must_change_password and exists (select 1 from auth.mfa_factors f where f.user_id = a.user_id and f.status = 'verified'))
      from public.accounts a where a.kind = 'platform_admin' and a.disabled_at is null),
     (select count(*) || ' admins' from public.accounts a where a.kind = 'platform_admin' and a.disabled_at is null)),
  (8, 'every open center has a plan, or it is never billed',
     not exists (select 1 from public.centers c where c.status = 'active' and not exists (select 1 from public.center_plans p where p.center_id = c.id)),
     (select count(*) || ' open centers' from public.centers c where c.status = 'active')),
  (9, 'the database knows where the WhatsApp worker lives',
     (select count(*) = 2 from vault.secrets s where s.name in ('project_url', 'worker_key')), null),
  (10, 'WhatsApp texts are approved',
     (select count(distinct t.kind) >= 4 from public.message_templates t where t.approved_at is not null),
     (select count(distinct t.kind) || ' of 4 kinds' from public.message_templates t where t.approved_at is not null)),
  (11, 'no deletion request is older than 30 days',
     not exists (select 1 from private.deletion_requests r where r.done_at is null and r.requested_at < now() - interval '30 days'),
     (select count(*) || ' open' from private.deletion_requests r where r.done_at is null))
) x (nr, what, ok, detail) order by x.nr;
