-- Students (roadmap step 9): card token, notes, search, details, cards,
-- bulk import, archive and restore, scan lookup, student home.

-- ---------------------------------------------------------------------------
-- Columns
-- ---------------------------------------------------------------------------
-- Arabic names are typed many ways. Same letters, no marks, one space, and
-- "عبد الرحمن" = "عبدالرحمن".
create function private.search_text(p_text text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select btrim(regexp_replace(regexp_replace(
    translate(lower(regexp_replace(p_text, '[\u0640\u064B-\u065F\u0670]', '', 'g')), 'أإآٱىةؤئ', 'اااايهوي'),
    '\s+', ' ', 'g'), '(^| )عبد ', '\1عبد', 'g'))
$$;
revoke all on function private.search_text(text) from public;
-- Direct updates of full_name (RLS-guarded) recompute the generated column.
grant execute on function private.search_text(text) to authenticated, service_role;

-- The card's QR is "CP1.<qr_token>": it says who the student is and opens
-- nothing by itself. 80 random bits in 16 uppercase characters instead of 32:
-- the smallest QR, readable from further away. No card was printed before this.
alter table public.students
  drop constraint students_qr_token_check,
  alter column qr_token set default private.random_crockford(16);
update public.students set qr_token = private.random_crockford(16);
alter table public.students
  add constraint students_qr_token_check check (qr_token ~ '^[0-9A-HJKMNP-TV-Z]{16}$'),
  add column notes text check (notes is null or char_length(notes) between 1 and 500),
  add column search_name text not null generated always as (private.search_text(full_name)) stored;

-- The student reads his own row, so notes about him are left out of the table
-- grant; staff read them through student_details.
revoke select on public.students from authenticated;
grant select (id, center_id, student_number, user_id, full_name, grade, phone, qr_token,
              created_by, created_at, updated_by, updated_at, deleted_at)
  on public.students to authenticated;

create or replace function private.audit_student_update() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Field names only; personal values are never written to the audit log.
  perform private.write_audit(new.center_id, 'student.update', 'student', new.id::text,
    jsonb_build_object('fields', (
      select coalesce(jsonb_agg(k), '[]'::jsonb) from jsonb_object_keys(to_jsonb(new)) k
      where k in ('full_name', 'grade', 'phone', 'notes', 'qr_token', 'deleted_at')
        and to_jsonb(new) -> k is distinct from to_jsonb(old) -> k)));
  return new;
end $$;

-- The login greets the student with the name the center wrote.
create function private.sync_student_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.accounts set display_name = new.full_name where user_id = new.user_id;
  return null;
end $$;
revoke all on function private.sync_student_name() from public;
create trigger students_name after update of full_name on public.students
  for each row when (new.user_id is not null and old.full_name is distinct from new.full_name)
  execute function private.sync_student_name();

-- ---------------------------------------------------------------------------
-- Register
-- ---------------------------------------------------------------------------
-- Error messages are the field at fault: the import reports them per row.
create function private.new_student(
  p_center_id uuid, p_full_name text, p_grade text, p_phone text, p_student_number bigint, p_notes text,
  p_guardian_name text, p_guardian_phone text, p_guardian_relation public.guardian_relation,
  p_id uuid default gen_random_uuid()
) returns bigint
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_number bigint := p_student_number;
  v_grade text := nullif(btrim(p_grade), '');
  v_notes text := nullif(btrim(p_notes), '');
  v_guardian text := nullif(btrim(p_guardian_name), '');
begin
  if p_full_name is null or char_length(btrim(p_full_name)) not between 2 and 120 then
    raise exception 'name' using errcode = 'PT422';
  elsif p_phone is not null and p_phone !~ '^\+?[0-9]{8,15}$' then
    raise exception 'phone' using errcode = 'PT422';
  elsif char_length(v_grade) > 60 then
    raise exception 'grade' using errcode = 'PT422';
  elsif char_length(v_notes) > 500 then
    raise exception 'notes' using errcode = 'PT422';
  elsif p_guardian_phone is null and v_guardian is not null
     or p_guardian_phone is not null and (p_guardian_phone !~ '^\+?[0-9]{8,15}$'
          or v_guardian is null or char_length(v_guardian) not between 2 and 120) then
    raise exception 'guardian' using errcode = 'PT422';
  end if;

  if v_number is null then
    -- Per-center counter under lock; skips numbers the center chose itself.
    insert into private.counters (center_id, name, value) values (p_center_id, 'student_number', 0)
    on conflict do nothing;
    loop
      update private.counters set value = value + 1
       where center_id = p_center_id and name = 'student_number'
      returning value into v_number;
      exit when not exists (
        select 1 from public.students s where s.center_id = p_center_id and s.student_number = v_number);
    end loop;
  elsif v_number not between 1 and 999999999 then
    raise exception 'number' using errcode = 'PT422';
  elsif exists (select 1 from public.students s where s.center_id = p_center_id and s.student_number = v_number) then
    raise exception 'number_taken' using errcode = 'PT409';
  end if;

  insert into public.students (id, center_id, student_number, full_name, grade, phone, notes, created_by, updated_by)
  values (p_id, p_center_id, v_number, btrim(p_full_name), v_grade, p_phone, v_notes,
          (select auth.uid()), (select auth.uid()));
  if p_guardian_phone is not null then
    insert into public.guardian_contacts (center_id, student_id, full_name, phone, relation, is_primary, created_by, updated_by)
    values (p_center_id, p_id, v_guardian, p_guardian_phone, coalesce(p_guardian_relation, 'other'), true,
            (select auth.uid()), (select auth.uid()));
  end if;
  return v_number;
end $$;
revoke all on function private.new_student(uuid, text, text, text, bigint, text, text, text, public.guardian_relation, uuid) from public;

-- Enrolling again returns the same enrollment; with a group it moves him there.
drop function public.enroll_student(uuid, uuid);
create function public.enroll_student(p_student_id uuid, p_subject_id uuid, p_group_id uuid default null) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('students.write');
  e public.enrollments%rowtype;
begin
  perform private.require_student(v_center, p_student_id);
  perform 1 from public.subjects s
  where s.id = p_subject_id and s.center_id = v_center and s.deleted_at is null for share;
  if not found then raise exception 'subject not found' using errcode = 'PT404'; end if;
  if p_group_id is not null and not exists (
       select 1 from public.subject_groups g where g.id = p_group_id and g.subject_id = p_subject_id and g.deleted_at is null) then
    raise exception 'group not found' using errcode = 'PT404';
  end if;
  insert into public.enrollments (center_id, student_id, subject_id, group_id, created_by)
  values (v_center, p_student_id, p_subject_id, p_group_id, (select auth.uid()))
  on conflict (student_id, subject_id) where ended_at is null do nothing
  returning * into e;
  if e.id is not null then
    perform private.write_audit(v_center, 'enrollment.create', 'enrollment', e.id::text,
      jsonb_build_object('student', p_student_id, 'subject', p_subject_id, 'group', p_group_id));
    return e.id;
  end if;
  select * into e from public.enrollments x
  where x.student_id = p_student_id and x.subject_id = p_subject_id and x.ended_at is null for update;
  if p_group_id is not null and e.group_id is distinct from p_group_id then
    update public.enrollments set group_id = p_group_id where id = e.id;
    perform private.write_audit(v_center, 'enrollment.move', 'enrollment', e.id::text,
      jsonb_build_object('from', e.group_id, 'to', p_group_id));
  end if;
  return e.id;
end $$;

drop function public.register_student(text, text, text, bigint);
-- Everything about a new student in one transaction. The activation code is
-- returned once. p_enrollments: [{"subject_id": ..., "group_id": ...}].
create function public.register_student(
  p_full_name text, p_grade text default null, p_phone text default null, p_student_number bigint default null,
  p_notes text default null, p_guardian_name text default null, p_guardian_phone text default null,
  p_guardian_relation public.guardian_relation default 'other',
  p_whatsapp_consent public.consent_method default null, p_enrollments jsonb default '[]'
) returns table (student_id uuid, student_number bigint, activation_code text, activation_expires_at timestamptz, qr_token text)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_center uuid := private.single_center_with_permission('students.write');
  v_id uuid := gen_random_uuid();
  v_number bigint;
  v_code text;
  v_exp timestamptz;
begin
  if p_enrollments is null or jsonb_typeof(p_enrollments) <> 'array' or jsonb_array_length(p_enrollments) > 30
     or p_whatsapp_consent is not null and p_guardian_phone is null then
    raise exception 'invalid' using errcode = 'PT422';
  end if;
  v_number := private.new_student(v_center, p_full_name, p_grade, p_phone, p_student_number, p_notes,
                                  p_guardian_name, p_guardian_phone, p_guardian_relation, v_id);
  perform private.write_audit(v_center, 'student.register', 'student', v_id::text,
    jsonb_build_object('student_number', v_number, 'guardian', p_guardian_phone is not null));
  if p_whatsapp_consent is not null then
    perform public.record_guardian_consent(g.id, 'whatsapp', true, p_whatsapp_consent)
    from public.guardian_contacts g where g.center_id = v_center and g.student_id = v_id;
  end if;
  perform public.enroll_student(v_id, x.subject_id, x.group_id)
  from jsonb_to_recordset(p_enrollments) as x (subject_id uuid, group_id uuid);
  select c.code, c.expires_at into v_code, v_exp from private.issue_activation_code(v_id, v_center) c;
  return query select v_id, v_number, v_code, v_exp, s.qr_token from public.students s where s.id = v_id;
end $$;

-- All fields are replaced.
create function public.update_student(
  p_student_id uuid, p_full_name text, p_grade text default null, p_phone text default null, p_notes text default null
) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('students.write');
begin
  if p_full_name is null or char_length(btrim(p_full_name)) not between 2 and 120
     or p_phone is not null and p_phone !~ '^\+?[0-9]{8,15}$'
     or char_length(btrim(p_grade)) > 60 or char_length(btrim(p_notes)) > 500 then
    raise exception 'invalid student' using errcode = 'PT422';
  end if;
  update public.students set full_name = btrim(p_full_name), grade = nullif(btrim(p_grade), ''),
                             phone = p_phone, notes = nullif(btrim(p_notes), '')
  where id = p_student_id and center_id = v_center and deleted_at is null;
  if not found then raise exception 'student not found' using errcode = 'PT404'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- Bulk import. The app sends the file in chunks. A row's id comes from its
-- content, so sending a chunk or a whole file again adds nobody twice.
-- ---------------------------------------------------------------------------
create function public.import_students(p_rows jsonb, p_subject_id uuid default null, p_group_id uuid default null)
returns table (line integer, result text)
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('students.write');
  r jsonb;
  v_id uuid;
  v_new integer := 0;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) not between 1 and 100
     or p_group_id is not null and p_subject_id is null then
    raise exception 'invalid rows' using errcode = 'PT422';
  end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    line := null;
    begin
      line := (r ->> 'line')::integer;
      v_id := md5(jsonb_build_array(v_center, r ->> 'number', r ->> 'name', r ->> 'phone', r ->> 'grade',
                                    r ->> 'guardian_name', r ->> 'guardian_phone')::text)::uuid;
      if exists (select 1 from public.students s where s.id = v_id) then
        result := 'exists';
      else
        perform private.new_student(v_center, r ->> 'name', r ->> 'grade', r ->> 'phone', (r ->> 'number')::bigint,
          r ->> 'notes', r ->> 'guardian_name', r ->> 'guardian_phone', 'other', v_id);
        if p_subject_id is not null then
          perform public.enroll_student(v_id, p_subject_id, p_group_id);
        end if;
        result := 'added';
        v_new := v_new + 1;
      end if;
    exception
      when sqlstate 'PT422' or sqlstate 'PT409' then result := sqlerrm;
      when data_exception then result := 'number';
      when unique_violation then result := 'number_taken'; -- registered elsewhere a moment ago
    end;
    return next;
  end loop;
  perform private.write_audit(v_center, 'student.import', 'center', v_center::text,
    jsonb_build_object('rows', jsonb_array_length(p_rows), 'added', v_new));
