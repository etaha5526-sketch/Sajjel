-- Teacher accounting (step 13): "احسبلي", balances, payouts, month close.
--
-- * The ledger (revenue_allocations) stays the only source. An open period is
--   computed live; a closed month is read from frozen rows.
-- * Months close in order, so a balance is: frozen months + ledger after them.
-- * A teacher gets his own share only, never what the students paid in total or
--   the center's part (owner decision, A74).

-- ---------------------------------------------------------------------------
-- Frozen figures
-- ---------------------------------------------------------------------------
alter table public.teacher_monthly_stats add column unpaid_piasters bigint not null default 0;
alter table public.monthly_closings alter column closed_by drop not null; -- null: closed automatically

create table public.teacher_subject_monthly_stats (
  center_id uuid not null,
  month date not null check (extract(day from month) = 1),
  teacher_user_id uuid not null,
  subject_id uuid not null,
  package_students integer not null default 0,
  subscription_students integer not null default 0,
  per_session_students integer not null default 0,
  present_count integer not null default 0,
  gross_piasters bigint not null default 0,
  teacher_piasters bigint not null default 0,
  center_piasters bigint not null default 0,
  pending_piasters bigint not null default 0,
  unpaid_piasters bigint not null default 0,
  primary key (center_id, month, teacher_user_id, subject_id),
  foreign key (center_id, month, teacher_user_id) references public.teacher_monthly_stats (center_id, month, teacher_user_id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  constraint teacher_subject_monthly_stats_total check (gross_piasters = teacher_piasters + center_piasters + pending_piasters)
);
create index teacher_subject_monthly_stats_subject_idx on public.teacher_subject_monthly_stats (center_id, subject_id);

create or replace function private.guard_closed_stats() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_center uuid := case when tg_op = 'DELETE' then old.center_id else new.center_id end;
  v_month date := case when tg_op = 'DELETE' then old.month else new.month end;
begin
  if exists (select 1 from public.monthly_closings c where c.center_id = v_center and c.month = v_month)
     or (tg_op = 'UPDATE' and (new.center_id, new.month, new.teacher_user_id)
                              is distinct from (old.center_id, old.month, old.teacher_user_id)) then
    raise exception 'the month is closed' using errcode = 'PT409';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
create trigger teacher_subject_monthly_stats_frozen before insert or update or delete on public.teacher_subject_monthly_stats
  for each row execute function private.guard_closed_stats();

alter table public.teacher_subject_monthly_stats enable row level security;
alter table public.teacher_subject_monthly_stats force row level security;
grant select on public.teacher_subject_monthly_stats to authenticated;
revoke truncate on public.teacher_subject_monthly_stats from service_role;
create policy teacher_subject_monthly_stats_select on public.teacher_subject_monthly_stats for select to authenticated using (
  center_id in (select private.centers_with_permission('accounting.view'))
);
-- The row holds the center's part too, so a teacher reads his figures only
-- through calc_report and my_dues.
drop policy teacher_monthly_stats_select on public.teacher_monthly_stats;
create policy teacher_monthly_stats_select on public.teacher_monthly_stats for select to authenticated using (
  center_id in (select private.centers_with_permission('accounting.view'))
);

-- Money is dated when its transaction starts. One hour is far longer than any
-- transaction may run, so nothing dated in the month can still arrive.
create or replace function private.guard_month_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (new.month + interval '1 month')::date > (now() - interval '1 hour')::timestamptz
       at time zone (select c.timezone from public.centers c where c.id = new.center_id) then
    raise exception 'the month has not ended' using errcode = 'PT409';
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- The figures of one teacher, or of all (p_teacher null). One row per subject
-- and one total row (subject_id null), because a student in two subjects is one
-- student. Students belong to the subject's present teacher, attendance to who
-- taught the session, money to whom the ledger gave it.
-- ---------------------------------------------------------------------------
create function private.teacher_figures(p_center uuid, p_teacher uuid, p_from date, p_to date)
returns table (teacher_user_id uuid, subject_id uuid, package_students integer, subscription_students integer,
               per_session_students integer, present_count integer, gross bigint, teacher bigint, center bigint,
               pending bigint, unpaid bigint)
language sql stable security definer set search_path = '' as $$
  with subj as materialized (
    select s.id, s.teacher_user_id from public.subjects s
    where s.center_id = p_center and s.teacher_user_id is not null and (p_teacher is null or s.teacher_user_id = p_teacher)
  ), held as (
    select j.teacher_user_id, j.id as subject_id, s.student_id, s.kind, s.price_piasters - s.paid_piasters as due
    from subj j join public.subscriptions s on s.center_id = p_center and s.subject_id = j.id
      and s.ends_on >= p_from and s.starts_on <= p_to and s.cancelled_at is null
    union all
    select j.teacher_user_id, j.id, s.student_id, s.kind,
           case when s.price_piasters = s.paid_piasters then 0 else (
             select (private.split_piasters(s.price_piasters - s.paid_piasters, array_agg(x.share_bp::bigint order by x.subject_id)))
                    [array_position(array_agg(x.subject_id order by x.subject_id), j.id)]
             from public.package_subjects x where x.package_version_id = s.package_version_id) end
    from subj j join public.package_subjects ps on ps.center_id = p_center and ps.subject_id = j.id
    join public.subscriptions s on s.center_id = p_center and s.package_version_id = ps.package_version_id
      and s.ends_on >= p_from and s.starts_on <= p_to and s.cancelled_at is null
  ), students as (
    select h.teacher_user_id, h.subject_id, grouping(h.subject_id) = 1 as total,
           (count(distinct h.student_id) filter (where h.kind = 'package'))::integer as pk,
           (count(distinct h.student_id) filter (where h.kind in ('session_bundle', 'monthly')))::integer as sb,
           (count(distinct h.student_id) filter (where h.kind = 'per_session'))::integer as ps,
           sum(h.due)::bigint as due
    from held h group by grouping sets ((h.teacher_user_id, h.subject_id), (h.teacher_user_id))
  ), parts as (
    select s.teacher_user_id, s.subject_id, s.pk, s.sb, s.ps, 0 as seen,
           0::bigint as g, 0::bigint as t, 0::bigint as c, 0::bigint as w, s.due
    from students s where not s.total
    union all
    select cs.teacher_user_id, cs.subject_id, 0, 0, 0, count(*)::integer, 0, 0, 0, 0, 0
    from public.class_sessions cs
    join public.attendance a on a.center_id = p_center and a.session_id = cs.id and a.business_date = cs.business_date
      and a.subject_id = cs.subject_id and a.status = 'present' and a.business_date between p_from and p_to
    where cs.center_id = p_center and cs.business_date between p_from and p_to
      and cs.teacher_user_id is not null and (p_teacher is null or cs.teacher_user_id = p_teacher)
    group by 1, 2
    union all
    select r.teacher_user_id, r.subject_id, 0, 0, 0, 0, sum(r.gross_piasters)::bigint, sum(r.teacher_piasters)::bigint,
           sum(r.center_piasters)::bigint, sum(r.pending_piasters)::bigint, 0
    from public.revenue_allocations r
    where r.center_id = p_center and r.business_date between p_from and p_to
      and r.teacher_user_id is not null and (p_teacher is null or r.teacher_user_id = p_teacher)
    group by 1, 2
  ), per_subject as (
    select p.teacher_user_id, p.subject_id, sum(p.pk)::integer as pk, sum(p.sb)::integer as sb, sum(p.ps)::integer as ps,
           sum(p.seen)::integer as seen, sum(p.g)::bigint as g, sum(p.t)::bigint as t, sum(p.c)::bigint as c,
           sum(p.w)::bigint as w, sum(p.due)::bigint as due
    from parts p group by 1, 2
  )
  select * from per_subject
  union all
  select x.teacher_user_id, null, coalesce(max(s.pk), 0), coalesce(max(s.sb), 0), coalesce(max(s.ps), 0),
         sum(x.seen)::integer, sum(x.g)::bigint, sum(x.t)::bigint, sum(x.c)::bigint, sum(x.w)::bigint, sum(x.due)::bigint
  from per_subject x left join students s on s.total and s.teacher_user_id = x.teacher_user_id
  group by x.teacher_user_id
$$;
revoke all on function private.teacher_figures(uuid, uuid, date, date) from public;

-- ---------------------------------------------------------------------------
-- What each teacher is owed right now: earned minus taken, since the beginning
-- ---------------------------------------------------------------------------
create function private.open_from(p_center uuid) returns date
language sql stable security definer set search_path = '' as $$
  select coalesce((max(c.month) + interval '1 month')::date, '-infinity') from public.monthly_closings c where c.center_id = p_center
$$;
revoke all on function private.open_from(uuid) from public;

create function private.teacher_balances(p_center uuid, p_teacher uuid default null)
returns table (teacher_user_id uuid, balance bigint, pending bigint)
language sql stable security definer set search_path = '' as $$
  with o as materialized (select private.open_from(p_center) as d), parts as (
    select s.teacher_user_id, s.teacher_piasters - s.paid_out_piasters as amount, s.pending_piasters as w
    from public.teacher_monthly_stats s
    where s.center_id = p_center and (p_teacher is null or s.teacher_user_id = p_teacher) and s.month < (select d from o)
    union all
    select r.teacher_user_id, r.teacher_piasters, r.pending_piasters from public.revenue_allocations r
    where r.center_id = p_center and r.teacher_user_id is not null and (p_teacher is null or r.teacher_user_id = p_teacher)
      and r.business_date >= (select d from o)
    union all
    select t.teacher_user_id, t.amount_piasters, 0 from public.cashbox_transactions t
    where t.center_id = p_center and t.teacher_user_id is not null and (p_teacher is null or t.teacher_user_id = p_teacher)
      and t.business_date >= (select d from o)
  )
  select p.teacher_user_id, sum(p.amount)::bigint, sum(p.w)::bigint from parts p group by 1
$$;
revoke all on function private.teacher_balances(uuid, uuid) from public;

create function private.paid_out(p_center uuid, p_teacher uuid, p_from date, p_to date) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(-sum(t.amount_piasters), 0)::bigint from public.cashbox_transactions t
  where t.center_id = p_center and t.teacher_user_id = p_teacher and t.business_date between p_from and p_to
$$;
revoke all on function private.paid_out(uuid, uuid, date, date) from public;

-- True: staff who see the accounting. False: the teacher himself, also after he
-- left the center. Anybody else is refused.
create function private.check_accounting(p_center uuid, p_teacher uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from private.centers_with_permission('accounting.view') c where c = p_center) then
    if not exists (select 1 from public.center_members m
                   where m.center_id = p_center and m.user_id = p_teacher and m.role = 'teacher') then
      raise exception 'teacher not found' using errcode = 'PT404';
    end if;
    return true;
  end if;
  -- is not true: my_teacher_id() is null for staff, and "not null" would let them in.
  if (p_teacher = (select private.my_teacher_id()) and exists (
        select 1 from public.center_members m join public.centers c on c.id = m.center_id and c.status = 'active'
        where m.center_id = p_center and m.user_id = p_teacher and m.role = 'teacher')) is not true then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  return false;
end $$;
revoke all on function private.check_accounting(uuid, uuid) from public;

-- ---------------------------------------------------------------------------
-- "احسبلي"
-- ---------------------------------------------------------------------------
create or replace function public.calc_report(p_center_id uuid, p_teacher_user_id uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_staff boolean := private.check_accounting(p_center_id, p_teacher_user_id);
  v_hidden text[] := case when v_staff then '{}' else '{collected,center,unpaid,pending}'::text[] end;
  v_closed boolean;
  v_total jsonb;
  v_subjects jsonb;
  v_paid bigint;
  b record;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to > p_from + 366 then
    raise exception 'invalid period' using errcode = 'PT422';
  end if;
  v_closed := extract(day from p_from) = 1 and p_to = (p_from + interval '1 month')::date - 1
    and exists (select 1 from public.monthly_closings c where c.center_id = p_center_id and c.month = p_from);
  with f as (
    select s.subject_id, s.package_students, s.subscription_students, s.per_session_students, s.present_count,
           s.gross_piasters as gross, s.teacher_piasters as teacher, s.center_piasters as center, s.pending_piasters as pending,
           s.unpaid_piasters as unpaid
    from public.teacher_subject_monthly_stats s
    where v_closed and s.center_id = p_center_id and s.month = p_from and s.teacher_user_id = p_teacher_user_id
    union all
    select null, s.package_students, s.subscription_students, s.per_session_students, s.present_count,
           s.gross_piasters, s.teacher_piasters, s.center_piasters, s.pending_piasters, s.unpaid_piasters
    from public.teacher_monthly_stats s
    where v_closed and s.center_id = p_center_id and s.month = p_from and s.teacher_user_id = p_teacher_user_id
    union all
    select x.subject_id, x.package_students, x.subscription_students, x.per_session_students, x.present_count,
           x.gross, x.teacher, x.center, x.pending, x.unpaid
    from private.teacher_figures(p_center_id, case when not v_closed then p_teacher_user_id end, p_from, p_to) x
    where not v_closed
  ), j as (
    select f.subject_id, f.gross, jsonb_build_object(
      'package_students', f.package_students, 'subscription_students', f.subscription_students,
      'per_session_students', f.per_session_students, 'present', f.present_count, 'collected', f.gross,
      'teacher', f.teacher, 'center', f.center, 'pending', f.pending, 'unpaid', f.unpaid) - v_hidden as fields
    from f
  )
  select (select j.fields from j where j.subject_id is null),
         (select jsonb_agg(j.fields || jsonb_build_object('id', j.subject_id, 'title', concat_ws(' · ', sb.name, sb.grade))
                           order by sb.name, sb.grade, sb.id)
          from j join public.subjects sb on sb.id = j.subject_id)
    into v_total, v_subjects;
  if v_closed then
    select coalesce(max(s.paid_out_piasters), 0) into v_paid from public.teacher_monthly_stats s
    where s.center_id = p_center_id and s.month = p_from and s.teacher_user_id = p_teacher_user_id;
  else
    v_paid := private.paid_out(p_center_id, p_teacher_user_id, p_from, p_to);
  end if;
  select * into b from private.teacher_balances(p_center_id, p_teacher_user_id);
  return jsonb_build_object(
    'center', (select c.name from public.centers c where c.id = p_center_id),
    'teacher_name', (select a.display_name from public.accounts a where a.user_id = p_teacher_user_id),
    'from', p_from, 'to', p_to, 'closed', v_closed,
    'total', coalesce(v_total, jsonb_build_object('package_students', 0, 'subscription_students', 0, 'per_session_students', 0,
      'present', 0, 'collected', 0, 'teacher', 0, 'center', 0, 'pending', 0, 'unpaid', 0) - v_hidden),
    'subjects', coalesce(v_subjects, '[]'),
    'paid_out', v_paid, 'balance', coalesce(b.balance, 0),
    -- For the teacher: some money waits for his share to be agreed, not how much.
    'waiting', coalesce(b.pending, 0) > 0);
end $$;

-- The owner's start page: the month of the whole center and of each teacher.
create function public.accounting_month(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('accounting.view');
  v_today date := private.center_today(v_center);
  v_month date := date_trunc('month', coalesce(p_month, v_today))::date;
  v_end date := (v_month + interval '1 month')::date - 1;
  v_open date := private.open_from(v_center);
  v_first date;
begin
  if v_month > v_today or v_month < v_today - 3700 then raise exception 'invalid month' using errcode = 'PT422'; end if;
  if v_open = '-infinity' then
    select date_trunc('month', private.first_day(v_center))::date into v_first;
  else
    v_first := v_open;
  end if;
  return (
    with led as (
      select r.teacher_user_id, sum(r.gross_piasters)::bigint as g, sum(r.teacher_piasters)::bigint as t,
             sum(r.center_piasters)::bigint as c, sum(r.pending_piasters)::bigint as w
      from public.revenue_allocations r where r.center_id = v_center and r.business_date between v_month and v_end group by 1
    ), paid as (
      select t.teacher_user_id, -sum(t.amount_piasters)::bigint as p from public.cashbox_transactions t
      where t.center_id = v_center and t.teacher_user_id is not null and t.business_date between v_month and v_end group by 1
    ), bal as (select * from private.teacher_balances(v_center))
    select jsonb_build_object(
      'month', v_month, 'closed', v_month < v_open,
      -- The oldest finished month still open, for the reminder.
      'to_close', case when v_first < date_trunc('month', v_today)::date then v_first end,
      'collected', coalesce((select sum(l.g) from led l), 0), 'teachers_share', coalesce((select sum(l.t) from led l), 0),
      'center_share', coalesce((select sum(l.c) from led l), 0), 'pending', coalesce((select sum(l.w) from led l), 0),
      'paid_out', coalesce((select sum(p.p) from paid p), 0),
      'owed', coalesce((select sum(greatest(b.balance, 0)) from bal b), 0),
      'teachers', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', m.user_id, 'name', a.display_name, 'left', m.deleted_at is not null, 'dues', coalesce(l.t, 0),
          'paid', coalesce(p.p, 0), 'balance', coalesce(b.balance, 0), 'pending', coalesce(b.pending, 0))
          order by m.deleted_at is not null, a.display_name, m.user_id), '[]')
        from public.center_members m
        join public.accounts a on a.user_id = m.user_id
        left join led l on l.teacher_user_id = m.user_id
        left join paid p on p.teacher_user_id = m.user_id
        left join bal b on b.teacher_user_id = m.user_id
        where m.center_id = v_center and m.role = 'teacher'
          and (m.deleted_at is null or coalesce(b.balance, 0) <> 0 or coalesce(b.pending, 0) <> 0 or l.g is not null))));
