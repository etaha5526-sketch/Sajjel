-- Findings of the security review (roadmap step 19).

-- 1. A password or login email changes only through our Edge Functions.
-- Supabase Auth lets every signed-in user set a new password (PUT /auth/v1/user)
-- without the old one, past our policy, audit and sign-out of other devices. A
-- borrowed or stolen session was enough to take an account over (ADR-0041).
create table private.password_permits (
  user_id uuid primary key references auth.users (id) on delete cascade,
  expires_at timestamptz not null
);
alter table private.password_permits enable row level security;
alter table private.password_permits force row level security;
revoke all on private.password_permits from public, anon, authenticated;

-- Called by the Edge Functions right before they change a password.
create function public.svc_permit_password_change(p_user_id uuid) returns void
language sql volatile security definer set search_path = '' as $$
  insert into private.password_permits (user_id, expires_at) values (p_user_id, now() + interval '30 seconds')
  on conflict (user_id) do update set expires_at = excluded.expires_at
$$;
revoke all on function public.svc_permit_password_change(uuid) from public, anon, authenticated;
grant execute on function public.svc_permit_password_change(uuid) to service_role;

create function private.guard_auth_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.email is distinct from old.email or coalesce(new.email_change, '') <> coalesce(old.email_change, '') then
    raise exception using errcode = 'PT403', message = 'logins are changed by the platform only';
  end if;
  if new.encrypted_password is distinct from old.encrypted_password then
    delete from private.password_permits where user_id = new.id and expires_at > now();
    if not found then
      raise exception using errcode = 'PT403', message = 'passwords are changed through the app only';
    end if;
  end if;
  return new;
end $$;
revoke all on function private.guard_auth_user() from public, anon, authenticated;
create trigger guard_auth_user before update of encrypted_password, email, email_change on auth.users
  for each row execute function private.guard_auth_user();

-- 2. Thousands of phones share one address (mobile networks, a center's Wi-Fi),
-- so a locked address opens again soon; an account still locks for up to a day.
create or replace function private.rate_limit_hit(
  p_bucket text, p_max integer, p_window interval, p_base_lock interval
) returns table (allowed boolean, retry_after_seconds integer)
language plpgsql security definer set search_path = '' as $$
declare r private.rate_limits%rowtype;
begin
  insert into private.rate_limits as rl (bucket) values (p_bucket)
  on conflict (bucket) do nothing;
  select * into r from private.rate_limits where bucket = p_bucket for update;

  if r.locked_until is not null and r.locked_until > now() then
    return query select false, ceil(extract(epoch from r.locked_until - now()))::int;
    return;
  end if;

  if r.window_started_at < now() - p_window then
    r.window_started_at := now();
    r.hits := 0;
  end if;
  r.hits := r.hits + 1;

  if r.hits > p_max then
    r.locked_until := now() + least(p_base_lock * power(2, r.lock_count),
      case when split_part(p_bucket, ':', 1) like '%-ip' then greatest(p_base_lock, interval '15 minutes') else interval '24 hours' end);
    r.lock_count := r.lock_count + 1;
    r.hits := 0;
    r.window_started_at := now();
  end if;

  update private.rate_limits
     set window_started_at = r.window_started_at, hits = r.hits, lock_count = r.lock_count,
         locked_until = r.locked_until, updated_at = now()
   where bucket = p_bucket;

  if r.locked_until is not null and r.locked_until > now() then
    return query select false, ceil(extract(epoch from r.locked_until - now()))::int;
  else
    return query select true, 0;
  end if;
end $$;