end $$;

-- ---------------------------------------------------------------------------
-- Search and details
-- ---------------------------------------------------------------------------
create function private.student_read_center() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  select c into v from (select private.centers_with_permission('students.read') as c
                        union select private.centers_with_permission('students.write')) x;
  if v is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  return v;
end $$;
revoke all on function private.student_read_center() from public;

-- One LIKE pattern per typed word: every word must appear in the name.
create function private.search_patterns(p_text text) returns text[]
language sql immutable set search_path = '' as $$
  select coalesce(array_agg(private.like_contains(w)), '{}')
  from regexp_split_to_table(private.search_text(coalesce(p_text, '')), ' ') w where w <> ''
$$;
revoke all on function private.search_patterns(text) from public;

-- Name, student number, or a part of the student's or guardian's phone.
-- Archived students are shown to the owner only.
create function public.search_students(
  p_search text default null, p_subject_id uuid default null, p_archived boolean default false,
  p_after_number bigint default null, p_limit integer default 50
) returns table (id uuid, student_number bigint, full_name text, grade text, activated boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_center uuid := private.student_read_center();
  v_digits text := case when btrim(p_search) ~ '^\+?[0-9]{1,15}$' then ltrim(btrim(p_search), '+') end;
  v_words text[] := case when v_digits is null then private.search_patterns(p_search) else '{}' end;
begin
  if coalesce(p_archived, false) and not exists (select 1 from private.my_owned_center_ids()) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  return query
    select s.id, s.student_number, s.full_name, s.grade, s.user_id is not null
    from public.students s
    where s.center_id = v_center and s.student_number > coalesce(p_after_number, 0)
      and (s.deleted_at is not null) = coalesce(p_archived, false)
      and s.search_name like all (v_words)
      and (v_digits is null or s.student_number::text like v_digits || '%'
           or char_length(v_digits) >= 4 and (
                s.phone like '%' || v_digits || '%'
                or s.id in (select g.student_id from public.guardian_contacts g
                            where g.center_id = v_center and g.deleted_at is null and g.phone like '%' || v_digits || '%')))
      and (p_subject_id is null or exists (
             select 1 from public.enrollments e
             where e.student_id = s.id and e.subject_id = p_subject_id and e.ended_at is null))
    order by s.student_number
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

create function public.student_details(p_student_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_center uuid := private.student_read_center();
  st public.students%rowtype;
begin
  select * into st from public.students s where s.id = p_student_id and s.center_id = v_center
    and (s.deleted_at is null or v_center in (select private.my_owned_center_ids()));
  if st.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  return jsonb_build_object(
    'id', st.id, 'student_number', st.student_number, 'full_name', st.full_name, 'grade', st.grade,
    'phone', st.phone, 'notes', st.notes, 'activated', st.user_id is not null, 'archived', st.deleted_at is not null,
    'guardians', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', g.id, 'full_name', g.full_name, 'phone', g.phone, 'relation', g.relation, 'is_primary', g.is_primary,
        'whatsapp', private.has_guardian_consent(g.id, 'whatsapp')) order by g.is_primary desc, g.created_at), '[]')
      from public.guardian_contacts g
      where g.center_id = v_center and g.student_id = st.id and g.deleted_at is null),
    'enrollments', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', e.id, 'subject_id', e.subject_id, 'subject', sb.name, 'grade', sb.grade,
        'group_id', e.group_id, 'group', gr.name) order by sb.name, sb.id), '[]')
      from public.enrollments e
      join public.subjects sb on sb.center_id = e.center_id and sb.id = e.subject_id
      left join public.subject_groups gr on gr.id = e.group_id
      where e.center_id = v_center and e.student_id = st.id and e.ended_at is null));
