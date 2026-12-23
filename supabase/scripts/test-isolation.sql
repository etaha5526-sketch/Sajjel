-- Every API function, called by the people of one center with the ids of
-- another. For each function, role and id: nothing of the other center may
-- change, and nothing of it may be in the answer or in the error. New functions
-- are picked up by themselves; one the sweep cannot call makes it fail.
-- Runs on the synthetic data of supabase/perf/generate.sh and changes nothing.
\set ON_ERROR_STOP on
begin;
set local client_min_messages = notice;
create schema iso;

create table iso.ids (side text, key text, val text, primary key (side, key));
create table iso.role (name text primary key, uid uuid);
create table iso.args (name text primary key, tpl text);
create table iso.case_args (fn text, args jsonb);
create table iso.foreign_value (val text primary key);
create table iso.result (fn text, who text, swapped text, ok boolean, detail text, touched text, leaked text, answered boolean);

-- The attacking center is A, the attacked one B; the teacher of A does not teach in B.
insert into iso.ids select 'A', 'center', id::text from public.centers where code = 'perf00001';
insert into iso.ids select 'B', 'center', c.id::text from public.centers c
  where not exists (select 1 from public.center_members x join public.center_members y on y.user_id = x.user_id
    where x.center_id = c.id and y.center_id = (select val::uuid from iso.ids where side = 'A')) order by c.code limit 1;

create function iso.v(p_side text, p_key text) returns text language sql stable as $$ select val from iso.ids where side = p_side and key = p_key $$;
create function iso.act(p_uid uuid, p_aal text default 'aal1') returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant usage on schema iso to authenticated;

