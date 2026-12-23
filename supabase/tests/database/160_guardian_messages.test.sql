-- Guardian messages (step 17): nothing without consent, nothing twice, texts,
-- times, retries, webhooks, costs, and who may do what.
begin;
select * from no_plan();
select tests.seed_world();
create function tests.err(p_who text, p_sql text) returns text language plpgsql as $$
begin
  if p_who = 'service' then perform tests.as_service(); else perform tests.as_user(p_who, 'aal2'); end if;
  execute p_sql;
  perform tests.as_postgres();
  return 'ok';
exception when others then perform tests.as_postgres(); return sqlstate; end $$;
create function tests.ask(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  if p_who = 'service' then perform tests.as_service(); else perform tests.as_user(p_who, 'aal2'); end if;
  execute 'select to_jsonb(' || p_sql || ')' into r;
  perform tests.as_postgres();
  return r;
end $$;
create function tests.keep(p_key text, p_id uuid) returns void language sql security definer as $$insert into tests.fx values (p_key, p_id)$$;
create function tests.today() returns date language sql security definer as $$ select private.center_today(tests.id('A')) $$;
create function tests.key() returns text language sql security definer as $$ select decrypted_secret from vault.decrypted_secrets where name = 'worker_key' $$;
create function tests.claim(p_limit integer default 50) returns jsonb language sql as
  $$ select tests.ask('service', format('public.svc_outbox_claim(%L, %s)', tests.key(), p_limit)) $$;
create function tests.report(p jsonb) returns integer language sql as
  $$ select tests.ask('service', format('public.svc_outbox_report(%L, %L::jsonb)', tests.key(), p))::integer $$;
create function tests.hook(p jsonb) returns integer language sql as
  $$ select tests.ask('service', format('public.svc_whatsapp_status(%L::jsonb)', p))::integer $$;
-- Everything due now, whatever the hour the test runs at.
create function tests.due() returns void language sql security definer as
  $$ update public.notification_outbox set next_attempt_at = now() - interval '1 second' where status = 'pending';
     insert into private.center_send_rate (center_id) values (tests.id('A')) on conflict (center_id) do update set sent = 0, window_start = now() $$;
create function tests.box(p_status text default null) returns integer language sql security definer as
  $$ select count(*)::integer from public.notification_outbox where p_status is null or status::text = p_status $$;

grant execute on all functions in schema tests to public;

-- --- world: four students, their guardians, one subject ---------------------
select tests.as_user('ownerA');
select tests.keep('Math', public.save_subject('رياضيات', 'الصف الأول', null));
select tests.as_postgres();
do $$
declare n integer; r record;
begin
  for n in 1..5 loop
    perform tests.as_user('ownerA');
    select * into r from public.register_student(p_full_name => 'طالب ' || n, p_guardian_name => 'ولي أمر ' || n, p_guardian_phone => '0100000000' || n,
      p_whatsapp_consent => case when n <= 3 then 'paper'::public.consent_method end,
      p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('Math'))));
    perform tests.as_postgres();
    perform tests.keep('S' || n, r.student_id);
    perform tests.keep('G' || n, (select id from public.guardian_contacts where student_id = r.student_id));
  end loop;
end $$;
create function tests.session(p_ago integer, p_status text default 'scheduled') returns uuid language plpgsql security definer as $$
declare v_id uuid; v_at timestamptz := ((tests.today() - p_ago) + time '00:00') at time zone 'Africa/Cairo' + (select count(*) from public.class_sessions) * interval '1 second';
begin
  insert into public.class_sessions (center_id, subject_id, starts_at, ends_at, status) values (tests.id('A'), tests.id('Math'), v_at, v_at + interval '1 hour', p_status::public.session_status) returning id into v_id;
  return v_id;
end $$;
create function tests.mark(p_session uuid, p_student text, p_status text) returns void language sql security definer as $$
  insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  select s.center_id, s.id, s.business_date, s.subject_id, tests.id(p_student), p_status::public.attendance_status, 'manual', now() from public.class_sessions s where s.id = p_session $$;

-- --- numbers, texts, times --------------------------------------------------
select is(private.wa_phone(x.a), x.b, 'number ' || x.a) from (values ('01012345678', '201012345678'), ('+201012345678', '201012345678'), ('00201012345678', '201012345678'),
  ('966501234567', '966501234567'), ('0223456789', null), ('0501234567', null)) x (a, b);
