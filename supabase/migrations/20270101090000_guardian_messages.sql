-- Guardian messages over WhatsApp: weekly report, absence and subscription
-- alerts, the outbox worker's side, webhooks, and the center's and admin's
-- screens (ADR-0036). Nothing leaves without a recorded consent for the current
-- number, checked at the moment of sending. Everything starts switched OFF.

create extension if not exists pg_net with schema extensions;
-- Supabase lets every role use schema net, and that cannot be taken back here.
-- It is not one of the schemas the API serves, so no app user can reach it.

alter table public.centers
  add column whatsapp_weekly boolean not null default true,
  add column whatsapp_absence boolean not null default true,
  add column whatsapp_ending boolean not null default true;

alter table public.notification_outbox
  add column period_end date,
  -- An alert that comes days late is worse than none.
  add column expires_at timestamptz not null default now() + interval '3 days';
drop index public.notification_outbox_due_idx;
create index notification_outbox_due_idx on public.notification_outbox (center_id, next_attempt_at) where status = 'pending';
create index notification_outbox_sending_idx on public.notification_outbox (updated_at) where status = 'sending';
create index notification_outbox_sent_idx on public.notification_outbox (center_id, sent_at) where sent_at is not null;

-- How much a center sent in the running minute. Its row lock also keeps two
-- workers from taking the same center together.
create table private.center_send_rate (
  center_id uuid primary key references public.centers (id),
  window_start timestamptz not null default now(),
  sent integer not null default 0,
  last_claim timestamptz not null default '-infinity'
);
-- Which jobs ran for a center, so that none runs twice.
create table private.guardian_runs (
  center_id uuid not null references public.centers (id),
  kind text not null check (kind in ('weekly', 'ending')),
  run_on date not null,
  period_start date,
  period_end date,
  queued integer not null default 0,
  created_at timestamptz not null default now(),
  primary key (center_id, kind, run_on)
);
do $$
declare t text;
begin
  foreach t in array array['center_send_rate', 'guardian_runs'] loop
    execute format('alter table private.%I enable row level security', t);
    execute format('alter table private.%I force row level security', t);
    execute format('revoke all on private.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
-- An add-on works only when it is on for the platform and for the center.
create function private.feature_on(p_center uuid, p_key text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select f.enabled from public.feature_flags f where f.center_id is null and f.key = p_key), false)
     and coalesce((select f.enabled from public.feature_flags f where f.center_id = p_center and f.key = p_key), false)
$$;

-- The number as WhatsApp wants it: country code, digits only. Null if it
-- cannot be one (a local number that is not an Egyptian mobile).
create function private.wa_phone(p_phone text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select case
    when d ~ '^01[0-9]{9}$' then '2' || d
    when d ~ '^00[1-9][0-9]{7,14}$' then substr(d, 3)
    when d ~ '^[1-9][0-9]{7,14}$' then d end
  from (select replace(p_phone, '+', '') as d) x
$$;
create index guardian_contacts_wa_idx on public.guardian_contacts (private.wa_phone(phone)) where deleted_at is null;

-- Not at night: between 22:00 and 09:00 the message waits for the morning.
create function private.send_time(p_center uuid, p_at timestamptz default now()) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case when l::time < '09:00' then (l::date + time '09:00') at time zone tz
              when l::time >= '22:00' then (l::date + 1 + time '09:00') at time zone tz
              else p_at end
  from (select c.timezone as tz, p_at at time zone c.timezone as l from public.centers c where c.id = p_center) x
$$;

-- What one message costs the center: the price in its plan now.
create function private.message_price(p_center uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select v.whatsapp_piasters from public.platform_plan_versions v
    where v.valid_to is null and v.plan_id = (select cp.plan_id from public.center_plans cp where cp.center_id = p_center order by cp.id desc limit 1)), 0)
$$;

-- WhatsApp refuses line breaks and long runs of spaces inside a variable.
create function private.wa_text(p_text text, p_max integer) returns text
language sql immutable parallel safe set search_path = '' as $$
  select case when char_length(t) > p_max then left(t, p_max - 1) || '…' else t end
  from (select btrim(regexp_replace(p_text, '\s+', ' ', 'g')) as t) x
$$;

create function private.render_template(p_body text, p_vars text[]) returns text
language plpgsql immutable set search_path = '' as $$
declare v text := ''; r text[] := array['0']; v_rest text := p_body; v_at integer;
begin
  -- One pass, so a value that looks like a placeholder is left alone.
  while r is not null loop
    r := regexp_match(v_rest, '\{\{([0-9]+)\}\}');
    v_at := strpos(v_rest, '{{' || r[1] || '}}');
    v := v || case when r is null then v_rest else left(v_rest, v_at - 1) || coalesce(p_vars[r[1]::integer], '') end;
    v_rest := substr(v_rest, v_at + char_length(r[1]) + 4);
  end loop;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- What the messages say