end $$;

-- The teacher's own dues in all his centers.
create function public.my_dues(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := private.my_teacher_id();
  v_month date := date_trunc('month', coalesce(p_month, (now() at time zone 'Africa/Cairo')::date))::date;
  v_end date := (v_month + interval '1 month')::date - 1;
begin
  if v_me is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  return (
    with x as (
      select c.id, c.name, m.deleted_at is not null as gone, coalesce(b.balance, 0) as balance, coalesce(b.pending, 0) > 0 as waiting,
             private.paid_out(c.id, v_me, v_month, v_end) as paid,
             (select coalesce(sum(r.teacher_piasters), 0)::bigint from public.revenue_allocations r
              where r.center_id = c.id and r.teacher_user_id = v_me and r.business_date between v_month and v_end) as dues
      from public.center_members m
      join public.centers c on c.id = m.center_id and c.status = 'active'
      left join lateral private.teacher_balances(c.id, v_me) b on true
      where m.user_id = v_me and m.role = 'teacher'
    )
    select jsonb_build_object('month', v_month,
      'dues', coalesce(sum(x.dues), 0), 'paid', coalesce(sum(x.paid), 0), 'balance', coalesce(sum(x.balance), 0),
      'centers', coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'left', x.gone, 'dues', x.dues,
        'paid', x.paid, 'balance', x.balance, 'waiting', x.waiting) order by x.gone, x.name, x.id), '[]'))
    from x where not x.gone or x.balance <> 0 or x.waiting or x.dues <> 0);