select is(private.render_template('أهلا {{1}} و{{2}}. {{1}}', array['{{2}}', 'ب']), 'أهلا {{2}} وب. {{2}}', 'values are put in once, never read as places');
select is(private.wa_text(E' سطر\n\nتاني\t  كلام ', 50), 'سطر تاني كلام', 'no line breaks or runs of spaces in a value');
select is(char_length(private.wa_text(repeat('س', 300), 250)), 250, 'long values are cut');
select is(private.send_time(tests.id('A'), '2026-07-10 23:30+03'), '2026-07-11 09:00+03'::timestamptz, 'late evening waits for the morning (summer time)');
select is(private.send_time(tests.id('A'), '2026-12-10 03:00+02'), '2026-12-10 09:00+02'::timestamptz, 'night waits for the morning (winter time)');
select is(private.send_time(tests.id('A'), '2026-12-10 18:00+02'), '2026-12-10 18:00+02'::timestamptz, 'the evening is fine');
select ok((select bool_and(body !~ '^\s*\{\{' and body !~ '\}\}\s*$' and body like '%إيقاف%') from public.message_templates where approved_at is null), 'every template says how to stop, and starts and ends with fixed text');
select ok((select max(char_length(body)) + 80 + 60 + 10 + 220 + 250 + 250 <= 1024 from public.message_templates), 'the longest message still fits');

-- --- everything is off until it is switched on ------------------------------
select tests.keep('C0', tests.session(0));
select is(tests.ask('ownerA', 'public.close_session(tests.id(''C0''))')::integer, 5, 'five absent');
select is(tests.box(), 0, 'off: no alert is queued');
select is(tests.err('ownerA', $$select public.admin_set_feature('whatsapp', true)$$), 'PT403', 'a center cannot switch it on');
select is(tests.err('admin', $$select public.admin_set_feature('ai_calls', true)$$), 'PT422', 'AI calls cannot be switched on at all');
select is(tests.err('admin', $$select public.admin_set_feature('whatsapp', true, tests.id('A'))$$), 'ok', 'on for the center');
select tests.keep('C1', tests.session(0));
select tests.ask('ownerA', 'public.close_session(tests.id(''C1''))') is not null as closed \gset
select is(tests.box(), 0, 'off for the platform: still nothing');
select is(tests.err('admin', $$select public.admin_set_feature('whatsapp', true)$$), 'ok', 'on for the platform');
select tests.keep('C2', tests.session(0));
select tests.ask('ownerA', 'public.close_session(tests.id(''C2''))') is not null as closed \gset
select is(tests.box(), 0, 'no approved template: still nothing');
select is(tests.err('ownerA', $$select public.admin_set_template(id, true) from public.message_templates$$), 'PT403', 'a center cannot approve a template');
select is(tests.err('admin', $$select public.admin_set_template(id, true) from public.message_templates$$), 'ok', 'templates approved');

