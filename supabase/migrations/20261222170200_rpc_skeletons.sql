-- Signatures and authorization first; the logic arrives with the attendance
-- and accounting modules. Until then an authorized call gets 501, so nothing
-- is ever accepted and lost.

-- p_events: [{id, session_id, student_id, status, method, recorded_at}, …]
create function public.sync_attendance(p_center_id uuid, p_events jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if not (
    exists (select 1 from private.centers_with_permission('attendance.record') c where c = p_center_id)
    or exists ( -- A5: teachers, if the center allows it (own sessions: checked per event)
      select 1 from public.centers c
      where c.id = p_center_id and c.teachers_can_record_attendance
        and exists (select 1 from public.subjects s
                    where s.center_id = c.id and s.id in (select private.my_teaching_subject_ids())))
  ) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if p_events is null or jsonb_typeof(p_events) <> 'array' then
    raise exception 'events must be an array' using errcode = 'PT422';
  end if;
  if jsonb_array_length(p_events) not between 1 and 200 then
    raise exception 'send 1 to 200 events' using errcode = 'PT422';
  end if;
  raise exception 'not available yet' using errcode = 'PT501';
end $$;

-- "احسبلي". A teacher may ask only for himself.
create function public.calc_report(p_center_id uuid, p_teacher_user_id uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  -- is not true: my_teacher_id() is null for staff, and "not null" would let them in.
  if (
    exists (select 1 from private.centers_with_permission('accounting.view') c where c = p_center_id)
    or (p_teacher_user_id = (select private.my_teacher_id())
        and exists (select 1 from private.my_member_center_ids() c where c = p_center_id))
  ) is not true then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if not exists (select 1 from public.center_members m
                 where m.center_id = p_center_id and m.user_id = p_teacher_user_id and m.role = 'teacher') then
    raise exception 'teacher not found' using errcode = 'PT404';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to > p_from + 366 then
    raise exception 'invalid period' using errcode = 'PT422';
  end if;
  raise exception 'not available yet' using errcode = 'PT501';
end $$;

revoke all on function public.sync_attendance(uuid, jsonb) from public, anon;
revoke all on function public.calc_report(uuid, uuid, date, date) from public, anon;
grant execute on function public.sync_attendance(uuid, jsonb) to authenticated;
grant execute on function public.calc_report(uuid, uuid, date, date) to authenticated;
