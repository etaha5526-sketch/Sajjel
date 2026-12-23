-- Platform billing (step 18): what a center used, month close, immutable
-- invoices, payments and their receipts, for the admin and for the owner.
-- ADR-0037, A104-A112. The bill is counted in Cairo time for every center.

alter table public.platform_invoices add column discount_bp integer not null default 0 check (discount_bp between 0 and 10000);
alter table public.platform_invoice_payments
  add column receipt_seq bigint generated always as identity unique,
  add column reverses_id uuid unique references public.platform_invoice_payments (id),
  add constraint platform_invoice_payments_reversal check ((kind = 'reversal') = (reverses_id is not null));
create index platform_invoice_payments_day_idx on public.platform_invoice_payments (recorded_at);
create index center_plans_first_idx on public.center_plans (center_id, created_at);

-- ---------------------------------------------------------------------------
-- When a center was locked: a month locked from first to last day is not billed
-- ---------------------------------------------------------------------------
create table private.center_suspensions (
  center_id uuid not null references public.centers (id),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  primary key (center_id, started_at)
);
alter table private.center_suspensions enable row level security;
alter table private.center_suspensions force row level security;
revoke all on private.center_suspensions from public, anon, authenticated, service_role;
insert into private.center_suspensions (center_id) select id from public.centers where status = 'suspended';

create function private.log_suspension() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'suspended' then
    insert into private.center_suspensions (center_id, started_at) values (new.id, clock_timestamp());
  else
    update private.center_suspensions set ended_at = clock_timestamp() where center_id = new.id and ended_at is null;
  end if;
  return null;
end $$;
create trigger centers_suspension after update of status on public.centers
  for each row when (old.status is distinct from new.status) execute function private.log_suspension();

-- ---------------------------------------------------------------------------
-- Usage
-- ---------------------------------------------------------------------------
create function private.month_start(p_month date) returns timestamptz
language sql stable set search_path = '' as $$ select p_month::timestamp at time zone 'Africa/Cairo' $$;
create function private.billing_today() returns date
language sql stable set search_path = '' as $$ select (now() at time zone 'Africa/Cairo')::date $$;

-- Every (student, subject) pair of a month once (CLAUDE.md §14.2): a package,
-- monthly or bundle subscription that overlaps it, or a session attended in it.
-- A cancelled subscription counts up to the day it was cancelled, unless that
-- was within a day of selling it: then it was a mistake.
create function private.center_usage(p_center uuid, p_month date) returns table (student_id uuid, subject_id uuid)
language sql stable security definer set search_path = '' as $$
  with live as (
    select s.student_id, s.subject_id, s.package_version_id from public.subscriptions s
    where s.center_id = p_center and s.kind <> 'per_session'
      and s.ends_on >= p_month and s.starts_on < (p_month + interval '1 month')::date
      and (s.cancelled_at is null or s.cancelled_at >= private.month_start(p_month) and s.cancelled_at > s.created_at + interval '1 day')
  ), pairs as (
    select l.student_id, l.subject_id from live l where l.subject_id is not null
    union
    select l.student_id, ps.subject_id from live l
    join public.package_subjects ps on ps.center_id = p_center and ps.package_version_id = l.package_version_id
    union
    select a.student_id, a.subject_id from public.attendance a
    where a.center_id = p_center and a.status = 'present' and a.business_date >= p_month and a.business_date < (p_month + interval '1 month')::date
  )
  select p.student_id, p.subject_id from pairs p
  where not exists (
    select 1 from private.center_suspensions x where x.center_id = p_center and x.started_at <= private.month_start(p_month)
      and coalesce(x.ended_at, 'infinity') >= private.month_start((p_month + interval '1 month')::date))
$$;

-- The bill for p_count pairs with the terms of that month. No row: no plan yet.
create function private.bill(p_center uuid, p_month date, p_count integer)
returns table (plan_id uuid, version_id uuid, discount_bp integer, subscriptions bigint, whatsapp_count integer, whatsapp bigint,
               ai_count integer, ai bigint, discount bigint, total bigint)