do $$
declare s text; c uuid; o uuid; e record; k text; x text;
begin
  foreach s in array array['A', 'B'] loop
    c := iso.v(s, 'center')::uuid;
    select en.student_id, en.subject_id, en.group_id, en.id, su.teacher_user_id, st.user_id, st.qr_token into strict e
      from public.enrollments en join public.subjects su on su.id = en.subject_id join public.students st on st.id = en.student_id
      join public.class_sessions cs on cs.subject_id = en.subject_id and cs.group_id = en.group_id and cs.status = 'scheduled'
      where en.center_id = c and exists (select 1 from public.teacher_notes n where n.student_id = st.id and n.subject_id = en.subject_id)
        and exists (select 1 from public.subscriptions b where b.student_id = st.id and b.subject_id = en.subject_id and b.kind = 'monthly')
      order by en.id limit 1;
    insert into iso.ids values (s, 'student', e.student_id), (s, 'subject', e.subject_id), (s, 'group', e.group_id),
      (s, 'enrollment', e.id), (s, 'teacher', e.teacher_user_id), (s, 'student_user', e.user_id), (s, 'card', 'CP1.' || e.qr_token);
    select user_id into o from public.center_members where center_id = c and role = 'center_owner';
    insert into iso.ids values (s, 'owner', o),
      (s, 'staff', (select min(user_id::text) from public.center_members where center_id = c and role = 'center_staff')),
      (s, 'session', (select id from public.class_sessions where subject_id = e.subject_id and group_id = e.group_id and status = 'scheduled' limit 1)),
      (s, 'closed_session', (select id from public.class_sessions where subject_id = e.subject_id and group_id = e.group_id and status = 'closed' order by business_date desc limit 1)),
      (s, 'note', (select id from public.teacher_notes where student_id = e.student_id and subject_id = e.subject_id limit 1)),
      (s, 'exam', (select id from public.exams where subject_id = e.subject_id order by held_on desc limit 1)),
      (s, 'subscription', (select id from public.subscriptions where student_id = e.student_id and subject_id = e.subject_id order by starts_on desc limit 1)),
      (s, 'payment', (select id from public.payments where student_id = e.student_id order by business_date desc limit 1)),
      (s, 'contact', (select id from public.guardian_contacts where student_id = e.student_id limit 1)),
      (s, 'package', (select id from public.packages where center_id = c limit 1)),
      (s, 'package_version', (select id from public.package_versions where center_id = c limit 1)),
      (s, 'price', (select id from public.subject_prices where subject_id = e.subject_id and model = 'monthly' limit 1)),
      (s, 'invoice', (select id from public.platform_invoices where center_id = c limit 1)),
      (s, 'message', (select id from public.notification_outbox where center_id = c limit 1)),
      -- One who has not signed in yet, and one in the archive.
      (s, 'new_student', (select min(id::text) from public.students where center_id = c and id <> e.student_id)),
      (s, 'archived_student', (select max(id::text) from public.students where center_id = c and id <> e.student_id)),
      (s, 'dead_message', (select max(id::text) from public.notification_outbox where center_id = c and kind = 'weekly_report')),
      (s, 'plan', (select plan_id from public.center_plans where center_id = c limit 1));
    update public.students set user_id = null where id = iso.v(s, 'new_student')::uuid;
    update public.students set deleted_at = now() where id = iso.v(s, 'archived_student')::uuid;
    update public.notification_outbox set status = 'dead' where id = iso.v(s, 'dead_message')::uuid;
    -- What the synthetic data does not hold, made by the center itself.
    perform iso.act(o);
    perform public.add_schedule_slot(p_subject_id => e.subject_id, p_weekday => 5, p_starts_at => '23:00', p_duration_minutes => 30, p_group_id => e.group_id);
    perform public.pay_teacher(p_teacher_user_id => e.teacher_user_id, p_amount_piasters => 100, p_method => 'cash', p_request_id => gen_random_uuid(), p_note => null);
    perform public.save_cash_entry(p_request_id => gen_random_uuid(), p_type => 'income', p_amount_piasters => 100, p_method => 'cash', p_category => 'Other', p_note => null, p_date => null);
    perform set_config('role', 'none', true);
    insert into public.teacher_invitations (center_id, teacher_user_id, center_name, teacher_name, status, created_by)
      select c, (select user_id from public.teachers t where not exists (select 1 from public.center_members m where m.user_id = t.user_id and m.center_id = c)
        order by case when s = 'A' then user_id::text end, user_id::text desc limit 1), 'x', 'y', 'pending', o returning id, teacher_user_id into e.id, e.teacher_user_id;
    insert into iso.ids values (s, 'invitation', e.id), (s, 'invited', e.teacher_user_id),
      (s, 'slot', (select id from public.schedule_slots where center_id = c limit 1)),
      (s, 'payout', (select id from public.cashbox_transactions where center_id = c and kind = 'teacher_payout' limit 1)),
      (s, 'entry', (select id from public.cashbox_transactions where center_id = c and kind = 'income' limit 1)),
      (s, 'code', (select teacher_code from public.teachers where user_id = iso.v(s, 'teacher')::uuid));
  end loop;
  insert into iso.role values ('owner', iso.v('A', 'owner')::uuid), ('staff', iso.v('A', 'staff')::uuid), ('teacher', iso.v('A', 'teacher')::uuid),
    ('invited teacher', iso.v('A', 'invited')::uuid), ('student', iso.v('A', 'student_user')::uuid),
    -- The platform admin's password without the second factor.
    ('admin aal1', (select user_id from public.accounts where kind = 'platform_admin'));

  -- Everything that belongs to B alone.
  for k, x in select c.relname, a.attname from pg_class c join pg_attribute a on a.attrelid = c.oid and a.atttypid = 'uuid'::regtype and a.attname = 'id'
    where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and not c.relispartition
      and exists (select 1 from pg_attribute b where b.attrelid = c.oid and b.attname = 'center_id') loop
    execute format('insert into iso.foreign_value select id::text from public.%I where center_id = %L on conflict do nothing', k, iso.v('B', 'center'));
  end loop;
  insert into iso.foreign_value select iso.v('B', 'center')
    union select user_id::text from public.center_members where center_id = iso.v('B', 'center')::uuid
    union select user_id::text from public.students where center_id = iso.v('B', 'center')::uuid and user_id is not null
    union select full_name from public.students where center_id = iso.v('B', 'center')::uuid
    union select full_name from public.guardian_contacts where center_id = iso.v('B', 'center')::uuid
    union select phone from public.guardian_contacts where center_id = iso.v('B', 'center')::uuid
    union select display_name from public.accounts a join public.center_members m using (user_id) where m.center_id = iso.v('B', 'center')::uuid
    union select name from public.centers where id = iso.v('B', 'center')::uuid;
