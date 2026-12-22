-- RPCs for catalog, teachers, enrollments and guardians. Every function
-- resolves the center from the caller's own membership (never from input),
-- re-checks the permission, validates, and writes an audit row.
-- Errors: PT403 forbidden, PT404 not found, PT409 conflict, PT422 invalid.

create function private.single_owned_center() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  select c into v from private.my_owned_center_ids() c;
  if v is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  return v;
end $$;
revoke all on function private.single_owned_center() from public;

create function private.center_today(p_center_id uuid) returns date
language sql stable security definer set search_path = '' as $$
  select (now() at time zone c.timezone)::date from public.centers c where c.id = p_center_id
$$;
revoke all on function private.center_today(uuid) from public;

-- Locks the membership so a teacher cannot be removed while being assigned.
create function private.require_center_teacher(p_center_id uuid, p_teacher uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform 1 from public.center_members m
  where m.center_id = p_center_id and m.user_id = p_teacher and m.role = 'teacher' and m.deleted_at is null
  for update;
  if not found then raise exception 'teacher not found' using errcode = 'PT404'; end if;
end $$;
revoke all on function private.require_center_teacher(uuid, uuid) from public;

create function private.lock_subject(p_center_id uuid, p_subject_id uuid) returns public.subjects
language plpgsql volatile security definer set search_path = '' as $$
declare s public.subjects%rowtype;
begin
  select * into s from public.subjects
  where id = p_subject_id and center_id = p_center_id and deleted_at is null for update;
  if s.id is null then raise exception 'subject not found' using errcode = 'PT404'; end if;
  return s;
end $$;
revoke all on function private.lock_subject(uuid, uuid) from public;

-- ---------------------------------------------------------------------------
-- Subjects
-- ---------------------------------------------------------------------------
-- p_subject_id null creates, otherwise edits (all fields are replaced).
create function public.save_subject(
  p_name text, p_grade text default null, p_teacher_user_id uuid default null, p_subject_id uuid default null
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  v_id uuid := p_subject_id;
  v_old public.subjects%rowtype;
begin
  if p_name is null or char_length(btrim(p_name)) not between 2 and 80
     or char_length(btrim(coalesce(p_grade, ''))) > 60 then
    raise exception 'invalid subject' using errcode = 'PT422';
  end if;
  if p_teacher_user_id is not null then
    perform private.require_center_teacher(v_center, p_teacher_user_id);
  end if;
  if v_id is null then
    insert into public.subjects (center_id, name, grade, teacher_user_id, created_by, updated_by)
    values (v_center, btrim(p_name), nullif(btrim(p_grade), ''), p_teacher_user_id,
            (select auth.uid()), (select auth.uid()))
    returning id into v_id;
    perform private.write_audit(v_center, 'subject.create', 'subject', v_id::text,
      jsonb_build_object('teacher', p_teacher_user_id));
  else
    v_old := private.lock_subject(v_center, v_id);
    update public.subjects set name = btrim(p_name), grade = nullif(btrim(p_grade), ''),
                               teacher_user_id = p_teacher_user_id
    where id = v_id;
    perform private.write_audit(v_center, 'subject.update', 'subject', v_id::text,
      jsonb_build_object('teacher', jsonb_build_object('from', v_old.teacher_user_id, 'to', p_teacher_user_id)));
  end if;
  return v_id;
end $$;

-- Soft delete. Refused while a package on sale contains the subject; ends its enrollments.
create function public.archive_subject(p_subject_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  n integer;
begin
  perform private.lock_subject(v_center, p_subject_id);
  if exists (select 1 from public.package_subjects ps
             join public.package_versions v on v.id = ps.package_version_id and v.valid_to is null
             join public.packages p on p.id = v.package_id and p.deleted_at is null
             where ps.center_id = v_center and ps.subject_id = p_subject_id) then
    raise exception 'subject is in an active package' using errcode = 'PT409';
  end if;
  update public.subject_prices set valid_to = now()
  where center_id = v_center and subject_id = p_subject_id and valid_to is null;
  update public.enrollments set ended_at = now(), ended_by = (select auth.uid())
  where center_id = v_center and subject_id = p_subject_id and ended_at is null;
  get diagnostics n = row_count;
  update public.subjects set deleted_at = now() where id = p_subject_id;
  perform private.write_audit(v_center, 'subject.archive', 'subject', p_subject_id::text,
    jsonb_build_object('enrollments_ended', n));
end $$;

-- Sets the current price of one option; p_amount_piasters null withdraws the option.
create function public.set_subject_price(
  p_subject_id uuid, p_model public.price_model, p_amount_piasters bigint,
  p_sessions_count integer default null, p_validity_days integer default null
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  v_cur public.subject_prices%rowtype;
  v_id uuid;
begin
  if p_model is null
     or (p_model = 'session_bundle' and (p_sessions_count is null
         or (p_amount_piasters is not null and p_validity_days is null)))
     or (p_model <> 'session_bundle' and (p_sessions_count is not null or p_validity_days is not null))
     or p_sessions_count not between 1 and 200 or p_validity_days not between 1 and 366
     or p_amount_piasters not between 0 and 100000000 then
    raise exception 'invalid price' using errcode = 'PT422';
  end if;
  perform private.lock_subject(v_center, p_subject_id);
  select * into v_cur from public.subject_prices
  where subject_id = p_subject_id and model = p_model
    and sessions_count is not distinct from p_sessions_count and valid_to is null;
  if v_cur.id is not null and v_cur.amount_piasters = p_amount_piasters
     and v_cur.validity_days is not distinct from p_validity_days then
    return v_cur.id; -- unchanged (double tap)
  end if;
  if v_cur.id is null and p_amount_piasters is null then
    raise exception 'price not found' using errcode = 'PT404';
  end if;
  update public.subject_prices set valid_to = now() where id = v_cur.id;
  if p_amount_piasters is not null then
    insert into public.subject_prices (center_id, subject_id, model, amount_piasters, sessions_count, validity_days, created_by)
    values (v_center, p_subject_id, p_model, p_amount_piasters, p_sessions_count, p_validity_days, (select auth.uid()))
    returning id into v_id;
  end if;
  perform private.write_audit(v_center, 'subject.price_set', 'subject', p_subject_id::text,
    jsonb_build_object('model', p_model, 'sessions', p_sessions_count,
                       'from', v_cur.amount_piasters, 'to', p_amount_piasters));
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Packages
-- ---------------------------------------------------------------------------
-- p_items: [{"subject_id": uuid, "share_bp": int}], total 10000.
-- Editing price, validity or split opens a new version; sold versions stay as they were.
create function public.save_package(
  p_name text, p_price_piasters bigint, p_validity_days integer, p_items jsonb, p_package_id uuid default null
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  v_id uuid := p_package_id;
  v_cur public.package_versions%rowtype;
  v_version uuid;
  v_ids uuid[];
  v_shares integer[];
begin
  if p_name is null or char_length(btrim(p_name)) not between 2 and 80
     or p_price_piasters is null or p_price_piasters not between 0 and 100000000
     or p_validity_days is null or p_validity_days not between 1 and 366
     or p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'invalid package' using errcode = 'PT422';
  end if;
  if jsonb_array_length(p_items) not between 1 and 30 then
    raise exception 'invalid package' using errcode = 'PT422';
  end if;
  begin
    select array_agg((i ->> 'subject_id')::uuid order by i ->> 'subject_id'),
           array_agg((i ->> 'share_bp')::integer order by i ->> 'subject_id')
      into v_ids, v_shares from jsonb_array_elements(p_items) i;
  exception when data_exception then
    raise exception 'invalid package items' using errcode = 'PT422';
  end;
  if (select count(distinct x) <> cardinality(v_ids) from unnest(v_ids) x)
     or exists (select 1 from unnest(v_shares) x where x is null or x not between 1 and 10000)
     or (select sum(x) from unnest(v_shares) x) <> 10000 then
    raise exception 'package split must total 100%%' using errcode = 'PT422';
  end if;
  -- Lock the subjects (ordered) so none is archived concurrently.
  perform 1 from public.subjects s
  where s.id = any (v_ids) and s.center_id = v_center and s.deleted_at is null order by s.id for share;
  if (select count(*) from public.subjects s
      where s.id = any (v_ids) and s.center_id = v_center and s.deleted_at is null) <> cardinality(v_ids) then
    raise exception 'subject not found' using errcode = 'PT404';
  end if;

  if v_id is null then
    insert into public.packages (center_id, name, created_by, updated_by)
    values (v_center, btrim(p_name), (select auth.uid()), (select auth.uid())) returning id into v_id;
  else
    perform 1 from public.packages p
    where p.id = v_id and p.center_id = v_center and p.deleted_at is null for update;
    if not found then raise exception 'package not found' using errcode = 'PT404'; end if;
    update public.packages set name = btrim(p_name) where id = v_id and name <> btrim(p_name);
    select * into v_cur from public.package_versions where package_id = v_id and valid_to is null;
    if v_cur.price_piasters = p_price_piasters and v_cur.validity_days = p_validity_days
       and v_ids = (select array_agg(ps.subject_id order by ps.subject_id::text)
                    from public.package_subjects ps where ps.package_version_id = v_cur.id)
       and v_shares = (select array_agg(ps.share_bp order by ps.subject_id::text)
                       from public.package_subjects ps where ps.package_version_id = v_cur.id) then
      perform private.write_audit(v_center, 'package.rename', 'package', v_id::text);
      return v_id;
    end if;
    update public.package_versions set valid_to = now() where id = v_cur.id;
  end if;

  insert into public.package_versions (center_id, package_id, price_piasters, validity_days, created_by)
  values (v_center, v_id, p_price_piasters, p_validity_days, (select auth.uid())) returning id into v_version;
  insert into public.package_subjects (package_version_id, subject_id, center_id, share_bp)
  select v_version, x.sid, v_center, x.bp from unnest(v_ids, v_shares) as x (sid, bp);
  perform private.write_audit(v_center,
    case when p_package_id is null then 'package.create' else 'package.update' end, 'package', v_id::text,
    jsonb_build_object('version', v_version, 'price', jsonb_build_object('from', v_cur.price_piasters, 'to', p_price_piasters)));
  return v_id;
end $$;

create function public.archive_package(p_package_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('catalog.manage');
begin
  update public.packages set deleted_at = now()
  where id = p_package_id and center_id = v_center and deleted_at is null;
  if not found then raise exception 'package not found' using errcode = 'PT404'; end if;
  update public.package_versions set valid_to = now() where package_id = p_package_id and valid_to is null;
  perform private.write_audit(v_center, 'package.archive', 'package', p_package_id::text);
end $$;

-- ---------------------------------------------------------------------------
-- Teachers in the center
-- ---------------------------------------------------------------------------
-- Names only, for pickers (staff may not read the teachers directory).
create function public.center_teachers() returns table (teacher_user_id uuid, full_name text)
language sql stable security definer set search_path = '' as $$
  select t.user_id, t.full_name
  from public.center_members m join public.teachers t on t.user_id = m.user_id
  where m.role = 'teacher' and m.deleted_at is null
    and m.center_id in (select private.centers_with_permission('catalog.manage')
                        union select private.centers_with_permission('teachers.invite'))
  order by t.full_name, t.user_id
  limit 500
$$;

-- Outcomes are returned, not raised: raising would roll back the rate-limit
-- hit and allow unlimited guessing of Teacher IDs.
-- Only the owner may propose a revenue share.
create function public.invite_teacher(p_teacher_code text, p_teacher_share_bp integer default null)
returns table (outcome text, invitation_id uuid)
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('teachers.invite');
  v_teacher uuid;
  v_name text;
  v_id uuid;
begin
  if p_teacher_share_bp is not null then
    if v_center not in (select private.my_owned_center_ids()) then
      raise exception 'only the owner sets revenue shares' using errcode = 'PT403';
    end if;
    if p_teacher_share_bp not between 0 and 10000 then
      raise exception 'invalid share' using errcode = 'PT422';
    end if;
  end if;
  if not (select r.allowed from private.rate_limit_hit(
            'teacher_lookup:' || (select auth.uid())::text, 20, interval '1 hour', interval '1 hour') r) then
    return query select 'rate_limited', null::uuid; return;
  end if;
  select t.user_id, t.full_name into v_teacher, v_name
  from public.teachers t join public.accounts a on a.user_id = t.user_id and a.disabled_at is null
  where t.teacher_code = private.normalize_teacher_code(p_teacher_code);
  if v_teacher is null then
    return query select 'not_found', null::uuid; return;
  end if;
  if exists (select 1 from public.center_members m
             where m.center_id = v_center and m.user_id = v_teacher and m.deleted_at is null) then
    return query select 'already_member', null::uuid; return;
  end if;
  update public.teacher_invitations i set status = 'expired', responded_at = now()
  where i.center_id = v_center and i.teacher_user_id = v_teacher and i.status = 'pending' and i.expires_at <= now();
  insert into public.teacher_invitations (center_id, teacher_user_id, center_name, teacher_name, created_by)
  select v_center, v_teacher, c.name, v_name, (select auth.uid()) from public.centers c where c.id = v_center
  on conflict (center_id, teacher_user_id) where status = 'pending' do nothing
  returning id into v_id;
  if v_id is null then
    return query select 'already_invited', null::uuid; return;
  end if;
  if p_teacher_share_bp is not null then
    insert into public.teacher_invitation_terms values (v_id, v_center, p_teacher_share_bp);
  end if;
  perform private.write_audit(v_center, 'teacher.invite', 'teacher_invitation', v_id::text,
    jsonb_build_object('teacher', v_teacher));
  return query select 'invited', v_id;
end $$;

create function public.cancel_teacher_invitation(p_invitation_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('teachers.invite');
begin
  update public.teacher_invitations
     set status = 'cancelled', responded_at = now(), responded_by = (select auth.uid())
   where id = p_invitation_id and center_id = v_center and status = 'pending';
  if not found then raise exception 'invitation not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'teacher.invite_cancel', 'teacher_invitation', p_invitation_id::text);
end $$;

create function private.add_agreement(
  p_center_id uuid, p_teacher uuid, p_subject_id uuid, p_share_bp integer, p_from date, p_invitation_id uuid
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid;
begin
  perform private.require_center_teacher(p_center_id, p_teacher); -- lock serializes version numbers
  insert into public.teacher_agreements
    (center_id, teacher_user_id, version, subject_id, teacher_share_bp, effective_from, invitation_id, created_by)
  select p_center_id, p_teacher, coalesce(max(a.version), 0) + 1, p_subject_id, p_share_bp, p_from,
         p_invitation_id, (select auth.uid())
  from public.teacher_agreements a where a.center_id = p_center_id and a.teacher_user_id = p_teacher
  returning id into v_id;
  return v_id;
end $$;
revoke all on function private.add_agreement(uuid, uuid, uuid, integer, date, uuid) from public;

-- The invited teacher accepts or rejects. Accepting creates the membership and,
-- when a share was proposed, agreement version 1 (or the next one if he returns).
create function public.respond_teacher_invitation(p_invitation_id uuid, p_accept boolean) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_teacher uuid := private.my_teacher_id();
  i public.teacher_invitations%rowtype;
  v_share integer;
begin
  if v_teacher is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  if p_accept is null then raise exception 'invalid response' using errcode = 'PT422'; end if;
  select * into i from public.teacher_invitations
  where id = p_invitation_id and teacher_user_id = v_teacher for update;
  if i.id is null then raise exception 'invitation not found' using errcode = 'PT404'; end if;
  if i.status <> 'pending' or i.expires_at <= now() then
    raise exception 'invitation is no longer open' using errcode = 'PT409';
  end if;
  if p_accept and not exists (select 1 from public.centers c where c.id = i.center_id and c.status = 'active') then
    raise exception 'center is not active' using errcode = 'PT409';
  end if;
  update public.teacher_invitations
     set status = case when p_accept then 'accepted' else 'rejected' end::public.invitation_status,
         responded_at = now(), responded_by = v_teacher
   where id = i.id;
  if p_accept then
    insert into public.center_members (center_id, user_id, role, created_by)
    values (i.center_id, v_teacher, 'teacher', i.created_by)
    on conflict (center_id, user_id) do update set deleted_at = null, deleted_by = null;
    select t.teacher_share_bp into v_share from public.teacher_invitation_terms t where t.invitation_id = i.id;
    if v_share is not null then
      perform private.add_agreement(i.center_id, v_teacher, null, v_share, private.center_today(i.center_id), i.id);
    end if;
  end if;
  perform private.write_audit(i.center_id,
    case when p_accept then 'teacher.invite_accept' else 'teacher.invite_reject' end,
    'teacher_invitation', i.id::text);
end $$;

-- Owner only. New version from a date that is today or later in the center's
-- timezone, so past dues never change. A null share removes a subject override.
create function public.set_teacher_agreement(
  p_teacher_user_id uuid, p_teacher_share_bp integer, p_subject_id uuid default null, p_effective_from date default null
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_owned_center();
  v_from date := coalesce(p_effective_from, private.center_today(v_center));
  v_id uuid;
begin
  if p_teacher_share_bp not between 0 and 10000 or (p_teacher_share_bp is null and p_subject_id is null)
     or v_from < private.center_today(v_center) or v_from > private.center_today(v_center) + 366 then
    raise exception 'invalid agreement' using errcode = 'PT422';
  end if;
  if p_subject_id is not null
     and (private.lock_subject(v_center, p_subject_id)).teacher_user_id is distinct from p_teacher_user_id then
    raise exception 'teacher does not teach this subject' using errcode = 'PT422';
  end if;
  v_id := private.add_agreement(v_center, p_teacher_user_id, p_subject_id, p_teacher_share_bp, v_from, null);
  perform private.write_audit(v_center, 'teacher.agreement_set', 'teacher_agreement', v_id::text,
    jsonb_build_object('teacher', p_teacher_user_id, 'subject', p_subject_id,
                       'share_bp', p_teacher_share_bp, 'effective_from', v_from));
  return v_id;
end $$;

-- Agreement that applies on a date: subject override first, then the general share.
-- No row means the teacher has no agreed share yet. Used by revenue allocation.
create function private.applicable_agreement(p_center_id uuid, p_teacher uuid, p_subject_id uuid, p_on date)
returns table (agreement_id uuid, teacher_share_bp integer)
language sql stable security definer set search_path = '' as $$
  with o as (
    select a.id, a.teacher_share_bp from public.teacher_agreements a
    where a.center_id = p_center_id and a.teacher_user_id = p_teacher and a.subject_id = p_subject_id
      and a.effective_from <= p_on
    order by a.effective_from desc, a.version desc limit 1
  ), g as (
    select a.id, a.teacher_share_bp from public.teacher_agreements a
    where a.center_id = p_center_id and a.teacher_user_id = p_teacher and a.subject_id is null
      and a.effective_from <= p_on
    order by a.effective_from desc, a.version desc limit 1
  )
  select id, teacher_share_bp from o where teacher_share_bp is not null
  union all
  select id, teacher_share_bp from g
  where not exists (select 1 from o where o.teacher_share_bp is not null)
$$;
revoke all on function private.applicable_agreement(uuid, uuid, uuid, date) from public;

-- Soft removal; refused while he still teaches active subjects.
create function public.remove_teacher(p_teacher_user_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  perform private.require_center_teacher(v_center, p_teacher_user_id);
  if exists (select 1 from public.subjects s
             where s.center_id = v_center and s.teacher_user_id = p_teacher_user_id and s.deleted_at is null) then
    raise exception 'teacher still has active subjects' using errcode = 'PT409';
  end if;
  update public.center_members set deleted_at = now(), deleted_by = (select auth.uid())
  where center_id = v_center and user_id = p_teacher_user_id;
  perform private.write_audit(v_center, 'teacher.remove', 'center_member', p_teacher_user_id::text);
end $$;

-- ---------------------------------------------------------------------------
-- Enrollments
-- ---------------------------------------------------------------------------
create function private.require_student(p_center_id uuid, p_student_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform 1 from public.students s
  where s.id = p_student_id and s.center_id = p_center_id and s.deleted_at is null for share;
  if not found then raise exception 'student not found' using errcode = 'PT404'; end if;
end $$;
revoke all on function private.require_student(uuid, uuid) from public;

-- Idempotent: enrolling twice returns the same enrollment.
create function public.enroll_student(p_student_id uuid, p_subject_id uuid) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('students.write');
  v_id uuid;
begin
  perform private.require_student(v_center, p_student_id);
  perform 1 from public.subjects s
  where s.id = p_subject_id and s.center_id = v_center and s.deleted_at is null for share;
  if not found then raise exception 'subject not found' using errcode = 'PT404'; end if;
  insert into public.enrollments (center_id, student_id, subject_id, created_by)
  values (v_center, p_student_id, p_subject_id, (select auth.uid()))
  on conflict (student_id, subject_id) where ended_at is null do nothing
  returning id into v_id;
  if v_id is null then
    select e.id into v_id from public.enrollments e
    where e.student_id = p_student_id and e.subject_id = p_subject_id and e.ended_at is null;
    return v_id;
  end if;
  perform private.write_audit(v_center, 'enrollment.create', 'enrollment', v_id::text,
    jsonb_build_object('student', p_student_id, 'subject', p_subject_id));
  return v_id;
end $$;

create function public.end_enrollment(p_enrollment_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('students.write');
begin
  update public.enrollments set ended_at = now(), ended_by = (select auth.uid())
  where id = p_enrollment_id and center_id = v_center and ended_at is null;
  if not found then raise exception 'enrollment not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'enrollment.end', 'enrollment', p_enrollment_id::text);
end $$;

-- A teacher's own students: number, name and grade only (matrix §5), keyset paged.
create function public.my_teaching_students(
  p_center_id uuid, p_subject_id uuid default null, p_after_number bigint default 0, p_limit integer default 50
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
    and exists (select 1 from public.enrollments e
                where e.student_id = st.id and e.ended_at is null and e.subject_id in (select id from mine))
  order by st.student_number
  limit least(greatest(coalesce(p_limit, 50), 1), 100)
$$;

-- ---------------------------------------------------------------------------
-- Guardians (students.write or guardians.manage)
-- ---------------------------------------------------------------------------
create function private.guardian_write_center() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  select c into v from (select private.centers_with_permission('students.write') as c
                        union select private.centers_with_permission('guardians.manage')) x;
  if v is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  return v;
end $$;
revoke all on function private.guardian_write_center() from public;

create function public.save_guardian_contact(
  p_student_id uuid, p_full_name text, p_phone text,
  p_relation public.guardian_relation default 'other', p_is_primary boolean default false, p_contact_id uuid default null
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.guardian_write_center();
  v_id uuid := p_contact_id;
begin
  if p_full_name is null or char_length(btrim(p_full_name)) not between 2 and 120
     or p_phone is null or p_phone !~ '^\+?[0-9]{8,15}$' or p_relation is null or p_is_primary is null then
    raise exception 'invalid guardian' using errcode = 'PT422';
  end if;
  perform private.require_student(v_center, p_student_id);
  if v_id is not null then
    perform 1 from public.guardian_contacts g
    where g.id = v_id and g.center_id = v_center and g.student_id = p_student_id and g.deleted_at is null for update;
    if not found then raise exception 'guardian not found' using errcode = 'PT404'; end if;
  end if;
  if p_is_primary then
    update public.guardian_contacts set is_primary = false
    where student_id = p_student_id and is_primary and deleted_at is null and id is distinct from v_id;
  end if;
  if v_id is null then
    insert into public.guardian_contacts (center_id, student_id, full_name, phone, relation, is_primary, created_by, updated_by)
    values (v_center, p_student_id, btrim(p_full_name), p_phone, p_relation, p_is_primary,
            (select auth.uid()), (select auth.uid())) returning id into v_id;
  else
    update public.guardian_contacts set full_name = btrim(p_full_name), phone = p_phone,
                                        relation = p_relation, is_primary = p_is_primary
    where id = v_id;
  end if;
  -- No personal values in the audit log.
  perform private.write_audit(v_center,
    case when p_contact_id is null then 'guardian.create' else 'guardian.update' end,
    'guardian_contact', v_id::text, jsonb_build_object('student', p_student_id));
  return v_id;
end $$;

create function public.remove_guardian_contact(p_contact_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.guardian_write_center();
begin
  update public.guardian_contacts set deleted_at = now(), is_primary = false
  where id = p_contact_id and center_id = v_center and deleted_at is null;
  if not found then raise exception 'guardian not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'guardian.remove', 'guardian_contact', p_contact_id::text);
end $$;

create function public.record_guardian_consent(
  p_contact_id uuid, p_channel public.consent_channel, p_granted boolean, p_method public.consent_method
) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.guardian_write_center();
  v_phone text;
begin
  if p_channel is null or p_granted is null or p_method is null then
    raise exception 'invalid consent' using errcode = 'PT422';
  end if;
  select g.phone into v_phone from public.guardian_contacts g
  where g.id = p_contact_id and g.center_id = v_center and g.deleted_at is null for update;
  if v_phone is null then raise exception 'guardian not found' using errcode = 'PT404'; end if;
  insert into public.guardian_consents (center_id, guardian_contact_id, channel, granted, method, phone, recorded_by)
  values (v_center, p_contact_id, p_channel, p_granted, p_method, v_phone, (select auth.uid()));
  perform private.write_audit(v_center, 'guardian.consent', 'guardian_contact', p_contact_id::text,
    jsonb_build_object('channel', p_channel, 'granted', p_granted, 'method', p_method));
end $$;

-- True only if the latest decision for the CURRENT number is a yes. Messaging must call this.
create function private.has_guardian_consent(p_contact_id uuid, p_channel public.consent_channel) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select c.granted from public.guardian_consents c
    join public.guardian_contacts g on g.id = c.guardian_contact_id and g.deleted_at is null and g.phone = c.phone
    where c.guardian_contact_id = p_contact_id and c.channel = p_channel
    order by c.id desc limit 1), false)
$$;
revoke all on function private.has_guardian_consent(uuid, public.consent_channel) from public;

do $$
declare f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in (
      'save_subject', 'archive_subject', 'set_subject_price', 'save_package', 'archive_package',
      'center_teachers', 'invite_teacher', 'cancel_teacher_invitation', 'respond_teacher_invitation',
      'set_teacher_agreement', 'remove_teacher', 'enroll_student', 'end_enrollment', 'my_teaching_students',
      'save_guardian_contact', 'remove_guardian_contact', 'record_guardian_consent')
  loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