language sql stable security definer set search_path = '' as $$
  select t.plan_id, t.version_id, t.discount_bp, a.amount, w.n, w.cost, c.n, c.cost, d.off, a.amount + w.cost + c.cost - d.off
  from (select cp.plan_id, cp.discount_bp, private.billing_plan_version(cp.plan_id, p_month) as version_id
        from private.billing_center_plan(p_center, p_month) cp) t
  cross join lateral (select private.tiered_amount(t.version_id, p_count) as amount) a
  -- The discount is on subscriptions; messages and calls are paid for one by one.
  cross join lateral (select (a.amount * t.discount_bp + 5000) / 10000 as off) d
  cross join lateral (
    select count(*)::integer as n, coalesce(sum(o.cost_piasters), 0)::bigint as cost from public.notification_outbox o
    where o.center_id = p_center and o.sent_at >= private.month_start(p_month) and o.sent_at < private.month_start((p_month + interval '1 month')::date)) w
  cross join lateral (
    select count(*)::integer as n, coalesce(sum(j.cost_piasters), 0)::bigint as cost from public.ai_call_jobs j
    where j.center_id = p_center and j.cost_piasters is not null
      and j.finished_at >= private.month_start(p_month) and j.finished_at < private.month_start((p_month + interval '1 month')::date)) c
$$;

-- Billing starts with the month in which the center got its first plan.
create function private.first_billed_month(p_center uuid) returns date
language sql stable security definer set search_path = '' as $$
  select date_trunc('month', min(cp.created_at) at time zone 'Africa/Cairo')::date from public.center_plans cp where cp.center_id = p_center
$$;

-- ---------------------------------------------------------------------------
-- Month close
-- ---------------------------------------------------------------------------
create function private.guard_billed_month() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from (select distinct n.center_id, n.month from added n) x
             join public.platform_invoices i on i.center_id = x.center_id and i.month = x.month) then
    raise exception 'this month is already billed' using errcode = 'PT409';
  end if;
  return null;
end $$;
create trigger billing_usage_closed after insert on public.billing_usage
  referencing new table as added for each statement execute function private.guard_billed_month();

-- One invoice, or the one that is already there. Nothing before it may be open.
create function private.issue_invoice(p_center uuid, p_month date) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_count integer; b record; v_first date := private.first_billed_month(p_center); v_last date;
begin
  -- One at a time: the numbers have no gaps.
  perform pg_advisory_xact_lock(hashtextextended('platform-invoices', 0));
  select i.id into v_id from public.platform_invoices i where i.center_id = p_center and i.month = p_month;
  if v_id is not null then return v_id; end if;
  select max(i.month) into v_last from public.platform_invoices i where i.center_id = p_center;
  if v_first is null or p_month is distinct from coalesce((v_last + interval '1 month')::date, v_first)
     or p_month >= date_trunc('month', private.billing_today())::date then
    raise exception 'this month cannot be billed now' using errcode = 'PT409';
  end if;
  insert into public.billing_usage (center_id, month, student_id, subject_id)
  select p_center, p_month, u.student_id, u.subject_id from private.center_usage(p_center, p_month) u;
  get diagnostics v_count = row_count;
  select * into strict b from private.bill(p_center, p_month, v_count);
  insert into public.platform_invoices (center_id, month, invoice_seq, plan_version_id, subscriptions_count, subscriptions_piasters,
    whatsapp_count, whatsapp_piasters, ai_call_count, ai_call_piasters, discount_bp, discount_piasters, total_piasters, due_on)
  values (p_center, p_month, coalesce((select max(i.invoice_seq) from public.platform_invoices i), 0) + 1, b.version_id, v_count, b.subscriptions,
    b.whatsapp_count, b.whatsapp, b.ai_count, b.ai, b.discount_bp, b.discount, b.total, private.billing_today() + 10)
  returning id into v_id;
  perform private.write_audit(p_center, 'invoice.issue', 'platform_invoice', v_id::text,
    jsonb_build_object('month', p_month, 'subscriptions', v_count, 'total_piasters', b.total));
  return v_id;
end $$;

