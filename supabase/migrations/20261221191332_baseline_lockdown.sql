-- Baseline lockdown (ADR-0006).
-- Default deny at the GRANT layer: anon gets nothing, authenticated gets only
-- what each later migration grants explicitly. RLS is required on every table
-- (checked by supabase/tests/database/000_guards.test.sql).

-- 1. anon: no access to the exposed schema at all. anon inherits USAGE through
-- PUBLIC, so revoke it from PUBLIC and keep explicit grants for real API roles.
revoke all on schema public from anon;
revoke usage on schema public from public;
grant usage on schema public to authenticated, service_role;
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated, public;

-- 2. Remove Supabase's broad default privileges for future objects.
alter default privileges for role postgres in schema public
  revoke all on tables    from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all on functions from anon, authenticated, public;

-- Functions created anywhere by postgres are not executable by PUBLIC unless granted.
alter default privileges for role postgres
  revoke execute on functions from public;

-- 3. Private schema for SECURITY DEFINER helpers. Never exposed by the API.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated, service_role;
alter default privileges for role postgres in schema private
  revoke all on functions from public, anon, authenticated;

comment on schema private is
  'Helpers used by RLS policies and RPCs. Not exposed by PostgREST. Every function: SECURITY DEFINER only when needed, set search_path = '''', explicit grants.';

-- 4. Per-role timeouts (CLAUDE.md §8). Short statements protect the pool.
alter role authenticated set statement_timeout = '8s';
alter role authenticated set idle_in_transaction_session_timeout = '15s';
alter role anon set statement_timeout = '3s';
