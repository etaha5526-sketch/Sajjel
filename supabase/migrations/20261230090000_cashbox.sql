-- Cashbox (roadmap step 15, ADR-0034): manual entries, closing a day against
-- the counted cash, reopening by the owner, and reports from a rollup.
--
-- * The ledger stays append-only. A mistake is undone by a second entry.
-- * "Transfer" is cash the owner puts in or takes out: it changes the drawer,
--   never income or expenses (A86).
-- * A close covers every day since the last one, so a forgotten evening does
--   not block anybody (A87).

alter type public.cashbox_kind add value 'transfer';
-- The new value cannot be named in the transaction that adds it.
alter table public.cashbox_transactions drop constraint cashbox_transactions_sign;
alter table public.cashbox_transactions add constraint cashbox_transactions_sign check (
  kind not in ('income', 'expense', 'teacher_payout') or (kind = 'income') = ((amount_piasters > 0) = (reverses_id is null)));

-- ---------------------------------------------------------------------------
-- Names used before, offered again while typing
-- ---------------------------------------------------------------------------
create table public.cashbox_categories (
  center_id uuid not null references public.centers (id),
  kind public.cashbox_kind not null,
  name text not null check (char_length(name) between 2 and 60),
  primary key (center_id, kind, name)
);

-- ---------------------------------------------------------------------------
-- Rollup: one row per day, kind, method, category and staff member. Written in
-- the transaction of the entry. Payments of a center already queue on its
-- receipt counter, so this row adds no new waiting.
-- ---------------------------------------------------------------------------
create table public.cashbox_daily_stats (
  center_id uuid not null references public.centers (id),
  business_date date not null,
  kind public.cashbox_kind not null,
  method public.payment_method not null,
  category text not null default '',
  created_by uuid not null,
  in_piasters bigint not null default 0 check (in_piasters >= 0),
  out_piasters bigint not null default 0 check (out_piasters >= 0),
  entries integer not null default 0,
  primary key (center_id, business_date, kind, method, category, created_by)
);

create function private.count_cash_entries() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.cashbox_daily_stats as s (center_id, business_date, kind, method, category, created_by, in_piasters, out_piasters, entries)
  select n.center_id, n.business_date, n.kind, n.method, coalesce(n.category, ''), n.created_by,
         sum(greatest(n.amount_piasters, 0)), sum(greatest(-n.amount_piasters, 0)), count(*)
  from new_rows n group by 1, 2, 3, 4, 5, 6 order by 1, 2, 3, 4, 5, 6
  on conflict (center_id, business_date, kind, method, category, created_by) do update
    set in_piasters = s.in_piasters + excluded.in_piasters, out_piasters = s.out_piasters + excluded.out_piasters,
        entries = s.entries + excluded.entries;
  return null;
end $$;
revoke all on function private.count_cash_entries() from public;
insert into public.cashbox_daily_stats (center_id, business_date, kind, method, category, created_by, in_piasters, out_piasters, entries)
  select t.center_id, t.business_date, t.kind, t.method, coalesce(t.category, ''), t.created_by,
         sum(greatest(t.amount_piasters, 0)), sum(greatest(-t.amount_piasters, 0)), count(*)
  from public.cashbox_transactions t group by 1, 2, 3, 4, 5, 6;
create trigger cashbox_transactions_count after insert on public.cashbox_transactions
  referencing new table as new_rows for each statement execute function private.count_cash_entries();

-- ---------------------------------------------------------------------------
-- Closed days, and the closes that were taken back
-- ---------------------------------------------------------------------------
alter table public.cashbox_days
  add column from_date date, -- first day the close covers
  add column note text check (char_length(btrim(note)) between 3 and 200);
create table public.cashbox_reopenings (
  id bigint generated always as identity primary key,
  center_id uuid not null references public.centers (id),
  business_date date not null,
  opening_cash_piasters bigint not null,
  expected_cash_piasters bigint not null,
  counted_cash_piasters bigint not null,
  electronic_piasters bigint not null,
  note text,
  closed_by uuid not null,
  closed_at timestamptz not null,
  reason text not null check (char_length(btrim(reason)) between 3 and 200),
  reopened_by uuid not null,
  reopened_at timestamptz not null default now()
);
create index cashbox_reopenings_center_idx on public.cashbox_reopenings (center_id, business_date desc);
create trigger cashbox_reopenings_immutable before update or delete on public.cashbox_reopenings
  for each row execute function private.forbid_change();

