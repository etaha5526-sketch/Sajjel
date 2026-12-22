-- Subscriptions and payments on screen (step 12): sessions attended on credit go
-- into the subscription bought afterwards, one payment for everything a student
-- owes, and what the screens read: account, receipts, dues, renewals.
--
-- Lock order stays: student, subscriptions (oldest first), receipt counter.

-- ---------------------------------------------------------------------------
-- Selling
-- ---------------------------------------------------------------------------
-- A68: sessions of the covered subjects that he attended inside the period and
-- has not paid move to the new subscription, oldest first; their debt goes. A
-- bundle covers as many as it has sessions. A partly paid session stays as it is.
create function private.cover_door_sessions(s public.subscriptions, p_subjects uuid[]) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  u public.subscriptions%rowtype;
  v_left integer := s.sessions_total;
  v_count integer := 0;
  v_amount bigint := 0;
begin
  for u in
    select x.* from public.subscriptions x
    where x.center_id = s.center_id and x.student_id = s.student_id and x.kind = 'per_session' and x.cancelled_at is null
      and x.paid_piasters = 0 and x.discount_piasters = 0 and x.subject_id = any (p_subjects)
      and x.starts_on between s.starts_on and s.ends_on
    order by x.starts_on, x.id for update
  loop
    exit when v_left = 0;
    update public.attendance a
       set subscription_id = s.id, coverage = s.kind::text::public.attendance_coverage, change_reason = 'covered by a later subscription'
     where a.center_id = s.center_id and a.subscription_id = u.id and a.business_date = u.starts_on;
    continue when not found; -- sold ahead, not attended
    update public.subscriptions
       set cancelled_at = now(), cancelled_by = (select auth.uid()), cancel_reason = 'covered by a later subscription'
     where id = u.id;
    v_left := v_left - 1;
    v_count := v_count + 1;
    v_amount := v_amount + u.price_piasters;
  end loop;
  if v_count = 0 then return; end if;
  if s.sessions_total is not null then
    update public.subscriptions set sessions_used = sessions_used + v_count where id = s.id;
  end if;
  perform private.write_audit(s.center_id, 'subscription.cover', 'subscription', s.id::text,
    jsonb_build_object('student', s.student_id, 'sessions', v_count, 'debt_removed', v_amount));
end $$;
revoke all on function private.cover_door_sessions(public.subscriptions, uuid[]) from public;

-- As in 20261222140100, plus: covers the sessions above, and a package or bundle
-- may start on the day of such a session.
create or replace function public.sell_subscription(
  p_student_id uuid, p_request_id uuid,
  p_subject_price_id uuid default null, p_package_version_id uuid default null,
  p_starts_on date default null,
  p_discount_piasters bigint default 0, p_discount_reason text default null,
  p_pay_piasters bigint default 0, p_method public.payment_method default 'cash'
) returns table (subscription_id uuid, payment_id uuid, receipt_number text, remaining_piasters bigint)
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('payments.collect');
  v_today date := private.center_today(v_center);
  v_from date := coalesce(p_starts_on, v_today);
  v_to date;
  v_price public.subject_prices%rowtype;
  v_version public.package_versions%rowtype;
  v_kind public.subscription_kind;
  v_list bigint;
  v_subjects uuid[];
  s public.subscriptions%rowtype;
