-- Center setup (roadmap step 8): staff permissions and access, groups, weekly
-- timetable. Subjects, prices, packages and teachers already have their RPCs.

-- ---------------------------------------------------------------------------
-- Staff (owner only)
-- ---------------------------------------------------------------------------
create function private.require_own_staff(p_user_id uuid) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  perform 1 from public.center_members m
  where m.center_id = v_center and m.user_id = p_user_id and m.role = 'center_staff' and m.deleted_at is null
  for update;
  if not found then raise exception 'staff not found' using errcode = 'PT404'; end if;
  return v_center;
end $$;
revoke all on function private.require_own_staff(uuid) from public;

-- Replaces the whole set at once; each added or removed key is audited by trigger.
create function public.set_staff_permissions(p_user_id uuid, p_permissions public.staff_permission[]) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.require_own_staff(p_user_id);
begin
  if p_permissions is null or array_position(p_permissions, null) is not null then
    raise exception 'invalid permissions' using errcode = 'PT422';
  end if;
  delete from public.staff_permissions sp
  where sp.center_id = v_center and sp.user_id = p_user_id and sp.permission <> all (p_permissions);
  insert into public.staff_permissions (center_id, user_id, permission, granted_by)
  select v_center, p_user_id, p, (select auth.uid()) from unnest(p_permissions) p
  on conflict do nothing;
end $$;

-- Who locked the account: an owner can lift only his own lock, never one set
-- by the platform admin.
alter table public.accounts add column disabled_by uuid;

create or replace function public.admin_set_account_disabled(p_user_id uuid, p_disabled boolean)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  if p_disabled is null then raise exception 'invalid' using errcode = 'PT422'; end if;
  update public.accounts
     set disabled_at = case when p_disabled then coalesce(disabled_at, now()) end,
         disabled_by = case when p_disabled then (select auth.uid()) end
   where user_id = p_user_id and kind <> 'platform_admin';
  if not found then
    raise exception 'not found' using errcode = 'PT404';
  end if;
  -- Also block at the Auth layer: ban new sign-ins and end existing sessions.
  update auth.users set banned_until = case when p_disabled then 'infinity'::timestamptz end
   where id = p_user_id;
  if p_disabled then
    delete from auth.sessions where user_id = p_user_id;
  end if;
  perform private.write_audit(null, case when p_disabled then 'account.disable' else 'account.enable' end,
    'account', p_user_id::text);
end $$;

create function public.set_staff_disabled(p_user_id uuid, p_disabled boolean) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.require_own_staff(p_user_id);
  a public.accounts%rowtype;
begin
  if p_disabled is null then raise exception 'invalid' using errcode = 'PT422'; end if;
  select * into a from public.accounts where user_id = p_user_id for update;
  if (a.disabled_at is not null) = p_disabled then return; end if; -- double tap
  if not p_disabled and a.disabled_by is distinct from (select auth.uid()) then
    raise exception 'locked by the platform' using errcode = 'PT403';
  end if;
  update public.accounts set disabled_at = case when p_disabled then now() end,
                             disabled_by = case when p_disabled then (select auth.uid()) end
  where user_id = p_user_id;
  update auth.users set banned_until = case when p_disabled then 'infinity'::timestamptz end where id = p_user_id;
  if p_disabled then
    delete from auth.sessions where user_id = p_user_id;
  end if;
  perform private.write_audit(v_center, case when p_disabled then 'account.disable' else 'account.enable' end,
    'account', p_user_id::text);
end $$;

-- ---------------------------------------------------------------------------
-- Groups
-- ---------------------------------------------------------------------------
create function public.save_subject_group(p_subject_id uuid, p_name text, p_group_id uuid default null) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  v_id uuid := p_group_id;
begin
  if p_name is null or char_length(btrim(p_name)) not between 1 and 60 then
    raise exception 'invalid name' using errcode = 'PT422';
  end if;
  perform private.lock_subject(v_center, p_subject_id);
  if v_id is null then
    if (select count(*) from public.subject_groups g where g.subject_id = p_subject_id and g.deleted_at is null) >= 50 then
      raise exception 'too many groups' using errcode = 'PT422';
    end if;
    insert into public.subject_groups (center_id, subject_id, name, created_by, updated_by)
    values (v_center, p_subject_id, btrim(p_name), (select auth.uid()), (select auth.uid())) returning id into v_id;
  else
    update public.subject_groups set name = btrim(p_name)
    where id = v_id and center_id = v_center and subject_id = p_subject_id and deleted_at is null;
    if not found then raise exception 'group not found' using errcode = 'PT404'; end if;
  end if;
  perform private.write_audit(v_center, 'group.save', 'subject_group', v_id::text);
  return v_id;
end $$;