end $$;

-- ---------------------------------------------------------------------------
-- Payouts: an expense of the cashbox linked to the teacher
-- ---------------------------------------------------------------------------
alter table public.cashbox_transactions add column request_id uuid; -- idempotency key of a manual entry
create unique index cashbox_transactions_request_idx on public.cashbox_transactions (center_id, request_id)
  where request_id is not null;

-- Today, or the next open day when today's cashbox is closed (A29).
create function private.cash_date(p_center uuid) returns date
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock_shared(private.cashbox_lock_key(p_center));
  return (select greatest(private.center_today(p_center), max(d.business_date) + 1)
          from public.cashbox_days d where d.center_id = p_center);
end $$;
revoke all on function private.cash_date(uuid) from public;

-- One payout per teacher at a time, so two cannot spend the same balance.
create function private.lock_teacher(p_center uuid, p_teacher uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform 1 from public.center_members m
  where m.center_id = p_center and m.user_id = p_teacher and m.role = 'teacher' for no key update;
  if not found then raise exception 'teacher not found' using errcode = 'PT404'; end if;
end $$;
revoke all on function private.lock_teacher(uuid, uuid) from public;

-- Owner, or staff who hold both the accounting and the cashbox. Never more than
-- what the teacher is owed (owner decisions, A75, A76).
create function public.pay_teacher(
  p_teacher_user_id uuid, p_amount_piasters bigint, p_method public.payment_method, p_request_id uuid, p_note text default null
) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('cashbox.manage');
  v_balance bigint;
  t public.cashbox_transactions%rowtype;
begin
  if v_center not in (select private.centers_with_permission('accounting.view')) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if p_amount_piasters is null or p_amount_piasters <= 0 or p_method is null or p_request_id is null
     or char_length(btrim(p_note)) > 200 then
    raise exception 'invalid payout' using errcode = 'PT422';
  end if;
  perform private.lock_teacher(v_center, p_teacher_user_id);
  select * into t from public.cashbox_transactions x where x.center_id = v_center and x.request_id = p_request_id;
  if t.id is null then
    select b.balance into v_balance from private.teacher_balances(v_center, p_teacher_user_id) b;
    if p_amount_piasters > coalesce(v_balance, 0) then
      raise exception 'amount is more than what he is owed' using errcode = 'PT409';
    end if;
    insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, teacher_user_id, note, request_id, created_by)
    values (v_center, private.cash_date(v_center), 'teacher_payout', p_method, -p_amount_piasters, p_teacher_user_id,
            nullif(btrim(p_note), ''), p_request_id, (select auth.uid()))
    returning * into t;
    perform private.write_audit(v_center, 'teacher.payout', 'teacher', p_teacher_user_id::text,
      jsonb_build_object('payout', t.id, 'amount', p_amount_piasters, 'method', p_method));
  elsif t.kind <> 'teacher_payout' or t.teacher_user_id <> p_teacher_user_id or t.amount_piasters <> -p_amount_piasters then
    raise exception 'request id already used' using errcode = 'PT409';
  end if;
  return jsonb_build_object('id', t.id,
    'balance', (select b.balance from private.teacher_balances(v_center, p_teacher_user_id) b));