begin
  if p_request_id is null or num_nonnulls(p_subject_price_id, p_package_version_id) <> 1
     or p_discount_piasters is null or p_discount_piasters < 0
     or p_pay_piasters is null or p_pay_piasters < 0 or p_method is null then
    raise exception 'invalid sale' using errcode = 'PT422';
  end if;
  if p_discount_piasters > 0 and v_center not in (select private.my_owned_center_ids()) then
    raise exception 'only the owner gives discounts' using errcode = 'PT403';
  end if;
  -- One sale or payment per student at a time, before any receipt is numbered.
  perform private.lock_student(v_center, p_student_id);
  perform private.require_student(v_center, p_student_id);

  if p_package_version_id is not null then
    select * into v_version from public.package_versions v where v.id = p_package_version_id and v.center_id = v_center;
    if v_version.id is null then raise exception 'package not found' using errcode = 'PT404'; end if;
    v_kind := 'package';
    v_list := v_version.price_piasters;
    v_to := v_from + v_version.validity_days - 1;
    select array_agg(ps.subject_id order by ps.subject_id) into v_subjects
    from public.package_subjects ps where ps.package_version_id = v_version.id;
  else
    select * into v_price from public.subject_prices r where r.id = p_subject_price_id and r.center_id = v_center;
    if v_price.id is null then raise exception 'price not found' using errcode = 'PT404'; end if;
    v_kind := v_price.model::text::public.subscription_kind;
    v_list := v_price.amount_piasters;
    v_subjects := array[v_price.subject_id];
    if v_kind = 'monthly' then -- calendar month: this one or the next
      v_from := date_trunc('month', v_from)::date;
      v_to := (v_from + interval '1 month')::date - 1;
      if v_from not in (date_trunc('month', v_today)::date, (date_trunc('month', v_today) + interval '1 month')::date) then
        raise exception 'invalid month' using errcode = 'PT422';
      end if;
    elsif v_kind = 'session_bundle' then
      v_to := v_from + v_price.validity_days - 1;
    else
      v_from := v_today;
      v_to := v_today;
    end if;
  end if;
  if p_discount_piasters > v_list or p_pay_piasters > v_list - p_discount_piasters
     or (p_discount_piasters > 0) <> (coalesce(char_length(btrim(p_discount_reason)), 0) >= 3)
     or char_length(btrim(p_discount_reason)) > 200 then
    raise exception 'invalid amounts' using errcode = 'PT422';
  end if;

  -- A retry returns the first sale.
  select * into s from public.subscriptions x where x.center_id = v_center and x.request_id = p_request_id;
  if s.id is null then
    if v_kind <> 'monthly' and v_from not between v_today and v_today + 60 and not (
         -- Back to a session he attended and has not paid (A68).
         v_kind <> 'per_session' and v_from between v_today - 31 and v_today and exists (
           select 1 from public.subscriptions u
           where u.center_id = v_center and u.student_id = p_student_id and u.kind = 'per_session' and u.cancelled_at is null
             and u.paid_piasters = 0 and u.discount_piasters = 0 and u.list_price_piasters > 0
             and u.subject_id = any (v_subjects) and u.starts_on = v_from)) then
      raise exception 'invalid start date' using errcode = 'PT422';
    end if;
    -- Blocks a concurrent archive; then the terms must still be on sale.
    perform 1 from public.subjects j where j.id = any (v_subjects) and j.deleted_at is null order by j.id for share;
    if exists (select 1 from public.subjects j where j.id = any (v_subjects) and j.deleted_at is not null)
       or not exists (
         select 1 from public.subject_prices r where r.id = p_subject_price_id and r.valid_to is null
         union all
         select 1 from public.package_versions v where v.id = p_package_version_id and v.valid_to is null) then
      raise exception 'price has changed' using errcode = 'PT409';
    end if;
    begin
      insert into public.subscriptions (center_id, student_id, kind, subject_id, subject_price_id, package_version_id,
        list_price_piasters, discount_piasters, discount_reason, starts_on, ends_on, sessions_total, request_id, created_by)
      values (v_center, p_student_id, v_kind, v_price.subject_id, v_price.id, v_version.id,
        v_list, p_discount_piasters, nullif(btrim(p_discount_reason), ''), v_from, v_to,
        case v_kind when 'session_bundle' then v_price.sessions_count when 'per_session' then 1 end,
        p_request_id, (select auth.uid()))
      on conflict (center_id, request_id) do nothing
      returning * into s;
    exception when unique_violation then
      raise exception 'student already has this month' using errcode = 'PT409';
    end;
    if s.id is not null then
      insert into public.enrollments (center_id, student_id, subject_id, created_by)
      select v_center, p_student_id, x, (select auth.uid()) from unnest(v_subjects) x
      on conflict (student_id, subject_id) where ended_at is null do nothing;
      perform private.write_audit(v_center, 'subscription.create', 'subscription', s.id::text,
        jsonb_build_object('student', p_student_id, 'kind', v_kind, 'list_price', v_list, 'discount', p_discount_piasters));
      if v_kind <> 'per_session' then perform private.cover_door_sessions(s, v_subjects); end if;
    else -- lost the race against the same request
      select * into s from public.subscriptions x where x.center_id = v_center and x.request_id = p_request_id;
    end if;
  end if;
  if s.student_id <> p_student_id
     or s.subject_price_id is distinct from p_subject_price_id
     or s.package_version_id is distinct from p_package_version_id then
    raise exception 'request id already used' using errcode = 'PT409';
  end if;

  if p_pay_piasters > 0 then
    return query select * from public.collect_payment(s.id, p_pay_piasters, p_method, p_request_id);
  else
    return query select s.id, null::uuid, null::text, s.price_piasters - s.paid_piasters;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- One payment for everything he owes
