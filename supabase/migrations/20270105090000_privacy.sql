-- Store and privacy requirements (roadmap step 19): asking for the account to be
-- deleted, and a copy of a center's data for its owner. ADR-0042, A116-A118.

create table private.deletion_requests (
  user_id uuid primary key references auth.users (id) on delete cascade,
  requested_at timestamptz not null default now(),
  done_at timestamptz,
  done_by uuid
);
create index deletion_requests_open_idx on private.deletion_requests (requested_at) where done_at is null;
alter table private.deletion_requests enable row level security;
alter table private.deletion_requests force row level security;
revoke all on private.deletion_requests from public, anon, authenticated;

-- When the user asked, or null.
create function public.my_deletion_request() returns timestamptz
language sql stable security definer set search_path = '' as $$
  select requested_at from private.deletion_requests where user_id = (select auth.uid()) and done_at is null
$$;

create function public.request_account_deletion(p_wanted boolean) returns timestamptz
language plpgsql volatile security definer set search_path = '' as $$
declare v_user uuid := (select auth.uid()); v_changed boolean;
begin
  if p_wanted is null then raise exception 'invalid' using errcode = 'PT422'; end if;
  if not exists (select 1 from public.accounts a where a.user_id = v_user and a.kind <> 'platform_admin' and a.disabled_at is null) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if p_wanted then
    insert into private.deletion_requests (user_id) values (v_user) on conflict do nothing;
  else
    delete from private.deletion_requests where user_id = v_user and done_at is null;
  end if;
  v_changed := found;
  if v_changed then
    perform private.write_audit(null, case when p_wanted then 'account.deletion_ask' else 'account.deletion_cancel' end, 'account', v_user::text);
  end if;
  return public.my_deletion_request();
end $$;

create function public.admin_deletion_requests() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.requested_at, x.user_id), '[]') from (
      select r.user_id, r.requested_at, a.kind, a.display_name as name,
             (select string_agg(c.name, '، ' order by c.name) from public.centers c where c.id in (
               select m.center_id from public.center_members m where m.user_id = r.user_id and m.deleted_at is null
               union all select s.center_id from public.students s where s.user_id = r.user_id)) as centers
      from private.deletion_requests r join public.accounts a using (user_id)
      where r.done_at is null order by r.requested_at, r.user_id limit 200) x);
end $$;

