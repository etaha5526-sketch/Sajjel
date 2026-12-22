-- exam_results is indexed by (center_id, student_id). Without the center this
-- lookup read the whole index, slower with every new grade on the platform.
create or replace function private.my_published_exam_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select r.exam_id
  from public.students s
  join public.exam_results r on r.center_id = s.center_id and r.student_id = s.id
  join public.exams e on e.id = r.exam_id and e.published_at is not null and e.deleted_at is null
  where s.id = (select private.my_student_id())
$$;
