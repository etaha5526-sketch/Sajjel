-- Money: subscriptions, payments (with receipt numbers), revenue allocations,
-- cashbox. Integer piasters only.
--
-- * payments, revenue_allocations, cashbox_transactions and cashbox_days are
--   append-only; a mistake is corrected by a reversing row.
-- * A deferred check makes every payment equal its allocations and its cashbox
--   entry at commit, so the three ledgers cannot drift apart.
-- * Clients only SELECT; writes go through the RPCs of the next migration.

create type public.subscription_kind as enum ('package', 'session_bundle', 'monthly', 'per_session');
create type public.payment_kind as enum ('payment', 'void', 'refund');
create type public.payment_method as enum ('cash', 'wallet', 'bank', 'other');
create type public.allocation_entry as enum ('collect', 'reverse', 'share_resolved');
create type public.cashbox_kind as enum ('payment', 'income', 'expense', 'teacher_payout');

-- ---------------------------------------------------------------------------
-- Subscriptions: what the student bought. A per-session purchase is a
-- one-session subscription for that day, so everything owed lives in one place.
-- ---------------------------------------------------------------------------
create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  student_id uuid not null,
  kind public.subscription_kind not null,
  subject_id uuid,          -- null for a package
  subject_price_id uuid,    -- the exact price row sold
  package_version_id uuid,  -- the exact package terms sold
  list_price_piasters bigint not null check (list_price_piasters between 0 and 100000000),
  discount_piasters bigint not null default 0,
  discount_reason text check (char_length(btrim(discount_reason)) between 3 and 200),
  price_piasters bigint not null generated always as (list_price_piasters - discount_piasters) stored,
  paid_piasters bigint not null default 0, -- net of voids and refunds
  starts_on date not null,
  ends_on date not null,    -- inclusive, center timezone
  sessions_total integer check (sessions_total > 0),
  sessions_used integer not null default 0,
  request_id uuid not null, -- idempotency key from the client
  created_by uuid,
  created_at timestamptz not null default now(),
  cancelled_by uuid,
  cancelled_at timestamptz,
  cancel_reason text check (char_length(btrim(cancel_reason)) between 3 and 200),
  unique (center_id, id),
  unique (center_id, request_id),
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, subject_price_id) references public.subject_prices (center_id, id),
  foreign key (center_id, package_version_id) references public.package_versions (center_id, id),
  constraint subscriptions_shape check (
    case when kind = 'package'
         then package_version_id is not null and subject_id is null and subject_price_id is null
         else package_version_id is null and subject_id is not null and subject_price_id is not null end),
  constraint subscriptions_sessions check (
    (kind in ('session_bundle', 'per_session')) = (sessions_total is not null)
    and sessions_used >= 0 and (sessions_total is null or sessions_used <= sessions_total)),
  constraint subscriptions_period check (ends_on >= starts_on),
  constraint subscriptions_discount check (
    discount_piasters between 0 and list_price_piasters and (discount_piasters > 0) = (discount_reason is not null)),
  constraint subscriptions_paid check (paid_piasters between 0 and list_price_piasters - discount_piasters),
  constraint subscriptions_cancel check ((cancelled_at is null) = (cancel_reason is null))
);
create unique index subscriptions_one_monthly on public.subscriptions (student_id, subject_id, starts_on)
  where kind = 'monthly' and cancelled_at is null;
create index subscriptions_student_idx on public.subscriptions (center_id, student_id, ends_on desc);
create index subscriptions_list_idx on public.subscriptions (center_id, created_at desc, id);
create index subscriptions_ending_idx on public.subscriptions (center_id, ends_on) where cancelled_at is null;
create index subscriptions_unpaid_idx on public.subscriptions (center_id, student_id)
  where cancelled_at is null and paid_piasters < list_price_piasters - discount_piasters;
create index subscriptions_subject_idx on public.subscriptions (center_id, subject_id, ends_on desc);
create index subscriptions_price_idx on public.subscriptions (center_id, subject_price_id);
create index subscriptions_package_idx on public.subscriptions (center_id, package_version_id, ends_on desc);