-- ---------------------------------------------------------------------------
-- Pays the oldest first. Each subscription gets its own receipt, because each
-- has its own subject and teacher; the app prints them on one paper.
create function public.collect_dues(p_student_id uuid, p_amount_piasters bigint, p_method public.payment_method, p_request_id uuid)
returns table (payment_id uuid, receipt_number text, amount_piasters bigint)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_center uuid := private.single_center_with_permission('payments.collect');
  v_left bigint := p_amount_piasters;
  v_part bigint;
  v_done uuid[];
  u record;
begin
  if p_amount_piasters is null or p_amount_piasters <= 0 or p_method is null or p_request_id is null then
    raise exception 'invalid payment' using errcode = 'PT422';
  end if;
  -- One sale or payment per student at a time, before any receipt is numbered.
  perform private.lock_student(v_center, p_student_id);
  perform private.require_student(v_center, p_student_id);
  perform 1 from public.subscriptions s
  where s.center_id = v_center and s.student_id = p_student_id and s.cancelled_at is null
    and s.paid_piasters < s.list_price_piasters - s.discount_piasters
  order by s.starts_on, s.id for update;
  -- A retry finds what the first call paid. The parts are derived from its id.
  select array_agg(p.id), sum(p.amount_piasters) into v_done, v_part from public.payments p
  where p.center_id = v_center and p.student_id = p_student_id and p.kind = 'payment'
    and p.request_id = md5(p_request_id::text || p.subscription_id::text)::uuid;
  if v_done is not null then
    if v_part <> p_amount_piasters then raise exception 'request id already used' using errcode = 'PT409'; end if;
  else
    v_done := '{}';
    for u in
      select s.id, s.price_piasters - s.paid_piasters as due from public.subscriptions s
      where s.center_id = v_center and s.student_id = p_student_id and s.cancelled_at is null
        and s.paid_piasters < s.list_price_piasters - s.discount_piasters
      order by s.starts_on, s.id
    loop
      exit when v_left = 0;
      v_part := least(v_left, u.due);
      v_done := v_done || (select c.payment_id from public.collect_payment(
        u.id, v_part, p_method, md5(p_request_id::text || u.id::text)::uuid) c);
      v_left := v_left - v_part;
    end loop;
    if v_left > 0 then raise exception 'amount is more than what is due' using errcode = 'PT422'; end if;
  end if;
  return query select p.id, p.receipt_number, p.amount_piasters from public.payments p
    where p.id = any (v_done) order by p.receipt_year, p.receipt_seq;
end $$;

-- ---------------------------------------------------------------------------
-- What the screens read
-- ---------------------------------------------------------------------------
-- The center whose receipts the caller may read, or null.
create function private.money_center() returns uuid
language sql stable security definer set search_path = '' as $$
  select c from (
    select private.centers_with_permission('payments.collect') as c
    union select private.centers_with_permission('payments.void')
    union select private.centers_with_permission('receipts.print')
    union select private.centers_with_permission('accounting.view')) x
  limit 1
