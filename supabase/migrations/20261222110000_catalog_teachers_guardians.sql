-- Catalog (subjects, prices, packages), teacher invitations and agreements,
-- enrollments, guardians and their consents.
--
-- * Tenant integrity: child rows point at (center_id, id), so a row can never
--   reference another center's data even if a function had a bug.
-- * No direct writes: clients only SELECT; every write goes through an RPC.
-- * History is never rewritten: prices and package versions are closed, not
--   edited; agreements and consents are append-only.
-- * Shares are basis points (10000 = 100%); money is piasters.

create type public.price_model as enum ('per_session', 'session_bundle', 'monthly');
create type public.invitation_status as enum ('pending', 'accepted', 'rejected', 'cancelled', 'expired');
create type public.guardian_relation as enum ('father', 'mother', 'other');
create type public.consent_channel as enum ('whatsapp', 'ai_call');
create type public.consent_method as enum ('paper', 'verbal', 'message_reply');

-- ---------------------------------------------------------------------------
-- Immutability
-- ---------------------------------------------------------------------------
create function private.forbid_change() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception '% is append-only', tg_table_name using errcode = 'PT403';
end $$;
revoke all on function private.forbid_change() from public;

-- Versioned rows: the only allowed change is closing an open row once.
create function private.guard_versioned_row() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.valid_to is null and new.valid_to is not null
     and to_jsonb(new) - 'valid_to' = to_jsonb(old) - 'valid_to' then
    return new;
  end if;
  raise exception '% history cannot be changed', tg_table_name using errcode = 'PT403';
end $$;
revoke all on function private.guard_versioned_row() from public;

create trigger audit_log_immutable before update or delete on public.audit_log
  for each row execute function private.forbid_change();

-- ---------------------------------------------------------------------------
-- Students: composite key for tenant-safe references, opaque QR token
-- ---------------------------------------------------------------------------
alter table public.students
  add constraint students_center_id_key unique (center_id, id),
  add column qr_token text not null unique
    default replace(gen_random_uuid()::text, '-', '') check (qr_token ~ '^[0-9a-f]{32}$');

-- ---------------------------------------------------------------------------
-- Subjects and prices
-- ---------------------------------------------------------------------------
create table public.subjects (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null references public.centers (id),
  name text not null check (char_length(btrim(name)) between 2 and 80),
  grade text check (grade is null or char_length(btrim(grade)) between 1 and 60),
  teacher_user_id uuid, -- null: no teacher assigned yet
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (center_id, id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id)
);
create unique index subjects_active_name on public.subjects
  (center_id, lower(name), coalesce(grade, ''), teacher_user_id) nulls not distinct where deleted_at is null;
create index subjects_teacher_idx on public.subjects (teacher_user_id, center_id);
create index subjects_center_teacher_idx on public.subjects (center_id, teacher_user_id);
create trigger subjects_touch before update on public.subjects
  for each row execute function private.touch_updated();