-- Terms never change after the sale; only usage, paid amount and one cancellation.
-- price_piasters is generated, so it is still null in a BEFORE trigger; its inputs are checked.
create function private.guard_subscription() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.cancelled_at is null
     and to_jsonb(new) - '{price_piasters,sessions_used,paid_piasters,cancelled_at,cancelled_by,cancel_reason}'::text[]
       = to_jsonb(old) - '{price_piasters,sessions_used,paid_piasters,cancelled_at,cancelled_by,cancel_reason}'::text[] then
    return new;
  end if;
  -- A cancelled subscription can still get the rest of its money back.
  if tg_op = 'UPDATE' and new.paid_piasters < old.paid_piasters
     and to_jsonb(new) - '{price_piasters,paid_piasters}'::text[] = to_jsonb(old) - '{price_piasters,paid_piasters}'::text[] then
    return new;
  end if;
  raise exception 'subscription terms cannot be changed' using errcode = 'PT403';
end $$;
revoke all on function private.guard_subscription() from public;
create trigger subscriptions_guard before update or delete on public.subscriptions
  for each row execute function private.guard_subscription();

-- A subject students have paid for cannot disappear under them.
create function private.guard_subject_archive() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_today date := private.center_today(new.center_id);
begin
  if exists (select 1 from public.subscriptions s
             where s.center_id = new.center_id and s.subject_id = new.id
               and s.kind <> 'per_session' and s.cancelled_at is null and s.ends_on >= v_today
               and (s.sessions_total is null or s.sessions_used < s.sessions_total))
     or exists (select 1 from public.package_subjects ps
                join public.subscriptions s on s.center_id = ps.center_id and s.package_version_id = ps.package_version_id
                where ps.center_id = new.center_id and ps.subject_id = new.id
                  and s.cancelled_at is null and s.ends_on >= v_today) then
    raise exception 'subject has active subscriptions' using errcode = 'PT409';
  end if;
  return new;
end $$;
revoke all on function private.guard_subject_archive() from public;
create trigger subjects_archive_guard before update of deleted_at on public.subjects
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function private.guard_subject_archive();

-- ---------------------------------------------------------------------------
-- Payments. Each row carries its own gapless receipt number per center and year.
-- ---------------------------------------------------------------------------
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  student_id uuid not null,
  subscription_id uuid not null,
  kind public.payment_kind not null,
  amount_piasters bigint not null, -- negative for void and refund
  method public.payment_method not null,
  business_date date not null,     -- center timezone
  receipt_year integer not null,
  receipt_seq bigint not null check (receipt_seq > 0),
  receipt_number text not null generated always as (receipt_year::text || '-' || receipt_seq::text) stored,
  reverses_payment_id uuid,
  reason text check (char_length(btrim(reason)) between 3 and 200),
  request_id uuid not null,
  collected_by uuid not null,
  created_at timestamptz not null default now(),
  unique (center_id, id),
  unique (center_id, request_id),
  unique (center_id, receipt_year, receipt_seq),
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, subscription_id) references public.subscriptions (center_id, id),
  foreign key (center_id, reverses_payment_id) references public.payments (center_id, id),
  constraint payments_shape check (
    case when kind = 'payment' then amount_piasters > 0 and reverses_payment_id is null and reason is null
         else amount_piasters < 0 and reverses_payment_id is not null and reason is not null end)
);
create unique index payments_one_void on public.payments (reverses_payment_id) where kind = 'void';
create index payments_date_idx on public.payments (center_id, business_date desc, id);
create index payments_student_idx on public.payments (center_id, student_id, created_at desc);
create index payments_subscription_idx on public.payments (center_id, subscription_id);
create index payments_reverses_idx on public.payments (center_id, reverses_payment_id);
create trigger payments_immutable before update or delete on public.payments
  for each row execute function private.forbid_change();