end $$;

-- Recorded by mistake: a second entry gives the amount back. The owner only.
create function public.undo_teacher_payout(p_payout_id bigint, p_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_owned_center();
  t public.cashbox_transactions%rowtype;
begin
  if coalesce(char_length(btrim(p_reason)), 0) not between 3 and 200 then
    raise exception 'a reason is needed' using errcode = 'PT422';
  end if;
  select * into t from public.cashbox_transactions x
  where x.id = p_payout_id and x.center_id = v_center and x.kind = 'teacher_payout' and x.reverses_id is null;
  if t.id is null then raise exception 'payout not found' using errcode = 'PT404'; end if;
  perform private.lock_teacher(v_center, t.teacher_user_id);
  if exists (select 1 from public.cashbox_transactions x where x.center_id = v_center and x.reverses_id = t.id) then
    raise exception 'already undone' using errcode = 'PT409';
  end if;
  insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, teacher_user_id, note, reverses_id, created_by)
  values (v_center, private.cash_date(v_center), 'teacher_payout', t.method, -t.amount_piasters, t.teacher_user_id,
          btrim(p_reason), t.id, (select auth.uid()));
  perform private.write_audit(v_center, 'teacher.payout_undo', 'teacher', t.teacher_user_id::text,
    jsonb_build_object('payout', t.id, 'amount', -t.amount_piasters));
