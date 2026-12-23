-- Synthetic data for performance tests. LOCAL STACK ONLY, on an empty database.
-- psql variables: centers, students, weeks (defaults come from generate.sh).
-- Triggers and foreign keys are off while loading, so the file ends with checks
-- that the data still satisfies them. No real names; phones start with 000.
\set ON_ERROR_STOP on
set session_replication_role = replica;
set work_mem = '256MB';
set maintenance_work_mem = '512MB';
set synchronous_commit = off;
set max_parallel_workers_per_gather = 0; -- Docker gives only 64 MB of shared memory
select setseed(0.42);

-- Stable id from a readable key.
create function pg_temp.k(p text) returns uuid language sql immutable parallel safe as $$ select md5(p)::uuid $$;

select (now() at time zone 'Africa/Cairo')::date as today \gset

-- ------------------------------------------------------------------ people
-- One very large center, nine large ones, the rest share what is left.
create temp table c as
  select i, pg_temp.k('c' || i) id,
    case when i = 1 then :students / 25 when i <= 10 then :students / 50 end as fixed
  from generate_series(1, :centers) i;
create temp table st as
  select n, cn as c, row_number() over (partition by cn order by n)::int as num, pg_temp.k('st' || n) id, pg_temp.k('su' || n) uid
  from (
    select n, coalesce(
      (select min(i) from (select i, sum(fixed) over (order by i) upto from c where fixed is not null) f where n <= f.upto),
      least(11, :centers) + n % greatest(:centers - 10, 1))::int as cn
    from generate_series(1, :students) n) x
  where cn <= :centers;
-- How he pays: 0 package, 1 session bundle, 2 per session, 3-9 monthly.
alter table st add typ int; update st set typ = num % 10;
create unique index on st (n); analyze st;

create temp table people as
  select pg_temp.k('a1') id, 'platform_admin' kind, 'perf.admin' as username, 'Admin' as name union all
  select pg_temp.k('o' || i) id, 'center_owner' kind, 'perf.o' || i as username, 'Owner ' || i as name from c
  union all select pg_temp.k('w' || i || '.' || x), 'center_staff', 'perf.w' || i || '.' || x, 'Staff ' || i || '.' || x from c, generate_series(1, 2) x
  union all select pg_temp.k('t' || t), 'teacher', 'perf.t' || t, 'Teacher ' || t from generate_series(1, :centers * 2) t
  union all select uid, 'student', null, 'Student ' || n from st;
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  select id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', id || '@synthetic.invalid', '', now(), '{}', '{}', now(), now() from people;
insert into public.accounts (user_id, kind, username, display_name, must_change_password)
  select id, kind::public.app_role, username, name, false from people;
insert into public.teachers (user_id, teacher_code, full_name, phone)
  select pg_temp.k('t' || t), lpad(t::text, 9, '0') || '0', 'Teacher ' || t, '010' || lpad(t::text, 8, '0') from generate_series(1, :centers * 2) t;
insert into public.centers (id, code, name) select id, 'perf' || lpad(i::text, 5, '0'), 'Center ' || i from c;
insert into public.students (id, center_id, student_number, user_id, full_name, grade)
  select id, pg_temp.k('c' || c), 1000 + num, uid, 'Student ' || n, 'Grade ' || 1 + num % 3 from st;
insert into public.guardian_contacts (id, center_id, student_id, full_name, phone, is_primary)
  select pg_temp.k('g' || n), pg_temp.k('c' || c), id, 'Guardian ' || n, '010' || lpad(n::text, 8, '0'), true from st;
insert into public.guardian_consents (center_id, guardian_contact_id, channel, granted, method, phone)
  select pg_temp.k('c' || c), pg_temp.k('g' || n), 'whatsapp', true, 'paper', '010' || lpad(n::text, 8, '0') from st where n % 5 <> 0;