-- Never edited; removed only after the whole row was kept as a reopening.
create function private.guard_closed_day() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' and exists (
       select 1 from public.cashbox_reopenings r
       where r.center_id = old.center_id and r.business_date = old.business_date and r.closed_at = old.closed_at) then
    return old;
  end if;
  raise exception 'a closed day cannot be changed' using errcode = 'PT403';
end $$;
revoke all on function private.guard_closed_day() from public;
drop trigger cashbox_days_immutable on public.cashbox_days;
create trigger cashbox_days_immutable before update or delete on public.cashbox_days
  for each row execute function private.guard_closed_day();

do $$
declare t text;
begin
  foreach t in array array['cashbox_categories', 'cashbox_daily_stats', 'cashbox_reopenings'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('revoke insert, update, delete, truncate on public.%I from service_role', t);
    execute format('create policy %I on public.%I for select to authenticated using (center_id in (select private.centers_with_permission(''cashbox.manage'')))',
                   t || '_select', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- The drawer now
-- ---------------------------------------------------------------------------
-- Counted cash of the last close, and everything after it up to p_to.
create function private.cash_state(p_center uuid, p_to date)
returns table (closed_on date, opening bigint, cash_in bigint, cash_out bigint, put_in bigint, taken_out bigint, electronic bigint, expected bigint)
language sql stable security definer set search_path = '' as $$
  with d as (
    select x.business_date, x.counted_cash_piasters from public.cashbox_days x
    where x.center_id = p_center order by x.business_date desc limit 1
  ), s as (
    select coalesce(sum(t.amount_piasters) filter (where t.method = 'cash' and t.kind::text <> 'transfer' and t.amount_piasters > 0), 0)::bigint as cash_in,
           coalesce(-sum(t.amount_piasters) filter (where t.method = 'cash' and t.kind::text <> 'transfer' and t.amount_piasters < 0), 0)::bigint as cash_out,
           coalesce(sum(t.amount_piasters) filter (where t.method = 'cash' and t.kind::text = 'transfer' and t.amount_piasters > 0), 0)::bigint as put_in,
           coalesce(-sum(t.amount_piasters) filter (where t.method = 'cash' and t.kind::text = 'transfer' and t.amount_piasters < 0), 0)::bigint as taken_out,
           coalesce(sum(t.amount_piasters) filter (where t.method <> 'cash'), 0)::bigint as electronic
    from public.cashbox_transactions t
    where t.center_id = p_center and t.business_date > coalesce((select d.business_date from d), '-infinity') and t.business_date <= p_to
  )
  select (select d.business_date from d), coalesce((select d.counted_cash_piasters from d), 0), s.cash_in, s.cash_out, s.put_in, s.taken_out,
         s.electronic, coalesce((select d.counted_cash_piasters from d), 0) + s.cash_in - s.cash_out + s.put_in - s.taken_out
  from s
$$;
revoke all on function private.cash_state(uuid, date) from public;

create function public.cash_today() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('cashbox.manage');
  v_today date := private.center_today(v_center);
  s record;
begin
  -- Money taken after today's close is dated tomorrow, and it is in the drawer.
  select * into s from private.cash_state(v_center, 'infinity');
  return jsonb_build_object(
    'today', v_today, 'closed_on', s.closed_on, 'opening', s.opening, 'cash_in', s.cash_in, 'cash_out', s.cash_out,
    'put_in', s.put_in, 'taken_out', s.taken_out, 'electronic', s.electronic, 'expected', s.expected,
    -- The first day a new entry may carry.
    'open_from', greatest(s.closed_on + 1, private.open_from(v_center), v_today - 366),
    -- Days before today still waiting for a close.
    'waiting_from', (select min(t.business_date) from public.cashbox_transactions t
                     where t.center_id = v_center and t.business_date > coalesce(s.closed_on, '-infinity') and t.business_date < v_today),
    'categories', (select coalesce(jsonb_object_agg(x.kind, x.names), '{}')
                   from (select c.kind, jsonb_agg(c.name order by c.name) as names from public.cashbox_categories c
                         where c.center_id = v_center group by 1) x));
end $$;

-- ---------------------------------------------------------------------------
-- Entries
-- ---------------------------------------------------------------------------
-- p_type: income, expense, put_in, take_out. The date may be any open day, for
-- an expense somebody forgot. Safe to send again.
create function public.save_cash_entry(
  p_request_id uuid, p_type text, p_amount_piasters bigint, p_method public.payment_method,
  p_category text default null, p_note text default null, p_date date default null
) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('cashbox.manage');
  v_today date := private.center_today(v_center);
  v_first date;
  v_date date;
  v_kind public.cashbox_kind := (case when p_type in ('income', 'expense') then p_type when p_type in ('put_in', 'take_out') then 'transfer' end)::public.cashbox_kind;
  v_category text := regexp_replace(btrim(p_category), '\s+', ' ', 'g');
  v_note text := nullif(btrim(p_note), '');
  v_amount bigint := case when p_type in ('income', 'put_in') then p_amount_piasters else -p_amount_piasters end;
  t public.cashbox_transactions%rowtype;
begin
  if p_request_id is null or v_kind is null or p_method is null or p_amount_piasters is null
     or p_amount_piasters not between 1 and 10000000000 or char_length(v_note) > 200 or concat(p_category, p_note) ~ '[[:cntrl:]]'
     or (case when v_kind = 'transfer' then p_category is not null or p_method <> 'cash'
             else coalesce(char_length(v_category), 0) not between 2 and 60 end) then
    raise exception 'invalid entry' using errcode = 'PT422';
  end if;
  select * into t from public.cashbox_transactions x where x.center_id = v_center and x.request_id = p_request_id;
  if t.id is not null then
    if (t.kind, t.amount_piasters) is distinct from (v_kind, v_amount) then
      raise exception 'request id already used' using errcode = 'PT409';
    end if;
    return;
  end if;
  v_date := private.cash_date(v_center); -- also keeps a close out until this commits
  if p_date is not null and p_date <> v_today then
    select greatest(max(d.business_date) + 1, private.open_from(v_center), v_today - 366) into v_first
    from public.cashbox_days d where d.center_id = v_center;
    if p_date > v_today or p_date < v_first then
      raise exception 'that day is closed' using errcode = 'PT409';
    end if;
    v_date := p_date;
  end if;
  insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, category, note, request_id, created_by)
  values (v_center, v_date, v_kind, p_method, v_amount, case when v_kind <> 'transfer' then v_category end, v_note, p_request_id, (select auth.uid()))
  returning * into t;
  if v_kind <> 'transfer' then
    insert into public.cashbox_categories (center_id, kind, name) values (v_center, v_kind, v_category) on conflict do nothing;
  end if;
  perform private.write_audit(v_center, 'cash.entry', 'cash', t.id::text,
    jsonb_build_object('type', p_type, 'amount', p_amount_piasters, 'method', p_method, 'category', t.category, 'date', v_date));
end $$;

-- The owner undoes any manual entry; staff only their own.
create function public.undo_cash_entry(p_entry_id bigint, p_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('cashbox.manage');
  t public.cashbox_transactions%rowtype;
begin
  if coalesce(char_length(btrim(p_reason)), 0) not between 3 and 200 then
    raise exception 'a reason is needed' using errcode = 'PT422';
  end if;
  select * into t from public.cashbox_transactions x
  where x.id = p_entry_id and x.center_id = v_center and x.kind not in ('payment', 'teacher_payout') and x.reverses_id is null;
  if t.id is null then raise exception 'entry not found' using errcode = 'PT404'; end if;
  if t.created_by <> (select auth.uid()) and v_center not in (select private.my_owned_center_ids()) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  -- One undo at a time; the unique index on reverses_id is the last word.
  perform pg_advisory_xact_lock(hashtextextended('cash-undo:' || t.id, 0));
  if exists (select 1 from public.cashbox_transactions x where x.center_id = v_center and x.reverses_id = t.id) then
    raise exception 'already undone' using errcode = 'PT409';
  end if;
  insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, category, note, reverses_id, created_by)
  values (v_center, private.cash_date(v_center), t.kind, t.method, -t.amount_piasters, t.category, btrim(p_reason), t.id, (select auth.uid()));
  perform private.write_audit(v_center, 'cash.entry_undo', 'cash', t.id::text, jsonb_build_object('amount', t.amount_piasters));
end $$;

-- Newest first, by day. p_kind null: everything.
create function public.cash_entries(
  p_from date, p_to date, p_kind public.cashbox_kind default null, p_before_date date default null, p_before_id bigint default null, p_limit integer default 50
) returns table (id bigint, day date, kind public.cashbox_kind, method public.payment_method, amount_piasters bigint, category text, note text,
                 receipt_number text, student text, teacher text, staff text, created_at timestamptz, mine boolean, undoes boolean, undone_reason text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_center uuid := private.single_center_with_permission('cashbox.manage');
begin
  return query
    select t.id, t.business_date, t.kind, t.method, t.amount_piasters, t.category, t.note, p.receipt_number, s.full_name, te.display_name,
           a.display_name, t.created_at, t.created_by = (select auth.uid()), t.reverses_id is not null, u.note
    from (
      select x.* from public.cashbox_transactions x
      where x.center_id = v_center and x.business_date between p_from and p_to and (p_kind is null or x.kind = p_kind)
        and (p_before_date is null or (x.business_date, x.id) < (p_before_date, p_before_id))
      order by x.business_date desc, x.id desc
      limit least(greatest(coalesce(p_limit, 50), 1), 100)
    ) t
    left join public.payments p on p.center_id = v_center and p.id = t.payment_id
    left join public.students s on s.center_id = v_center and s.id = p.student_id
    left join public.accounts te on te.user_id = t.teacher_user_id
    left join public.accounts a on a.user_id = t.created_by
    left join public.cashbox_transactions u on u.center_id = v_center and u.reverses_id = t.id
    order by t.business_date desc, t.id desc;
end $$;

-- ---------------------------------------------------------------------------
-- Closing and reopening
-- ---------------------------------------------------------------------------
-- p_expected is what the screen showed. When something was recorded since, the
-- close is refused so nobody signs for a figure he did not see.
create function public.close_cash_day(p_date date, p_expected_piasters bigint, p_counted_piasters bigint, p_note text default null) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('cashbox.manage');
  v_note text := nullif(btrim(p_note), '');
  s record;
begin
  if p_date is null or p_expected_piasters is null or p_counted_piasters is null or p_counted_piasters not between 0 and 100000000000
     or char_length(v_note) not between 3 and 200 or p_date > private.center_today(v_center) then
    raise exception 'invalid close' using errcode = 'PT422';
  end if;
  perform pg_advisory_xact_lock(private.cashbox_lock_key(v_center));
  -- The same close sent twice.
  if exists (select 1 from public.cashbox_days d where d.center_id = v_center and d.business_date = p_date
               and d.counted_cash_piasters = p_counted_piasters and d.expected_cash_piasters = p_expected_piasters and d.closed_by = (select auth.uid())) then
    return;
  end if;
  select * into s from private.cash_state(v_center, p_date);
  if s.closed_on >= p_date then raise exception 'that day is closed' using errcode = 'PT409'; end if;
  if s.expected <> p_expected_piasters then raise exception 'the expected cash has changed' using errcode = 'PT409'; end if;
  if p_counted_piasters <> s.expected and v_note is null then raise exception 'a difference needs a note' using errcode = 'PT422'; end if;
  insert into public.cashbox_days (center_id, business_date, from_date, opening_cash_piasters, expected_cash_piasters, counted_cash_piasters,
                                   electronic_piasters, note, closed_by)
  values (v_center, p_date,
          coalesce(s.closed_on + 1, (select min(t.business_date) from public.cashbox_transactions t where t.center_id = v_center and t.business_date <= p_date), p_date),
          s.opening, s.expected, p_counted_piasters, s.electronic, v_note, (select auth.uid()));
  perform private.write_audit(v_center, 'cash.close', 'cash_day', p_date::text,
    jsonb_build_object('expected', s.expected, 'counted', p_counted_piasters));
end $$;

-- The figures of a close before it is made: today, or an earlier open day.
create function public.cash_close_preview(p_date date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('cashbox.manage');
  s record;
begin
  if p_date is null or p_date > private.center_today(v_center) then raise exception 'invalid day' using errcode = 'PT422'; end if;
  select * into s from private.cash_state(v_center, p_date);
  if s.closed_on >= p_date then raise exception 'that day is closed' using errcode = 'PT409'; end if;
  return jsonb_build_object('opening', s.opening, 'cash_in', s.cash_in, 'cash_out', s.cash_out, 'put_in', s.put_in, 'taken_out', s.taken_out,
                            'electronic', s.electronic, 'expected', s.expected);
end $$;

-- Only the last close, only the owner, with a reason. The old figures are kept.
create function public.reopen_cash_day(p_date date, p_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_owned_center();
  d public.cashbox_days%rowtype;
begin
  if coalesce(char_length(btrim(p_reason)), 0) not between 3 and 200 then raise exception 'a reason is needed' using errcode = 'PT422'; end if;
  perform pg_advisory_xact_lock(private.cashbox_lock_key(v_center));
  select * into d from public.cashbox_days x where x.center_id = v_center order by x.business_date desc limit 1;
  if d.business_date is distinct from p_date then raise exception 'only the last close can be opened' using errcode = 'PT409'; end if;
  -- Money taken after the close waits on the next day; counting again would find it twice.
  if exists (select 1 from public.cashbox_transactions t where t.center_id = v_center and t.business_date > private.center_today(v_center)) then
    raise exception 'entries were recorded after the close' using errcode = 'PT409';
  end if;
  insert into public.cashbox_reopenings (center_id, business_date, opening_cash_piasters, expected_cash_piasters, counted_cash_piasters,
                                         electronic_piasters, note, closed_by, closed_at, reason, reopened_by)
  values (v_center, d.business_date, d.opening_cash_piasters, d.expected_cash_piasters, d.counted_cash_piasters,
          d.electronic_piasters, d.note, d.closed_by, d.closed_at, btrim(p_reason), (select auth.uid()));
  delete from public.cashbox_days x where x.center_id = v_center and x.business_date = d.business_date;
  perform private.write_audit(v_center, 'cash.reopen', 'cash_day', p_date::text,
    jsonb_build_object('expected', d.expected_cash_piasters, 'counted', d.counted_cash_piasters));
end $$;

-- Closes, newest first, with the ones that were taken back.
create function public.cash_days(p_before date default null, p_limit integer default 30)
returns table (day date, from_day date, opening bigint, expected bigint, counted bigint, electronic bigint, note text, closed_by text, closed_at timestamptz,
               last boolean, reopened jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_center uuid := private.single_center_with_permission('cashbox.manage');
begin
  return query
    select d.business_date, d.from_date, d.opening_cash_piasters, d.expected_cash_piasters, d.counted_cash_piasters, d.electronic_piasters, d.note,
           a.display_name, d.closed_at, d.business_date = (select max(x.business_date) from public.cashbox_days x where x.center_id = v_center),
           (select coalesce(jsonb_agg(jsonb_build_object('reason', r.reason, 'by', b.display_name, 'at', r.reopened_at, 'counted', r.counted_cash_piasters,
                                                         'expected', r.expected_cash_piasters) order by r.id), '[]')
            from public.cashbox_reopenings r left join public.accounts b on b.user_id = r.reopened_by
            where r.center_id = v_center and r.business_date = d.business_date)
    from public.cashbox_days d left join public.accounts a on a.user_id = d.closed_by
    where d.center_id = v_center and (p_before is null or d.business_date < p_before)
    order by d.business_date desc limit least(greatest(coalesce(p_limit, 30), 1), 100);
end $$;

-- ---------------------------------------------------------------------------
-- Report of a period, from the rollup only
-- ---------------------------------------------------------------------------
create function public.cash_report(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('cashbox.manage');
begin
  if p_from is null or p_to is null or p_to < p_from or p_to > p_from + 366 then raise exception 'invalid period' using errcode = 'PT422'; end if;
  return (
    with s as materialized (
      select x.*, x.in_piasters - x.out_piasters as net from public.cashbox_daily_stats x
      where x.center_id = v_center and x.business_date between p_from and p_to
    ), lines as (
      select case when p_to - p_from > 62 then date_trunc('month', s.business_date)::date else s.business_date end as day,
             sum(s.net) filter (where s.kind in ('payment', 'income')) as income,
             -sum(s.net) filter (where s.kind in ('expense', 'teacher_payout')) as expenses
      from s where s.kind::text <> 'transfer' group by 1
    )
    select jsonb_build_object(
      'collected', coalesce(sum(s.in_piasters) filter (where s.kind = 'payment'), 0),
      'returned', coalesce(sum(s.out_piasters) filter (where s.kind = 'payment'), 0),
      'other_income', coalesce(sum(s.net) filter (where s.kind = 'income'), 0),
      'expenses', coalesce(-sum(s.net) filter (where s.kind = 'expense'), 0),
      'payouts', coalesce(-sum(s.net) filter (where s.kind = 'teacher_payout'), 0),
      'net', coalesce(sum(s.net) filter (where s.kind::text <> 'transfer'), 0),
      'put_in', coalesce(sum(s.net) filter (where s.kind::text = 'transfer' and s.net > 0), 0),
      'taken_out', coalesce(-sum(s.net) filter (where s.kind::text = 'transfer' and s.net < 0), 0),
      'difference', (select coalesce(sum(d.difference_piasters), 0) from public.cashbox_days d
                     where d.center_id = v_center and d.business_date between p_from and p_to),
      'by_month', p_to - p_from > 62,
      'days', (select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'income', coalesce(l.income, 0), 'expenses', coalesce(l.expenses, 0)) order by l.day), '[]') from lines l),
      'methods', (select coalesce(jsonb_agg(jsonb_build_object('method', m.method, 'in', m.i, 'out', m.o) order by m.method), '[]')
                  from (select x.method, sum(x.in_piasters) as i, sum(x.out_piasters) as o from s x where x.kind::text <> 'transfer' group by 1) m),
      'categories', (select coalesce(jsonb_agg(jsonb_build_object('kind', c.kind, 'name', c.category, 'amount', c.amount) order by c.kind, c.amount desc, c.category), '[]')
                     from (select x.kind, x.category, abs(sum(x.net)) as amount from s x where x.kind in ('income', 'expense') group by 1, 2 having sum(x.net) <> 0) c),
      'staff', (select coalesce(jsonb_agg(jsonb_build_object('name', a.display_name, 'in', f.i, 'out', f.o, 'entries', f.n) order by f.i desc, a.display_name), '[]')
                from (select x.created_by, sum(x.in_piasters) as i, sum(x.out_piasters) as o, sum(x.entries) as n from s x where x.kind::text <> 'transfer' group by 1) f
                left join public.accounts a on a.user_id = f.created_by))
    from s);
end $$;

-- ---------------------------------------------------------------------------
-- Proof: rollup = ledger, and every close = the last count + what came after
-- ---------------------------------------------------------------------------
create function private.reconcile_cash(p_center uuid, p_since date) returns table (detail text)
language sql stable security definer set search_path = '' as $$
  with l as (
    select t.business_date, t.kind, t.method, coalesce(t.category, '') as category, t.created_by,
           sum(greatest(t.amount_piasters, 0)) as i, sum(greatest(-t.amount_piasters, 0)) as o, count(*) as n
    from public.cashbox_transactions t where t.center_id = p_center and t.business_date >= p_since group by 1, 2, 3, 4, 5
  ), s as (
    select x.business_date, x.kind, x.method, x.category, x.created_by, x.in_piasters as i, x.out_piasters as o, x.entries::bigint as n
    from public.cashbox_daily_stats x where x.center_id = p_center and x.business_date >= p_since
  )
  select format('day %s %s %s: rollup differs from the cashbox', business_date, kind, method)
  from l full join s using (business_date, kind, method, category, created_by)
  where (l.i, l.o, l.n) is distinct from (s.i, s.o, s.n)
  union all
  select format('close of %s: expected cash differs from its entries', d.business_date)
  from (select x.*, lag(x.business_date) over w as before, lag(x.counted_cash_piasters) over w as counted_before
        from public.cashbox_days x where x.center_id = p_center window w as (order by x.business_date)) d
  where d.business_date >= p_since and (d.opening_cash_piasters <> coalesce(d.counted_before, 0)
    or d.expected_cash_piasters <> d.opening_cash_piasters + (
      select coalesce(sum(t.amount_piasters), 0) from public.cashbox_transactions t
      where t.center_id = p_center and t.method = 'cash' and t.business_date > coalesce(d.before, '-infinity') and t.business_date <= d.business_date))
$$;
revoke all on function private.reconcile_cash(uuid, date) from public;

create or replace procedure private.reconcile_all() language plpgsql as $$
declare
  v_center uuid;
  v_since date := (date_trunc('month', now()) - interval '1 month')::date;
begin
  for v_center in select c.id from public.centers c order by c.id loop
    insert into private.job_problems (job, center_id, detail)
    select 'reconcile', v_center, r.detail
    from (select x.detail from private.reconcile(v_center, v_since) x
          union all select x.detail from private.reconcile_cash(v_center, v_since) x) r limit 100;
    commit;
  end loop;
end $$;
revoke all on procedure private.reconcile_all() from public;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('cash_today', 'save_cash_entry', 'undo_cash_entry', 'cash_entries', 'close_cash_day', 'cash_close_preview',
                      'reopen_cash_day', 'cash_days', 'cash_report') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
