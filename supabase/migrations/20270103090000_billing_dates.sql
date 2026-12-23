-- Dates of the platform bill, set by the admin (owner request, 2026-12-23):
-- the day invoices are issued, the days to pay, the days before a center may be
-- locked, and more time for one invoice. ADR-0039, A113-A115.
-- Invoices stay as issued: more time is a row beside them.

create table private.billing_terms (
  id bigint generated always as identity primary key,
  issue_day integer not null check (issue_day between 1 and 28),
  due_days integer not null check (due_days between 1 and 60),
  grace_days integer not null check (grace_days between 0 and 90),
  created_by uuid,
  created_at timestamptz not null default now()
);
insert into private.billing_terms (issue_day, due_days, grace_days) values (5, 10, 14);

create table private.invoice_extensions (
  id bigint generated always as identity primary key,
  center_id uuid not null,
  invoice_id uuid not null,
  due_on date not null,
  reason text not null check (char_length(reason) between 3 and 200),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  foreign key (center_id, invoice_id) references public.platform_invoices (center_id, id)
);
create index invoice_extensions_idx on private.invoice_extensions (center_id, invoice_id, id desc);

do $$
declare t text;
begin
  foreach t in array array['billing_terms', 'invoice_extensions'] loop
    execute format('alter table private.%I enable row level security', t);
    execute format('alter table private.%I force row level security', t);
    execute format('revoke all on private.%I from public, anon, authenticated, service_role', t);
    execute format('create trigger %I before update or delete on private.%I for each row execute function private.forbid_change()', t || '_immutable', t);
  end loop;
end $$;

-- The grace of the day it was issued; earlier invoices had 14 days.
alter table public.platform_invoices add column grace_days integer not null default 14 check (grace_days between 0 and 90);

create function private.billing_terms_now() returns table (issue_day integer, due_days integer, grace_days integer)
language sql stable security definer set search_path = '' as $$
  select t.issue_day, t.due_days, t.grace_days from private.billing_terms t order by t.id desc limit 1
$$;

-- ---------------------------------------------------------------------------
-- Month close with those dates
-- ---------------------------------------------------------------------------
create or replace function private.issue_invoice(p_center uuid, p_month date) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_count integer; b record; t record; v_first date := private.first_billed_month(p_center); v_last date;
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
  select * into strict t from private.billing_terms_now();
  insert into public.platform_invoices (center_id, month, invoice_seq, plan_version_id, subscriptions_count, subscriptions_piasters,
    whatsapp_count, whatsapp_piasters, ai_call_count, ai_call_piasters, discount_bp, discount_piasters, total_piasters, due_on, grace_days)
  values (p_center, p_month, coalesce((select max(i.invoice_seq) from public.platform_invoices i), 0) + 1, b.version_id, v_count, b.subscriptions,
    b.whatsapp_count, b.whatsapp, b.ai_count, b.ai, b.discount_bp, b.discount, b.total, private.billing_today() + t.due_days, t.grace_days)
  returning id into v_id;
  perform private.write_audit(p_center, 'invoice.issue', 'platform_invoice', v_id::text,
    jsonb_build_object('month', p_month, 'subscriptions', v_count, 'total_piasters', b.total));
  return v_id;
end $$;

create or replace function private.issue_due_invoices(p_center uuid, p_today date) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare v_month date; n integer := 0; v_day integer := (select t.issue_day from private.billing_terms_now() t);
begin
  select coalesce((max(i.month) + interval '1 month')::date, private.first_billed_month(p_center)) into v_month
  from public.platform_invoices i where i.center_id = p_center;
  while (v_month + interval '1 month')::date + v_day - 1 <= p_today loop
    perform private.issue_invoice(p_center, v_month);
    n := n + 1;
    v_month := (v_month + interval '1 month')::date;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- Reading: the due day is the one of the last extension, if there is one