end $$;

-- Newest first. The teacher sees his own, without the name of the staff member.
create function public.teacher_payouts(p_center_id uuid, p_teacher_user_id uuid, p_before_id bigint default null, p_limit integer default 30)
returns table (id bigint, paid_on date, amount_piasters bigint, method public.payment_method, note text, paid_by text, undone_reason text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_staff boolean := private.check_accounting(p_center_id, p_teacher_user_id);
begin
  return query
    select t.id, t.business_date, -t.amount_piasters, t.method, t.note, case when v_staff then a.display_name end, u.note
    from public.cashbox_transactions t
    left join public.accounts a on a.user_id = t.created_by
    left join public.cashbox_transactions u on u.center_id = t.center_id and u.reverses_id = t.id
    where t.center_id = p_center_id and t.teacher_user_id = p_teacher_user_id and t.reverses_id is null
      and (p_before_id is null or t.id < p_before_id)
    order by t.id desc
    limit least(greatest(coalesce(p_limit, 30), 1), 100);
end $$;

-- ---------------------------------------------------------------------------
-- Month close
-- ---------------------------------------------------------------------------
-- The first day a center can have money on.
create function private.first_day(p_center uuid) returns date
language sql stable security definer set search_path = '' as $$
  select least((c.created_at at time zone c.timezone)::date,
               (select min(r.business_date) from public.revenue_allocations r where r.center_id = p_center))
  from public.centers c where c.id = p_center
$$;
revoke all on function private.first_day(uuid) from public;

-- Closes every open month up to p_through, oldest first. Returns how many.
create function private.close_months(p_center uuid, p_through date) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_month date;
  v_end date;
  v_count integer := 0;
begin
  perform pg_advisory_xact_lock(hashtextextended('close:' || p_center::text, 0));
  v_month := private.open_from(p_center);
  if v_month = '-infinity' then v_month := date_trunc('month', private.first_day(p_center))::date; end if;
  while v_month <= p_through loop
    v_end := (v_month + interval '1 month')::date - 1;
    with f as materialized (select * from private.teacher_figures(p_center, null, v_month, v_end)), t as (
      insert into public.teacher_monthly_stats (center_id, month, teacher_user_id, package_students, subscription_students,
        per_session_students, present_count, gross_piasters, teacher_piasters, center_piasters, pending_piasters,
        unpaid_piasters, paid_out_piasters)
      select p_center, v_month, m.user_id, coalesce(f.package_students, 0), coalesce(f.subscription_students, 0),
             coalesce(f.per_session_students, 0), coalesce(f.present_count, 0), coalesce(f.gross, 0), coalesce(f.teacher, 0),
             coalesce(f.center, 0), coalesce(f.pending, 0), coalesce(f.unpaid, 0), private.paid_out(p_center, m.user_id, v_month, v_end)
      from public.center_members m
      left join f on f.teacher_user_id = m.user_id and f.subject_id is null
      where m.center_id = p_center and m.role = 'teacher'
      returning teacher_user_id
    )
    insert into public.teacher_subject_monthly_stats (center_id, month, teacher_user_id, subject_id, package_students,
      subscription_students, per_session_students, present_count, gross_piasters, teacher_piasters, center_piasters,
      pending_piasters, unpaid_piasters)
    select p_center, v_month, f.teacher_user_id, f.subject_id, f.package_students, f.subscription_students,
           f.per_session_students, f.present_count, f.gross, f.teacher, f.center, f.pending, f.unpaid
    from f join t on t.teacher_user_id = f.teacher_user_id where f.subject_id is not null;
    insert into public.monthly_closings (center_id, month, closed_by) values (p_center, v_month, (select auth.uid()));
    perform private.write_audit(p_center, 'month.close', 'month', to_char(v_month, 'YYYY-MM'),
      jsonb_build_object('automatic', (select auth.uid()) is null));
    v_count := v_count + 1;
    v_month := v_end + 1;
  end loop;
  return v_count;
end $$;
revoke all on function private.close_months(uuid, date) from public;

-- The owner may close before the 5th, once he has checked the figures.
create function public.close_month(p_month date) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  if p_month is null or extract(day from p_month) <> 1 then
    raise exception 'invalid month' using errcode = 'PT422';
  end if;
  if p_month >= date_trunc('month', private.center_today(v_center))::date then
    raise exception 'the month has not ended' using errcode = 'PT409';
  end if;
  return private.close_months(v_center, p_month);
end $$;

-- What the nightly jobs could not do or found wrong; empty when all is well.
create table private.job_problems (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  job text not null,
  center_id uuid not null references public.centers (id),
  detail text not null
);
create index job_problems_center_idx on private.job_problems (center_id);
alter table private.job_problems enable row level security;
alter table private.job_problems force row level security;

-- From the 5th on, last month closes by itself (owner decision, A77).
create function private.close_due_months(p_center uuid) returns integer
language plpgsql volatile security definer set search_path = '' as $$
begin
  return private.close_months(p_center, (date_trunc('month', private.center_today(p_center) - 4) - interval '1 month')::date);
exception when others then
  insert into private.job_problems (job, center_id, detail) values ('close-months', p_center, sqlstate || ' ' || sqlerrm);
  return 0;
end $$;
revoke all on function private.close_due_months(uuid) from public;

-- One transaction per center, so a slow or failing one does not hold the others.
create procedure private.close_all_due_months() language plpgsql as $$
declare v_center uuid;
begin
  for v_center in select c.id from public.centers c order by c.id loop
    perform private.close_due_months(v_center);
    commit;
  end loop;
end $$;
revoke all on procedure private.close_all_due_months() from public;
select cron.schedule('close-months', '23 1 * * *', 'call private.close_all_due_months()');

-- ---------------------------------------------------------------------------
-- Proof that the frozen rows and the three ledgers agree
-- ---------------------------------------------------------------------------
-- Closed months from p_since on, and payments from p_since on. '-infinity'
-- checks everything. No rows: all is well.
create function private.reconcile(p_center uuid, p_since date) returns table (detail text)
language sql stable security definer set search_path = '' as $$
  with closed as (
    select c.month, (c.month + interval '1 month')::date as next from public.monthly_closings c
    where c.center_id = p_center and c.month >= p_since
  ), ledger as (
    select c.month, r.teacher_user_id, r.subject_id, sum(r.gross_piasters) as g, sum(r.teacher_piasters) as t, sum(r.center_piasters) as c, sum(r.pending_piasters) as w
    from closed c join public.revenue_allocations r on r.center_id = p_center and r.business_date >= c.month and r.business_date < c.next
    where r.teacher_user_id is not null group by 1, 2, 3
  ), frozen as (
    select s.month, s.teacher_user_id, s.subject_id, s.gross_piasters as g, s.teacher_piasters as t, s.center_piasters as c, s.pending_piasters as w
    from public.teacher_subject_monthly_stats s where s.center_id = p_center and s.month in (select month from closed)
  )
  select format('month %s teacher %s subject %s: frozen figures differ from the ledger', month, teacher_user_id, subject_id)
  from ledger l full join frozen f using (month, teacher_user_id, subject_id)
  where (coalesce(l.g, 0), coalesce(l.t, 0), coalesce(l.c, 0), coalesce(l.w, 0)) <> (coalesce(f.g, 0), coalesce(f.t, 0), coalesce(f.c, 0), coalesce(f.w, 0))
  union all
  select format('month %s teacher %s: total differs from its subjects', s.month, s.teacher_user_id)
  from public.teacher_monthly_stats s
  left join lateral (select sum(f.g) as g, sum(f.t) as t, sum(f.c) as c, sum(f.w) as w from frozen f
                     where f.month = s.month and f.teacher_user_id = s.teacher_user_id) x on true
  where s.center_id = p_center and s.month in (select month from closed)
    and (s.gross_piasters, s.teacher_piasters, s.center_piasters, s.pending_piasters)
        <> (coalesce(x.g, 0), coalesce(x.t, 0), coalesce(x.c, 0), coalesce(x.w, 0))
  union all
  select format('month %s teacher %s: payouts differ from the cashbox', s.month, s.teacher_user_id)
  from public.teacher_monthly_stats s join closed c on c.month = s.month
  where s.center_id = p_center and s.paid_out_piasters <> private.paid_out(p_center, s.teacher_user_id, c.month, c.next - 1)
  union all
  select format('payment %s: allocations or cashbox differ', p.id) from public.payments p
  where p.center_id = p_center and p.business_date >= p_since
    and (p.amount_piasters <> (select coalesce(sum(a.gross_piasters), 0) from public.revenue_allocations a where a.center_id = p_center and a.payment_id = p.id)
      or p.amount_piasters <> (select coalesce(sum(t.amount_piasters), 0) from public.cashbox_transactions t where t.center_id = p_center and t.payment_id = p.id))
  union all
  select format('subscription %s: paid amount differs from its payments', s.id) from public.subscriptions s
  where s.center_id = p_center and s.id in (select p.subscription_id from public.payments p where p.center_id = p_center and p.business_date >= p_since)
    and s.paid_piasters <> (select sum(p.amount_piasters) from public.payments p where p.center_id = p_center and p.subscription_id = s.id)
$$;
revoke all on function private.reconcile(uuid, date) from public;

create procedure private.reconcile_all() language plpgsql as $$
declare v_center uuid;
begin
  for v_center in select c.id from public.centers c order by c.id loop
    insert into private.job_problems (job, center_id, detail)
    select 'reconcile', v_center, r.detail
    from private.reconcile(v_center, (date_trunc('month', now()) - interval '1 month')::date) r limit 100;
    commit;
  end loop;
end $$;
revoke all on procedure private.reconcile_all() from public;
select cron.schedule('reconcile-money', '53 1 * * *', 'call private.reconcile_all()');

do $$
declare f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('accounting_month', 'my_dues', 'pay_teacher', 'undo_teacher_payout', 'teacher_payouts', 'close_month')
  loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