-- From the 5th on, like the center's own month: late phones have sent by then.
create function private.issue_due_invoices(p_center uuid, p_today date) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare v_month date; n integer := 0;
begin
  select coalesce((max(i.month) + interval '1 month')::date, private.first_billed_month(p_center)) into v_month
  from public.platform_invoices i where i.center_id = p_center;
  while (v_month + interval '1 month 4 days')::date <= p_today loop
    perform private.issue_invoice(p_center, v_month);
    n := n + 1;
    v_month := (v_month + interval '1 month')::date;
  end loop;
  return n;
end $$;

-- No rows: every invoice still says what its frozen usage and its terms say.
create function private.reconcile_billing(p_center uuid, p_since date) returns table (detail text)
language sql stable security definer set search_path = '' as $$
  select format('invoice %s of %s: %s pairs, %s billed', i.invoice_seq, i.month, u.n, i.subscriptions_count)
  from public.platform_invoices i
  cross join lateral (select count(*)::integer as n from public.billing_usage b where b.center_id = i.center_id and b.month = i.month) u
  where i.center_id = p_center and i.month >= p_since
    and (u.n <> i.subscriptions_count or i.subscriptions_piasters <> private.tiered_amount(i.plan_version_id, u.n)
         or i.discount_piasters <> (i.subscriptions_piasters * i.discount_bp + 5000) / 10000)
  union all
  select format('invoice %s: %s paid of %s', i.invoice_seq, p.paid, i.total_piasters)
  from public.platform_invoices i
  cross join lateral (select coalesce(sum(x.amount_piasters), 0) as paid from public.platform_invoice_payments x
                      where x.center_id = i.center_id and x.invoice_id = i.id) p
  where i.center_id = p_center and i.month >= p_since and p.paid not between 0 and i.total_piasters
$$;

create procedure private.close_billing() language plpgsql as $$
declare v_center uuid;
begin
  for v_center in select c.id from public.centers c order by c.id loop
    begin
      perform private.issue_due_invoices(v_center, private.billing_today());
      insert into private.job_problems (job, center_id, detail)
      select 'platform-billing', v_center, r.detail
      from private.reconcile_billing(v_center, (date_trunc('month', private.billing_today()) - interval '3 months')::date) r limit 100;
    exception when others then
      insert into private.job_problems (job, center_id, detail) values ('platform-billing', v_center, sqlstate || ' ' || sqlerrm);
    end;
    commit;
  end loop;
end $$;
revoke all on procedure private.close_billing() from public;

-- ---------------------------------------------------------------------------
-- Reading. An invoice is paid, overdue after its due day, else issued; 14 days
-- after the due day the admin may lock the center (A108). Nothing locks itself.
-- ---------------------------------------------------------------------------
create function private.lock_day(p_due date) returns date language sql immutable set search_path = '' as $$ select p_due + 14 $$;

-- Only called by functions that checked who asks.
create function private.invoice_rows(p_center uuid default null)
returns table (id uuid, center_id uuid, month date, seq bigint, subscriptions integer, total bigint, paid bigint, due_on date, issued_at timestamptz, state text)
language sql stable security definer set search_path = '' as $$
  select i.id, i.center_id, i.month, i.invoice_seq, i.subscriptions_count, i.total_piasters, coalesce(p.paid, 0)::bigint, i.due_on, i.issued_at,
         case when coalesce(p.paid, 0) >= i.total_piasters then 'paid' when i.due_on < private.billing_today() then 'overdue' else 'issued' end
  from public.platform_invoices i
  left join (select x.invoice_id, sum(x.amount_piasters) as paid from public.platform_invoice_payments x
             where p_center is null or x.center_id = p_center group by x.invoice_id) p on p.invoice_id = i.id
  where p_center is null or i.center_id = p_center
$$;

create function private.plan_tiers(p_version uuid, p_count integer) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('above', t.above, 'unit_piasters', t.unit_piasters, 'count', t.n) order by t.above), '[]')
  from (select x.above, x.unit_piasters,
               greatest(least(p_count, coalesce(lead(x.above) over (order by x.above), 2147483647)) - x.above, 0) as n
        from public.platform_plan_tiers x where x.plan_version_id = p_version) t
$$;