$$;
revoke all on function private.money_center() from public;

-- What a subscription is for: the package, or the subject with its grade.
create function private.subscription_title(p_subject_id uuid, p_package_version_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select concat_ws(' · ', sb.name, sb.grade) from public.subjects sb where sb.id = p_subject_id),
    (select k.name from public.package_versions v join public.packages k on k.id = v.package_id where v.id = p_package_version_id))
$$;
revoke all on function private.subscription_title(uuid, uuid) from public;

-- p_student_id null: the student himself, without staff-only details.
-- Unpaid ones always, then live and coming ones, then the last 20.
create function public.student_account(p_student_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  st public.students%rowtype;
  c public.centers%rowtype;
  v_center uuid;
  v_today date;
  v_staff boolean := p_student_id is not null;
begin
  if v_staff then
    select x into v_center from (
      select private.centers_with_permission('payments.collect') as x
      union select private.centers_with_permission('payments.void')
      union select private.centers_with_permission('accounting.view')) y limit 1;
    select * into st from public.students s where s.id = p_student_id and s.center_id = v_center;
  else
    select * into st from public.students s where s.id = (select private.my_student_id());
  end if;
  if st.id is null then raise exception 'student not found' using errcode = 'PT404'; end if;
  select * into c from public.centers where id = st.center_id;
  v_today := private.center_today(st.center_id);
  return (
    with subs as (
      select u.*, u.cancelled_at is null and u.price_piasters > u.paid_piasters as owes,
             case when u.cancelled_at is not null then 'cancelled'
                  when u.sessions_used >= u.sessions_total then 'used_up'
                  when u.ends_on < v_today then 'ended'
                  when u.starts_on > v_today then 'upcoming' else 'live' end as state
      from public.subscriptions u
      where u.center_id = st.center_id and u.student_id = st.id
        -- A paid session at the door is a receipt, not a subscription.
        and (u.kind <> 'per_session' or u.cancelled_at is null and u.price_piasters > u.paid_piasters)
    ), picked as (
      select * from subs order by owes desc, state in ('live', 'upcoming') desc, ends_on desc, created_at desc, id
      limit (select count(*) from subs where owes or state in ('live', 'upcoming')) + 20
    )
    select jsonb_build_object(
      'student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name, 'grade', st.grade,
      'archived', st.deleted_at is not null, 'today', v_today,
      'enrolled', (select coalesce(jsonb_agg(e.subject_id order by e.subject_id), '[]') from public.enrollments e
                   where e.student_id = st.id and e.ended_at is null),
      'due_piasters', (select coalesce(sum(s.price_piasters - s.paid_piasters), 0) from subs s where s.owes),
      'subscriptions', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
          'id', p.id, 'kind', p.kind, 'state', p.state, 'title', private.subscription_title(p.subject_id, p.package_version_id),
          'subject_ids', case when p.subject_id is not null then jsonb_build_array(p.subject_id) else (
             select jsonb_agg(ps.subject_id) from public.package_subjects ps where ps.package_version_id = p.package_version_id) end,
          'package_id', (select v.package_id from public.package_versions v where v.id = p.package_version_id),
          'subjects', (select string_agg(sb.name, '، ' order by sb.name) from public.package_subjects ps
                       join public.subjects sb on sb.id = ps.subject_id where ps.package_version_id = p.package_version_id),
          'starts_on', p.starts_on, 'ends_on', p.ends_on, 'sessions_total', p.sessions_total, 'sessions_used', p.sessions_used,
          'price_piasters', p.price_piasters, 'paid_piasters', p.paid_piasters,
          'discount_piasters', nullif(p.discount_piasters, 0),
          'ending', p.state = 'live' and p.kind <> 'per_session'
                    and (coalesce(p.sessions_total - p.sessions_used <= c.ending_alert_sessions, false)
                         or p.ends_on - v_today <= c.ending_alert_days),
          'reason', case when v_staff then coalesce(p.cancel_reason, p.discount_reason) end))
        order by p.owes desc, p.state in ('live', 'upcoming') desc, p.ends_on desc, p.created_at desc, p.id), '[]') from picked p)));
