-- In-app notifications, WhatsApp outbox, rollups, month close, platform
-- billing, AI-call groundwork. Workers and RPCs arrive with their modules.

create type public.user_notification_kind as enum ('teacher_invited', 'agreement_changed');
create type public.message_kind as enum ('weekly_report', 'absence_alert', 'subscription_ending', 'subscription_expired');
create type public.outbox_status as enum ('pending', 'sending', 'sent', 'delivered', 'read', 'skipped', 'dead');
create type public.invoice_payment_kind as enum ('payment', 'reversal');
create type public.ai_call_status as enum ('queued', 'in_progress', 'completed', 'failed', 'cancelled');

-- ---------------------------------------------------------------------------
-- In-app notifications (own rows only)
-- ---------------------------------------------------------------------------
create table public.user_notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.accounts (user_id),
  center_id uuid not null references public.centers (id),
  kind public.user_notification_kind not null,
  entity_id uuid not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index user_notifications_user_idx on public.user_notifications (user_id, id desc);
create index user_notifications_center_idx on public.user_notifications (center_id);

create function private.notify_teacher() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.user_notifications (user_id, center_id, kind, entity_id)
  values (new.teacher_user_id, new.center_id,
          case tg_table_name when 'teacher_agreements' then 'agreement_changed' else 'teacher_invited' end::public.user_notification_kind,
          new.id);
  return null;
end $$;
revoke all on function private.notify_teacher() from public;
create trigger teacher_invitations_notify after insert on public.teacher_invitations
  for each row execute function private.notify_teacher();
-- Accepting an invitation is his own act: no notification.
create trigger teacher_agreements_notify after insert on public.teacher_agreements
  for each row when (new.invitation_id is null) execute function private.notify_teacher();

create function public.mark_notifications_read(p_up_to_id bigint) returns void
language sql volatile security definer set search_path = '' as $$
  update public.user_notifications set read_at = now()
  where user_id = (select auth.uid()) and id <= p_up_to_id and read_at is null
$$;
revoke all on function public.mark_notifications_read(bigint) from public, anon;
grant execute on function public.mark_notifications_read(bigint) to authenticated;

-- ---------------------------------------------------------------------------
-- Guardian messages. No phone and no text here: both are read at send time,
-- after the consent check.
-- ---------------------------------------------------------------------------
create table public.message_templates (
  id uuid primary key default gen_random_uuid(),
  kind public.message_kind not null,
  provider_name text not null check (provider_name ~ '^[a-z0-9_]+$' and char_length(provider_name) <= 512),
  language text not null default 'ar',
  body text not null check (char_length(body) between 1 and 1024),
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (provider_name, language)
);
create unique index message_templates_active on public.message_templates (kind, language) where approved_at is not null;

create table public.notification_outbox (
  id uuid not null default gen_random_uuid(),
  created_at timestamptz not null default now(),
  center_id uuid not null,
  student_id uuid not null,
  guardian_contact_id uuid not null,
  kind public.message_kind not null,
  entity_id uuid, -- session or subscription it is about
  period_start date, -- weekly report
  status public.outbox_status not null default 'pending',
  attempts smallint not null default 0,
  next_attempt_at timestamptz not null default now(),
  provider_message_id text,
  error_code text check (char_length(error_code) <= 100),
  cost_piasters bigint check (cost_piasters >= 0),
  sent_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (id, created_at),
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, guardian_contact_id) references public.guardian_contacts (center_id, id)
) partition by range (created_at);
create index notification_outbox_due_idx on public.notification_outbox (next_attempt_at) where status = 'pending';
create index notification_outbox_list_idx on public.notification_outbox (center_id, created_at desc, id);
create index notification_outbox_student_idx on public.notification_outbox (center_id, student_id);
create index notification_outbox_guardian_idx on public.notification_outbox (center_id, guardian_contact_id);
create index notification_outbox_provider_idx on public.notification_outbox (provider_message_id) where provider_message_id is not null;
select private.ensure_monthly_partitions('notification_outbox', 3);

-- A partitioned table cannot hold a global unique key, so "never twice" is here.
create table private.outbox_dedupe (
  dedupe_key text primary key,
  created_at timestamptz not null default now()
);