end $$;

-- Which other center a call wrote to, and which shared table.
create function iso.touch() returns trigger language plpgsql security definer as $$
declare r jsonb := to_jsonb(case when tg_op = 'DELETE' then old else new end); t text := split_part(tg_argv[0], '.', 2);
begin
  if r ->> 'center_id' = iso.v('B', 'center') or r ->> 'id' = iso.v('B', 'center') or (r ->> 'center_id' is null
     and exists (select 1 from iso.foreign_value f where f.val in (r ->> 'id', r ->> 'user_id', r ->> 'student_id'))) then
    perform set_config('iso.touched', coalesce(current_setting('iso.touched', true), '') || ' ' || t, true);
  end if;
  return null;
end $$;
do $$
declare t record;
begin
  for t in select c.oid::regclass::text as name from pg_class c where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace)
      and c.relkind in ('r', 'p') and not c.relispartition loop
    execute format('create trigger zz_iso after insert or update or delete on %s for each row execute function iso.touch(%L)', t.name,
      case when position('.' in t.name) = 0 then 'public.' || t.name else t.name end);
  end loop;
end $$;

-- What each parameter gets. @x@ is an id of A, and of B when it is its turn.
insert into iso.args values
  ('p_center_id', '@center@'), ('p_student_id', '@student@'), ('p_subject_id', '@subject@'), ('p_group_id', '@group@'), ('p_enrollment_id', '@enrollment@'),
  ('p_teacher_user_id', '@teacher@'), ('p_user_id', '@staff@'), ('p_session_id', '@session@'), ('p_note_id', '@note@'), ('p_exam_id', '@exam@'),
  ('p_subscription_id', '@subscription@'), ('p_payment_id', '@payment@'), ('p_payment_ids', '{@payment@}'), ('p_contact_id', '@contact@'),
  ('p_package_id', '@package@'), ('p_invoice_id', '@invoice@'), ('p_plan_id', '@plan@'), ('p_invitation_id', '@invitation@'), ('p_slot_id', '@slot@'),
  ('p_payout_id', '@payout@'), ('p_entry_id', '@entry@'), ('p_teacher_code', '@code@'), ('p_code', '@card@'),
  ('p_request_id', gen_random_uuid()::text), ('p_event_id', gen_random_uuid()::text), ('p_amount_piasters', '100'), ('p_method', 'cash'), ('p_reason', 'A reason'),
  ('p_from', (current_date - 30)::text), ('p_to', current_date::text), ('p_month', date_trunc('month', current_date - 20)::date::text), ('p_date', current_date::text),
  ('p_name', 'A name'), ('p_full_name', 'A full name'), ('p_phone', '01000000001'), ('p_title', 'A title'), ('p_body', 'A text'), ('p_grade', 'Grade 1'),
  ('p_max_score', '20'), ('p_held_on', current_date::text), ('p_weekday', '4'), ('p_starts_at', '22:00'), ('p_duration_minutes', '30'), ('p_minutes', '30'),
  ('p_relation', 'father'), ('p_is_primary', 'false'), ('p_channel', 'whatsapp'), ('p_granted', 'true'), ('p_disabled', 'true'), ('p_accept', 'true'),
  ('p_model', 'monthly'), ('p_validity_days', '30'), ('p_price_piasters', '50000'), ('p_teacher_share_bp', '5000'), ('p_status', null), ('p_search', 'Student'),
  ('p_permissions', '{students.read}'), ('p_weekly', 'true'), ('p_absence', 'true'), ('p_ending', 'true'), ('p_up_to_id', '9223372036854775807'),
  ('p_expected_piasters', '0'), ('p_counted_piasters', '0'), ('p_type', 'income'), ('p_category', 'Other'), ('p_note', 'A note'),
  ('p_in_guardian_report', 'false'), ('p_visible_to_student', 'false'), ('p_items', '[{"subject_id": "@subject@", "share_bp": 10000}]'),
  ('p_grades', '[{"student_id": "@student@", "score": 5}]'), ('p_enrollments', '[{"subject_id": "@subject@", "group_id": "@group@"}]'),
  ('p_rows', '[{"full_name": "New student"}]'), ('p_kind', null), ('p_key', 'whatsapp'), ('p_enabled', 'true'), ('p_discount_bp', '0'), ('p_tiers', '[{"min": 1, "price": 100}]'),
  ('p_whatsapp_piasters', '1'), ('p_ai_call_piasters', '1'), ('p_issue_day', '5'), ('p_due_days', '7'), ('p_grace_days', '7'), ('p_due_on', (current_date + 20)::text),
  ('p_approved', 'true'), ('p_guardian_name', 'A guardian'), ('p_guardian_phone', '01000000002'), ('p_guardian_relation', 'father'), ('p_whatsapp_consent', 'paper'),
  ('p_from_number', '1001'), ('p_wanted', 'true'), ('p_limit', '20'), ('p_not_activated_only', 'false'), ('p_new_codes', 'false');