-- --- absence ----------------------------------------------------------------
select tests.keep('C3', tests.session(0));
select tests.mark(tests.id('C3'), 'S3', 'present');
select is(tests.ask('ownerA', 'public.close_session(tests.id(''C3''))')::integer, 4, 'four absent');
select is(tests.box(), 2, 'only guardians who agreed get an alert');
select ok((select bool_and(next_attempt_at >= now() + interval '9 minutes') from public.notification_outbox), 'ten minutes to put a mistake right');
select is(tests.ask('ownerA', 'public.reopen_session(tests.id(''C3''))'), '""'::jsonb, 'reopened');
select tests.ask('ownerA', 'public.close_session(tests.id(''C3''))') is not null as closed \gset
select is(tests.box(), 2, 'closing again queues nothing twice');
select is(tests.ask('service', format('public.svc_outbox_claim(%L)', tests.key())), '[]'::jsonb, 'not due yet');
select is(tests.err('service', $$select public.svc_outbox_claim('wrong')$$), 'PT403', 'a wrong worker key');
select is(tests.err('service', $$select public.svc_outbox_claim(null)$$), 'PT403', 'no worker key');
select is(tests.err('ownerA', $$select public.svc_outbox_claim('x')$$), '42501', 'nobody signed in may call the worker functions');
-- S2 turns out to be excused, and G1 says stop at the last moment.
update public.attendance set status = 'excused' where session_id = tests.id('C3') and student_id = tests.id('S2');
select tests.due();
create temporary table got as select tests.claim() as j;
select is(jsonb_array_length((select j from got)), 1, 'one message leaves');
select is((select j #>> '{0,to}' from got), '201000000001', 'to the right number');
select is((select j #> '{0,variables}' from got), to_jsonb(array['طالب 1', 'رياضيات', to_char(tests.today(), 'FMDD/FMMM'), (select name from public.centers where id = tests.id('A'))]), 'with the right words');
select is((select error_code from public.notification_outbox where student_id = tests.id('S2')), 'no_longer_true', 'no longer absent: not told');
select is(tests.claim(), '[]'::jsonb, 'claimed once, never handed out again');
select tests.keep('M1', (select id from public.notification_outbox where student_id = tests.id('S1')));

-- --- price, answers, delivery -----------------------------------------------
select is(tests.err('admin', $$select public.admin_set_center_plan(tests.id('A'), public.admin_save_plan('خطة', '[{"above":0,"unit_piasters":500}]', 75, 0))$$), 'ok', 'a plan with a message price');
select is(tests.report(jsonb_build_array(jsonb_build_object('id', tests.id('M1'), 'provider_id', 'wamid.1'))), 1, 'sent');
select is(tests.report(jsonb_build_array(jsonb_build_object('id', tests.id('M1'), 'provider_id', 'wamid.9'))), 0, 'the same answer twice counts once');
select results_eq($$select status::text, cost_piasters, provider_message_id from public.notification_outbox where id = tests.id('M1')$$, $$values ('sent', 75::bigint, 'wamid.1')$$, 'priced when it left');
select is(tests.hook(jsonb_build_array(jsonb_build_object('id', tests.id('M1'), 'provider_id', 'wamid.1', 'status', 'read'))), 1, 'read');
select is(tests.hook(jsonb_build_array(jsonb_build_object('id', tests.id('M1'), 'provider_id', 'wamid.1', 'status', 'delivered'))), 0, 'an older notice changes nothing');
select is(tests.hook(jsonb_build_array(jsonb_build_object('id', tests.id('M1'), 'provider_id', 'wamid.other', 'status', 'failed'))), 0, 'a notice about another message changes nothing');
select is(tests.hook(jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'provider_id', 'x', 'status', 'read'))), 0, 'an unknown message changes nothing');
select is(tests.ask('ownerA', 'public.whatsapp_home()') #> '{month}', '{"waiting":0,"sent":1,"delivered":1,"failed":0,"skipped":1,"cost":75}'::jsonb, 'the center sees the count and the cost');
select is(tests.ask('admin', 'public.admin_whatsapp()') #> '{centers,0,cost}', '75'::jsonb, 'and so does the admin');

-- --- retries, unknown results, failure --------------------------------------
create function tests.make(p_student text) returns uuid language plpgsql security definer as $$
declare v uuid;
begin
  insert into public.notification_outbox (center_id, student_id, guardian_contact_id, kind, period_start, period_end)
  values (tests.id('A'), tests.id(p_student), tests.id('G' || right(p_student, 1)), 'weekly_report', tests.today() - 7, tests.today() - 1) returning id into v;
  perform tests.due();
  return v;
end $$;
select tests.keep('M2', tests.make('S1'));
do $$ begin
  for i in 1..4 loop
    perform tests.due(); perform tests.claim();
    perform tests.report(jsonb_build_array(jsonb_build_object('id', tests.id('M2'), 'code', '131016', 'retry', true)));
  end loop;
end $$;
select results_eq($$select status::text, attempts::integer, next_attempt_at > now() + interval '30 minutes' from public.notification_outbox where id = tests.id('M2')$$, $$values ('pending', 4, true)$$, 'it waits longer every time');
select tests.due(); select tests.claim() is not null as c \gset
select tests.report(jsonb_build_array(jsonb_build_object('id', tests.id('M2'), 'code', '131016', 'retry', true))) as c \gset
select is((select status::text from public.notification_outbox where id = tests.id('M2')), 'dead', 'five tries, then it stops');
select is(tests.err('staffA1', format('select public.retry_message(%L)', tests.id('M2'))), 'PT403', 'not without the permission');
select is(tests.err('ownerB', format('select public.retry_message(%L)', tests.id('M2'))), 'PT404', 'another center cannot see it');
select is(tests.err('ownerA', format('select public.retry_message(%L)', tests.id('M1'))), 'PT409', 'a delivered message is not sent again');
select is(tests.err('ownerA', format('select public.retry_message(%L)', tests.id('M2'))), 'ok', 'sent again by hand');
select tests.due(); select is(jsonb_array_length(tests.claim()), 1, 'and it leaves');
-- The worker dies here: no answer.
update public.notification_outbox set updated_at = now() - interval '20 minutes' where id = tests.id('M2');
select is(private.kick_whatsapp(), 0, 'cleaned; no address is set, so nobody is called');
select is((select error_code from public.notification_outbox where id = tests.id('M2')), 'unknown_result', 'no answer: not sent again by itself');
select is(tests.hook(jsonb_build_array(jsonb_build_object('id', tests.id('M2'), 'provider_id', 'wamid.2', 'status', 'delivered'))), 1, 'a late notice');
select results_eq($$select status::text, cost_piasters from public.notification_outbox where id = tests.id('M2')$$, $$values ('delivered', 75::bigint)$$, 'sets it right');
select tests.keep('M3', tests.make('S1')); select tests.claim() is not null as c \gset
select tests.report(jsonb_build_array(jsonb_build_object('id', tests.id('M3'), 'provider_id', 'wamid.3'))) as c \gset
select tests.hook(jsonb_build_array(jsonb_build_object('id', tests.id('M3'), 'provider_id', 'wamid.3', 'status', 'failed', 'code', '131026'))) as c \gset
select results_eq($$select status::text, cost_piasters, error_code from public.notification_outbox where id = tests.id('M3')$$, $$values ('dead', null::bigint, '131026')$$, 'not delivered: not paid for');
select tests.keep('M9', tests.make('S1'));
update public.notification_outbox set expires_at = now() - interval '1 minute' where id = tests.id('M9');
select private.kick_whatsapp() as c \gset
select is((select count(*)::integer from public.notification_outbox where error_code = 'too_late'), 1, 'too late is not sent');

-- --- consent at the last moment, opt-out ------------------------------------
select tests.keep('M4', tests.make('S3'));
insert into public.notification_outbox (center_id, student_id, guardian_contact_id, kind) values (tests.id('A'), tests.id('S4'), tests.id('G4'), 'weekly_report');
select tests.due();
select is(tests.ask('service', $$public.svc_whatsapp_opt_out('{201000000003,201999999999}')$$), '1'::jsonb, 'guardian 3 wrote stop');
select is(tests.ask('service', $$public.svc_whatsapp_opt_out('{201000000003}')$$), '0'::jsonb, 'twice is the same');
select is(tests.claim(), '[]'::jsonb, 'nothing leaves without a consent');
select is((select count(*)::integer from public.notification_outbox where error_code = 'no_consent'), 2, 'neither after a stop nor without any answer');
select is((select action from public.audit_log where entity_id = tests.id('G3')::text order by created_at desc, id desc limit 1), 'guardian.opt_out', 'audited');
select is(tests.ask('ownerA', $$(select jsonb_agg(jsonb_build_object('n', full_name, 's', stopped_at is not null) order by student_number) from public.consent_list('waiting') where full_name like 'طالب %')$$),
  '[{"n":"طالب 3","s":true},{"n":"طالب 4","s":false},{"n":"طالب 5","s":false}]'::jsonb, 'the center sees who did not agree and who stopped');
select is(tests.ask('ownerA', $$(select count(*) from public.consent_list('agreed'))$$), '2'::jsonb, 'and who agreed');
-- A changed number needs a new consent.
select tests.keep('M5', tests.make('S1'));
update public.guardian_contacts set phone = '01111111111' where id = tests.id('G1');
select is(tests.claim(), '[]'::jsonb, 'a new number has no consent');
update public.guardian_contacts set phone = '01000000001' where id = tests.id('G1');

-- --- limits -----------------------------------------------------------------
delete from public.notification_outbox;
insert into public.notification_outbox (center_id, student_id, guardian_contact_id, kind, period_start, period_end)
select tests.id('A'), tests.id('S1'), tests.id('G1'), 'weekly_report', tests.today() - 7, tests.today() - 1 from generate_series(1, 350);
select tests.due();
select is(sum(jsonb_array_length(tests.claim(100)))::integer, 300, 'a center sends at most 300 a minute') from generate_series(1, 5);
update private.center_send_rate set window_start = now() - interval '2 minutes';
select is(jsonb_array_length(tests.claim(100)), 50, 'the rest in the next minute');
update public.centers set status = 'suspended' where id = tests.id('A');
select tests.keep('M6', tests.make('S1'));
select is(tests.claim(), '[]'::jsonb, 'a suspended center sends nothing');
update public.centers set status = 'active' where id = tests.id('A');
select is(tests.err('ownerA', 'select public.save_whatsapp_settings(false, true, true)'), 'ok', 'the center turns the weekly report off');
select is(tests.claim(), '[]'::jsonb, 'then it does not leave');
select is((select error_code from public.notification_outbox where id = tests.id('M6')), 'turned_off', 'and says why');
select is(tests.err('ownerA', 'select public.save_whatsapp_settings(true, true, true)'), 'ok', 'and on again');
select is(tests.err('staffA1', 'select public.save_whatsapp_settings(true, true, true)'), 'PT403', 'staff need the permission');
select is(tests.err('teacherT', 'select public.whatsapp_home()'), 'PT403', 'a teacher has no such page');

-- --- weekly report ----------------------------------------------------------
delete from public.notification_outbox;
delete from private.outbox_dedupe;
select tests.keep('W1', tests.session(2, 'closed')); select tests.mark(tests.id('W1'), 'S1', 'present'); select tests.mark(tests.id('W1'), 'S2', 'absent');
select tests.keep('W2', tests.session(3, 'closed')); select tests.mark(tests.id('W2'), 'S1', 'absent'); select tests.mark(tests.id('W2'), 'S5', 'absent');
insert into public.exams (id, center_id, subject_id, title, held_on, max_score, published_at) values (tests.id('W1'), tests.id('A'), tests.id('Math'), 'الباب الأول', tests.today() - 3, 20, now() - interval '2 days');
insert into public.exam_results (exam_id, student_id, center_id, score) values (tests.id('W1'), tests.id('S1'), tests.id('A'), 17.5), (tests.id('W1'), tests.id('S2'), tests.id('A'), null);
select is(private.weekly_variables(tests.id('A'), tests.id('S1'), tests.today() - 7, tests.today() - 1),
  array['طالب 1', (select name from public.centers where id = tests.id('A')), to_char(tests.today() - 7, 'FMDD/FMMM'), to_char(tests.today() - 1, 'FMDD/FMMM'),
        'حضر 1 وغاب 1 (الغياب: رياضيات ' || to_char(tests.today() - 3, 'FMDD/FMMM') || ')', 'رياضيات - الباب الأول: 17.5 من 20', 'مفيش ملاحظات'], 'the words of a report');
select is((private.weekly_variables(tests.id('A'), tests.id('S2'), tests.today() - 7, tests.today() - 1))[6], 'رياضيات - الباب الأول: مدخلش الامتحان', 'who did not sit an exam');
-- Due an hour ago, whatever today is; and the add-on was on before that.
create function tests.weekly_due(p_hours integer) returns void language plpgsql security definer as $$
declare v timestamp := (now() at time zone 'Africa/Cairo') - make_interval(hours => p_hours);
begin
  alter table public.feature_flags disable trigger user;
  update public.feature_flags set updated_at = now() - interval '5 days';
  alter table public.feature_flags enable trigger user;
  update public.centers set guardian_report_weekday = extract(dow from v), guardian_report_time = date_trunc('minute', v)::time where id = tests.id('A');
end $$;
select tests.weekly_due(-2);
select is(private.queue_weekly_reports(tests.id('A')), 0, 'not before its hour');
select tests.weekly_due(30);
select is(private.queue_weekly_reports(tests.id('A')), 0, 'not a day late');
select tests.weekly_due(1);
update public.feature_flags set enabled = false where key = 'whatsapp' and center_id = tests.id('A');
select is(private.queue_weekly_reports(tests.id('A')), 0, 'not when it is off');
alter table public.feature_flags disable trigger user;
update public.feature_flags set enabled = true, updated_at = now() - interval '5 days' where key = 'whatsapp' and center_id = tests.id('A');
alter table public.feature_flags enable trigger user;
select is(private.queue_weekly_reports(tests.id('A')), 2, 'students with something to tell, whose guardians agreed');
select is(private.queue_weekly_reports(tests.id('A')), 0, 'once a week');
select is((select bool_and(period_end = (now() at time zone 'Africa/Cairo' - interval '1 hour')::date - 1 and period_start = period_end - 6) from public.notification_outbox), true, 'seven whole days before the report day');
delete from private.guardian_runs;
select is(private.queue_weekly_reports(tests.id('A')), 0, 'even if the job forgets that it ran, nobody is told twice');
select tests.due();
select is(jsonb_array_length(tests.claim()), 2, 'both leave');
select ok(tests.ask('ownerA', 'public.preview_weekly_report(tests.id(''S1''))') ->> 'text' like 'السلام عليكم، ده تقرير متابعة طالب 1 في%17.5 من 20%إيقاف', 'the center reads the message before it leaves');
select is(tests.err('ownerB', 'select public.preview_weekly_report(tests.id(''S1''))'), 'PT404', 'not another center');

-- --- subscriptions ----------------------------------------------------------
delete from public.notification_outbox;
select tests.as_user('ownerA');
select public.set_subject_price(tests.id('Math'), 'session_bundle', 40000, 8, 30);
select tests.as_postgres();
insert into public.subscriptions (center_id, student_id, subject_id, subject_price_id, kind, list_price_piasters, starts_on, ends_on, sessions_total, sessions_used, request_id, created_by, created_at)
select tests.id('A'), tests.id(x.s), tests.id('Math'), (select id from public.subject_prices where subject_id = tests.id('Math') and valid_to is null), 'session_bundle', 40000,
       tests.today() - 20, tests.today() + x.d, 8, x.used, gen_random_uuid(), tests.id('ownerA'), now() - interval '1 hour'
from (values ('S1', 10, 7), ('S2', -2, 3), ('S5', 1, 2)) x (s, d, used);
create function tests.alerts() returns integer language plpgsql security definer as $$
begin
  delete from private.guardian_runs where kind = 'ending';
  -- The job starts at 10:00 local time; the test may run at any hour.
  update public.centers set timezone = (select z.name from pg_timezone_names z where (now() at time zone z.name)::time between '12:00' and '20:00'
    and (now() at time zone z.name)::date = tests.today() and z.name like '%/%' limit 1) where id = tests.id('A');
  return private.queue_subscription_alerts(tests.id('A'));
end $$;
select case when exists (select 1 from pg_timezone_names z where (now() at time zone z.name)::time between '12:00' and '20:00' and (now() at time zone z.name)::date = tests.today())
  then is(tests.alerts(), 2, 'one is ending and one has ended; the third guardian did not agree') else skip('no usable time zone at this hour', 1) end;
select is(private.queue_subscription_alerts(tests.id('A')), 0, 'once a day');
select is(tests.alerts(), 0, 'and once for each subscription');
select tests.due();
select is(tests.claim() @? '$[*] ? (@.template == "guardian_subscription_ending" && @.variables[3] starts with "فاضل حصة واحدة، وآخر يوم")', true, 'says what is left');

-- --- log --------------------------------------------------------------------
select is(tests.ask('ownerA', '(select count(*) from public.message_log())'), '2'::jsonb, 'the log');
select is(tests.ask('ownerA', $$(select count(*) from public.message_log('failed'))$$), '0'::jsonb, 'by state');
select is(tests.ask('ownerB', '(select count(*) from public.message_log())'), '0'::jsonb, 'another center sees none of it');
select is(tests.err('staffA1', 'select * from public.message_log()'), 'PT403', 'staff need the permission');
select ok(not has_schema_privilege('authenticated', 'vault', 'usage'), 'nobody signed in can read the vault');
select * from finish();
rollback;