-- Refused while students are in the group: moving them is a decision for a person.
create function public.archive_subject_group(p_group_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  v_subject uuid;
begin
  select g.subject_id into v_subject from public.subject_groups g
  where g.id = p_group_id and g.center_id = v_center and g.deleted_at is null;
  if v_subject is null then raise exception 'group not found' using errcode = 'PT404'; end if;
  perform private.lock_subject(v_center, v_subject);
  if exists (select 1 from public.enrollments e
             where e.center_id = v_center and e.subject_id = v_subject and e.group_id = p_group_id and e.ended_at is null) then
    raise exception 'group still has students' using errcode = 'PT409';
  end if;
  delete from public.schedule_slots
  where center_id = v_center and subject_id = v_subject and group_id = p_group_id;
  update public.subject_groups set deleted_at = now() where id = p_group_id;
  perform private.write_audit(v_center, 'group.archive', 'subject_group', p_group_id::text);
end $$;

-- ---------------------------------------------------------------------------
-- Weekly timetable. It is a plan: sessions are created from it (step 10), so
-- a slot can be deleted without touching history.
-- ---------------------------------------------------------------------------
create function private.slots_overlap(d1 smallint, t1 time, m1 smallint, d2 smallint, t2 time, m2 smallint) returns boolean
language sql immutable set search_path = '' as $$
  -- Minutes from one start to the other, around the week.
  select mod(b.s - a.s + 10080, 10080) < m1 or mod(a.s - b.s + 10080, 10080) < m2
  from (select d1 * 1440 + (extract(epoch from t1) / 60)::integer as s) a,
       (select d2 * 1440 + (extract(epoch from t2) / 60)::integer as s) b
$$;
revoke all on function private.slots_overlap(smallint, time, smallint, smallint, time, smallint) from public;

-- The same students cannot be in two places: refused. The same teacher at the
-- same time in this center is allowed (an assistant may cover) but reported.
create function public.add_schedule_slot(
  p_subject_id uuid, p_weekday integer, p_starts_at time, p_duration_minutes integer, p_group_id uuid default null
) returns table (slot_id uuid, teacher_busy boolean)
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  s public.subjects%rowtype;
begin
  if p_weekday is null or p_weekday not between 0 and 6 or p_starts_at is null
     or p_duration_minutes is null or p_duration_minutes not between 15 and 480 then
    raise exception 'invalid time' using errcode = 'PT422';
  end if;
  s := private.lock_subject(v_center, p_subject_id);
  if p_group_id is not null and not exists (
       select 1 from public.subject_groups g where g.id = p_group_id and g.subject_id = p_subject_id and g.deleted_at is null) then
    raise exception 'group not found' using errcode = 'PT404';
  end if;
  if exists (select 1 from public.schedule_slots x
             where x.center_id = v_center and x.subject_id = p_subject_id
               and (x.group_id is null or p_group_id is null or x.group_id = p_group_id)
               and private.slots_overlap(x.weekday, x.starts_at, x.duration_minutes,
                                         p_weekday::smallint, p_starts_at, p_duration_minutes::smallint)) then
    raise exception 'overlaps another time of this group' using errcode = 'PT409';
  end if;
  teacher_busy := s.teacher_user_id is not null and exists (
    select 1 from public.schedule_slots x
    join public.subjects o on o.center_id = x.center_id and o.id = x.subject_id
    where x.center_id = v_center and o.teacher_user_id = s.teacher_user_id and o.deleted_at is null
      and private.slots_overlap(x.weekday, x.starts_at, x.duration_minutes,
                                p_weekday::smallint, p_starts_at, p_duration_minutes::smallint));
  insert into public.schedule_slots (center_id, subject_id, group_id, weekday, starts_at, duration_minutes, created_by)
  values (v_center, p_subject_id, p_group_id, p_weekday, p_starts_at, p_duration_minutes, (select auth.uid()))
  returning id into slot_id;
  perform private.write_audit(v_center, 'schedule.add', 'subject', p_subject_id::text,
    jsonb_build_object('weekday', p_weekday, 'starts_at', p_starts_at, 'group', p_group_id));
  return next;
end $$;

create function public.remove_schedule_slot(p_slot_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('catalog.manage');
  x public.schedule_slots%rowtype;
begin
  delete from public.schedule_slots where id = p_slot_id and center_id = v_center returning * into x;
  if x.id is null then raise exception 'slot not found' using errcode = 'PT404'; end if;
  perform private.write_audit(v_center, 'schedule.remove', 'subject', x.subject_id::text,
    jsonb_build_object('weekday', x.weekday, 'starts_at', x.starts_at, 'group', x.group_id));
end $$;

-- An archived subject leaves the timetable.
create function private.clear_archived_subject() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.schedule_slots where center_id = new.center_id and subject_id = new.id;
  return null;
end $$;
revoke all on function private.clear_archived_subject() from public;
create trigger subjects_archived after update of deleted_at on public.subjects
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function private.clear_archived_subject();

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in (
             'set_staff_permissions', 'set_staff_disabled', 'save_subject_group', 'archive_subject_group',
             'add_schedule_slot', 'remove_schedule_slot') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