-- ---------------------------------------------------------------------------
drop function private.invoice_rows(uuid);
drop function private.lock_day(date);
create function private.invoice_rows(p_center uuid default null)
returns table (id uuid, center_id uuid, month date, seq bigint, subscriptions integer, total bigint, paid bigint, due_on date, issued_at timestamptz, state text, lock_on date)
language sql stable security definer set search_path = '' as $$
  select i.id, i.center_id, i.month, i.invoice_seq, i.subscriptions_count, i.total_piasters, coalesce(p.paid, 0)::bigint, e.due_on, i.issued_at,
         case when coalesce(p.paid, 0) >= i.total_piasters then 'paid' when e.due_on < private.billing_today() then 'overdue' else 'issued' end,
         e.due_on + i.grace_days
  from public.platform_invoices i
  left join (select x.invoice_id, sum(x.amount_piasters) as paid from public.platform_invoice_payments x
             where p_center is null or x.center_id = p_center group by x.invoice_id) p on p.invoice_id = i.id
  left join (select distinct on (x.invoice_id) x.invoice_id, x.due_on from private.invoice_extensions x
             where p_center is null or x.center_id = p_center order by x.invoice_id, x.id desc) m on m.invoice_id = i.id
  cross join lateral (select coalesce(m.due_on, i.due_on) as due_on) e
  where p_center is null or i.center_id = p_center
$$;

create or replace function private.invoice_details(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', i.id, 'seq', i.invoice_seq, 'month', i.month, 'center_id', c.id, 'center', c.name, 'code', c.code, 'suspended', c.status = 'suspended',
    'state', r.state, 'issued_at', i.issued_at, 'due_on', r.due_on, 'lock_on', r.lock_on, 'first_due_on', i.due_on,
    'extension', (select e.reason from private.invoice_extensions e where e.center_id = i.center_id and e.invoice_id = i.id order by e.id desc limit 1), 'plan', pl.name,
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

create or replace function public.my_billing_due() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
begin
  return (select jsonb_build_object('due_piasters', coalesce(sum(r.total - r.paid), 0), 'due_on', min(r.due_on),
                                    'overdue', coalesce(bool_or(r.state = 'overdue'), false), 'lock_on', min(r.lock_on))
          from private.invoice_rows(v_center) r where r.state <> 'paid');
end $$;

create or replace function public.my_billing() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_owned_center();
        v_month date := date_trunc('month', private.billing_today())::date; v_count integer;
begin
  select count(*)::integer into v_count from private.center_usage(v_center, v_month);
  return jsonb_build_object('month', v_month, 'subscriptions', v_count, 'due', public.my_billing_due(),
    'issue_day', (select t.issue_day from private.billing_terms_now() t), 'bill', (
    select jsonb_build_object('plan', p.name, 'discount_bp', b.discount_bp, 'tiers', private.plan_tiers(b.version_id, v_count),
      'subscriptions_piasters', b.subscriptions, 'whatsapp_unit_piasters', v.whatsapp_piasters, 'whatsapp_count', b.whatsapp_count,
      'whatsapp_piasters', b.whatsapp, 'ai_piasters', b.ai, 'discount_piasters', b.discount, 'total_piasters', b.total)
    from private.bill(v_center, v_month, v_count) b
    join public.platform_plans p on p.id = b.plan_id join public.platform_plan_versions v on v.id = b.version_id));
end $$;

create or replace function public.admin_billing() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_month date := date_trunc('month', private.billing_today())::date;
begin
  perform private.require_platform_admin();
  return (
    with inv as materialized (select * from private.invoice_rows()),
    paid as (select date_trunc('month', p.recorded_at at time zone 'Africa/Cairo')::date as month, sum(p.amount_piasters)::bigint as total
             from public.platform_invoice_payments p where p.recorded_at >= private.month_start((v_month - interval '11 months')::date) group by 1)
    select jsonb_build_object(
      'terms', (select to_jsonb(t) from private.billing_terms_now() t),
      'unpaid_piasters', (select coalesce(sum(i.total - i.paid), 0) from inv i where i.state <> 'paid'),
      'overdue_piasters', (select coalesce(sum(i.total - i.paid), 0) from inv i where i.state = 'overdue'),
      'overdue_centers', (select count(distinct i.center_id) from inv i where i.state = 'overdue'),
      'no_plan', (select count(*) from public.centers c where not exists (select 1 from public.center_plans cp where cp.center_id = c.id)),
      'to_lock', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'due_piasters', x.due, 'due_on', x.due_on) order by x.due_on, x.name), '[]')
                  from (select c.id, c.name, sum(i.total - i.paid) as due, min(i.due_on) as due_on
                        from inv i join public.centers c on c.id = i.center_id
                        where i.state = 'overdue' and i.lock_on < private.billing_today() and c.status = 'active'
                        group by c.id, c.name order by min(i.due_on), c.name limit 50) x),
      'months', (select jsonb_agg(jsonb_build_object('month', m.month, 'collected_piasters', coalesce(p.total, 0),
                   'billed_piasters', coalesce(b.total, 0), 'subscriptions', coalesce(b.n, 0)) order by m.month)
                 from (select (v_month - make_interval(months => k))::date as month from generate_series(0, 11) k) m
                 left join paid p on p.month = m.month
                 left join (select i.month, sum(i.total)::bigint as total, sum(i.subscriptions) as n from inv i group by 1) b on b.month = m.month)));
