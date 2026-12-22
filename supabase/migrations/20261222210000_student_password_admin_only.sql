-- Owner decision (A36): only the platform admin resets a student's password.
-- A center may still reset its own staff. The key students.reset_password is
-- retired: an enum value cannot be dropped, so a constraint refuses it.
delete from public.staff_permissions where permission = 'students.reset_password';
alter table public.staff_permissions
  add constraint staff_permissions_retired check (permission <> 'students.reset_password');

create or replace function public.svc_can_reset_password(p_actor uuid, p_actor_aal2 boolean, p_target uuid)
returns table (allowed boolean, center_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare
  actor public.accounts%rowtype;
  target public.accounts%rowtype;
  t_center uuid;
begin
  select * into actor from public.accounts where user_id = p_actor and disabled_at is null;
  select * into target from public.accounts where user_id = p_target;
  if actor.user_id is null or target.user_id is null or target.kind = 'platform_admin'
     or p_actor = p_target then
    return query select false, null::uuid; return;
  end if;

  if target.kind = 'student' then
    select s.center_id into t_center from public.students s where s.user_id = p_target;
  else
    select m.center_id into t_center from public.center_members m
    where m.user_id = p_target and m.deleted_at is null and m.role in ('center_owner', 'center_staff');
  end if;

  if actor.kind = 'platform_admin' then
    return query select coalesce(p_actor_aal2, false), t_center; return;
  end if;
  if target.kind = 'center_staff' and exists (
       select 1 from public.center_members m
       join public.centers c on c.id = m.center_id and c.status = 'active'
       where m.user_id = p_actor and m.center_id = t_center and m.role = 'center_owner' and m.deleted_at is null) then
    return query select true, t_center; return;
  end if;
  return query select false, null::uuid;
end $$;