-- Functions that need more than the defaults above; several rows are several calls.
insert into iso.case_args values
  ('record_attendance', '{"p_session_id": "@session@", "p_event_id": "", "p_student_id": "@student@", "p_let_in": "true"}'),
  ('record_attendance', '{"p_session_id": "@session@", "p_event_id": "", "p_card": "@card@", "p_let_in": "true"}'),
  ('sync_attendance', '{"p_center_id": "@center@", "p_events": "[{\"id\": \"0dfe4c1e-58fd-4a3c-8d2c-0b8a5bd1f001\", \"session_id\": \"@session@\", \"student_id\": \"@student@\", \"method\": \"scan\", \"recorded_at\": \"now\"}]"}'),
  ('correct_attendance', '{"p_session_id": "@closed_session@", "p_student_id": "@student@", "p_status": "excused", "p_reason": "A reason"}'),
  ('sell_subscription', '{"p_student_id": "@student@", "p_request_id": "", "p_subject_price_id": "@price@", "p_pay_piasters": "100", "p_method": "cash"}'),
  ('sell_subscription', '{"p_student_id": "@student@", "p_request_id": "", "p_package_version_id": "@package_version@", "p_pay_piasters": "100", "p_method": "cash"}'),
  ('save_exam', '{"p_id": null, "p_subject_id": "@subject@", "p_title": "Exam", "p_max_score": "20", "p_held_on": "today", "p_group_id": "@group@"}'),
  ('save_exam', '{"p_id": "@exam@", "p_subject_id": "@subject@", "p_title": "Exam", "p_max_score": "20", "p_held_on": "today", "p_group_id": "@group@"}'),
  ('save_note', '{"p_id": null, "p_student_id": "@student@", "p_subject_id": "@subject@", "p_body": "Text", "p_in_guardian_report": "false", "p_visible_to_student": "false"}'),
  ('save_note', '{"p_id": "@note@", "p_student_id": "@student@", "p_subject_id": "@subject@", "p_body": "Text", "p_in_guardian_report": "false", "p_visible_to_student": "false"}'),
  ('save_guardian_contact', '{"p_student_id": "@student@", "p_full_name": "New", "p_phone": "01000000003", "p_relation": "father", "p_is_primary": "false"}'),
  ('save_guardian_contact', '{"p_student_id": "@student@", "p_full_name": "New", "p_phone": "01000000003", "p_relation": "father", "p_is_primary": "true", "p_contact_id": "@contact@"}'),
  ('save_subject', '{"p_name": "New", "p_teacher_user_id": "@teacher@"}'),
  ('save_subject', '{"p_name": "New", "p_teacher_user_id": "@teacher@", "p_subject_id": "@subject@"}'),
  ('save_subject_group', '{"p_subject_id": "@subject@", "p_name": "New"}'),
  ('save_subject_group', '{"p_subject_id": "@subject@", "p_name": "New", "p_group_id": "@group@"}'),
  ('my_invoice', '{"p_id": "@invoice@"}'), ('admin_invoice', '{"p_id": "@invoice@"}'), ('retry_message', '{"p_id": "@dead_message@"}'),
  ('regenerate_activation_code', '{"p_student_id": "@new_student@"}'), ('restore_student', '{"p_student_id": "@archived_student@"}'),
  ('record_guardian_consent', '{"p_contact_id": "@contact@", "p_channel": "whatsapp", "p_granted": "true", "p_method": "paper"}'),
  ('set_subject_price', '{"p_subject_id": "@subject@", "p_model": "monthly", "p_amount_piasters": "30000"}'),
  ('consent_list', '{"p_state": "missing"}'),
  ('student_cards', '{"p_from": "1001", "p_to": "1100", "p_subject_id": "@subject@"}'), ('admin_set_template', '{"p_id": "@message@", "p_approved": "true"}'),
  ('create_session', '{"p_subject_id": "@subject@", "p_starts_at": "tomorrow", "p_minutes": "30", "p_group_id": "@group@"}'),
  ('admin_set_center_status', '{"p_center_id": "@center@", "p_status": "suspended"}'), ('lookup_teacher_by_code', '{"p_code": "@code@"}'),
  ('admin_undo_invoice_payment', '{"p_payment_id": "@invoice@", "p_reason": "A reason"}'), ('admin_save_plan', '{"p_name": "x", "p_tiers": "[]", "p_whatsapp_piasters": "1", "p_ai_call_piasters": "1"}'),
  ('export_center_data', '{"p_part": "students"}'),
  ('export_center_data', '{"p_part": "guardians"}'),
  ('export_center_data', '{"p_part": "subscriptions"}'),
  ('export_center_data', '{"p_part": "payments"}'),
  ('export_center_data', '{"p_part": "attendance"}'),
  ('export_center_data', '{"p_part": "grades"}'),
  ('admin_audit', '{"p_center_id": "@center@"}'), ('admin_finish_deletion', '{"p_user_id": "@staff@"}'), ('admin_set_account_disabled', '{"p_user_id": "@staff@", "p_disabled": "true"}'),
  ('attendance_summary', '{"p_center_id": "@center@", "p_from": "yesterday", "p_to": "today", "p_subject_id": "@subject@"}'),
  ('import_students', '{"p_rows": "[{\"full_name\": \"New student\"}]", "p_subject_id": "@subject@", "p_group_id": "@group@"}');