select cron.schedule('ensure-monthly-partitions', '17 2 * * *',
  $$select private.ensure_monthly_partitions(t, 3) from unnest(array['audit_log', 'attendance', 'notification_outbox']) t$$);

-- ---------------------------------------------------------------------------
-- Rollups (rebuilt from the ledgers) and month close (frozen)
-- ---------------------------------------------------------------------------
create table public.center_daily_stats (
  center_id uuid not null references public.centers (id),
  business_date date not null,
  sessions_count integer not null default 0,
  present_count integer not null default 0,
  absent_count integer not null default 0,
  new_students integer not null default 0,
  new_subscriptions integer not null default 0,
  collected_piasters bigint not null default 0, -- net of voids and refunds
  expenses_piasters bigint not null default 0,
  updated_at timestamptz not null default now(),
  primary key (center_id, business_date)
);

create table public.teacher_monthly_stats (
  center_id uuid not null,
  month date not null check (extract(day from month) = 1),
  teacher_user_id uuid not null,
  package_students integer not null default 0,
  subscription_students integer not null default 0,
  per_session_students integer not null default 0,
  present_count integer not null default 0,
  gross_piasters bigint not null default 0,
  teacher_piasters bigint not null default 0,
  center_piasters bigint not null default 0,
  pending_piasters bigint not null default 0,
  paid_out_piasters bigint not null default 0,
  updated_at timestamptz not null default now(),
  primary key (center_id, month, teacher_user_id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id),
  constraint teacher_monthly_stats_total check (gross_piasters = teacher_piasters + center_piasters + pending_piasters)
);
create index teacher_monthly_stats_teacher_idx on public.teacher_monthly_stats (center_id, teacher_user_id, month desc);

create table public.monthly_closings (
  center_id uuid not null references public.centers (id),
  month date not null check (extract(day from month) = 1),
  closed_by uuid not null,
  closed_at timestamptz not null default now(),
  primary key (center_id, month)
);
create trigger monthly_closings_immutable before update or delete on public.monthly_closings
  for each row execute function private.forbid_change();

-- Money rows are always dated today, so once a finished month is closed nothing
-- can land in it; and the stats of a closed month are frozen.
create function private.guard_month_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.month >= date_trunc('month', private.center_today(new.center_id))::date then
    raise exception 'the month has not ended' using errcode = 'PT409';
  end if;
  return new;
end $$;
revoke all on function private.guard_month_close() from public;
create trigger monthly_closings_ended before insert on public.monthly_closings
  for each row execute function private.guard_month_close();

create function private.guard_closed_stats() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r public.teacher_monthly_stats%rowtype;
begin
  if tg_op = 'DELETE' then r := old; else r := new; end if;
  if exists (select 1 from public.monthly_closings c where c.center_id = r.center_id and c.month = r.month)
     or (tg_op = 'UPDATE' and (new.center_id, new.month, new.teacher_user_id)
                              is distinct from (old.center_id, old.month, old.teacher_user_id)) then
    raise exception 'the month is closed' using errcode = 'PT409';
  end if;
  return r;
end $$;
revoke all on function private.guard_closed_stats() from public;
create trigger teacher_monthly_stats_frozen before insert or update or delete on public.teacher_monthly_stats
  for each row execute function private.guard_closed_stats();

-- ---------------------------------------------------------------------------
-- Platform billing
-- ---------------------------------------------------------------------------
create table public.platform_plans (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (char_length(btrim(name)) between 2 and 60),
  created_by uuid,
  created_at timestamptz not null default now(),
  archived_at timestamptz
);

create table public.platform_plan_versions (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.platform_plans (id),
  whatsapp_piasters bigint not null default 0 check (whatsapp_piasters >= 0), -- per message
  ai_call_piasters bigint not null default 0 check (ai_call_piasters >= 0),   -- per call
  valid_from timestamptz not null default now(),
  valid_to timestamptz,
  created_by uuid,
  constraint platform_plan_versions_period check (valid_to is null or valid_to >= valid_from)
);
create unique index platform_plan_versions_current on public.platform_plan_versions (plan_id) where valid_to is null;
create index platform_plan_versions_plan_idx on public.platform_plan_versions (plan_id);
create trigger platform_plan_versions_guard before update or delete on public.platform_plan_versions
  for each row execute function private.guard_versioned_row();

