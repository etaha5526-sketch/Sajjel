-- Exams on screen (roadmap step 14, ADR-0033). Only the subject's teacher makes
-- exams and enters grades (owner decision A81); the center reads them. A
-- student sees his grade and his rank, never anything about somebody else (A82).

-- Counting who scored higher reads this index only.
create index exam_results_score_idx on public.exam_results (center_id, exam_id, score);
drop index public.exam_results_exam_idx;

-- ---------------------------------------------------------------------------
-- History of changed grades
-- ---------------------------------------------------------------------------
create table public.exam_grade_changes (
  id bigint generated always as identity primary key,
  center_id uuid not null,
  exam_id uuid not null,
  student_id uuid not null,
  old_score numeric(6, 2), -- null: had not sat the exam
  new_score numeric(6, 2),
  removed boolean not null default false, -- the entry was a mistake
  reason text check (char_length(btrim(reason)) between 3 and 200), -- required once published
  changed_by uuid,
  changed_at timestamptz not null default now(),
  foreign key (center_id, exam_id) references public.exams (center_id, id),
  foreign key (center_id, student_id) references public.students (center_id, id)
);
create index exam_grade_changes_exam_idx on public.exam_grade_changes (center_id, exam_id, student_id, id);
create index exam_grade_changes_student_idx on public.exam_grade_changes (center_id, student_id);
create trigger exam_grade_changes_immutable before update or delete on public.exam_grade_changes
  for each row execute function private.forbid_change();