-- ---------------------------------------------------------------------------
insert into public.message_templates (kind, provider_name, language, body) values
  ('weekly_report', 'guardian_weekly_report', 'ar',
   E'السلام عليكم، ده تقرير متابعة {{1}} في {{2}} من {{3}} لـ {{4}}.\nالحضور: {{5}}\nالدرجات: {{6}}\nملاحظات المدرسين: {{7}}\nعشان توقف الرسايل ابعت كلمة: إيقاف'),
  ('absence_alert', 'guardian_absence_alert', 'ar',
   E'السلام عليكم، {{1}} غاب عن حصة {{2}} يوم {{3}} في {{4}}.\nعشان توقف الرسايل ابعت كلمة: إيقاف'),
  ('subscription_ending', 'guardian_subscription_ending', 'ar',
   E'السلام عليكم، اشتراك {{1}} في {{2}} عند {{3}} قرب يخلص: {{4}}.\nعشان توقف الرسايل ابعت كلمة: إيقاف'),
  ('subscription_expired', 'guardian_subscription_expired', 'ar',
   E'السلام عليكم، اشتراك {{1}} في {{2}} عند {{3}} خلص. تقدروا تجددوه من السنتر.\nعشان توقف الرسايل ابعت كلمة: إيقاف');

create function private.weekly_variables(p_center uuid, p_student uuid, p_from date, p_to date) returns text[]
language sql stable security definer set search_path = '' as $$
  select array[
    private.wa_text(s.full_name, 80), private.wa_text(c.name, 60), to_char(p_from, 'FMDD/FMMM'), to_char(p_to, 'FMDD/FMMM'),
    private.wa_text((
      select case when count(*) = 0 then 'مفيش حصص'
             else 'حضر ' || count(*) filter (where a.status = 'present') || ' وغاب ' || count(*) filter (where a.status = 'absent')
               || coalesce(' وبعذر ' || nullif(count(*) filter (where a.status = 'excused'), 0), '')
               || coalesce(' (الغياب: ' || string_agg(sb.name || ' ' || to_char(a.business_date, 'FMDD/FMMM'), '، ' order by a.business_date, sb.name)
                                             filter (where a.status = 'absent') || ')', '') end
      from public.attendance a join public.subjects sb on sb.id = a.subject_id
      where a.center_id = p_center and a.student_id = p_student and a.business_date between p_from and p_to
        and a.status in ('present', 'absent', 'excused')), 220),
    private.wa_text(coalesce((
      select string_agg(sb.name || ' - ' || e.title || ': ' || case when y.score is null then 'مدخلش الامتحان'
               else trim_scale(y.score) || ' من ' || trim_scale(e.max_score) end, '، ' order by e.held_on, e.id)
      from public.exam_results y join public.exams e on e.id = y.exam_id and e.deleted_at is null
        and e.published_at >= (p_from::timestamp at time zone c.timezone) and e.published_at < ((p_to + 1)::timestamp at time zone c.timezone)
      join public.subjects sb on sb.id = e.subject_id
      where y.center_id = p_center and y.student_id = p_student), 'مفيش درجات جديدة'), 250),
    private.wa_text(coalesce((
      select string_agg(sb.name || ': ' || n.body, ' | ' order by n.created_at, n.id)
      from public.teacher_notes n join public.subjects sb on sb.id = n.subject_id
      where n.center_id = p_center and n.student_id = p_student and n.in_guardian_report and n.deleted_at is null
        and n.created_at >= (p_from::timestamp at time zone c.timezone) and n.created_at < ((p_to + 1)::timestamp at time zone c.timezone)),
      'مفيش ملاحظات'), 250)]
  from public.students s join public.centers c on c.id = s.center_id
  where s.id = p_student and s.center_id = p_center
$$;

create function private.message_variables(o public.notification_outbox) returns text[]
language plpgsql stable security definer set search_path = '' as $$
declare v text[];
begin
  if o.kind = 'weekly_report' then
    return private.weekly_variables(o.center_id, o.student_id, o.period_start, o.period_end);
  elsif o.kind = 'absence_alert' then
    select array[private.wa_text(st.full_name, 80), private.wa_text(sb.name, 80), to_char(s.business_date, 'FMDD/FMMM'), private.wa_text(c.name, 60)] into v
    from public.class_sessions s join public.subjects sb on sb.id = s.subject_id join public.centers c on c.id = s.center_id
    join public.students st on st.id = o.student_id
    where s.id = o.entity_id and s.center_id = o.center_id;
  else
    select array[private.wa_text(st.full_name, 80), private.wa_text(private.subscription_title(u.subject_id, u.package_version_id), 100),
                 private.wa_text(c.name, 60)]
      || case when o.kind = 'subscription_ending' then array[
           coalesce(case u.sessions_total - u.sessions_used when 1 then 'فاضل حصة واحدة، ' when 2 then 'فاضل حصتين، '
                    else 'فاضل ' || (u.sessions_total - u.sessions_used) || ' حصص، ' end, '') || 'وآخر يوم ' || to_char(u.ends_on, 'FMDD/FMMM')]
         else '{}' end into v
    from public.subscriptions u join public.centers c on c.id = u.center_id join public.students st on st.id = u.student_id
    where u.id = o.entity_id and u.center_id = o.center_id;
  end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Filling the outbox
-- ---------------------------------------------------------------------------
create function private.template_ready(p_kind public.message_kind) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.message_templates t where t.kind = p_kind and t.language = 'ar' and t.approved_at is not null)
$$;