create function private.invoice_details(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', i.id, 'seq', i.invoice_seq, 'month', i.month, 'center_id', c.id, 'center', c.name, 'code', c.code, 'suspended', c.status = 'suspended',
    'state', r.state, 'issued_at', i.issued_at, 'due_on', i.due_on, 'lock_on', private.lock_day(i.due_on), 'plan', pl.name,
    'subscriptions', i.subscriptions_count, 'subscriptions_piasters', i.subscriptions_piasters,
    'tiers', private.plan_tiers(i.plan_version_id, i.subscriptions_count),
    'whatsapp_count', i.whatsapp_count, 'whatsapp_piasters', i.whatsapp_piasters,
    'ai_count', i.ai_call_count, 'ai_piasters', i.ai_call_piasters,
    'discount_bp', i.discount_bp, 'discount_piasters', i.discount_piasters, 'total_piasters', i.total_piasters, 'paid_piasters', r.paid,
    'subjects', (select coalesce(jsonb_agg(jsonb_build_object('name', s.name, 'grade', s.grade, 'count', u.n) order by u.n desc, s.name), '[]')
                 from (select b.subject_id, count(*) as n from public.billing_usage b where b.center_id = i.center_id and b.month = i.month group by 1) u
                 join public.subjects s on s.id = u.subject_id),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'receipt', p.receipt_seq, 'kind', p.kind, 'amount_piasters', p.amount_piasters,
                   'method', p.method, 'note', p.note, 'at', p.recorded_at,
                   'undone', exists (select 1 from public.platform_invoice_payments v where v.reverses_id = p.id)) order by p.receipt_seq), '[]')
                 from public.platform_invoice_payments p where p.center_id = i.center_id and p.invoice_id = i.id))
  from public.platform_invoices i
  join public.centers c on c.id = i.center_id
  join public.platform_plan_versions v on v.id = i.plan_version_id
  join public.platform_plans pl on pl.id = v.plan_id
  join private.invoice_rows(i.center_id) r on r.id = i.id
  where i.id = p_id
$$;

-- --- owner -------------------------------------------------------------------
-- For the note on his home page.
create function public.my_billing_due() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  return (select jsonb_build_object('due_piasters', coalesce(sum(r.total - r.paid), 0), 'due_on', min(r.due_on),
                                    'overdue', coalesce(bool_or(r.state = 'overdue'), false), 'lock_on', private.lock_day(min(r.due_on)))
          from private.invoice_rows(v_center) r where r.state <> 'paid');
end $$;

create function public.my_billing() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
        v_month date := date_trunc('month', private.billing_today())::date; v_count integer;
begin
  select count(*)::integer into v_count from private.center_usage(v_center, v_month);
  return jsonb_build_object('month', v_month, 'subscriptions', v_count, 'due', public.my_billing_due(), 'bill', (
    select jsonb_build_object('plan', p.name, 'discount_bp', b.discount_bp, 'tiers', private.plan_tiers(b.version_id, v_count),
      'subscriptions_piasters', b.subscriptions, 'whatsapp_unit_piasters', v.whatsapp_piasters, 'whatsapp_count', b.whatsapp_count,
      'whatsapp_piasters', b.whatsapp, 'ai_piasters', b.ai, 'discount_piasters', b.discount, 'total_piasters', b.total)
    from private.bill(v_center, v_month, v_count) b
    join public.platform_plans p on p.id = b.plan_id join public.platform_plan_versions v on v.id = b.version_id));
end $$;

