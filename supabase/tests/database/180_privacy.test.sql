-- Account deletion requests and the copy of a center's data (roadmap step 19).
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();
select tests.seed_world();
create function tests.err(p_who text, p_sql text, p_aal text default null) returns text language plpgsql as $$
begin
  perform tests.as_user(p_who, coalesce(p_aal, case when p_who = 'admin' then 'aal2' else 'aal1' end));
  begin execute p_sql; exception when others then perform tests.as_postgres(); return sqlstate; end;
  perform tests.as_postgres();
  return 'ok';
end $$;
create function tests.ask(p_who text, p_expr text) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform tests.as_user(p_who, case when p_who = 'admin' then 'aal2' else 'aal1' end);
  execute 'select to_jsonb(' || p_expr || ')' into j;
  perform tests.as_postgres();
  return j;
end $$;
grant execute on all functions in schema tests to authenticated;

-- --- asking -------------------------------------------------------------------
select is(tests.ask('studentSA', 'public.my_deletion_request()'), null, 'nothing asked yet');
select isnt(tests.ask('studentSA', 'public.request_account_deletion(true)'), null, 'a student asks');
select is(tests.ask('studentSA', 'public.request_account_deletion(true)'), tests.ask('studentSA', 'public.my_deletion_request()'), 'twice is once');
select is(tests.ask('studentSB', 'public.my_deletion_request()'), null, 'nobody else sees it');
select is(tests.ask('studentSA', 'public.request_account_deletion(false)'), null, 'and takes it back');
select is(tests.err('admin', 'select public.request_account_deletion(true)'), 'PT403', 'not the platform admin');
select is(tests.err('studentSA', 'select public.request_account_deletion(null)'), 'PT422', 'yes or no');
select is(tests.err(w, 'select public.request_account_deletion(true)'), 'ok', w || ' asks') from unnest(array['studentSA', 'teacherT', 'ownerA']) w;
select is(tests.err(w, q), 'PT403', w || ' refused: ' || q)
from unnest(array['ownerA', 'staffA2', 'teacherT', 'studentSA']) w,
     unnest(array['select public.admin_deletion_requests()', 'select public.admin_finish_deletion(tests.id(''studentSA''))']) q;
select is(tests.err('admin', 'select public.admin_finish_deletion(tests.id(''studentSA''))', 'aal1'), 'PT403', 'the admin needs the second factor');
select is(jsonb_array_length(tests.ask('admin', 'public.admin_deletion_requests()')), 3, 'the admin sees them');
select is((select x ->> 'centers' from jsonb_array_elements(tests.ask('admin', 'public.admin_deletion_requests()')) x where x ->> 'kind' = 'teacher'), 'Center A، Center B', 'with their centers');

-- --- finishing ----------------------------------------------------------------
update public.students set phone = '01012345678' where id = tests.id('SA');
insert into auth.sessions (id, user_id, created_at, updated_at) values (gen_random_uuid(), tests.id('studentSA'), now(), now());
select is(tests.err('admin', 'select public.admin_finish_deletion(tests.id(''studentSB''))'), 'PT404', 'only somebody who asked');
select is(tests.err('admin', 'select public.admin_finish_deletion(tests.id(''ownerA''))'), 'PT409', 'not the owner of an open center');
select is(tests.err('admin', 'select public.admin_finish_deletion(tests.id(''studentSA''))'), 'ok', 'done');
select is(tests.err('admin', 'select public.admin_finish_deletion(tests.id(''teacherT''))'), 'ok', 'a teacher');
select is(tests.err('admin', 'select public.admin_finish_deletion(tests.id(''studentSA''))'), 'PT404', 'once');
select is((select count(*)::integer from auth.sessions where user_id = tests.id('studentSA')), 0, 'signed out everywhere');
select ok((select banned_until = 'infinity' and encrypted_password = '' from auth.users where id = tests.id('studentSA')), 'the login is gone');
select is((select phone from public.students where id = tests.id('SA')), null, 'the phone number is gone');
select is((select full_name from public.students where id = tests.id('SA')), 'Student SA', 'the record of the center stays');
select isnt((select phone from public.teachers where user_id = tests.id('teacherT')), '01000000001', 'and the phone of the teacher');
select is(jsonb_array_length(tests.ask('admin', 'public.admin_deletion_requests()')), 1, 'one left');
select is((select count(*)::integer from private.password_permits), 0, 'no permit stays behind');
select is((select count(*)::integer from public.audit_log where action like 'account.deletion%'), 7, 'audited');

-- --- a copy of the center's data ------------------------------------------------
select is(tests.err(w, 'select public.export_center_data(''students'')'), 'PT403', w || ' cannot take a copy') from unnest(array['staffA2', 'teacherT2', 'studentSB', 'admin']) w;
select is(tests.err('ownerA', 'select public.export_center_data(''secrets'')'), 'PT422', 'known parts only');
select is(tests.err('ownerA', format('select public.export_center_data(%L, %L)', p, 'x')), 'PT422', 'bad page of ' || p)
from unnest(array['students', 'guardians', 'subscriptions', 'payments', 'attendance', 'grades']) p;
select is(tests.ask('ownerA', format('public.export_center_data(%L)', p)), '{"rows": [], "next": null}'::jsonb, 'empty: ' || p)
from unnest(array['guardians', 'subscriptions', 'payments', 'attendance', 'grades']) p;
select is(tests.ask('ownerA', 'public.export_center_data(''students'')') #>> '{rows,0,1}', 'Student SA', 'his students');
select is(jsonb_array_length(tests.ask('ownerA', 'public.export_center_data(''students'')') -> 'rows'), 1, 'and only his');
insert into public.students (center_id, student_number, full_name) select tests.id('B'), n, 'Many ' || n from generate_series(2001, 3500) n;
select is(tests.ask('ownerB', 'public.export_center_data(''students'')') ->> 'next', '2999', 'a full page says where the next one starts');
select is(jsonb_array_length(tests.ask('ownerB', 'public.export_center_data(''students'', ''2999'')') -> 'rows'), 501, 'the rest');
select is(tests.ask('ownerB', 'public.export_center_data(''students'', ''2999'')') ->> 'next', null, 'and no more');
select ok(exists (select 1 from public.audit_log where action = 'center.export' and center_id = tests.id('B')), 'audited');
select * from finish();
rollback;