-- p_key is what makes a message unique; the same key is never queued twice.
create function private.enqueue_messages(
  p_center uuid, p_kind public.message_kind, p_students uuid[], p_entities uuid[], p_send_at timestamptz, p_expires_at timestamptz,
  p_from date default null, p_to date default null
) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare n integer;
begin
  with who as (
    select x.student, x.entity, g.id as contact,
           concat_ws(':', p_kind, coalesce(x.entity::text, p_from::text), x.student, g.id) as key
    from unnest(p_students, p_entities) as x (student, entity)
    join public.guardian_contacts g on g.center_id = p_center and g.student_id = x.student and g.deleted_at is null
    where private.has_guardian_consent(g.id, 'whatsapp')
  ), fresh as (
    insert into private.outbox_dedupe (dedupe_key) select w.key from who w on conflict do nothing returning dedupe_key
  )
  insert into public.notification_outbox (center_id, student_id, guardian_contact_id, kind, entity_id, period_start, period_end, next_attempt_at, expires_at)
  select p_center, w.student, w.contact, p_kind, w.entity, p_from, p_to, p_send_at, p_expires_at
  from who w join fresh f on f.dedupe_key = w.key;
  get diagnostics n = row_count;
  return n;
end $$;

-- Closing a session is what records the absences. Ten minutes later, so that
-- a mistake can still be put right.
create function private.queue_absence_alerts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_at timestamptz; v_students uuid[];
begin
  if new.business_date < private.center_today(new.center_id) - 1 or not private.feature_on(new.center_id, 'whatsapp')
     or not (select c.whatsapp_absence from public.centers c where c.id = new.center_id) or not private.template_ready('absence_alert') then
    return null;
  end if;
  select array_agg(a.student_id) into v_students from public.attendance a
  where a.center_id = new.center_id and a.session_id = new.id and a.business_date = new.business_date and a.status = 'absent';
  if v_students is not null then
    v_at := private.send_time(new.center_id, now() + interval '10 minutes');
    perform private.enqueue_messages(new.center_id, 'absence_alert', v_students, array_fill(new.id, array[cardinality(v_students)]), v_at, v_at + interval '1 day');
  end if;
  return null;
end $$;
create trigger class_sessions_absence_alerts after update of status on public.class_sessions
  for each row when (new.status = 'closed' and old.status <> 'closed') execute function private.queue_absence_alerts();

-- The report covers whole days up to the day before, and starts where the last
-- one ended. A student with nothing in those days gets no message.
create function private.queue_weekly_reports(p_center uuid) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  c public.centers%rowtype;
  v_now timestamp; v_due timestamp; v_from date; v_to date; v_last private.guardian_runs%rowtype; v_students uuid[]; n integer := 0;
begin
  select * into c from public.centers where id = p_center and status = 'active' for share;
  if c.id is null or not c.whatsapp_weekly or not private.feature_on(p_center, 'whatsapp') or not private.template_ready('weekly_report') then return 0; end if;
  v_now := now() at time zone c.timezone;
  v_due := v_now::date - ((extract(dow from v_now)::integer - c.guardian_report_weekday + 7) % 7) + c.guardian_report_time;
  -- Too early today, or missed by more than a day (or switched on after it).
  if v_due > v_now or v_due < v_now - interval '1 day' or exists (
       select 1 from public.feature_flags f where f.key = 'whatsapp' and (f.center_id = p_center or f.center_id is null)
         and f.updated_at at time zone c.timezone > v_due) then return 0; end if;
  select * into v_last from private.guardian_runs r where r.center_id = p_center and r.kind = 'weekly' order by r.run_on desc limit 1;
  -- The owner may move the day; two reports never come closer than four days.
  if v_last.run_on > v_due::date - 4 then return 0; end if;
  v_to := v_due::date - 1;
  v_from := greatest(coalesce(v_last.period_end + 1, v_to - 6), v_to - 13);
  insert into private.guardian_runs (center_id, kind, run_on, period_start, period_end)
  values (p_center, 'weekly', v_due::date, v_from, v_to) on conflict do nothing;
  if not found then return 0; end if;
  select array_agg(s.id) into v_students from public.students s
  where s.center_id = p_center and s.deleted_at is null and s.id in (
    select a.student_id from public.attendance a
    where a.center_id = p_center and a.business_date between v_from and v_to and a.status in ('present', 'absent', 'excused')
    union
    select y.student_id from public.exams e join public.exam_results y on y.exam_id = e.id
    where e.center_id = p_center and e.deleted_at is null and e.published_at >= (v_from::timestamp at time zone c.timezone)
      and e.published_at < ((v_to + 1)::timestamp at time zone c.timezone)
    union
    select t.student_id from public.teacher_notes t
    where t.center_id = p_center and t.in_guardian_report and t.deleted_at is null
      and t.created_at >= (v_from::timestamp at time zone c.timezone) and t.created_at < ((v_to + 1)::timestamp at time zone c.timezone));
  if v_students is not null then
    n := private.enqueue_messages(p_center, 'weekly_report', v_students, array_fill(null::uuid, array[cardinality(v_students)]),
                                  private.send_time(p_center), private.send_time(p_center) + interval '2 days', v_from, v_to);
  end if;
  update private.guardian_runs set queued = n where center_id = p_center and kind = 'weekly' and run_on = v_due::date;
  return n;
end $$;

-- Once a day from 10:00. A subscription is announced once when it is about to
-- end and once when it has ended; one that ended over a week ago is left alone.
create function private.queue_subscription_alerts(p_center uuid) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  c public.centers%rowtype; v_now timestamp; v_kind public.message_kind; v_ended boolean; v_students uuid[]; v_subs uuid[];
  v_ends date; v_id uuid; v_page jsonb; n integer := 0;