alter table public.exam_grade_changes enable row level security;
alter table public.exam_grade_changes force row level security;
grant select on public.exam_grade_changes to authenticated;
revoke update, delete, truncate on public.exam_grade_changes from service_role;
create policy exam_grade_changes_select on public.exam_grade_changes for select to authenticated using (
  center_id in (select private.centers_with_permission('exams.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or exam_id in (select private.my_teaching_exam_ids())
);

-- Whoever changes a grade, and by whatever path, the old one is kept.
create or replace function private.guard_exam_result() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_published boolean;
begin
  if tg_op = 'UPDATE' then
    if (new.exam_id, new.student_id, new.center_id) is distinct from (old.exam_id, old.student_id, old.center_id) then
      raise exception 'a grade cannot move' using errcode = 'PT403';
    end if;
    if new.score is not distinct from old.score then return new; end if;
  end if;
  -- Shared lock: neither the maximum nor publishing changes under a grade.
  select e.published_at is not null into v_published from public.exams e
  where e.id = coalesce(new.exam_id, old.exam_id) and (tg_op = 'DELETE' or e.max_score >= coalesce(new.score, 0)) for share;
  if not found then raise exception 'score is above the maximum' using errcode = 'PT422'; end if;
  if tg_op = 'INSERT' then return new; end if;
  insert into public.exam_grade_changes (center_id, exam_id, student_id, old_score, new_score, removed, reason, changed_by)
  values (old.center_id, old.exam_id, old.student_id, old.score, case when tg_op = 'UPDATE' then new.score end, tg_op = 'DELETE',
          nullif(btrim(current_setting('app.grade_reason', true)), ''), (select auth.uid()));
  perform private.write_audit(old.center_id, case when tg_op = 'UPDATE' then 'exam.grade_change' else 'exam.grade_remove' end,
    'exam', old.exam_id::text,
    jsonb_build_object('student', old.student_id, 'from', old.score, 'published', v_published)
      || case when tg_op = 'UPDATE' then jsonb_build_object('to', new.score) else '{}' end);
  if tg_op = 'DELETE' then return old; end if;
  new.updated_at := now();
  new.updated_by := (select auth.uid());
  return new;
end $$;
drop trigger exam_results_guard on public.exam_results;
create trigger exam_results_guard before insert or update or delete on public.exam_results
  for each row execute function private.guard_exam_result();

-- ---------------------------------------------------------------------------
-- Who may do what
-- ---------------------------------------------------------------------------
-- Centers whose exams the caller reads as the owner or staff.
create function private.exam_reader_center_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select private.centers_with_permission('exams.manage') union select private.centers_with_permission('reports.view')
$$;
revoke all on function private.exam_reader_center_ids() from public;

-- The exam, locked for the change, when the caller teaches its subject.
create function private.own_exam(p_exam_id uuid) returns public.exams
language plpgsql volatile security definer set search_path = '' as $$
declare e public.exams;
begin
  select * into e from public.exams x
  where x.id = p_exam_id and x.deleted_at is null and x.subject_id in (select private.my_teaching_subject_ids()) for update;
  if e.id is null then raise exception 'exam not found' using errcode = 'PT404'; end if;
  return e;
end $$;
revoke all on function private.own_exam(uuid) from public;

-- ---------------------------------------------------------------------------
-- The teacher's changes
-- ---------------------------------------------------------------------------
-- The app makes the id, so sending the same exam again changes nothing.
create function public.save_exam(
  p_id uuid, p_subject_id uuid, p_title text, p_max_score numeric, p_held_on date, p_group_id uuid default null
) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid;
  v_today date;
  e public.exams;
begin
  select s.center_id into v_center from public.subjects s
  where s.id = p_subject_id and s.id in (select private.my_teaching_subject_ids());
  if v_center is null then raise exception 'subject not found' using errcode = 'PT404'; end if;
  v_today := private.center_today(v_center);
  if p_id is null or p_title is null or char_length(btrim(p_title)) not between 2 and 80 or p_title ~ '[[:cntrl:]]'
     or p_max_score is null or p_max_score not between 1 and 1000 or p_max_score <> round(p_max_score, 2)
     or p_held_on is null or p_held_on not between v_today - 366 and v_today + 366 then
    raise exception 'invalid exam' using errcode = 'PT422';
  end if;
  if p_group_id is not null and not exists (
       select 1 from public.subject_groups g where g.id = p_group_id and g.subject_id = p_subject_id) then
    raise exception 'group not found' using errcode = 'PT404';
  end if;
  insert into public.exams (id, center_id, subject_id, group_id, title, max_score, held_on, created_by)
  values (p_id, v_center, p_subject_id, p_group_id, btrim(p_title), p_max_score, p_held_on, (select auth.uid()))
  on conflict (id) do nothing;
  if found then
    perform private.write_audit(v_center, 'exam.create', 'exam', p_id::text,
      jsonb_build_object('subject', p_subject_id, 'title', btrim(p_title), 'max', p_max_score, 'held_on', p_held_on));
    return;
  end if;
  e := private.own_exam(p_id);
  if e.subject_id <> p_subject_id then raise exception 'exam not found' using errcode = 'PT404'; end if;
  if (e.title, e.max_score, e.held_on, e.group_id) is not distinct from (btrim(p_title), p_max_score, p_held_on, p_group_id) then return; end if;
  -- Students already saw their grade out of this maximum.
  if e.published_at is not null and e.max_score <> p_max_score then
    raise exception 'the exam is published' using errcode = 'PT409';
  end if;
  update public.exams set title = btrim(p_title), max_score = p_max_score, held_on = p_held_on, group_id = p_group_id where id = e.id;
  perform private.write_audit(v_center, 'exam.update', 'exam', e.id::text,
    jsonb_build_object('title', btrim(p_title), 'max', p_max_score, 'held_on', p_held_on,
                       'was', jsonb_build_object('title', e.title, 'max', e.max_score, 'held_on', e.held_on)));
end $$;

create function public.delete_exam(p_exam_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare e public.exams := private.own_exam(p_exam_id);
begin
  update public.exams set deleted_at = now() where id = e.id;
  perform private.write_audit(e.center_id, 'exam.delete', 'exam', e.id::text, jsonb_build_object(
    'title', e.title, 'published', e.published_at is not null,
    'grades', (select count(*) from public.exam_results r where r.center_id = e.center_id and r.exam_id = e.id)));
end $$;

-- One way only: taking it back would allow changes without a reason.
create function public.publish_exam(p_exam_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare e public.exams := private.own_exam(p_exam_id);
begin
  if e.published_at is not null then return; end if;
  if not exists (select 1 from public.exam_results r where r.center_id = e.center_id and r.exam_id = e.id) then
    raise exception 'no grades yet' using errcode = 'PT409';
  end if;
  update public.exams set published_at = now() where id = e.id;
  perform private.write_audit(e.center_id, 'exam.publish', 'exam', e.id::text);
end $$;

-- p_grades: [{student_id, score}], score null = did not sit it, or
-- {student_id, remove: true} for an entry made by mistake. All or nothing.
-- Safe to send again. Changing a published grade needs a reason (A83).
create function public.save_grades(p_exam_id uuid, p_grades jsonb, p_reason text default null) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  e public.exams;
  v_reason text := nullif(btrim(p_reason), '');
  v_ids uuid[];
  v_scores numeric[];
  v_remove boolean[];
begin
  if p_grades is null or jsonb_typeof(p_grades) <> 'array' or jsonb_array_length(p_grades) not between 1 and 500
     or char_length(v_reason) not between 3 and 200 then
    raise exception 'invalid grades' using errcode = 'PT422';
  end if;
  if exists (
       select 1 from jsonb_array_elements(p_grades) g
       where jsonb_typeof(g) <> 'object' or not g ? 'student_id'
          or not (g ? 'score' or coalesce(g -> 'remove' = 'true', false))
          or coalesce(jsonb_typeof(g -> 'score'), 'null') not in ('number', 'null')) then
    raise exception 'invalid grades' using errcode = 'PT422';
  end if;
  e := private.own_exam(p_exam_id);
  if e.held_on > private.center_today(e.center_id) then
    raise exception 'the exam has not been held yet' using errcode = 'PT409';
  end if;
  perform set_config('app.grade_reason', coalesce(v_reason, ''), true);
  begin
    select array_agg((g ->> 'student_id')::uuid order by o), array_agg((g ->> 'score')::numeric order by o),
           array_agg(coalesce((g ->> 'remove')::boolean, false) order by o)
      into v_ids, v_scores, v_remove
      from jsonb_array_elements(p_grades) with ordinality x(g, o);
  exception when invalid_text_representation then
    raise exception 'invalid grades' using errcode = 'PT422';
  end;
  if (select count(distinct i) from unnest(v_ids) i) <> cardinality(v_ids) then
    raise exception 'invalid grades' using errcode = 'PT422';
  end if;
  if exists (select 1 from unnest(v_ids, v_scores, v_remove) i(student_id, score, remove) where i.score < 0 or i.score > e.max_score or i.score <> round(i.score, 2)) then
    raise exception 'score is above the maximum' using errcode = 'PT422';
  end if;
  -- Students of the subject; who left it keeps the grade he has.
  if exists (
       select 1 from unnest(v_ids, v_scores, v_remove) i(student_id, score, remove)
       where not exists (select 1 from public.exam_results r where r.exam_id = e.id and r.student_id = i.student_id)
         and not i.remove
         and not exists (select 1 from public.enrollments n join public.students s on s.id = n.student_id and s.deleted_at is null
                         where n.center_id = e.center_id and n.student_id = i.student_id and n.subject_id = e.subject_id and n.ended_at is null)) then
    raise exception 'student not found' using errcode = 'PT404';
  end if;
  if e.published_at is not null and v_reason is null and exists (
       select 1 from unnest(v_ids, v_scores, v_remove) i(student_id, score, remove) join public.exam_results r on r.exam_id = e.id and r.student_id = i.student_id
       where i.remove or r.score is distinct from i.score) then
    raise exception 'a reason is needed' using errcode = 'PT422';
  end if;
  delete from public.exam_results r using unnest(v_ids, v_scores, v_remove) i(student_id, score, remove)
  where i.remove and r.exam_id = e.id and r.student_id = i.student_id;
  insert into public.exam_results as r (exam_id, student_id, center_id, score, entered_by)
    select e.id, i.student_id, e.center_id, i.score, (select auth.uid()) from unnest(v_ids, v_scores, v_remove) i(student_id, score, remove) where not i.remove order by i.student_id
    on conflict (exam_id, student_id) do update set score = excluded.score where r.score is distinct from excluded.score;
end $$;

-- ---------------------------------------------------------------------------
-- Reading: teacher and center
-- ---------------------------------------------------------------------------
create function public.exam_list(
  p_center_id uuid, p_subject_id uuid default null, p_before_date date default null, p_before_id uuid default null, p_limit integer default 30
) returns table (id uuid, subject_id uuid, subject text, group_name text, title text, max_score numeric, held_on date, published boolean,
                 graded integer, average numeric)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_staff boolean := p_center_id in (select private.exam_reader_center_ids());
begin
  return query
    select x.id, x.subject_id, concat_ws(' · ', s.name, s.grade), g.name, x.title, x.max_score, x.held_on, x.published_at is not null, r.n, r.average
    from (
      select e.* from public.exams e
      where e.center_id = p_center_id and e.deleted_at is null and (p_subject_id is null or e.subject_id = p_subject_id)
        and (v_staff or e.subject_id in (select private.my_teaching_subject_ids()))
        and (p_before_date is null or (e.held_on, e.id) < (p_before_date, p_before_id))
      order by e.held_on desc, e.id desc
      limit least(greatest(coalesce(p_limit, 30), 1), 100)
    ) x
    join public.subjects s on s.id = x.subject_id
    left join public.subject_groups g on g.id = x.group_id
    cross join lateral (select count(y.score)::integer as n, round(avg(y.score), 2) as average
                        from public.exam_results y where y.center_id = p_center_id and y.exam_id = x.id) r
    order by x.held_on desc, x.id desc;
end $$;

-- One exam with everybody who should have a grade.
create function public.exam_sheet(p_exam_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  e public.exams;
  v_own boolean;
begin
  select * into e from public.exams x where x.id = p_exam_id and x.deleted_at is null;
  v_own := e.subject_id in (select private.my_teaching_subject_ids());
  if e.id is null or not (v_own or e.center_id in (select private.exam_reader_center_ids())) then
    raise exception 'exam not found' using errcode = 'PT404';
  end if;
  return (
    select jsonb_build_object(
      'id', e.id, 'center_id', e.center_id, 'subject_id', e.subject_id, 'subject', concat_ws(' · ', s.name, s.grade),
      'group_id', e.group_id, 'group_name', g.name, 'teacher', t.full_name, 'title', e.title, 'max_score', e.max_score,
      'held_on', e.held_on, 'published', e.published_at is not null,
      'can_grade', v_own and e.held_on <= private.center_today(e.center_id), 'can_edit', v_own)
    from public.subjects s
    left join public.subject_groups g on g.id = e.group_id
    left join public.teachers t on t.user_id = s.teacher_user_id
    where s.id = e.subject_id
  ) || jsonb_build_object('students', (
    with r as (
      select x.student_id, x.score, true as entered, case when x.score is not null then rank() over (order by x.score desc nulls last) end as rank,
             x.score is not null and count(*) over (partition by x.score) > 1 as tied
      from public.exam_results x where x.center_id = e.center_id and x.exam_id = e.id
    ), n as (
      select n.student_id from public.enrollments n
      where n.center_id = e.center_id and n.subject_id = e.subject_id and n.ended_at is null and (e.group_id is null or n.group_id = e.group_id)
    ), c as (
      select distinct c.student_id from public.exam_grade_changes c where c.center_id = e.center_id and c.exam_id = e.id
    )
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name,
      'entered', nullif(coalesce(r.entered, false), false), 'score', r.score, 'rank', r.rank, 'tied', nullif(r.tied, false),
      'changed', case when c.student_id is not null then true end)) order by st.student_number), '[]')
    from r full join n using (student_id)
    join public.students st on st.id = coalesce(r.student_id, n.student_id)
    left join c on c.student_id = st.id
    where r.entered or st.deleted_at is null));
end $$;

create function public.grade_history(p_exam_id uuid, p_student_id uuid)
returns table (changed_at timestamptz, old_score numeric, new_score numeric, removed boolean, reason text, changed_by text)
language sql stable security definer set search_path = '' as $$
  select c.changed_at, c.old_score, c.new_score, c.removed, c.reason, a.display_name
  from public.exam_grade_changes c
  join public.exams e on e.id = c.exam_id
  left join public.accounts a on a.user_id = c.changed_by
  where c.exam_id = p_exam_id and c.center_id = e.center_id and c.student_id = p_student_id
    and (e.center_id in (select private.exam_reader_center_ids()) or e.subject_id in (select private.my_teaching_subject_ids()))
  order by c.id desc limit 50
$$;

-- The grades of one student, newest first; null is the signed-in student. He
-- gets his grade and rank of published exams. The center and his teacher also
-- get the average and exams not published yet.
create function public.student_exams(p_student_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := private.my_student_id();
  v_self boolean := p_student_id is null;
  st public.students%rowtype;
  v_staff boolean;
begin
  select * into st from public.students s where s.id = coalesce(p_student_id, v_me);
  v_staff := not v_self and st.center_id in (select private.exam_reader_center_ids());
  if st.id is null or not (v_self or v_staff or exists (
       select 1 from public.enrollments n where n.center_id = st.center_id and n.student_id = st.id and n.ended_at is null
         and n.subject_id in (select private.my_teaching_subject_ids()))) then
    raise exception 'student not found' using errcode = 'PT404';
  end if;
  return jsonb_build_object('student_number', st.student_number, 'full_name', st.full_name,
    -- The subjects a teacher may write a note on.
    'note_subjects', (
      select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', concat_ws(' · ', s.name, s.grade)) order by s.name, s.grade, s.id), '[]')
      from public.enrollments n join public.subjects s on s.id = n.subject_id
      where not v_self and n.center_id = st.center_id and n.student_id = st.id and n.ended_at is null
        and s.id in (select private.my_teaching_subject_ids())),
    'exams', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', x.id, 'subject_id', x.subject_id, 'subject', concat_ws(' · ', s.name, s.grade), 'title', x.title, 'held_on', x.held_on,
      'max_score', x.max_score, 'score', x.score, 'published', x.published_at is not null,
      'rank', case when x.score is not null then r.higher + 1 end, 'tied', x.score is not null and r.same > 1)
      || case when v_self then '{}' else jsonb_build_object('average', r.average) end order by x.held_on desc, x.id desc), '[]')
    from (
      select e.*, y.score from public.exam_results y
      join public.exams e on e.id = y.exam_id and e.deleted_at is null and (not v_self or e.published_at is not null)
      where y.center_id = st.center_id and y.student_id = st.id
        and (v_self or v_staff or e.subject_id in (select private.my_teaching_subject_ids()))
      order by e.held_on desc, e.id desc limit 50
    ) x
    join public.subjects s on s.id = x.subject_id
    cross join lateral (
      select count(*) filter (where z.score > x.score) as higher, count(*) filter (where z.score = x.score) as same, round(avg(z.score), 2) as average
      from public.exam_results z where z.center_id = st.center_id and z.exam_id = x.id and z.score is not null) r));