create function public.my_invoices(p_before date default null, p_limit integer default 30)
returns table (id uuid, month date, seq bigint, subscriptions integer, total_piasters bigint, paid_piasters bigint, due_on date, state text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_center uuid := private.single_owned_center();
begin
  return query select r.id, r.month, r.seq, r.subscriptions, r.total, r.paid, r.due_on, r.state from private.invoice_rows(v_center) r
    where p_before is null or r.month < p_before order by r.month desc limit least(greatest(coalesce(p_limit, 30), 1), 100);
end $$;

create function public.my_invoice(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  if not exists (select 1 from public.platform_invoices i where i.id = p_id and i.center_id = v_center) then
    raise exception 'not found' using errcode = 'PT404';
  end if;
  return private.invoice_details(p_id);
end $$;

-- --- admin -------------------------------------------------------------------
create function public.admin_billing() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_month date := date_trunc('month', private.billing_today())::date;
begin
  perform private.require_platform_admin();
  return (
    with inv as materialized (select * from private.invoice_rows()),
    paid as (select date_trunc('month', p.recorded_at at time zone 'Africa/Cairo')::date as month, sum(p.amount_piasters)::bigint as total
             from public.platform_invoice_payments p where p.recorded_at >= private.month_start((v_month - interval '11 months')::date) group by 1)
    select jsonb_build_object(
      'unpaid_piasters', (select coalesce(sum(i.total - i.paid), 0) from inv i where i.state <> 'paid'),
      'overdue_piasters', (select coalesce(sum(i.total - i.paid), 0) from inv i where i.state = 'overdue'),
      'overdue_centers', (select count(distinct i.center_id) from inv i where i.state = 'overdue'),
      'no_plan', (select count(*) from public.centers c where not exists (select 1 from public.center_plans cp where cp.center_id = c.id)),
      'to_lock', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'due_piasters', x.due, 'due_on', x.due_on) order by x.due_on, x.name), '[]')
                  from (select c.id, c.name, sum(i.total - i.paid) as due, min(i.due_on) as due_on
                        from inv i join public.centers c on c.id = i.center_id
                        where i.state = 'overdue' and private.lock_day(i.due_on) < private.billing_today() and c.status = 'active'
                        group by c.id, c.name order by min(i.due_on), c.name limit 50) x),
      'months', (select jsonb_agg(jsonb_build_object('month', m.month, 'collected_piasters', coalesce(p.total, 0),
                   'billed_piasters', coalesce(b.total, 0), 'subscriptions', coalesce(b.n, 0)) order by m.month)
                 from (select (v_month - make_interval(months => k))::date as month from generate_series(0, 11) k) m
                 left join paid p on p.month = m.month
                 left join (select i.month, sum(i.total)::bigint as total, sum(i.subscriptions) as n from inv i group by 1) b on b.month = m.month)));
end $$;

create function public.admin_usage(p_month date default null, p_after_name text default null, p_after_id uuid default null, p_limit integer default 30)
returns table (id uuid, name text, plan text, discount_bp integer, subscriptions integer, whatsapp_count integer, total_piasters bigint, invoice_id uuid)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_month date := date_trunc('month', coalesce(p_month, private.billing_today()))::date;
begin
  perform private.require_platform_admin();
  if v_month > private.billing_today() then raise exception 'invalid month' using errcode = 'PT422'; end if;
  return query
    with page as materialized (
      select c.id, c.name from public.centers c where p_after_id is null or (c.name, c.id) > (p_after_name, p_after_id)
      order by c.name, c.id limit least(greatest(coalesce(p_limit, 30), 1), 50))
    select c.id, c.name, p.name, coalesce(i.discount_bp, b.discount_bp), coalesce(i.subscriptions_count, u.n), coalesce(i.whatsapp_count, b.whatsapp_count),
           coalesce(i.total_piasters, b.total), i.id
    from page c
    left join public.platform_invoices i on i.center_id = c.id and i.month = v_month
    left join lateral (select count(*)::integer as n from private.center_usage(c.id, v_month)) u on i.id is null
    left join lateral (select x.* from private.bill(c.id, v_month, u.n) x where private.first_billed_month(c.id) <= v_month) b on i.id is null
    left join public.platform_plan_versions v on v.id = coalesce(i.plan_version_id, b.version_id)
    left join public.platform_plans p on p.id = v.plan_id
    order by c.name, c.id;
end $$;