end $$;

-- ---------------------------------------------------------------------------
-- What the admin sees of a center's bill without opening it: since when, the
-- plan, the first month not billed yet and when it will be, and what is owed.
-- ---------------------------------------------------------------------------
create function private.center_billing(p_center uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'since', f.since, 'month', m.month, 'month_ends', (m.month + interval '1 month')::date - 1,
    'invoice_on', greatest((m.month + interval '1 month')::date + t.issue_day - 1, private.billing_today()),
    'plan', (select p.name from private.billing_center_plan(p_center, date_trunc('month', private.billing_today())::date) b
             join public.platform_plans p on p.id = b.plan_id),
    'due_piasters', d.due, 'due_on', d.due_on, 'overdue', d.overdue)
  from (select private.first_billed_month(p_center) as since) f
  cross join private.billing_terms_now() t
  cross join lateral (select coalesce((select (max(i.month) + interval '1 month')::date from public.platform_invoices i where i.center_id = p_center), f.since) as month) m
  cross join lateral (
    select coalesce(sum(r.total - r.paid), 0) as due, min(r.due_on) as due_on, coalesce(bool_or(r.state = 'overdue'), false) as overdue
    from private.invoice_rows(p_center) r where r.state <> 'paid') d
  where f.since is not null
$$;
revoke all on function private.center_billing(uuid) from public;