-- ---------------------------------------------------------------------------
-- Revenue allocations: who earned what from each payment.
-- pending = the teacher has no agreed share yet; a later 'share_resolved' row
-- moves it to teacher and center.
-- ---------------------------------------------------------------------------
create table public.revenue_allocations (
  id bigint generated always as identity primary key,
  center_id uuid not null,
  payment_id uuid not null,        -- the payment, void or refund that wrote the row
  origin_payment_id uuid not null, -- the original payment
  entry public.allocation_entry not null,
  subject_id uuid not null,
  teacher_user_id uuid,            -- null: the subject had no teacher
  agreement_id uuid,
  teacher_share_bp integer,
  gross_piasters bigint not null,
  teacher_piasters bigint not null,
  center_piasters bigint not null,
  pending_piasters bigint not null default 0,
  business_date date not null,
  created_at timestamptz not null default now(),
  foreign key (center_id, payment_id) references public.payments (center_id, id),
  foreign key (center_id, origin_payment_id) references public.payments (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id),
  foreign key (center_id, agreement_id) references public.teacher_agreements (center_id, id),
  constraint revenue_allocations_total check (gross_piasters = teacher_piasters + center_piasters + pending_piasters),
  constraint revenue_allocations_teacher check (
    teacher_user_id is not null or (teacher_piasters = 0 and pending_piasters = 0))
);
create index revenue_allocations_teacher_idx on public.revenue_allocations (center_id, teacher_user_id, business_date);
create index revenue_allocations_date_idx on public.revenue_allocations (center_id, business_date);
create index revenue_allocations_payment_idx on public.revenue_allocations (center_id, payment_id);
create index revenue_allocations_origin_idx on public.revenue_allocations (center_id, origin_payment_id);
create index revenue_allocations_subject_idx on public.revenue_allocations (center_id, subject_id, business_date);
create index revenue_allocations_agreement_idx on public.revenue_allocations (center_id, agreement_id);
create index revenue_allocations_pending_idx on public.revenue_allocations (center_id, teacher_user_id, origin_payment_id)
  where pending_piasters <> 0;
create trigger revenue_allocations_immutable before update or delete on public.revenue_allocations
  for each row execute function private.forbid_change();

-- ---------------------------------------------------------------------------
-- Cashbox
-- ---------------------------------------------------------------------------
create table public.cashbox_transactions (
  id bigint generated always as identity primary key,
  center_id uuid not null references public.centers (id),
  business_date date not null,
  kind public.cashbox_kind not null,
  method public.payment_method not null,
  amount_piasters bigint not null check (amount_piasters <> 0), -- in > 0, out < 0
  payment_id uuid,
  teacher_user_id uuid,
  category text check (char_length(btrim(category)) between 2 and 60),
  note text check (char_length(btrim(note)) between 1 and 200),
  reverses_id bigint,
  created_by uuid not null,
  created_at timestamptz not null default now(),
  unique (center_id, id),
  foreign key (center_id, payment_id) references public.payments (center_id, id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id),
  foreign key (center_id, reverses_id) references public.cashbox_transactions (center_id, id),
  constraint cashbox_transactions_links check (
    (kind = 'payment') = (payment_id is not null) and (kind = 'teacher_payout') = (teacher_user_id is not null)),
  constraint cashbox_transactions_sign check (
    kind = 'payment' or (kind = 'income') = ((amount_piasters > 0) = (reverses_id is null)))
);
create index cashbox_transactions_date_idx on public.cashbox_transactions (center_id, business_date desc, id desc);
create unique index cashbox_transactions_payment_idx on public.cashbox_transactions (center_id, payment_id);
create index cashbox_transactions_teacher_idx on public.cashbox_transactions (center_id, teacher_user_id, business_date);
create unique index cashbox_transactions_reverses_idx on public.cashbox_transactions (center_id, reverses_id);
create trigger cashbox_transactions_immutable before update or delete on public.cashbox_transactions
  for each row execute function private.forbid_change();