create function public.admin_invoices(p_state text default null, p_center_id uuid default null, p_before bigint default null, p_limit integer default 30)
returns table (id uuid, center_name text, month date, seq bigint, subscriptions integer, total_piasters bigint, paid_piasters bigint, due_on date, state text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_platform_admin();
  if p_state is not null and p_state not in ('issued', 'overdue', 'paid') then raise exception 'invalid state' using errcode = 'PT422'; end if;
  return query select r.id, c.name, r.month, r.seq, r.subscriptions, r.total, r.paid, r.due_on, r.state
    from private.invoice_rows(p_center_id) r join public.centers c on c.id = r.center_id
    where (p_state is null or r.state = p_state) and (p_before is null or r.seq < p_before)
    order by r.seq desc limit least(greatest(coalesce(p_limit, 30), 1), 100);
end $$;

create function public.admin_invoice(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform private.require_platform_admin();
  v := private.invoice_details(p_id);
  if v is null then raise exception 'not found' using errcode = 'PT404'; end if;
  return v;
end $$;

create function public.admin_pay_invoice(p_invoice_id uuid, p_amount_piasters bigint, p_method public.payment_method, p_request_id uuid, p_note text default null)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare i public.platform_invoices%rowtype; p public.platform_invoice_payments%rowtype; v_note text := nullif(btrim(p_note), ''); v_id uuid; v_paid bigint;
begin
  perform private.require_platform_admin();
  if p_amount_piasters is null or p_amount_piasters <= 0 or p_method is null or p_request_id is null or char_length(v_note) > 200 then
    raise exception 'invalid payment' using errcode = 'PT422';
  end if;
  select * into i from public.platform_invoices x where x.id = p_invoice_id for update;
  if i.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  select * into p from public.platform_invoice_payments x where x.request_id = p_request_id;
  if p.id is not null then
    if p.invoice_id = i.id and p.amount_piasters = p_amount_piasters then return p.id; end if;
    raise exception 'request used before' using errcode = 'PT409';
  end if;
  select coalesce(sum(x.amount_piasters), 0) into v_paid from public.platform_invoice_payments x where x.center_id = i.center_id and x.invoice_id = i.id;
  if p_amount_piasters > i.total_piasters - v_paid then raise exception 'more than what is left' using errcode = 'PT422'; end if;
  insert into public.platform_invoice_payments (center_id, invoice_id, amount_piasters, method, note, request_id, recorded_by)
  values (i.center_id, i.id, p_amount_piasters, p_method, v_note, p_request_id, (select auth.uid())) returning id into v_id;
  perform private.write_audit(i.center_id, 'invoice.pay', 'platform_invoice', i.id::text, jsonb_build_object('amount_piasters', p_amount_piasters, 'method', p_method));
  return v_id;
end $$;

create function public.admin_undo_invoice_payment(p_payment_id uuid, p_reason text) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare p public.platform_invoice_payments%rowtype; v_id uuid;
begin
  perform private.require_platform_admin();
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 200 then raise exception 'reason needed' using errcode = 'PT422'; end if;
  select * into p from public.platform_invoice_payments x where x.id = p_payment_id and x.kind = 'payment';
  if p.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  perform 1 from public.platform_invoices x where x.id = p.invoice_id for update;
  if exists (select 1 from public.platform_invoice_payments x where x.reverses_id = p.id) then raise exception 'already undone' using errcode = 'PT409'; end if;
  insert into public.platform_invoice_payments (center_id, invoice_id, kind, amount_piasters, method, note, request_id, recorded_by, reverses_id)
  values (p.center_id, p.invoice_id, 'reversal', -p.amount_piasters, p.method, btrim(p_reason), gen_random_uuid(), (select auth.uid()), p.id) returning id into v_id;
  perform private.write_audit(p.center_id, 'invoice.undo_payment', 'platform_invoice', p.invoice_id::text,
    jsonb_build_object('amount_piasters', p.amount_piasters, 'reason', btrim(p_reason)));
  return v_id;
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('my_billing_due', 'my_billing', 'my_invoices', 'my_invoice', 'admin_billing', 'admin_usage', 'admin_invoices', 'admin_invoice',
                      'admin_pay_invoice', 'admin_undo_invoice_payment') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'private'::regnamespace
    and p.proname in ('log_suspension', 'month_start', 'billing_today', 'center_usage', 'bill', 'first_billed_month', 'guard_billed_month', 'issue_invoice',
                      'issue_due_invoices', 'reconcile_billing', 'lock_day', 'invoice_rows', 'plan_tiers', 'invoice_details') loop
    execute format('revoke all on function %s from public', f);
  end loop;
end $$;

select cron.schedule('platform-billing', '7 2 * * *', 'call private.close_billing()');