end $$;

-- Performance in a period: every student's average as a percentage, and every
-- exam's average, for one subject, one teacher, or all the caller may read.
create function public.grades_report(p_center_id uuid, p_from date, p_to date, p_subject_id uuid default null, p_teacher_user_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_staff boolean := p_center_id in (select private.exam_reader_center_ids());
begin
  if p_from is null or p_to is null or p_to < p_from or p_to > p_from + 366 then
    raise exception 'invalid period' using errcode = 'PT422';
  end if;
  if not (v_staff or exists (select 1 from public.subjects s where s.center_id = p_center_id and s.id in (select private.my_teaching_subject_ids()))) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  return (
    with ex as materialized (
      select e.id, e.title, e.held_on, e.max_score, concat_ws(' · ', s.name, s.grade) as subject
      from public.exams e join public.subjects s on s.id = e.subject_id
      where e.center_id = p_center_id and e.deleted_at is null and e.held_on between p_from and p_to
        and (p_subject_id is null or e.subject_id = p_subject_id)
        and (p_teacher_user_id is null or s.teacher_user_id = p_teacher_user_id)
        and (v_staff or e.subject_id in (select private.my_teaching_subject_ids()))
    ), r as materialized (
      select y.exam_id, y.student_id, y.score, y.score * 100 / ex.max_score as pct
      from ex join public.exam_results y on y.center_id = p_center_id and y.exam_id = ex.id
    ), per_exam as (
      select r.exam_id, count(r.score) as n, count(*) - count(r.score) as missed, avg(r.pct) as pct, max(r.pct) as best, min(r.pct) as worst from r group by 1
    ), per_student as (
      select r.student_id, count(r.score) as n, count(*) - count(r.score) as missed, avg(r.pct) as pct from r group by 1
      order by avg(r.pct) desc nulls last, r.student_id limit 500
    )
    select jsonb_build_object(
      'average', (select round(avg(r.pct), 1) from r), 'students_count', (select count(distinct r.student_id) from r),
      'exams', (select coalesce(jsonb_agg(jsonb_build_object('id', ex.id, 'title', ex.title, 'subject', ex.subject, 'held_on', ex.held_on,
                  'graded', coalesce(p.n, 0), 'missed', coalesce(p.missed, 0), 'average', round(p.pct, 1), 'best', round(p.best, 1), 'worst', round(p.worst, 1))
                  order by ex.held_on, ex.id), '[]') from ex left join per_exam p on p.exam_id = ex.id),
      'students', (select coalesce(jsonb_agg(jsonb_build_object('student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name,
                     'graded', p.n, 'missed', p.missed, 'average', round(p.pct, 1)) order by p.pct desc nulls last, st.student_number), '[]')
                   from per_student p join public.students st on st.id = p.student_id)));
end $$;

-- ---------------------------------------------------------------------------
-- Teacher notes
-- ---------------------------------------------------------------------------
-- The app makes the id. Only the teacher who wrote a note changes it (A84).
create function public.save_note(
  p_id uuid, p_student_id uuid, p_subject_id uuid, p_body text, p_in_guardian_report boolean default false, p_visible_to_student boolean default false
) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid;
  n public.teacher_notes;
begin
  select e.center_id into v_center from public.enrollments e
  where e.student_id = p_student_id and e.subject_id = p_subject_id and e.ended_at is null
    and e.subject_id in (select private.my_teaching_subject_ids());
  if v_center is null then raise exception 'student not found' using errcode = 'PT404'; end if;
  if p_id is null or p_body is null or char_length(btrim(p_body)) not between 2 and 1000 or p_in_guardian_report is null or p_visible_to_student is null then
    raise exception 'invalid note' using errcode = 'PT422';
  end if;
  insert into public.teacher_notes (id, center_id, student_id, subject_id, teacher_user_id, body, in_guardian_report, visible_to_student)
  values (p_id, v_center, p_student_id, p_subject_id, (select auth.uid()), btrim(p_body), p_in_guardian_report, p_visible_to_student)
  on conflict (id) do nothing;
  if not found then
    select * into n from public.teacher_notes x where x.id = p_id and x.teacher_user_id = (select auth.uid()) and x.deleted_at is null for update;
    if n.id is null or (n.student_id, n.subject_id) is distinct from (p_student_id, p_subject_id) then
      raise exception 'note not found' using errcode = 'PT404';
    end if;
    if (n.body, n.in_guardian_report, n.visible_to_student) is not distinct from (btrim(p_body), p_in_guardian_report, p_visible_to_student) then return; end if;
    update public.teacher_notes set body = btrim(p_body), in_guardian_report = p_in_guardian_report, visible_to_student = p_visible_to_student where id = n.id;
  end if;
  -- Never the text: notes are personal.
  perform private.write_audit(v_center, case when n.id is null then 'note.create' else 'note.update' end, 'note', p_id::text,
    jsonb_build_object('student', p_student_id, 'in_guardian_report', p_in_guardian_report, 'visible_to_student', p_visible_to_student));
end $$;

create function public.delete_note(p_note_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid;
begin
  update public.teacher_notes n set deleted_at = now()
  where n.id = p_note_id and n.teacher_user_id = (select private.my_teacher_id()) and n.deleted_at is null
    and n.center_id in (select private.my_member_center_ids())
  returning n.center_id into v_center;
  if v_center is null then raise exception 'note not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'note.delete', 'note', p_note_id::text);
end $$;

-- Null is the signed-in student: only what was shown to him. A teacher reads
-- the notes on his own subjects, the center (guardians.manage or reports.view)
-- all of them.
create function public.student_notes(p_student_id uuid default null)
returns table (id uuid, subject_id uuid, subject text, teacher text, body text, created_at timestamptz, in_guardian_report boolean, visible_to_student boolean, mine boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_self boolean := p_student_id is null;
  st public.students%rowtype;
  v_staff boolean;
begin
  select * into st from public.students s where s.id = case when v_self then private.my_student_id() else p_student_id end;
  v_staff := not v_self and (st.center_id in (select private.centers_with_permission('guardians.manage'))
                             or st.center_id in (select private.centers_with_permission('reports.view')));
  if st.id is null or not (v_self or v_staff or exists (
       select 1 from public.enrollments n where n.center_id = st.center_id and n.student_id = st.id and n.ended_at is null
         and n.subject_id in (select private.my_teaching_subject_ids()))) then
    raise exception 'student not found' using errcode = 'PT404';
  end if;
  return query
    select n.id, n.subject_id, concat_ws(' · ', s.name, s.grade), t.full_name, n.body, n.created_at,
           case when not v_self then n.in_guardian_report end, case when not v_self then n.visible_to_student end,
           n.teacher_user_id = (select auth.uid())
    from public.teacher_notes n
    join public.subjects s on s.id = n.subject_id
    join public.teachers t on t.user_id = n.teacher_user_id
    where n.center_id = st.center_id and n.student_id = st.id and n.deleted_at is null
      and case when v_self then n.visible_to_student else v_staff or n.subject_id in (select private.my_teaching_subject_ids()) end
    order by n.created_at desc, n.id limit 100;
end $$;

-- A student reads through the functions only: the tables also say who entered
-- a grade and when, and which notes go to his guardian.
drop policy exams_select on public.exams;
create policy exams_select on public.exams for select to authenticated using (
  center_id in (select private.centers_with_permission('exams.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or subject_id in (select private.my_teaching_subject_ids())
);
drop policy exam_results_select on public.exam_results;
create policy exam_results_select on public.exam_results for select to authenticated using (
  center_id in (select private.centers_with_permission('exams.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or exam_id in (select private.my_teaching_exam_ids())
);
drop policy teacher_notes_select on public.teacher_notes;
create policy teacher_notes_select on public.teacher_notes for select to authenticated using (
  center_id in (select private.centers_with_permission('guardians.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or (teacher_user_id = (select private.my_teacher_id()) and center_id in (select private.my_member_center_ids()))
);
drop function private.my_published_exam_ids();

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('save_exam', 'delete_exam', 'publish_exam', 'save_grades', 'exam_list', 'exam_sheet', 'grade_history',
                      'student_exams', 'grades_report', 'save_note', 'delete_note', 'student_notes') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