end $$;

-- Newest first. A student gets his own only. p_number: 2026-15, or just 15.
create function public.receipts(
  p_student_id uuid default null, p_number text default null, p_date date default null,
  p_before_year integer default null, p_before_seq bigint default null, p_limit integer default 50
) returns table (payment_id uuid, receipt_year integer, receipt_seq bigint, receipt_number text, kind public.payment_kind,
                 amount_piasters bigint, method public.payment_method, created_at timestamptz,
                 student_id uuid, student_number bigint, full_name text, title text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_center uuid := private.money_center();
  v_student uuid := p_student_id;
  v_number text := btrim(p_number);
begin
  if v_center is null then
    v_student := (select private.my_student_id());
    select s.center_id into v_center from public.students s where s.id = v_student;
    if v_center is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  end if;
  if v_number !~ '^([0-9]{4}-)?[0-9]{1,12}$' then return; end if;
  return query
    select p.id, p.receipt_year, p.receipt_seq, p.receipt_number, p.kind, p.amount_piasters, p.method, p.created_at,
           st.id, st.student_number, st.full_name, private.subscription_title(u.subject_id, u.package_version_id)
    from public.payments p
    join public.students st on st.id = p.student_id
    join public.subscriptions u on u.id = p.subscription_id
    where p.center_id = v_center and (v_student is null or p.student_id = v_student)
      and (p_date is null or p.business_date = p_date)
      and (v_number is null or p.receipt_seq = split_part(v_number, '-', -1)::bigint
           and (position('-' in v_number) = 0 or p.receipt_year = split_part(v_number, '-', 1)::integer))
      and (p_before_year is null or (p.receipt_year, p.receipt_seq) < (p_before_year, p_before_seq))
    order by p.receipt_year desc, p.receipt_seq desc
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

-- Everything printed on receipts. What was left is as of that receipt.
create function public.receipt_details(p_payment_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_center uuid := private.money_center();
  v_student uuid := (select private.my_student_id());
begin
  if v_center is null and v_student is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  if cardinality(p_payment_ids) not between 1 and 100 then raise exception 'too many receipts' using errcode = 'PT422'; end if;
  return (
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', p.id, 'receipt_number', p.receipt_number, 'kind', p.kind, 'amount_piasters', p.amount_piasters, 'method', p.method,
      'created_at', p.created_at, 'center', c.name, 'student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name,
      'title', private.subscription_title(u.subject_id, u.package_version_id), 'subscription_kind', u.kind,
      'starts_on', u.starts_on, 'ends_on', u.ends_on, 'sessions_total', u.sessions_total, 'price_piasters', u.price_piasters,
      'left_piasters', greatest(u.price_piasters - (
          select sum(x.amount_piasters) from public.payments x
          where x.center_id = p.center_id and x.subscription_id = p.subscription_id
            and (x.receipt_year, x.receipt_seq) <= (p.receipt_year, p.receipt_seq)), 0),
      'collector', case when v_center is not null then a.display_name end,
      'reason', case when v_center is not null then p.reason end,
      'reverses', (select o.receipt_number from public.payments o where o.id = p.reverses_payment_id),
      'returned_piasters', (select -nullif(sum(r.amount_piasters), 0) from public.payments r
                            where r.center_id = p.center_id and r.reverses_payment_id = p.id),
      'voided', nullif(exists (select 1 from public.payments r where r.reverses_payment_id = p.id and r.kind = 'void'), false)))
      order by p.receipt_year, p.receipt_seq), '[]')
    from public.payments p
    join public.subscriptions u on u.id = p.subscription_id
    join public.students st on st.id = p.student_id
    join public.centers c on c.id = p.center_id
    left join public.accounts a on a.user_id = p.collected_by
    where p.id = any (p_payment_ids) and (p.center_id = v_center or p.student_id = v_student));
end $$;