do $$
declare f record; r record; c jsonb; keys text[]; k text; call text; res jsonb; ok boolean; detail text; touched text; txt text; leaked text;
begin
  for f in select p.oid, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('authenticated', p.oid, 'execute') order by p.proname loop
    for c in select args from iso.case_args where fn = f.proname
      union all select coalesce(jsonb_object_agg(a.n, x.tpl) filter (where x.tpl is not null), '{}')
        from pg_proc p cross join unnest(p.proargnames[1:p.pronargs]) a(n) left join iso.args x on x.name = a.n
        where p.oid = f.oid and not exists (select 1 from iso.case_args where fn = f.proname) having not exists (select 1 from iso.case_args where fn = f.proname) loop
      select array_agg(distinct m[1]) into keys from regexp_matches(c::text, '@(\w+)@', 'g') m;
      for r in select * from iso.role loop
        -- First with its own ids, then one id of B at a time, then all of them.
        foreach k in array array['none'] || coalesce(keys, '{}') || case when cardinality(keys) > 1 then array['all'] else '{}'::text[] end loop
          select format('select jsonb_agg(to_jsonb(x)) from public.%I(%s) x', f.proname, string_agg(format('%I => %L', e.key,
              case when e.key in ('p_request_id', 'p_event_id') then gen_random_uuid()::text else (select coalesce(
                (with recursive s(t, n) as (select e.value, 0 union all
                  select replace(s.t, '@' || keys[s.n + 1] || '@', iso.v(case when k in ('all', keys[s.n + 1]) then 'B' else 'A' end, keys[s.n + 1])), s.n + 1
                  from s where s.n < coalesce(cardinality(keys), 0)) select t from s order by n desc limit 1), null)) end), ', '))
            into call from jsonb_each_text(c) e;
          call := coalesce(call, format('select jsonb_agg(to_jsonb(x)) from public.%I() x', f.proname));
          res := null; touched := null; detail := null;
          begin
            perform set_config('iso.touched', '', true);
            perform iso.act(r.uid);
            execute call into res;
            set constraints all immediate;
            touched := current_setting('iso.touched', true);
            raise exception using errcode = 'ZZ001';
          exception when sqlstate 'ZZ001' then ok := true;
            when others then ok := false; detail := sqlstate || ' ' || sqlerrm;
          end;
          txt := coalesce(res::text, detail, '');
          select string_agg(distinct v.val, ', ') into leaked from (
            select m[1] as val from regexp_matches(txt, '([0-9a-f]{8}-[0-9a-f-]{27}|(?:Student|Guardian|Teacher|Owner|Staff|Center) [0-9.]+|010[0-9]{8})', 'g') m) v
            join iso.foreign_value on foreign_value.val = v.val
            -- An answer may repeat the id that was sent, as the batch of attendance does for refused events.
            where not (f.proname = 'sync_attendance' and txt ~ '"rejected"');
          insert into iso.result values (f.proname, r.name, k, ok, detail, nullif(trim(touched), ''), leaked,
            ok and coalesce(jsonb_path_exists(res, '$[*] ? (@ != null && @ != "")'), false));
        end loop;
      end loop;
    end loop;
  end loop;