drop function public.admin_centers(text, public.center_status, text, uuid, integer);
create function public.admin_centers(
  p_search text default null, p_status public.center_status default null,
  p_after_name text default null, p_after_id uuid default null, p_limit integer default 30
) returns table (id uuid, code text, name text, status public.center_status, students_count bigint, created_at timestamptz, billing jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_platform_admin();
  return query
    with page as materialized (
      select c.id, c.code, c.name, c.status, c.created_at
      from public.centers c
      where (p_status is null or c.status = p_status)
        and (nullif(btrim(p_search), '') is null or c.name ilike private.like_contains(p_search)
             or c.code = lower(btrim(p_search)))
        and (p_after_id is null or (c.name, c.id) > (p_after_name, p_after_id))
      order by c.name, c.id
      limit least(greatest(coalesce(p_limit, 30), 1), 100))
    select c.id, c.code, c.name, c.status,
           (select count(*) from public.students s where s.center_id = c.id and s.deleted_at is null),
           c.created_at, private.center_billing(c.id)
    from page c order by c.name, c.id;
end $$;
revoke all on function public.admin_centers(text, public.center_status, text, uuid, integer) from public, anon;
grant execute on function public.admin_centers(text, public.center_status, text, uuid, integer) to authenticated;

CREATE OR REPLACE FUNCTION public.admin_center(p_center_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.centers%rowtype; v_today date; v_month date;
begin
  perform private.require_platform_admin();
  select * into c from public.centers where id = p_center_id;
  if c.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  v_today := (now() at time zone c.timezone)::date;
  v_month := date_trunc('month', v_today)::date;
  return jsonb_build_object(
    'id', c.id, 'code', c.code, 'name', c.name, 'status', c.status,
    'timezone', c.timezone, 'created_at', c.created_at,
    'whatsapp', coalesce((select f.enabled from public.feature_flags f where f.key = 'whatsapp' and f.center_id = c.id), false),
    'billing', private.center_billing(c.id),
    'members', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', a.user_id, 'role', m.role, 'username', a.username, 'name', a.display_name,
        'disabled', a.disabled_at is not null) order by m.role, a.display_name), '[]')
      from public.center_members m join public.accounts a on a.user_id = m.user_id
      where m.center_id = c.id and m.deleted_at is null),
    'students', (select count(*) from public.students s where s.center_id = c.id and s.deleted_at is null),
    'active_subscriptions', (
      select count(*) from public.subscriptions s
      where s.center_id = c.id and s.cancelled_at is null and s.ends_on >= v_today and s.starts_on <= v_today),
    'collected_this_month', (
      select coalesce(sum(p.amount_piasters), 0) from public.payments p
      where p.center_id = c.id and p.business_date >= v_month and p.business_date <= v_today),
    'plan', (
      select jsonb_build_object('plan_id', cp.plan_id, 'name', pl.name, 'discount_bp', cp.discount_bp)
      from public.center_plans cp join public.platform_plans pl on pl.id = cp.plan_id
      where cp.center_id = c.id order by cp.id desc limit 1));
end $function$;

-- ---------------------------------------------------------------------------
-- What the admin sets
-- ---------------------------------------------------------------------------
-- Counts for invoices issued from now on.
create function public.admin_set_billing_terms(p_issue_day integer, p_due_days integer, p_grace_days integer) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  if (p_issue_day between 1 and 28 and p_due_days between 1 and 60 and p_grace_days between 0 and 90) is not true then
    raise exception 'invalid terms' using errcode = 'PT422';
  end if;
  insert into private.billing_terms (issue_day, due_days, grace_days, created_by) values (p_issue_day, p_due_days, p_grace_days, (select auth.uid()));
  perform private.write_audit(null, 'billing_terms.set', 'billing_terms', null,
    jsonb_build_object('issue_day', p_issue_day, 'due_days', p_due_days, 'grace_days', p_grace_days));
end $$;

-- A new last day to pay for one invoice. A day set by mistake is set again.
create function public.admin_extend_invoice(p_invoice_id uuid, p_due_on date, p_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare i public.platform_invoices%rowtype; r record;
begin
  perform private.require_platform_admin();
  select * into i from public.platform_invoices x where x.id = p_invoice_id for update;
  if i.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  select * into strict r from private.invoice_rows(i.center_id) x where x.id = i.id;
  if r.state = 'paid' then raise exception 'already paid' using errcode = 'PT409'; end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 200
     or (p_due_on between greatest(i.due_on, private.billing_today()) and private.billing_today() + 180) is not true then
    raise exception 'invalid extension' using errcode = 'PT422';
  end if;
  if p_due_on = r.due_on then return; end if;
  insert into private.invoice_extensions (center_id, invoice_id, due_on, reason, created_by)
  values (i.center_id, i.id, p_due_on, btrim(p_reason), (select auth.uid()));
  perform private.write_audit(i.center_id, 'invoice.extend', 'platform_invoice', i.id::text,
    jsonb_build_object('from', r.due_on, 'to', p_due_on, 'reason', btrim(p_reason)));
end $$;

revoke all on function private.billing_terms_now(), private.invoice_rows(uuid) from public;
revoke all on function public.admin_set_billing_terms(integer, integer, integer), public.admin_extend_invoice(uuid, date, text) from public, anon;
grant execute on function public.admin_set_billing_terms(integer, integer, integer), public.admin_extend_invoice(uuid, date, text) to authenticated;