begin
  select * into c from public.centers where id = p_center and status = 'active' for share;
  if c.id is null or not c.whatsapp_ending or not private.feature_on(p_center, 'whatsapp') then return 0; end if;
  v_now := now() at time zone c.timezone;
  if v_now::time < '10:00' then return 0; end if;
  insert into private.guardian_runs (center_id, kind, run_on) values (p_center, 'ending', v_now::date) on conflict do nothing;
  if not found then return 0; end if;
  loop
    select jsonb_agg(to_jsonb(r) order by r.ends_on, r.subscription_id) into v_page from private.renewal_rows(p_center, null, v_ends, v_id, 100) r;
    exit when v_page is null;
    v_ends := (v_page -> -1 ->> 'ends_on')::date;
    v_id := (v_page -> -1 ->> 'subscription_id')::uuid;
    foreach v_ended in array array[false, true] loop
      v_kind := case when v_ended then 'subscription_expired'::public.message_kind else 'subscription_ending'::public.message_kind end;
      continue when not private.template_ready(v_kind);
      select array_agg(p.student_id order by p.subscription_id), array_agg(p.subscription_id order by p.subscription_id) into v_students, v_subs
      from jsonb_to_recordset(v_page) as p (subscription_id uuid, student_id uuid, ends_on date, ended boolean)
      where p.ended = v_ended and p.ends_on >= v_now::date - 7;
      if v_subs is not null then
        n := n + private.enqueue_messages(p_center, v_kind, v_students, v_subs, private.send_time(p_center), private.send_time(p_center) + interval '2 days');
      end if;
    end loop;
    exit when jsonb_array_length(v_page) < 100;
  end loop;
  update private.guardian_runs set queued = n where center_id = p_center and kind = 'ending' and run_on = v_now::date;
  return n;
end $$;

-- One transaction per center and job.
create procedure private.queue_guardian_messages() language plpgsql as $$
declare v_center uuid; v_job text;
begin
  for v_center in select f.center_id from public.feature_flags f where f.key = 'whatsapp' and f.enabled and f.center_id is not null
                  and exists (select 1 from public.feature_flags g where g.key = 'whatsapp' and g.enabled and g.center_id is null) loop
    foreach v_job in array array['weekly', 'ending'] loop
      begin
        if v_job = 'weekly' then perform private.queue_weekly_reports(v_center); else perform private.queue_subscription_alerts(v_center); end if;
      exception when others then
        insert into private.job_problems (job, center_id, detail)
        select 'guardian-' || v_job, v_center, sqlstate || ' ' || sqlerrm
        where not exists (select 1 from private.job_problems p where p.job = 'guardian-' || v_job and p.center_id = v_center and p.at > now() - interval '6 hours');
      end;
      commit;
    end loop;
    -- Somebody must know when messages stop leaving.
    insert into private.job_problems (job, center_id, detail)
    select 'whatsapp-queue', v_center, 'messages wait for more than two hours'
    where exists (select 1 from public.notification_outbox o where o.center_id = v_center and o.status = 'pending' and o.next_attempt_at < now() - interval '2 hours')
      and not exists (select 1 from private.job_problems p where p.job = 'whatsapp-queue' and p.center_id = v_center and p.at > now() - interval '1 day');
    commit;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- The worker (Edge Function whatsapp-worker)