end $$;

-- The tables read directly, without any function.
do $$
declare t text; r record; n bigint; bad text := ''; b uuid := iso.v('B', 'center');
begin
  for t in select c.relname from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'center_id'
    where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and not c.relispartition loop
    for r in select * from iso.role loop
      begin
        perform iso.act(r.uid);
        execute format('select count(*) from public.%I where center_id = %L', t, b) into n;
        raise exception using errcode = 'ZZ001';
      exception when sqlstate 'ZZ001' then null; when insufficient_privilege then n := 0;
      end;
      if n > 0 then bad := bad || format(' %s (%s)', t, r.name); end if;
    end loop;
  end loop;
  if bad <> '' then raise exception 'rows of the other center can be read:%', bad; end if;
end $$;

\pset format unaligned
\t
select format('%s calls of %s functions; %s were allowed', count(*), count(distinct fn), count(*) filter (where ok)) from iso.result;
do $$
declare bad text;
begin
  select string_agg(format(E'\n%s as %s with %s of the other center: wrote %s, showed %s', fn, who, swapped, coalesce(touched, '-'), coalesce(left(leaked, 100), '-')), '')
    into bad from iso.result where touched is not null
      -- Meant to show the name that belongs to a Teacher ID (CLAUDE.md §6).
      or (leaked is not null and fn <> 'lookup_teacher_by_code');
  if bad is not null then raise exception 'the wall between centers has a hole:%', bad; end if;

  select string_agg(distinct fn, ', ') into bad from iso.result where fn like 'admin%' and ok;
  if bad is not null then raise exception 'admin functions without the second factor: %', bad; end if;

  -- What a student gets any answer from.
  select string_agg(distinct fn, ', ') into bad from iso.result where who = 'student' and answered
    and fn <> all (array['my_student_home', 'request_account_deletion', 'receipts', 'receipt_details', 'student_attendance', 'student_exams', 'student_notes']);
  if bad is not null then raise exception 'a student reaches: %', bad; end if;

  -- Errors nobody planned: bad casts, missing grants, internal errors.
  select string_agg(distinct fn || ' (' || detail || ')', ', ') into bad from iso.result where not ok and detail !~ '^(PT4|42501)';
  if bad is not null then raise exception 'unplanned errors: %', bad; end if;

  -- The sweep proves nothing about a function that refused its own center too.
  select string_agg(fn, ', ') into bad from (select fn from iso.result where fn not like 'admin%'
    group by fn having not bool_or(swapped = 'none' and (ok or detail ~ '^PT4(09|22)'))) x;
  if bad is not null then raise exception 'not reached; add arguments to iso.case_args: %', bad; end if;
end $$;
\echo no hole between the centers