create table public.subject_prices (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  subject_id uuid not null,
  model public.price_model not null,
  amount_piasters bigint not null check (amount_piasters between 0 and 100000000),
  sessions_count integer check (sessions_count between 1 and 200),
  validity_days integer check (validity_days between 1 and 366),
  valid_from timestamptz not null default now(),
  valid_to timestamptz,
  created_by uuid,
  unique (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  constraint subject_prices_shape check (
    case when model = 'session_bundle' then sessions_count is not null and validity_days is not null
         else sessions_count is null and validity_days is null end),
  constraint subject_prices_period check (valid_to is null or valid_to >= valid_from)
);
comment on table public.subject_prices is 'Price history. Open row = current price; subscriptions keep the row they were sold with.';
create unique index subject_prices_current on public.subject_prices
  (subject_id, model, sessions_count) nulls not distinct where valid_to is null;
create index subject_prices_subject_idx on public.subject_prices (center_id, subject_id);
create trigger subject_prices_guard before update or delete on public.subject_prices
  for each row execute function private.guard_versioned_row();

-- ---------------------------------------------------------------------------
-- Packages: name is mutable, commercial terms are versioned
-- ---------------------------------------------------------------------------
create table public.packages (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null references public.centers (id),
  name text not null check (char_length(btrim(name)) between 2 and 80),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (center_id, id)
);
create unique index packages_active_name on public.packages (center_id, lower(name)) where deleted_at is null;
create trigger packages_touch before update on public.packages
  for each row execute function private.touch_updated();

create table public.package_versions (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  package_id uuid not null,
  price_piasters bigint not null check (price_piasters between 0 and 100000000),
  validity_days integer not null check (validity_days between 1 and 366),
  valid_from timestamptz not null default now(),
  valid_to timestamptz,
  created_by uuid,
  unique (center_id, id),
  foreign key (center_id, package_id) references public.packages (center_id, id),
  constraint package_versions_period check (valid_to is null or valid_to >= valid_from)
);
create unique index package_versions_current on public.package_versions (package_id) where valid_to is null;
create index package_versions_package_idx on public.package_versions (center_id, package_id);
create trigger package_versions_guard before update or delete on public.package_versions
  for each row execute function private.guard_versioned_row();

create table public.package_subjects (
  package_version_id uuid not null,
  subject_id uuid not null,
  center_id uuid not null,
  share_bp integer not null check (share_bp between 1 and 10000),
  primary key (package_version_id, subject_id),
  foreign key (center_id, package_version_id) references public.package_versions (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id)
);
create index package_subjects_version_idx on public.package_subjects (center_id, package_version_id);
create index package_subjects_subject_idx on public.package_subjects (center_id, subject_id);
create trigger package_subjects_immutable before update or delete on public.package_subjects
  for each row execute function private.forbid_change();

-- The split must total exactly 100% when the transaction commits.
create function private.check_package_split() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_version uuid := (case when tg_table_name = 'package_versions'
                                then to_jsonb(new) ->> 'id' else to_jsonb(new) ->> 'package_version_id' end)::uuid;
begin
  if (select coalesce(sum(ps.share_bp), 0) from public.package_subjects ps
      where ps.package_version_id = v_version) <> 10000 then
    raise exception 'package split must total 100%%' using errcode = 'PT422';
  end if;
  return null;
end $$;
revoke all on function private.check_package_split() from public;
create constraint trigger package_versions_split after insert on public.package_versions
  deferrable initially deferred for each row execute function private.check_package_split();
create constraint trigger package_subjects_split after insert on public.package_subjects
  deferrable initially deferred for each row execute function private.check_package_split();

-- ---------------------------------------------------------------------------
-- Teacher invitations and agreements
-- ---------------------------------------------------------------------------
create table public.teacher_invitations (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null references public.centers (id),
  teacher_user_id uuid not null references public.teachers (user_id),
  -- Snapshots: neither side may read the other's row before acceptance.
  center_name text not null,
  teacher_name text not null,
  status public.invitation_status not null default 'pending',
  expires_at timestamptz not null default now() + interval '14 days',
  created_by uuid,
  created_at timestamptz not null default now(),
  responded_by uuid,
  responded_at timestamptz,
  unique (center_id, id),
  constraint teacher_invitations_response check ((status = 'pending') = (responded_at is null))
);
create unique index teacher_invitations_one_pending on public.teacher_invitations (center_id, teacher_user_id)
  where status = 'pending';
create index teacher_invitations_center_idx on public.teacher_invitations (center_id, created_at desc, id);
create index teacher_invitations_teacher_idx on public.teacher_invitations (teacher_user_id, created_at desc);
create index teacher_invitations_expiry_idx on public.teacher_invitations (expires_at) where status = 'pending';

-- Separate table: staff who may invite must not see revenue shares (matrix §5).
create table public.teacher_invitation_terms (
  invitation_id uuid primary key,
  center_id uuid not null,
  teacher_share_bp integer not null check (teacher_share_bp between 0 and 10000),
  foreign key (center_id, invitation_id) references public.teacher_invitations (center_id, id)
);
create index teacher_invitation_terms_idx on public.teacher_invitation_terms (center_id, invitation_id);
create trigger teacher_invitation_terms_immutable before update or delete on public.teacher_invitation_terms
  for each row execute function private.forbid_change();

create table public.teacher_agreements (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  teacher_user_id uuid not null,
  version integer not null check (version > 0),
  subject_id uuid,           -- null: general share; set: override for one subject
  teacher_share_bp integer check (teacher_share_bp between 0 and 10000),
  effective_from date not null, -- in the center's timezone
  invitation_id uuid,
  created_by uuid,
  created_at timestamptz not null default now(),
  unique (center_id, teacher_user_id, version),
  unique (center_id, id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, invitation_id) references public.teacher_invitations (center_id, id),
  -- A null share on an override means "back to the general share".
  constraint teacher_agreements_general_share check (subject_id is not null or teacher_share_bp is not null)
);
create index teacher_agreements_lookup_idx on public.teacher_agreements
  (center_id, teacher_user_id, subject_id, effective_from desc, version desc);
create index teacher_agreements_teacher_idx on public.teacher_agreements (teacher_user_id);
create index teacher_agreements_subject_idx on public.teacher_agreements (center_id, subject_id);
create index teacher_agreements_invitation_idx on public.teacher_agreements (center_id, invitation_id);
create trigger teacher_agreements_immutable before update or delete on public.teacher_agreements
  for each row execute function private.forbid_change();

-- ---------------------------------------------------------------------------
-- Enrollments
-- ---------------------------------------------------------------------------
create table public.enrollments (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  student_id uuid not null,
  subject_id uuid not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  ended_by uuid,
  ended_at timestamptz,
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id)
);
create unique index enrollments_active on public.enrollments (student_id, subject_id) where ended_at is null;
create index enrollments_subject_active_idx on public.enrollments (subject_id, student_id) where ended_at is null;
create index enrollments_student_idx on public.enrollments (center_id, student_id);
create index enrollments_subject_idx on public.enrollments (center_id, subject_id);