-- ----------------------------------------------------------------- catalog
-- Six subjects per center, five teachers; a teacher works in two or three centers.
create temp table su as
  select c.i as c, j, pg_temp.k('s' || c.i || '.' || j) id, pg_temp.k('t' || 1 + (c.i * 2 + j % 5) % (:centers * 2)) teacher
  from c, generate_series(0, 5) j;
insert into public.center_members (center_id, user_id, role)
  select id, pg_temp.k('o' || i), 'center_owner'::public.member_role from c
  union all select id, pg_temp.k('w' || i || '.' || x), 'center_staff' from c, generate_series(1, 2) x
  union all select distinct pg_temp.k('c' || c), teacher, 'teacher'::public.member_role from su;
insert into public.staff_permissions (center_id, user_id, permission)
  select id, pg_temp.k('w' || i || '.' || x), p from c, generate_series(1, 2) x, unnest(enum_range(null::public.staff_permission)) p
  where p <> 'students.reset_password'; -- retired
insert into public.subjects (id, center_id, name, teacher_user_id) select id, pg_temp.k('c' || c), 'Subject ' || j, teacher from su;
insert into public.teacher_agreements (id, center_id, teacher_user_id, version, teacher_share_bp, effective_from)
  select pg_temp.k('a' || c || '.' || teacher), pg_temp.k('c' || c), teacher, 1, 6000, :'today'::date - 400 from (select distinct c, teacher from su) x;
insert into public.subject_prices (id, center_id, subject_id, model, amount_piasters, sessions_count, validity_days, valid_from)
  select pg_temp.k('p' || c || '.' || j || m), pg_temp.k('c' || c), id, m, case m when 'per_session' then 7500 else 24000 end,
         case m when 'session_bundle' then 5 end, case m when 'session_bundle' then 45 end, now() - interval '400 days'
  from su, unnest(enum_range(null::public.price_model)) m;
insert into public.packages (id, center_id, name) select pg_temp.k('pk' || i), id, 'Package' from c;
insert into public.package_versions (id, center_id, package_id, price_piasters, validity_days, valid_from)
  select pg_temp.k('pv' || i), id, pg_temp.k('pk' || i), 60000, 30, now() - interval '400 days' from c;
insert into public.package_subjects (package_version_id, subject_id, center_id, share_bp)
  select pg_temp.k('pv' || c), id, pg_temp.k('c' || c), case j when 0 then 4000 else 3000 end from su where j < 3;
insert into public.subject_groups (id, center_id, subject_id, name)
  select pg_temp.k('gr' || c || '.' || j || '.' || g), pg_temp.k('c' || c), id, 'Group ' || g from su, generate_series(0, 1) g;

-- Three subjects per student; package students take the package subjects.
create temp table en as
  select st.n, st.c, st.id as student, st.typ, su.j, su.id as subject, su.teacher, (st.num / 10) % 2 as g
  from st cross join generate_series(0, 2) x
  join su on su.c = st.c and su.j = case when st.typ = 0 then x else (st.num + x) % 6 end;
create index on en (c, j, g); analyze en;
insert into public.enrollments (center_id, student_id, subject_id, group_id)
  select pg_temp.k('c' || c), student, subject, pg_temp.k('gr' || c || '.' || j || '.' || g) from en;

-- ------------------------------------------------- sessions and attendance
do $$
declare m date;
begin
  for m in select generate_series(date_trunc('month', now() - interval '400 days'), date_trunc('month', now()), '1 month')::date loop
    if to_regclass(format('private.attendance_y%sm%s', to_char(m, 'YYYY'), to_char(m, 'MM'))) is null then
      execute format('create table private.attendance_y%sm%s partition of public.attendance for values from (%L) to (%L)',
        to_char(m, 'YYYY'), to_char(m, 'MM'), m, (m + interval '1 month')::date);
    end if;
  end loop;