end $$;

-- ---------------------------------------------------------------------------
-- Cards
-- ---------------------------------------------------------------------------
-- Card data, a page at a time. With p_new_codes a student who has not
-- activated gets a new activation code: only its hash is stored, so an old
-- code cannot be printed again.
create function public.student_cards(
  p_from bigint default null, p_to bigint default null, p_subject_id uuid default null,
  p_not_activated_only boolean default false, p_new_codes boolean default true,
  p_after_number bigint default null, p_limit integer default 50
) returns table (student_number bigint, full_name text, grade text, qr_token text, activation_code text)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_center uuid := private.single_center_with_permission('students.write');
  v_codes boolean;
begin
  select c.require_activation_code and coalesce(p_new_codes, true) into v_codes
  from public.centers c where c.id = v_center;
  perform private.write_audit(v_center, 'student.cards', 'center', v_center::text,
    jsonb_build_object('from', p_from, 'to', p_to, 'subject', p_subject_id, 'after', p_after_number, 'codes', v_codes));
  return query
    with page as materialized (
      select s.id, s.student_number, s.full_name, s.grade, s.qr_token, s.user_id
      from public.students s
      where s.center_id = v_center and s.deleted_at is null and s.student_number > coalesce(p_after_number, 0)
        and s.student_number >= coalesce(p_from, 1) and s.student_number <= coalesce(p_to, 999999999)
        and (not coalesce(p_not_activated_only, false) or s.user_id is null)
        and (p_subject_id is null or exists (
               select 1 from public.enrollments e
               where e.student_id = s.id and e.subject_id = p_subject_id and e.ended_at is null))
      order by s.student_number
      limit least(greatest(coalesce(p_limit, 50), 1), 50))
    select p.student_number, p.full_name, p.grade, p.qr_token,
           case when v_codes and p.user_id is null then
             (select c.code from private.issue_activation_code(p.id, v_center) c) end
    from page p order by p.student_number;