-- ---------------------------------------------------------------------------
-- Guardians
-- ---------------------------------------------------------------------------
create table public.guardian_contacts (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  student_id uuid not null,
  full_name text not null check (char_length(btrim(full_name)) between 2 and 120),
  phone text not null check (phone ~ '^\+?[0-9]{8,15}$'),
  relation public.guardian_relation not null default 'other',
  is_primary boolean not null default false,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (center_id, id),
  foreign key (center_id, student_id) references public.students (center_id, id)
);
create unique index guardian_contacts_one_primary on public.guardian_contacts (student_id)
  where is_primary and deleted_at is null;
create unique index guardian_contacts_phone on public.guardian_contacts (student_id, phone) where deleted_at is null;
create index guardian_contacts_student_idx on public.guardian_contacts (center_id, student_id);
create trigger guardian_contacts_touch before update on public.guardian_contacts
  for each row execute function private.touch_updated();

create table public.guardian_consents (
  id bigint generated always as identity primary key,
  center_id uuid not null,
  guardian_contact_id uuid not null,
  channel public.consent_channel not null,
  granted boolean not null,
  method public.consent_method not null,
  phone text not null, -- consent belongs to this number; a new number needs a new consent
  recorded_by uuid,
  recorded_at timestamptz not null default now(),
  foreign key (center_id, guardian_contact_id) references public.guardian_contacts (center_id, id)
);
create index guardian_consents_latest_idx on public.guardian_consents (guardian_contact_id, channel, id desc);
create index guardian_consents_contact_idx on public.guardian_consents (center_id, guardian_contact_id);
create trigger guardian_consents_immutable before update or delete on public.guardian_consents
  for each row execute function private.forbid_change();

-- ---------------------------------------------------------------------------
-- Policy helpers
-- ---------------------------------------------------------------------------
-- Centers where the caller is the owner or a staff member (any permission).
create function private.my_staffed_center_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m.center_id
  from public.center_members m
  join public.centers c on c.id = m.center_id and c.status = 'active'
  join public.accounts a on a.user_id = m.user_id and a.disabled_at is null
  where m.user_id = (select auth.uid()) and m.deleted_at is null
    and m.role in ('center_owner', 'center_staff')
$$;

-- Active subjects the caller teaches in centers where he is still a member.
create function private.my_teaching_subject_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select s.id
  from public.subjects s
  join public.center_members m on m.center_id = s.center_id and m.user_id = s.teacher_user_id
    and m.role = 'teacher' and m.deleted_at is null
  join public.centers c on c.id = s.center_id and c.status = 'active'
  join public.accounts a on a.user_id = m.user_id and a.disabled_at is null
  where s.teacher_user_id = (select auth.uid()) and s.deleted_at is null