-- unit price applies to the subscriptions after the first `above` ones.
create table public.platform_plan_tiers (
  plan_version_id uuid not null references public.platform_plan_versions (id),
  above integer not null check (above >= 0),
  unit_piasters bigint not null check (unit_piasters between 0 and 10000000),
  primary key (plan_version_id, above)
);
create trigger platform_plan_tiers_immutable before update or delete on public.platform_plan_tiers
  for each row execute function private.forbid_change();

create function private.tiered_amount(p_plan_version_id uuid, p_count integer) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(least(p_count, t.next_above) - t.above, 0)::bigint * t.unit_piasters), 0)::bigint
  from (select above, unit_piasters, coalesce(lead(above) over (order by above), 2147483647) as next_above
        from public.platform_plan_tiers where plan_version_id = p_plan_version_id) t
$$;
revoke all on function private.tiered_amount(uuid, integer) from public;

-- Append-only: the latest row at month close wins.
create table public.center_plans (
  id bigint generated always as identity primary key,
  center_id uuid not null references public.centers (id),
  plan_id uuid not null references public.platform_plans (id),
  discount_bp integer not null default 0 check (discount_bp between 0 and 10000),
  created_by uuid,
  created_at timestamptz not null default now()
);
create index center_plans_center_idx on public.center_plans (center_id, id desc);
create index center_plans_plan_idx on public.center_plans (plan_id);
create trigger center_plans_immutable before update or delete on public.center_plans
  for each row execute function private.forbid_change();

-- A (student, subject) pair is billed at most once a month: the primary key.
create table public.billing_usage (
  center_id uuid not null,
  month date not null check (extract(day from month) = 1),
  student_id uuid not null,
  subject_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (center_id, month, student_id, subject_id),
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id)
);
create index billing_usage_student_idx on public.billing_usage (center_id, student_id);
create index billing_usage_subject_idx on public.billing_usage (center_id, subject_id);
create trigger billing_usage_immutable before update or delete on public.billing_usage
  for each row execute function private.forbid_change();

create table public.platform_invoices (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null references public.centers (id),
  month date not null check (extract(day from month) = 1),
  invoice_seq bigint not null unique check (invoice_seq > 0),
  plan_version_id uuid not null references public.platform_plan_versions (id),
  subscriptions_count integer not null check (subscriptions_count >= 0),
  subscriptions_piasters bigint not null check (subscriptions_piasters >= 0),
  whatsapp_count integer not null default 0 check (whatsapp_count >= 0),
  whatsapp_piasters bigint not null default 0 check (whatsapp_piasters >= 0),
  ai_call_count integer not null default 0 check (ai_call_count >= 0),
  ai_call_piasters bigint not null default 0 check (ai_call_piasters >= 0),
  discount_piasters bigint not null default 0 check (discount_piasters >= 0),
  total_piasters bigint not null check (total_piasters >= 0),
  due_on date not null,
  issued_at timestamptz not null default now(),
  unique (center_id, month),
  unique (center_id, id),
  constraint platform_invoices_total check (
    total_piasters = subscriptions_piasters + whatsapp_piasters + ai_call_piasters - discount_piasters)
);
create index platform_invoices_month_idx on public.platform_invoices (month desc, id);
create index platform_invoices_version_idx on public.platform_invoices (plan_version_id);
create trigger platform_invoices_immutable before update or delete on public.platform_invoices
  for each row execute function private.forbid_change();

-- Paid / overdue is derived from these rows and due_on.
create table public.platform_invoice_payments (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  invoice_id uuid not null,
  kind public.invoice_payment_kind not null default 'payment',
  amount_piasters bigint not null,
  method public.payment_method not null,
  note text check (char_length(btrim(note)) between 1 and 200),
  request_id uuid not null unique,
  recorded_by uuid not null,
  recorded_at timestamptz not null default now(),
  foreign key (center_id, invoice_id) references public.platform_invoices (center_id, id),
  constraint platform_invoice_payments_sign check (
    amount_piasters <> 0 and (kind = 'payment') = (amount_piasters > 0) and (kind = 'payment' or note is not null))
);
create index platform_invoice_payments_idx on public.platform_invoice_payments (center_id, invoice_id);
create trigger platform_invoice_payments_immutable before update or delete on public.platform_invoice_payments
  for each row execute function private.forbid_change();