end $$;

-- A lost card: the old QR stops working.
create function public.renew_student_card(p_student_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('students.write');
begin
  update public.students set qr_token = private.random_crockford(16)
  where id = p_student_id and center_id = v_center and deleted_at is null;
  if not found then raise exception 'student not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'student.card_renew', 'student', p_student_id::text);
end $$;

-- What the scanner asks. Owner and staff: students of their center. Teacher:
-- students of his own subjects. Anything else is "not found".
create function public.student_by_card(p_code text)
returns table (student_id uuid, center_id uuid, student_number bigint, full_name text, grade text)
language sql stable security definer set search_path = '' as $$
  select s.id, s.center_id, s.student_number, s.full_name, s.grade
  from public.students s
  where s.qr_token = substr(btrim(p_code), 5) and left(btrim(p_code), 4) = 'CP1.' and s.deleted_at is null
    and (s.center_id in (select private.centers_with_permission('students.read'))
         or s.center_id in (select private.centers_with_permission('students.write'))
         or exists (select 1 from public.enrollments e
                    where e.student_id = s.id and e.ended_at is null
                      and e.subject_id in (select private.my_teaching_subject_ids())))
$$;

-- ---------------------------------------------------------------------------
-- Archive and restore
-- ---------------------------------------------------------------------------
-- He leaves the lists and his subjects and cannot sign in. Payments, debts,
-- attendance and grades stay.
create function public.archive_student(p_student_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('students.write');
  v_user uuid;
begin
  update public.students set deleted_at = now()
  where id = p_student_id and center_id = v_center and deleted_at is null returning user_id into v_user;
  if not found then raise exception 'student not found' using errcode = 'PT404'; end if;
  update public.enrollments set ended_at = now(), ended_by = (select auth.uid())
  where center_id = v_center and student_id = p_student_id and ended_at is null;
  delete from private.student_activation_codes where student_id = p_student_id;
  delete from auth.sessions where user_id = v_user;
  perform private.write_audit(v_center, 'student.archive', 'student', p_student_id::text);
end $$;

-- Owner only. He returns with the same number and login, without subjects.
create function public.restore_student(p_student_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  update public.students set deleted_at = null
  where id = p_student_id and center_id = v_center and deleted_at is not null;
  if not found then raise exception 'student not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'student.restore', 'student', p_student_id::text);
end $$;

-- ---------------------------------------------------------------------------
-- Teacher's list with search, and the student's own first screen
-- ---------------------------------------------------------------------------
drop function public.my_teaching_students(uuid, uuid, bigint, integer);
create function public.my_teaching_students(
  p_center_id uuid, p_subject_id uuid default null, p_after_number bigint default 0, p_limit integer default 50,
  p_search text default null
) returns table (student_id uuid, student_number bigint, full_name text, grade text)
language sql stable security definer set search_path = '' as $$
  with mine as materialized (
    select s.id from public.subjects s
    where s.center_id = p_center_id and s.id in (select private.my_teaching_subject_ids())
      and (p_subject_id is null or s.id = p_subject_id)
  )
  select st.id, st.student_number, st.full_name, st.grade
  from public.students st
  where st.center_id = p_center_id and st.deleted_at is null and st.student_number > coalesce(p_after_number, 0)
    and (nullif(btrim(p_search), '') is null
         or st.search_name like all ((select private.search_patterns(p_search))::text[])
         or st.student_number::text = btrim(p_search))
    and exists (select 1 from public.enrollments e
                where e.student_id = st.id and e.ended_at is null and e.subject_id in (select id from mine))
  order by st.student_number
  limit least(greatest(coalesce(p_limit, 50), 1), 100)
$$;

create function public.my_student_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare st public.students%rowtype;
begin
  select * into st from public.students where id = (select private.my_student_id());
  if st.id is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  return (
    select jsonb_build_object(
      'full_name', st.full_name, 'student_number', st.student_number, 'grade', st.grade, 'qr_token', st.qr_token,
      'center_name', c.name, 'center_code', c.code,
      'subjects', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'name', sb.name, 'grade', sb.grade, 'teacher', t.full_name, 'group', g.name,
          'slots', (select coalesce(jsonb_agg(jsonb_build_object(
                      'id', x.id, 'group_id', x.group_id, 'weekday', x.weekday, 'starts_at', x.starts_at,
                      'duration_minutes', x.duration_minutes)), '[]')
                    from public.schedule_slots x
                    where x.center_id = e.center_id and x.subject_id = e.subject_id
                      and (x.group_id is null or e.group_id is null or x.group_id = e.group_id)))
          order by sb.name, sb.id), '[]')
        from public.enrollments e
        join public.subjects sb on sb.center_id = e.center_id and sb.id = e.subject_id
        left join public.teachers t on t.user_id = sb.teacher_user_id
        left join public.subject_groups g on g.id = e.group_id
        where e.center_id = st.center_id and e.student_id = st.id and e.ended_at is null))
    from public.centers c where c.id = st.center_id);
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in (
             'register_student', 'enroll_student', 'update_student', 'import_students', 'search_students',
             'student_details', 'student_cards', 'renew_student_card', 'student_by_card', 'archive_student',
             'restore_student', 'my_teaching_students', 'my_student_home') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