end $$;
-- Each group meets weekly; every day of the week has sessions, today included.
create temp table se as
  select su.c, su.j, g, su.id as subject, su.teacher, :'today'::date - 7 * w - (su.c + su.j * 2 + g) % 7 as d, pg_temp.k('se' || su.c || '.' || su.j || '.' || g || '.' || w) id
  from su, generate_series(0, 1) g, generate_series(0, :weeks - 1) w;
create index on se (c, j, g); analyze se;
insert into public.class_sessions (id, center_id, subject_id, group_id, teacher_user_id, starts_at, ends_at, business_date, status)
  select id, pg_temp.k('c' || c), subject, pg_temp.k('gr' || c || '.' || j || '.' || g), teacher,
         at, at + interval '90 minutes',
         d, case when d = :'today'::date then 'scheduled' else 'closed' end::public.session_status
  -- Today's have started at any hour the script runs.
  from se cross join lateral (select (d + case when d = :'today'::date then time '00:00' + make_interval(secs => j) else time '12:00' + make_interval(hours => j) end) at time zone 'Africa/Cairo' as at) t;
-- Today's sessions start empty, so attendance writes can be measured.
insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, coverage, subscription_id, recorded_at)
  select pg_temp.k('c' || se.c), se.id, se.d, se.subject, en.student, x.status, 'scan',
         case when x.status = 'absent' then 'none' else (array['package', 'session_bundle', 'per_session', 'monthly'])[least(en.typ, 3) + 1] end::public.attendance_coverage,
         case when x.status = 'present' then pg_temp.k('sub' || en.n || '.' || case when en.typ = 0 then 'p' else en.j::text end || to_char(se.d, 'YYYYMM')) end,
         se.d + time '12:00'
  from se join en on en.c = se.c and en.j = se.j and en.g = se.g
  cross join lateral (select case when hashtext(se.id::text || en.n) % 8 = 0 then 'absent' else 'present' end::public.attendance_status as status) x
  where se.d < :'today'::date
  order by se.d, se.id;

-- ------------------------------------------------------------------- money
-- One subscription per student, subject (or package) and month; 1 in 20 unpaid.
create temp table months as
  select distinct date_trunc('month', d)::date as m from generate_series(:'today'::date - 7 * :weeks - 7, :'today'::date, '1 day') d;
create temp table sub as
  select x.n, x.c, x.student, x.typ, x.j, x.subject, m, pg_temp.k('sub' || x.n || '.' || coalesce(x.j::text, 'p') || to_char(m, 'YYYYMM')) id,
         case typ when 0 then 60000 when 2 then 7500 else 24000 end as price,
         hashtext(x.n || m::text || coalesce(x.j, 9)) % 20 <> 0 as paid,
         least(m + abs(hashtext(x.n || 'd' || m::text)) % 10, :'today'::date) as d
  from (select n, c, student, typ, j, subject from en where typ > 0
        union all select n, c, id, 0, null, null from st where typ = 0) x, months;
insert into public.subscriptions (id, center_id, student_id, kind, subject_id, subject_price_id, package_version_id, list_price_piasters, paid_piasters,
                                  starts_on, ends_on, sessions_total, sessions_used, request_id, created_at)
  select id, pg_temp.k('c' || c), student, (array['package', 'session_bundle', 'per_session', 'monthly'])[least(typ, 3) + 1]::public.subscription_kind, subject,
         case when typ > 0 then pg_temp.k('p' || c || '.' || j || (array['', 'session_bundle', 'per_session', 'monthly'])[least(typ, 3) + 1]) end,
         case when typ = 0 then pg_temp.k('pv' || c) end, price, case when paid then price else 0 end,
         m, (m + interval '1 month - 1 day')::date, case typ when 1 then 5 when 2 then 1 end, case typ when 1 then 4 when 2 then 1 else 0 end, id, m
  from sub order by m, id;
create temp table pay as
  select *, pg_temp.k('pay' || id) pid, row_number() over (partition by c, extract(year from d) order by d, id) as seq from sub where paid;