-- ---------------------------------------------------------------------------
-- The key that proves a call comes from this database. Made here, kept in
-- Vault, never shown to a person.
do $$ begin
  if not exists (select 1 from vault.secrets s where s.name = 'worker_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'worker_key', 'Proves that a worker call comes from this database');
  end if;
end $$;

create function private.check_worker_key(p_key text) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if p_key is null or not exists (
       select 1 from vault.decrypted_secrets s where s.name = 'worker_key'
         -- Hashes, so the time taken tells nothing about the key.
         and extensions.digest(s.decrypted_secret, 'sha256') = extensions.digest(p_key, 'sha256')) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
end $$;

-- Every minute: clean up, then wake the worker if something is due.
create function private.kick_whatsapp() returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare v_url text; v_key text; v_due integer;
begin
  -- Sent, but no answer came back: whether it arrived is unknown, so it is not
  -- sent again by itself. A late delivery notice still sets it right.
  update public.notification_outbox set status = 'dead', error_code = 'unknown_result', updated_at = now()
  where status = 'sending' and updated_at < now() - interval '15 minutes';
  update public.notification_outbox set status = 'skipped', error_code = 'too_late', updated_at = now()
  where status = 'pending' and expires_at < now();
  if not coalesce((select f.enabled from public.feature_flags f where f.key = 'whatsapp' and f.center_id is null), false) then return 0; end if;
  insert into private.center_send_rate (center_id)
  select f.center_id from public.feature_flags f where f.key = 'whatsapp' and f.enabled and f.center_id is not null on conflict do nothing;
  select count(*) into v_due from (
    select 1 from public.notification_outbox o join private.center_send_rate q on q.center_id = o.center_id
    where o.status = 'pending' and o.next_attempt_at <= now() limit 2001) x;
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'project_url';
  select s.decrypted_secret into v_key from vault.decrypted_secrets s where s.name = 'worker_key';
  if v_due = 0 or v_url is null or v_key is null then return 0; end if;
  for i in 1 .. case when v_due > 2000 then 2 else 1 end loop
    perform net.http_post(v_url || '/functions/v1/whatsapp-worker', '{}'::jsonb, '{}'::jsonb,
                          jsonb_build_object('content-type', 'application/json', 'x-worker-key', v_key), 60000);
  end loop;
  return v_due;
end $$;

-- Hands out messages that may be sent now. Whoever gets one must send it right
-- away and report; it is never handed out twice without a report.
create function public.svc_outbox_claim(p_worker_key text, p_limit integer default 50) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  k_per_minute constant integer := 300; -- for one center
  q private.center_send_rate%rowtype; o public.notification_outbox%rowtype; c public.centers%rowtype; t public.message_templates%rowtype;
  v_left integer := least(greatest(coalesce(p_limit, 50), 0), 100); -- 0 only checks the key
  v_take integer; v_sent integer; v_out jsonb := '[]'::jsonb; v_phone text; v_why text; v_vars text[];
begin
  perform private.check_worker_key(p_worker_key);
  for q in
    select r.* from private.center_send_rate r join public.centers x on x.id = r.center_id and x.status = 'active'
    where private.feature_on(r.center_id, 'whatsapp') and (r.sent < k_per_minute or r.window_start < now() - interval '1 minute')
      and exists (select 1 from public.notification_outbox m where m.center_id = r.center_id and m.status = 'pending' and m.next_attempt_at <= now())
    order by r.last_claim for update of r skip locked
  loop
    exit when v_left <= 0;
    v_sent := case when q.window_start < now() - interval '1 minute' then 0 else q.sent end;
    v_take := least(v_left, k_per_minute - v_sent);
    select * into c from public.centers where id = q.center_id;
    for o in
      select x.* from public.notification_outbox x where x.center_id = q.center_id and x.status = 'pending' and x.next_attempt_at <= now()
      order by x.next_attempt_at limit v_take for update skip locked
    loop
      v_why := null;
      select private.wa_phone(g.phone) into v_phone from public.guardian_contacts g where g.id = o.guardian_contact_id;
      if not private.has_guardian_consent(o.guardian_contact_id, 'whatsapp') then v_why := 'no_consent';
      elsif not exists (select 1 from public.students s where s.id = o.student_id and s.deleted_at is null) then v_why := 'student_left';
      elsif not (case o.kind when 'weekly_report' then c.whatsapp_weekly when 'absence_alert' then c.whatsapp_absence else c.whatsapp_ending end) then v_why := 'turned_off';
      elsif o.kind = 'absence_alert' and not exists (
          select 1 from public.class_sessions s join public.attendance a on a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date
          where s.id = o.entity_id and s.status = 'closed' and a.student_id = o.student_id and a.status = 'absent') then v_why := 'no_longer_true';
      elsif o.kind in ('subscription_ending', 'subscription_expired') and not exists (
          select 1 from public.subscriptions u where u.id = o.entity_id and u.cancelled_at is null and not exists (
            select 1 from public.subscriptions w where w.center_id = u.center_id and w.student_id = u.student_id and w.cancelled_at is null
              and w.created_at > u.created_at and (w.subject_id = u.subject_id or w.package_version_id is not null))) then v_why := 'no_longer_true';
      end if;
      if v_why is not null then
        update public.notification_outbox set status = 'skipped', error_code = v_why, updated_at = now() where id = o.id and created_at = o.created_at;
        -- It may become true again: closed again after a correction.
        if v_why = 'no_longer_true' then
          delete from private.outbox_dedupe where dedupe_key = concat_ws(':', o.kind, o.entity_id, o.student_id, o.guardian_contact_id);
        end if;
        continue;
      end if;
      select * into t from public.message_templates y where y.kind = o.kind and y.language = 'ar' and y.approved_at is not null;
      v_vars := private.message_variables(o);
      if v_phone is null or t.id is null or v_vars is null then
        update public.notification_outbox set status = 'dead', updated_at = now(),
          error_code = case when v_phone is null then 'bad_number' when t.id is null then 'no_template' else 'no_data' end
        where id = o.id and created_at = o.created_at;
        continue;
      end if;
      update public.notification_outbox set status = 'sending', attempts = o.attempts + 1, error_code = null, updated_at = now()
      where id = o.id and created_at = o.created_at;
      v_out := v_out || jsonb_build_object('id', o.id, 'to', v_phone, 'template', t.provider_name, 'language', t.language, 'variables', to_jsonb(v_vars));
      v_left := v_left - 1;
      v_sent := v_sent + 1;
    end loop;
    update private.center_send_rate set sent = v_sent, last_claim = clock_timestamp(),
      window_start = case when q.window_start < now() - interval '1 minute' then now() else q.window_start end where center_id = q.center_id;
  end loop;
  return v_out;
end $$;

-- p_results: [{id, provider_id} | {id, code, retry}]. Returns how many were taken.
create function public.svc_outbox_report(p_worker_key text, p_results jsonb) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare r record; o public.notification_outbox%rowtype; n integer := 0;
begin
  perform private.check_worker_key(p_worker_key);
  for r in select x.* from jsonb_to_recordset(p_results) as x (id uuid, provider_id text, code text, retry boolean) order by x.id loop
    select * into o from public.notification_outbox x where x.id = r.id for update;
    -- The delivery notice may have been faster, and another answer never counts twice.
    continue when o.id is null or o.provider_message_id is not null or o.status not in ('sending', 'sent', 'delivered', 'read');
    if r.provider_id is not null then
      update public.notification_outbox set status = case when o.status = 'sending' then 'sent' else o.status end, provider_message_id = left(r.provider_id, 200),
        sent_at = coalesce(o.sent_at, now()), cost_piasters = coalesce(o.cost_piasters, private.message_price(o.center_id)), updated_at = now()
      where id = o.id and created_at = o.created_at;
    elsif o.status = 'sending' and coalesce(r.retry, false) and o.attempts < 5 then
      update public.notification_outbox set status = 'pending', error_code = left(r.code, 100), updated_at = now(),
        next_attempt_at = private.send_time(o.center_id, now() + make_interval(mins => power(4, o.attempts - 1)::integer))
      where id = o.id and created_at = o.created_at;
    elsif o.status = 'sending' then
      update public.notification_outbox set status = 'dead', error_code = left(coalesce(r.code, 'failed'), 100), updated_at = now()
      where id = o.id and created_at = o.created_at;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- Webhook (Edge Function whatsapp-webhook, signature checked there)
-- ---------------------------------------------------------------------------
-- p_events: [{id (ours), provider_id, status, code}]. Safe to repeat and in any order.
create function public.svc_whatsapp_status(p_events jsonb) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare e record; o public.notification_outbox%rowtype; v_new public.outbox_status; n integer := 0;
begin
  for e in select x.* from jsonb_to_recordset(p_events) as x (id uuid, provider_id text, status text, code text) loop
    select * into o from public.notification_outbox x where x.id = e.id for update;
    continue when o.id is null or o.provider_message_id is distinct from e.provider_id and o.provider_message_id is not null;
    if e.status = 'failed' then
      -- Not delivered, so not paid for.
      update public.notification_outbox set status = 'dead', error_code = left(coalesce(e.code, 'failed'), 100), provider_message_id = left(e.provider_id, 200),
        cost_piasters = null, sent_at = null, updated_at = now()
      where id = o.id and created_at = o.created_at and o.status in ('sending', 'sent') ;
    elsif e.status in ('sent', 'delivered', 'read') then
      v_new := e.status::public.outbox_status;
      update public.notification_outbox set status = v_new, error_code = null, provider_message_id = left(e.provider_id, 200),
        sent_at = coalesce(o.sent_at, now()), cost_piasters = coalesce(o.cost_piasters, private.message_price(o.center_id)), updated_at = now()
      where id = o.id and created_at = o.created_at
        and (o.status = 'sending' or o.status = 'dead' and o.error_code = 'unknown_result' or o.status in ('sent', 'delivered') and v_new > o.status);
    end if;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- The guardian wrote "stop": every center stops writing to this number, now.
create function public.svc_whatsapp_opt_out(p_phones text[]) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare g record; n integer := 0;
begin
  for g in
    select c.id, c.center_id, c.phone from public.guardian_contacts c
    where private.wa_phone(c.phone) = any (p_phones) and c.deleted_at is null and private.has_guardian_consent(c.id, 'whatsapp') for update
  loop
    insert into public.guardian_consents (center_id, guardian_contact_id, channel, granted, method, phone)
    values (g.center_id, g.id, 'whatsapp', false, 'message_reply', g.phone);
    perform private.write_audit(g.center_id, 'guardian.opt_out', 'guardian_contact', g.id::text);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- The center's screens (guardians.manage)
-- ---------------------------------------------------------------------------
create function public.whatsapp_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('guardians.manage'); c public.centers%rowtype; v_from timestamptz;
begin
  select * into c from public.centers where id = v_center;
  v_from := date_trunc('month', now() at time zone c.timezone) at time zone c.timezone;
  return jsonb_build_object('enabled', private.feature_on(v_center, 'whatsapp'),
    'ready', (select count(*) = 4 from public.message_templates t where t.approved_at is not null and t.language = 'ar'),
    'weekly', c.whatsapp_weekly, 'absence', c.whatsapp_absence, 'ending', c.whatsapp_ending,
    'weekday', c.guardian_report_weekday, 'time', to_char(c.guardian_report_time, 'HH24:MI'),
    'price', private.message_price(v_center),
    'consents', (
      select jsonb_build_object('agreed', count(*) filter (where x.agreed), 'waiting', count(*) filter (where x.contacts > 0 and not x.agreed),
                                'no_guardian', count(*) filter (where x.contacts = 0))
      from (select count(g.id) as contacts, coalesce(bool_or(private.has_guardian_consent(g.id, 'whatsapp')), false) as agreed
            from public.students s left join public.guardian_contacts g on g.center_id = s.center_id and g.student_id = s.id and g.deleted_at is null
            where s.center_id = v_center and s.deleted_at is null group by s.id) x),
    'month', (
      select jsonb_build_object('waiting', count(*) filter (where o.status in ('pending', 'sending')),
        'sent', count(*) filter (where o.status in ('sent', 'delivered', 'read')), 'delivered', count(*) filter (where o.status in ('delivered', 'read')),
        'failed', count(*) filter (where o.status = 'dead'), 'skipped', count(*) filter (where o.status = 'skipped'),
        'cost', coalesce(sum(o.cost_piasters), 0))
      from public.notification_outbox o where o.center_id = v_center and o.created_at >= v_from));
end $$;

create function public.save_whatsapp_settings(p_weekly boolean, p_absence boolean, p_ending boolean) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('guardians.manage');
begin
  if p_weekly is null or p_absence is null or p_ending is null then raise exception 'invalid' using errcode = 'PT422'; end if;
  update public.centers set whatsapp_weekly = p_weekly, whatsapp_absence = p_absence, whatsapp_ending = p_ending where id = v_center;
  perform private.write_audit(v_center, 'whatsapp.settings', 'center', v_center::text,
    jsonb_build_object('weekly', p_weekly, 'absence', p_absence, 'ending', p_ending));
end $$;

create function public.message_log(p_status text default null, p_before timestamptz default null, p_before_id uuid default null, p_limit integer default 50)
returns table (id uuid, created_at timestamptz, student_id uuid, student_name text, guardian_name text, kind public.message_kind,
               status public.outbox_status, error_code text, sent_at timestamptz, next_attempt_at timestamptz, cost_piasters bigint, can_retry boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_center uuid := private.single_center_with_permission('guardians.manage'); v_statuses public.outbox_status[];
begin
  v_statuses := (case p_status when 'waiting' then '{pending,sending}' when 'sent' then '{sent,delivered,read}'
                               when 'failed' then '{dead}' when 'skipped' then '{skipped}' else '{pending,sending,sent,delivered,read,skipped,dead}' end)::public.outbox_status[];
  return query
    select o.id, o.created_at, o.student_id, s.full_name, g.full_name, o.kind, o.status, o.error_code, o.sent_at, o.next_attempt_at, o.cost_piasters,
           o.status = 'dead' and o.created_at > now() - interval '7 days'
    from public.notification_outbox o
    join public.students s on s.id = o.student_id
    join public.guardian_contacts g on g.id = o.guardian_contact_id
    where o.center_id = v_center and o.status = any (v_statuses)
      and (p_before is null or (o.created_at, o.id) < (p_before, p_before_id))
    order by o.created_at desc, o.id desc
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

-- A failed message is sent again only when a person asks. The consent and the
-- facts are checked again when it leaves.
create function public.retry_message(p_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('guardians.manage'); o public.notification_outbox%rowtype;
begin
  select * into o from public.notification_outbox x where x.id = p_id and x.center_id = v_center for update;
  if o.id is null then raise exception 'message not found' using errcode = 'PT404'; end if;
  if o.status <> 'dead' or o.created_at < now() - interval '7 days' or not private.feature_on(v_center, 'whatsapp') then
    raise exception 'cannot be sent again' using errcode = 'PT409';
  end if;
  update public.notification_outbox set status = 'pending', attempts = 0, error_code = null, provider_message_id = null,
    next_attempt_at = private.send_time(v_center), expires_at = private.send_time(v_center) + interval '1 day', updated_at = now()
  where id = o.id and created_at = o.created_at;
  perform private.write_audit(v_center, 'whatsapp.retry', 'message', p_id::text, jsonb_build_object('error', o.error_code));
end $$;

-- Students by the state of their guardians' consent: agreed, waiting, no_guardian.
create function public.consent_list(p_state text, p_after_number bigint default null, p_limit integer default 50)
returns table (student_id uuid, student_number bigint, full_name text, guardian_name text, guardian_phone text, stopped_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_center uuid := private.single_center_with_permission('guardians.manage');
begin
  if p_state is null or p_state not in ('agreed', 'waiting', 'no_guardian') then raise exception 'invalid state' using errcode = 'PT422'; end if;
  return query
    select s.id, s.student_number, s.full_name, g.full_name, g.phone,
           -- Stopped by the guardian's own message.
           case when not x.agreed then (select k.recorded_at from public.guardian_consents k
             where k.guardian_contact_id = g.id and k.channel = 'whatsapp' and k.phone = g.phone and not k.granted order by k.id desc limit 1) end
    from public.students s
    cross join lateral (
      select count(c.id) as contacts, coalesce(bool_or(private.has_guardian_consent(c.id, 'whatsapp')), false) as agreed
      from public.guardian_contacts c where c.center_id = s.center_id and c.student_id = s.id and c.deleted_at is null) x
    left join lateral (
      select c.id, c.full_name, c.phone from public.guardian_contacts c
      where c.center_id = s.center_id and c.student_id = s.id and c.deleted_at is null
        and (not x.agreed or private.has_guardian_consent(c.id, 'whatsapp'))
      order by c.is_primary desc, c.created_at limit 1) g on true
    where s.center_id = v_center and s.deleted_at is null and s.student_number > coalesce(p_after_number, 0)
      and case p_state when 'agreed' then x.agreed when 'waiting' then x.contacts > 0 and not x.agreed else x.contacts = 0 end
    order by s.student_number
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

-- The weekly message as it would leave now, for one student, or for any student
-- who attended in the last week.
create function public.preview_weekly_report(p_student_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('guardians.manage'); v_id uuid; v_to date := private.center_today(v_center) - 1; v_body text;
begin
  if p_student_id is null then
    select a.student_id into v_id from public.attendance a join public.students s on s.id = a.student_id and s.deleted_at is null
    where a.center_id = v_center and a.business_date between v_to - 6 and v_to and a.status in ('present', 'absent') order by a.business_date desc, a.student_id limit 1;
    if v_id is null then return null; end if;
  else
    select s.id into v_id from public.students s where s.id = p_student_id and s.center_id = v_center and s.deleted_at is null;
    if v_id is null then raise exception 'student not found' using errcode = 'PT404'; end if;
  end if;
  select t.body into v_body from public.message_templates t where t.kind = 'weekly_report' and t.language = 'ar' order by t.approved_at desc nulls last limit 1;
  return jsonb_build_object('text', private.render_template(v_body, private.weekly_variables(v_center, v_id, v_to - 6, v_to)));
end $$;

-- ---------------------------------------------------------------------------
-- Admin
-- ---------------------------------------------------------------------------
create function public.admin_whatsapp() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  return jsonb_build_object(
    'enabled', coalesce((select f.enabled from public.feature_flags f where f.key = 'whatsapp' and f.center_id is null), false),
    'connected', exists (select 1 from vault.secrets s where s.name = 'project_url'),
    'templates', (select jsonb_agg(jsonb_build_object('id', t.id, 'kind', t.kind, 'name', t.provider_name, 'body', t.body, 'approved', t.approved_at is not null) order by t.kind)
                  from public.message_templates t),
    'waiting', (select count(*) from public.notification_outbox o where o.status = 'pending'),
    'centers', (
      select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'sent', n.sent, 'failed', n.failed, 'cost', n.cost) order by c.name, c.id), '[]')
      from public.feature_flags f join public.centers c on c.id = f.center_id
      cross join lateral (
        select count(*) filter (where o.sent_at is not null) as sent, count(*) filter (where o.status = 'dead') as failed, coalesce(sum(o.cost_piasters), 0) as cost
        from public.notification_outbox o where o.center_id = c.id and o.created_at >= date_trunc('month', now() at time zone c.timezone) at time zone c.timezone) n
      where f.key = 'whatsapp' and f.enabled));
end $$;

-- p_center_id null: for the whole platform.
create function public.admin_set_feature(p_key text, p_enabled boolean, p_center_id uuid default null) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  -- AI calls cannot be switched on: there is no code behind them (CLAUDE.md §13).
  if p_key is distinct from 'whatsapp' or p_enabled is null then raise exception 'invalid feature' using errcode = 'PT422'; end if;
  if p_center_id is not null and not exists (select 1 from public.centers c where c.id = p_center_id) then raise exception 'not found' using errcode = 'PT404'; end if;
  insert into public.feature_flags (center_id, key, enabled) values (p_center_id, p_key, p_enabled)
  on conflict (center_id, key) do update set enabled = excluded.enabled where public.feature_flags.enabled <> excluded.enabled;
end $$;

-- After WhatsApp approved (or refused) the template.
create function public.admin_set_template(p_id uuid, p_approved boolean) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  if p_approved is null then raise exception 'invalid' using errcode = 'PT422'; end if;
  update public.message_templates set approved_at = case when p_approved then coalesce(approved_at, now()) end where id = p_id;
  if not found then raise exception 'not found' using errcode = 'PT404'; end if;
  perform private.write_audit(null, 'whatsapp.template', 'message_template', p_id::text, jsonb_build_object('approved', p_approved));
end $$;

-- The same as before, with the AI-call consent (hidden while the add-on is off).
CREATE OR REPLACE FUNCTION public.student_details(p_student_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_center uuid := private.student_read_center();
  st public.students%rowtype;
begin
  select * into st from public.students s where s.id = p_student_id and s.center_id = v_center
    and (s.deleted_at is null or v_center in (select private.my_owned_center_ids()));
  if st.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  return jsonb_build_object(
    'id', st.id, 'student_number', st.student_number, 'full_name', st.full_name, 'grade', st.grade,
    'phone', st.phone, 'notes', st.notes, 'activated', st.user_id is not null, 'archived', st.deleted_at is not null,
    -- The app shows the consent for AI calls only while the add-on is on.
    'ai_calls', private.feature_on(v_center, 'ai_calls'),
    'guardians', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', g.id, 'full_name', g.full_name, 'phone', g.phone, 'relation', g.relation, 'is_primary', g.is_primary,
        'whatsapp', private.has_guardian_consent(g.id, 'whatsapp'),
        'ai_call', private.has_guardian_consent(g.id, 'ai_call')) order by g.is_primary desc, g.created_at), '[]')
      from public.guardian_contacts g
      where g.center_id = v_center and g.student_id = st.id and g.deleted_at is null),
    'enrollments', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', e.id, 'subject_id', e.subject_id, 'subject', sb.name, 'grade', sb.grade,
        'group_id', e.group_id, 'group', gr.name) order by sb.name, sb.id), '[]')
      from public.enrollments e
      join public.subjects sb on sb.center_id = e.center_id and sb.id = e.subject_id
      left join public.subject_groups gr on gr.id = e.group_id
      where e.center_id = v_center and e.student_id = st.id and e.ended_at is null));