$$;

create function private.my_student_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select s.id
  from public.students s
  join public.centers c on c.id = s.center_id and c.status = 'active'
  join public.accounts a on a.user_id = s.user_id and a.disabled_at is null
  where s.user_id = (select auth.uid()) and s.deleted_at is null
$$;

create function private.my_enrolled_subject_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select e.subject_id from public.enrollments e
  where e.student_id = (select private.my_student_id()) and e.ended_at is null
$$;

-- The caller's id when he is an active teacher (reads his own terms and invitations).
create function private.my_teacher_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select a.user_id from public.accounts a
  where a.user_id = (select auth.uid()) and a.kind = 'teacher' and a.disabled_at is null
$$;

do $$
declare f text;
begin
  foreach f in array array['my_staffed_center_ids()', 'my_teaching_subject_ids()', 'my_student_id()',
                           'my_enrolled_subject_ids()', 'my_teacher_id()'] loop
    execute format('revoke all on function private.%s from public', f);
    execute format('grant execute on function private.%s to authenticated', f);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- RLS, grants, policies (read only; all writes are RPCs)
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['subjects', 'subject_prices', 'packages', 'package_versions', 'package_subjects',
                           'teacher_invitations', 'teacher_invitation_terms', 'teacher_agreements',
                           'enrollments', 'guardian_contacts', 'guardian_consents'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

create policy subjects_select on public.subjects for select to authenticated using (
  center_id in (select private.my_staffed_center_ids())
  or id in (select private.my_teaching_subject_ids())
  or id in (select private.my_enrolled_subject_ids())
  or (select private.is_platform_admin())
);
create policy subject_prices_select on public.subject_prices for select to authenticated using (
  center_id in (select private.my_staffed_center_ids())
  or subject_id in (select private.my_teaching_subject_ids())
  or subject_id in (select private.my_enrolled_subject_ids())
  or (select private.is_platform_admin())
);
-- Packages show how revenue splits between teachers: not for teachers or students.
create policy packages_select on public.packages for select to authenticated using (
  center_id in (select private.my_staffed_center_ids()) or (select private.is_platform_admin())
);
create policy package_versions_select on public.package_versions for select to authenticated using (
  center_id in (select private.my_staffed_center_ids()) or (select private.is_platform_admin())
);
create policy package_subjects_select on public.package_subjects for select to authenticated using (
  center_id in (select private.my_staffed_center_ids()) or (select private.is_platform_admin())
);

create policy teacher_invitations_select on public.teacher_invitations for select to authenticated using (
  teacher_user_id = (select private.my_teacher_id())
  or center_id in (select private.centers_with_permission('teachers.invite'))
);
create policy teacher_invitation_terms_select on public.teacher_invitation_terms for select to authenticated using (
  center_id in (select private.my_owned_center_ids())
  or invitation_id in (select i.id from public.teacher_invitations i
                       where i.teacher_user_id = (select private.my_teacher_id()))
);
create policy teacher_agreements_select on public.teacher_agreements for select to authenticated using (
  teacher_user_id = (select private.my_teacher_id())
  or center_id in (select private.my_owned_center_ids())
  or (select private.is_platform_admin())
);

create policy enrollments_select on public.enrollments for select to authenticated using (
  center_id in (select private.centers_with_permission('students.read'))
  or subject_id in (select private.my_teaching_subject_ids())
  or student_id = (select private.my_student_id())
);

create policy guardian_contacts_select on public.guardian_contacts for select to authenticated using (
  center_id in (select private.centers_with_permission('students.read'))
  or center_id in (select private.centers_with_permission('guardians.manage'))
);
create policy guardian_consents_select on public.guardian_consents for select to authenticated using (
  center_id in (select private.centers_with_permission('students.read'))
  or center_id in (select private.centers_with_permission('guardians.manage'))
);

-- Unanswered invitations expire on their own.
select cron.schedule('teacher-invitations-expiry', '41 * * * *',
  $$update public.teacher_invitations set status = 'expired', responded_at = now()
    where status = 'pending' and expires_at <= now()$$);