-- ---------------------------------------------------------------------------
-- AI calls: schema only (CLAUDE.md §13). Consent is guardian_consents, channel
-- 'ai_call'. No code writes here and the feature flag is off.
-- ---------------------------------------------------------------------------
create table public.ai_call_jobs (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  student_id uuid not null,
  guardian_contact_id uuid not null,
  status public.ai_call_status not null default 'queued',
  duration_seconds integer check (duration_seconds >= 0),
  cost_piasters bigint check (cost_piasters >= 0),
  created_by uuid,
  created_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (center_id, id),
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, guardian_contact_id) references public.guardian_contacts (center_id, id)
);
create index ai_call_jobs_student_idx on public.ai_call_jobs (center_id, student_id);
create index ai_call_jobs_guardian_idx on public.ai_call_jobs (center_id, guardian_contact_id);

create table public.ai_call_summaries (
  job_id uuid primary key,
  center_id uuid not null,
  summary text not null check (char_length(summary) between 1 and 4000),
  created_at timestamptz not null default now(),
  foreign key (center_id, job_id) references public.ai_call_jobs (center_id, id)
);
create index ai_call_summaries_job_idx on public.ai_call_summaries (center_id, job_id);

-- ---------------------------------------------------------------------------
-- RLS (read only)
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['user_notifications', 'message_templates', 'notification_outbox', 'center_daily_stats',
    'teacher_monthly_stats', 'monthly_closings', 'platform_plans', 'platform_plan_versions', 'platform_plan_tiers',
    'center_plans', 'billing_usage', 'platform_invoices', 'platform_invoice_payments', 'ai_call_jobs', 'ai_call_summaries'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
revoke update, delete, truncate on public.monthly_closings, public.platform_plan_versions, public.platform_plan_tiers,
  public.center_plans, public.billing_usage, public.platform_invoices, public.platform_invoice_payments from service_role;
revoke truncate on public.teacher_monthly_stats from service_role;

create policy user_notifications_select on public.user_notifications for select to authenticated using (
  user_id = (select auth.uid())
);
create policy message_templates_select on public.message_templates for select to authenticated using (
  (select private.is_platform_admin()) or exists (select private.centers_with_permission('guardians.manage'))
);
create policy notification_outbox_select on public.notification_outbox for select to authenticated using (
  center_id in (select private.centers_with_permission('guardians.manage'))
);
create policy center_daily_stats_select on public.center_daily_stats for select to authenticated using (
  center_id in (select private.centers_with_permission('reports.view'))
);
create policy teacher_monthly_stats_select on public.teacher_monthly_stats for select to authenticated using (
  center_id in (select private.centers_with_permission('accounting.view'))
  or teacher_user_id = (select private.my_teacher_id())
);
create policy monthly_closings_select on public.monthly_closings for select to authenticated using (
  center_id in (select private.centers_with_permission('accounting.view'))
);
create policy platform_plans_select on public.platform_plans for select to authenticated using ((select private.is_platform_admin()));
create policy platform_plan_versions_select on public.platform_plan_versions for select to authenticated using ((select private.is_platform_admin()));
create policy platform_plan_tiers_select on public.platform_plan_tiers for select to authenticated using ((select private.is_platform_admin()));
create policy center_plans_select on public.center_plans for select to authenticated using ((select private.is_platform_admin()));
-- Lists students, so the owner only; the admin sees counts on the invoice.
create policy billing_usage_select on public.billing_usage for select to authenticated using (
  center_id in (select private.my_owned_center_ids())
);
create policy platform_invoices_select on public.platform_invoices for select to authenticated using (
  (select private.is_platform_admin()) or center_id in (select private.my_owned_center_ids())
);
create policy platform_invoice_payments_select on public.platform_invoice_payments for select to authenticated using (
  (select private.is_platform_admin()) or center_id in (select private.my_owned_center_ids())
);
create policy ai_call_jobs_select on public.ai_call_jobs for select to authenticated using (
  center_id in (select private.centers_with_permission('guardians.manage'))
);
create policy ai_call_summaries_select on public.ai_call_summaries for select to authenticated using (
  center_id in (select private.centers_with_permission('guardians.manage'))
);