-- One row per CLOSED day (the closing RPC comes with the cashbox module).
create table public.cashbox_days (
  center_id uuid not null references public.centers (id),
  business_date date not null,
  opening_cash_piasters bigint not null,
  expected_cash_piasters bigint not null,
  counted_cash_piasters bigint not null check (counted_cash_piasters >= 0),
  difference_piasters bigint not null generated always as (counted_cash_piasters - expected_cash_piasters) stored,
  electronic_piasters bigint not null,
  closed_by uuid not null,
  closed_at timestamptz not null default now(),
  primary key (center_id, business_date)
);
create trigger cashbox_days_immutable before update or delete on public.cashbox_days
  for each row execute function private.forbid_change();

-- Posting takes this lock shared, closing takes it exclusively, so no entry
-- slips into a day while it is being closed.
create function private.cashbox_lock_key(p_center_id uuid) returns bigint
language sql immutable set search_path = '' as $$
  select hashtextextended('cashbox:' || p_center_id::text, 0)
$$;
revoke all on function private.cashbox_lock_key(uuid) from public;

create function private.guard_cashbox_day() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock_shared(private.cashbox_lock_key(new.center_id));
  if exists (select 1 from public.cashbox_days d
             where d.center_id = new.center_id and d.business_date >= new.business_date) then
    raise exception 'cashbox day is closed' using errcode = 'PT409';
  end if;
  return new;
end $$;
revoke all on function private.guard_cashbox_day() from public;
create trigger cashbox_transactions_open_day before insert on public.cashbox_transactions
  for each row execute function private.guard_cashbox_day();

-- ---------------------------------------------------------------------------
-- Ledgers must agree when the transaction commits
-- ---------------------------------------------------------------------------
create function private.check_payment_posted() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select coalesce(sum(a.gross_piasters), 0) from public.revenue_allocations a
      where a.center_id = new.center_id and a.payment_id = new.id) <> new.amount_piasters
     or (select coalesce(sum(c.amount_piasters), 0) from public.cashbox_transactions c
         where c.center_id = new.center_id and c.payment_id = new.id) <> new.amount_piasters then
    raise exception 'payment is not fully posted' using errcode = 'PT422';
  end if;
  return null;
end $$;
revoke all on function private.check_payment_posted() from public;
create constraint trigger payments_posted after insert on public.payments
  deferrable initially deferred for each row execute function private.check_payment_posted();

-- ---------------------------------------------------------------------------
-- RLS (read only). Teachers get their dues from a report RPC, never raw rows;
-- the admin has no access to a center's money (matrix §5).
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['subscriptions', 'payments', 'revenue_allocations', 'cashbox_transactions', 'cashbox_days'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

-- TRUNCATE skips row triggers, so no API role may hold it (or any rewrite
-- privilege) on history tables, including the earlier ones.
revoke insert, update, delete, truncate on public.subscriptions, public.payments, public.revenue_allocations,
  public.cashbox_transactions, public.cashbox_days from service_role;
revoke update, delete, truncate on public.audit_log, public.subject_prices, public.package_versions,
  public.package_subjects, public.teacher_invitation_terms, public.teacher_agreements,
  public.guardian_consents from service_role;

create policy subscriptions_select on public.subscriptions for select to authenticated using (
  center_id in (select private.centers_with_permission('payments.collect'))
  or center_id in (select private.centers_with_permission('payments.void'))
  or center_id in (select private.centers_with_permission('accounting.view'))
  or student_id = (select private.my_student_id())
);
create policy payments_select on public.payments for select to authenticated using (
  center_id in (select private.centers_with_permission('payments.collect'))
  or center_id in (select private.centers_with_permission('payments.void'))
  or center_id in (select private.centers_with_permission('receipts.print'))
  or center_id in (select private.centers_with_permission('accounting.view'))
  or student_id = (select private.my_student_id())
);
create policy revenue_allocations_select on public.revenue_allocations for select to authenticated using (
  center_id in (select private.centers_with_permission('accounting.view'))
);
create policy cashbox_transactions_select on public.cashbox_transactions for select to authenticated using (
  center_id in (select private.centers_with_permission('cashbox.manage'))
);
create policy cashbox_days_select on public.cashbox_days for select to authenticated using (
  center_id in (select private.centers_with_permission('cashbox.manage'))
);