-- Ends the login for good and removes what only the account needed. What a center
-- must keep (names on receipts, attendance, shares) stays with the center.
create function public.admin_finish_deletion(p_user_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_kind public.app_role;
begin
  perform private.require_platform_admin();
  perform 1 from private.deletion_requests where user_id = p_user_id and done_at is null for update;
  if not found then raise exception 'not found' using errcode = 'PT404'; end if;
  select kind into v_kind from public.accounts where user_id = p_user_id;
  if v_kind = 'center_owner' and exists (select 1 from public.center_members m join public.centers c on c.id = m.center_id
      where m.user_id = p_user_id and m.role = 'center_owner' and m.deleted_at is null and c.status = 'active') then
    raise exception 'the center is still open' using errcode = 'PT409';
  end if;
  perform public.admin_set_account_disabled(p_user_id, true);
  update public.students set phone = null where user_id = p_user_id;
  update public.teachers set phone = '00000000' where user_id = p_user_id;
  delete from public.user_notifications where user_id = p_user_id;
  -- Nobody can sign in with it again, even if the account is opened by mistake.
  perform public.svc_permit_password_change(p_user_id);
  update auth.users set encrypted_password = '' where id = p_user_id;
  delete from private.password_permits where user_id = p_user_id;
  update private.deletion_requests set done_at = now(), done_by = (select auth.uid()) where user_id = p_user_id;
  perform private.write_audit(null, 'account.deletion_done', 'account', p_user_id::text);
end $$;

-- One page of a center's data for its owner: {rows: [[...]], next: cursor or null}.
-- Money in piasters. Pages follow an index, so every page costs the same.
create function public.export_center_data(p_part text, p_after text default null) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center(); v_page constant integer := 1000; v jsonb; k text[];
begin
  if p_after is null then
    perform private.write_audit(v_center, 'center.export', 'center', v_center::text, jsonb_build_object('part', p_part));
  end if;
  begin
    if p_part = 'students' then
      select jsonb_agg(to_jsonb(x) order by x.k::bigint) into v from (
        select s.student_number::text as k, jsonb_build_array(s.student_number, s.full_name, s.grade, s.phone, s.created_at, s.deleted_at, s.notes) as r
        from public.students s where s.center_id = v_center and s.student_number > coalesce(p_after::bigint, 0)
        order by s.student_number limit v_page) x;
    elsif p_part = 'guardians' then
      select jsonb_agg(to_jsonb(x) order by x.k::uuid) into v from (
        select g.id::text as k, jsonb_build_array(s.student_number, s.full_name, g.full_name, g.phone, g.relation, g.is_primary) as r
        from public.guardian_contacts g join public.students s on s.center_id = v_center and s.id = g.student_id
        where g.center_id = v_center and g.deleted_at is null and (p_after is null or g.id > p_after::uuid)
        order by g.id limit v_page) x;
    elsif p_part = 'subscriptions' then
      select jsonb_agg(to_jsonb(x) order by x.k::uuid) into v from (
        select u.id::text as k, jsonb_build_array(s.student_number, s.full_name, coalesce(b.name, p.name), u.kind, u.starts_on, u.ends_on, u.sessions_total, u.sessions_used,
          u.list_price_piasters, u.discount_piasters, u.paid_piasters, u.cancelled_at) as r
        from public.subscriptions u join public.students s on s.center_id = v_center and s.id = u.student_id
        left join public.subjects b on b.center_id = v_center and b.id = u.subject_id
        left join public.package_versions pv on pv.center_id = v_center and pv.id = u.package_version_id
        left join public.packages p on p.center_id = v_center and p.id = pv.package_id
        where u.center_id = v_center and (p_after is null or u.id > p_after::uuid)
        order by u.id limit v_page) x;
    elsif p_part = 'payments' then
      k := string_to_array(p_after, '/');
      select jsonb_agg(to_jsonb(x) order by x.y, x.q) into v from (
        select p.receipt_year as y, p.receipt_seq as q, p.receipt_year || '/' || p.receipt_seq as k,
          jsonb_build_array(p.receipt_number, p.business_date, s.student_number, s.full_name, p.kind, p.amount_piasters, p.method, a.display_name, p.reason) as r
        from public.payments p join public.students s on s.center_id = v_center and s.id = p.student_id
        left join public.accounts a on a.user_id = p.collected_by
        where p.center_id = v_center and (p_after is null or (p.receipt_year, p.receipt_seq) > (k[1]::integer, k[2]::integer))
        order by p.receipt_year, p.receipt_seq limit v_page) x;
    elsif p_part = 'attendance' then
      k := string_to_array(p_after, '/');
      select jsonb_agg(to_jsonb(x) order by x.a, x.d, x.b, x.c) into v from (
        select t.session_id as a, t.business_date as d, t.subject_id as b, t.student_id as c, concat_ws('/', t.session_id, t.business_date, t.subject_id, t.student_id) as k,
          jsonb_build_array(t.business_date, b.name, s.student_number, s.full_name, t.status, t.recorded_at) as r
        from public.attendance t join public.students s on s.center_id = v_center and s.id = t.student_id
        join public.subjects b on b.center_id = v_center and b.id = t.subject_id
        where t.center_id = v_center and (p_after is null
          or (t.session_id, t.business_date, t.subject_id, t.student_id) > (k[1]::uuid, k[2]::date, k[3]::uuid, k[4]::uuid))
        order by t.session_id, t.business_date, t.subject_id, t.student_id limit v_page) x;
    elsif p_part = 'grades' then
      k := string_to_array(p_after, '/');
      select jsonb_agg(to_jsonb(x) order by x.a, x.b) into v from (
        select r.student_id as a, r.exam_id as b, r.student_id || '/' || r.exam_id as k,
          jsonb_build_array(e.held_on, b.name, e.title, s.student_number, s.full_name, r.score, e.max_score) as r
        from public.exam_results r join public.exams e on e.id = r.exam_id and e.center_id = v_center and e.deleted_at is null
        join public.students s on s.center_id = v_center and s.id = r.student_id
        join public.subjects b on b.center_id = v_center and b.id = e.subject_id
        where r.center_id = v_center and (p_after is null or (r.student_id, r.exam_id) > (k[1]::uuid, k[2]::uuid))
        order by r.student_id, r.exam_id limit v_page) x;
    else
      raise exception 'unknown part' using errcode = 'PT422';
    end if;
  exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then
    raise exception 'bad page' using errcode = 'PT422';
  end;
  return jsonb_build_object('rows', coalesce(jsonb_path_query_array(v, '$[*].r'), '[]'),
    'next', case when jsonb_array_length(v) = v_page then v #>> array[(v_page - 1)::text, 'k'] end);
end $$;

revoke all on function public.my_deletion_request(), public.request_account_deletion(boolean), public.admin_deletion_requests(),
  public.admin_finish_deletion(uuid), public.export_center_data(text, text) from public, anon, authenticated;
grant execute on function public.my_deletion_request(), public.request_account_deletion(boolean), public.admin_deletion_requests(),
  public.admin_finish_deletion(uuid), public.export_center_data(text, text) to authenticated;