insert into public.payments (id, center_id, student_id, subscription_id, kind, amount_piasters, method, business_date, receipt_year, receipt_seq, request_id, collected_by, created_at)
  select pid, pg_temp.k('c' || c), student, id, 'payment', price, 'cash', d, extract(year from d), seq, pid, pg_temp.k('w' || c || '.1'), d + time '12:00' from pay order by d, pid;
insert into public.revenue_allocations (center_id, payment_id, origin_payment_id, entry, subject_id, teacher_user_id, agreement_id, teacher_share_bp,
                                        gross_piasters, teacher_piasters, center_piasters, business_date)
  select pg_temp.k('c' || p.c), p.pid, p.pid, 'collect', su.id, su.teacher, pg_temp.k('a' || p.c || '.' || su.teacher), 6000, v.gross, v.gross * 6 / 10, v.gross - v.gross * 6 / 10, p.d
  from pay p join su on su.c = p.c and (su.j = p.j or (p.j is null and su.j < 3))
  cross join lateral (select case when p.j is null then case su.j when 0 then 24000 else 18000 end else p.price end as gross) v
  order by p.d;
insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, payment_id, created_by)
  select pg_temp.k('c' || c), d, 'payment', 'cash', price, pid, pg_temp.k('w' || c || '.1') from pay order by d;
-- New receipts continue after the generated ones.
insert into private.counters (center_id, name, value)
  select center_id, 'receipt:' || receipt_year, max(receipt_seq) from public.payments group by center_id, receipt_year
  on conflict (center_id, name) do update set value = excluded.value;

-- ------------------------------------------------- exams, messages, stats
insert into public.exams (id, center_id, subject_id, title, max_score, held_on, published_at)
  select pg_temp.k('ex' || id || m), pg_temp.k('c' || c), id, 'Monthly exam', 50, m, now() from su, months;
insert into public.exam_results (exam_id, student_id, center_id, score)
  select pg_temp.k('ex' || subject || m), student, pg_temp.k('c' || c), 10 + abs(hashtext(n || m::text)) % 40 from en, months;
insert into public.teacher_notes (center_id, student_id, subject_id, teacher_user_id, body)
  select pg_temp.k('c' || c), student, subject, teacher, 'Synthetic note' from en where n % 3 = 0;
insert into public.notification_outbox (created_at, center_id, student_id, guardian_contact_id, kind, status, next_attempt_at, period_start, period_end)
  select now() - make_interval(secs => n % 3600), pg_temp.k('c' || c), id, pg_temp.k('g' || n), 'weekly_report',
         case when n % 10 = 1 then 'pending' else 'sent' end::public.outbox_status, now(), :'today'::date - 7, :'today'::date - 1 from st, generate_series(1, 4)
  where date_trunc('month', now() - interval '1 hour') = date_trunc('month', now()) or n % 3600 = 0;
-- Everybody has the WhatsApp add-on, so closing a session also queues its alerts.
update public.message_templates set approved_at = now();
insert into public.feature_flags (center_id, key, enabled) select id, 'whatsapp', true from public.centers;
update public.feature_flags set enabled = true where key = 'whatsapp';
insert into private.center_send_rate (center_id) select id from public.centers on conflict do nothing;
select count(private.refresh_center_stats(c.id, :'today'::date - 40, :'today'::date - 1)) from public.centers c;
delete from private.stats_dirty;
-- Each teacher took half of every finished month, on its last day.
insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, teacher_user_id, created_by)
  select center_id, (date_trunc('month', business_date) + interval '1 month')::date - 1, 'teacher_payout', 'cash', -sum(teacher_piasters) / 2, teacher_user_id, center_owner
  from public.revenue_allocations r join lateral (select m.user_id as center_owner from public.center_members m where m.center_id = r.center_id and m.role = 'center_owner') o on true
  where business_date < date_trunc('month', :'today'::date) group by center_id, date_trunc('month', business_date), teacher_user_id, center_owner;

insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, category, created_by)
  select distinct center_id, business_date, 'expense'::public.cashbox_kind, 'cash'::public.payment_method, -1500 - 100 * g, 'Expense ' || g, created_by
  from public.cashbox_transactions, generate_series(1, 4) g where kind = 'payment';
insert into public.cashbox_daily_stats (center_id, business_date, kind, method, category, created_by, in_piasters, out_piasters, entries)
  select center_id, business_date, kind, method, coalesce(category, ''), created_by, sum(greatest(amount_piasters, 0)), sum(greatest(-amount_piasters, 0)), count(*)
  from public.cashbox_transactions group by 1, 2, 3, 4, 5, 6;

set session_replication_role = origin;

-- Finished months close as they do at night.
-- Platform billing: a plan for every center, then the real month close.
insert into public.platform_plans (id, name) values (pg_temp.k('plan'), 'Standard');
insert into public.platform_plan_versions (id, plan_id, whatsapp_piasters, valid_from) values (pg_temp.k('planv'), pg_temp.k('plan'), 75, now() - interval '400 days');
insert into public.platform_plan_tiers values (pg_temp.k('planv'), 0, 1000), (pg_temp.k('planv'), 500, 800), (pg_temp.k('planv'), 2000, 600);
insert into public.center_plans (center_id, plan_id, created_at) select id, pg_temp.k('plan'), date_trunc('month', now()) - interval '10 days' from c;
analyze;
select sum(private.close_months(id, (date_trunc('month', :'today'::date) - interval '1 month')::date)) as closed_months from public.centers;

-- ------------------------------------------------------------------ checks
create function pg_temp.must_be_zero(p_what text, p_sql text) returns void language plpgsql as $$
declare n bigint;
begin
  execute 'select count(*) from (' || p_sql || ') q' into n;
  if n > 0 then raise exception '%: % bad rows', p_what, n; end if;
end $$;
-- Every foreign key that starts in public, checked with an anti-join.
do $$
declare f record;
begin
  for f in
    select c.conname, c.conrelid::regclass src, c.confrelid::regclass dst,
      (select string_agg(format('d.%I = s.%I', fa.attname, a.attname), ' and ') from unnest(c.conkey, c.confkey) k(a, f)
        join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.a join pg_attribute fa on fa.attrelid = c.confrelid and fa.attnum = k.f) cond,
      (select string_agg(format('s.%I is not null', a.attname), ' and ') from unnest(c.conkey) k(a) join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.a) present
    from pg_constraint c join pg_class r on r.oid = c.conrelid
    where c.contype = 'f' and c.conparentid = 0 and r.relnamespace = 'public'::regnamespace
  loop
    perform pg_temp.must_be_zero(f.conname, format('select 1 from %s s where %s and not exists (select 1 from %s d where %s)', f.src, f.present, f.dst, f.cond));
  end loop;
end $$;
select pg_temp.must_be_zero('payments = cashbox', 'select 1 from public.payments p left join public.cashbox_transactions t on t.payment_id = p.id where t.amount_piasters is distinct from p.amount_piasters');
select pg_temp.must_be_zero('payments = allocations', 'select 1 from public.payments p left join (select payment_id, sum(gross_piasters) g from public.revenue_allocations group by 1) a on a.payment_id = p.id where a.g is distinct from p.amount_piasters');
select pg_temp.must_be_zero('session dates', 'select 1 from public.class_sessions where business_date <> (starts_at at time zone ''Africa/Cairo'')::date');
select pg_temp.must_be_zero('money reconciles', 'select r.* from (select id from public.centers order by code limit 20) c cross join lateral private.reconcile(c.id, ''-infinity'') r');
select pg_temp.must_be_zero('invoices reconcile', 'select r.* from public.centers c cross join lateral private.reconcile_billing(c.id, ''-infinity'') r');