end $function$;

-- The same as before, with the WhatsApp switch.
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

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('whatsapp_home', 'save_whatsapp_settings', 'message_log', 'retry_message', 'consent_list', 'preview_weekly_report',
                      'admin_whatsapp', 'admin_set_feature', 'admin_set_template') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('svc_outbox_claim', 'svc_outbox_report', 'svc_whatsapp_status', 'svc_whatsapp_opt_out') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'private'::regnamespace
    and p.proname in ('feature_on', 'wa_phone', 'send_time', 'message_price', 'wa_text', 'render_template', 'weekly_variables', 'message_variables',
                      'template_ready', 'enqueue_messages', 'queue_absence_alerts', 'queue_weekly_reports', 'queue_subscription_alerts',
                      'check_worker_key', 'kick_whatsapp') loop
    execute format('revoke all on function %s from public', f);
  end loop;
end $$;
revoke all on procedure private.queue_guardian_messages() from public;

select cron.schedule('guardian-messages', '*/5 * * * *', 'call private.queue_guardian_messages()');
select cron.schedule('whatsapp-worker', '* * * * *', 'select private.kick_whatsapp()');
-- Longer than any message can still be repeated.
select cron.schedule('outbox-dedupe-cleanup', '47 2 * * *', $$delete from private.outbox_dedupe where created_at < now() - interval '120 days'$$);