create function private.sales_center() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  select c into v from (select private.centers_with_permission('payments.collect') as c
                        union select private.centers_with_permission('accounting.view')) x limit 1;
  if v is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  return v;
end $$;
revoke all on function private.sales_center() from public;

-- Who owes, the largest first.
create function public.students_owing(
  p_subject_id uuid default null, p_after_due bigint default null, p_after_id uuid default null, p_limit integer default 50
) returns table (student_id uuid, student_number bigint, full_name text, grade text, due_piasters bigint, items integer, since date)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_center uuid := private.sales_center();
begin
  return query
    select st.id, st.student_number, st.full_name, st.grade, o.due, o.items, o.since
    from (
      select u.student_id, sum(u.price_piasters - u.paid_piasters)::bigint as due, count(*)::integer as items, min(u.starts_on) as since
      from public.subscriptions u
      where u.center_id = v_center and u.cancelled_at is null and u.paid_piasters < u.list_price_piasters - u.discount_piasters
        and (p_subject_id is null or u.subject_id = p_subject_id
             or exists (select 1 from public.package_subjects ps
                        where ps.package_version_id = u.package_version_id and ps.subject_id = p_subject_id))
      group by u.student_id) o
    join public.students st on st.id = o.student_id
    where p_after_due is null or (o.due, st.id) < (p_after_due, p_after_id)
    order by o.due desc, st.id desc
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

-- Subscriptions about to end, or ended in the last 45 days, of students still in
-- the subject and with nothing else that covers it for longer. A student who
-- moved from a package to single subjects is asked for only what he lacks.
create function public.renewals(
  p_subject_id uuid default null, p_after_ends date default null, p_after_id uuid default null, p_limit integer default 50
) returns table (subscription_id uuid, student_id uuid, student_number bigint, full_name text, title text,
                 kind public.subscription_kind, ends_on date, sessions_left integer, ended boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_center uuid := private.sales_center();
  v_today date := private.center_today(v_center);
  c public.centers%rowtype;
begin
  select * into c from public.centers where id = v_center;
  return query
    select u.id, st.id, st.student_number, st.full_name, private.subscription_title(u.subject_id, u.package_version_id),
           u.kind, u.ends_on, u.sessions_total - u.sessions_used, u.ends_on < v_today or coalesce(u.sessions_used >= u.sessions_total, false)
    from public.subscriptions u
    join public.students st on st.id = u.student_id and st.deleted_at is null
    where u.center_id = v_center and u.cancelled_at is null and u.kind <> 'per_session'
      and u.ends_on >= v_today - 45 and u.starts_on <= v_today
      and (u.ends_on <= v_today + c.ending_alert_days or u.sessions_total - u.sessions_used <= c.ending_alert_sessions)
      and (p_after_ends is null or (u.ends_on, u.id) > (p_after_ends, p_after_id))
      and exists (
        select 1 from public.enrollments e
        where e.student_id = u.student_id and e.ended_at is null
          and (e.subject_id = u.subject_id
               or exists (select 1 from public.package_subjects ps
                          where ps.package_version_id = u.package_version_id and ps.subject_id = e.subject_id))
          and (p_subject_id is null or e.subject_id = p_subject_id)
          and not exists (
            select 1 from public.subscriptions o
            where o.center_id = v_center and o.student_id = u.student_id and o.id <> u.id and o.cancelled_at is null and o.kind <> 'per_session'
              and (o.subject_id = e.subject_id
                   or exists (select 1 from public.package_subjects ps
                              where ps.package_version_id = o.package_version_id and ps.subject_id = e.subject_id))
              and ((o.ends_on, o.created_at, o.id) > (u.ends_on, u.created_at, u.id)
                   or o.ends_on > v_today + c.ending_alert_days
                      and coalesce(o.sessions_total - o.sessions_used > c.ending_alert_sessions, true))))
    order by u.ends_on, u.id
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

do $$
declare f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('collect_dues', 'student_account', 'receipts', 'receipt_details', 'students_owing', 'renewals')
  loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
