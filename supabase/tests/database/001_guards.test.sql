-- Global guards: these must hold for every table and function, now and in every
-- later migration. CI fails if any check fails (CLAUDE.md §4, §7).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;

select plan(10);

-- RLS enabled AND forced on every table in the exposed schema.
select is_empty(
  $$ select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname in ('public', 'private') and c.relkind in ('r','p')
       and not (c.relispartition and n.nspname = 'private')
       and not (c.relrowsecurity and c.relforcerowsecurity) $$,
  'every public and private table has RLS enabled and forced'
);

-- Every RLS table carries at least one explicit policy (no accidental deny-all left unreviewed).
select is_empty(
  $$ select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r','p') and not c.relispartition
       and not exists (select 1 from pg_policies p
                       where p.schemaname = 'public' and p.tablename = c.relname) $$,
  'every public table has at least one policy'
);

-- anon holds no privileges on public tables, sequences, functions or the schema.
select is_empty(
  $$ select table_name from information_schema.role_table_grants
     where grantee = 'anon' and table_schema = 'public' $$,
  'anon has no table privileges in public'
);

select is_empty(
  $$ select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'S'
       and case when c.relkind = 'S'
                then has_sequence_privilege('anon', c.oid, 'USAGE,SELECT,UPDATE') end $$,
  'anon has no sequence privileges in public'
);

select ok(
  not has_schema_privilege('anon', 'public', 'USAGE'),
  'anon has no USAGE on schema public'
);

-- No app function (public/private, not from an extension) is executable by anon or PUBLIC.
select is_empty(
  $$ select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public','private')
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
       and (case when n.nspname in ('public','private')
                 then has_function_privilege('anon', p.oid, 'EXECUTE') end
            or exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                       where a.grantee = 0 and a.privilege_type = 'EXECUTE')) $$,
  'no app function is executable by anon or PUBLIC'
);

-- Every SECURITY DEFINER app function pins search_path to ''.
select is_empty(
  $$ select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public','private') and p.prosecdef
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
       and not coalesce('search_path=""' = any(p.proconfig), false) $$,
  'every SECURITY DEFINER function sets search_path = '''''
);

-- The private schema is never reachable by anon.
select ok(
  not has_schema_privilege('anon', 'private', 'USAGE'),
  'anon has no USAGE on schema private'
);

-- Future tables created by postgres in public grant nothing to anon/authenticated by default.
select is_empty(
  $$ select 1 from pg_default_acl d
       join pg_namespace n on n.oid = d.defaclnamespace
       cross join lateral aclexplode(d.defaclacl) a
     -- Objects created by our migrations (role postgres). supabase_admin defaults are platform-owned.
     where n.nspname = 'public' and d.defaclobjtype in ('r','S','f')
       and d.defaclrole = 'postgres'::regrole
       and a.grantee in ('anon'::regrole, 'authenticated'::regrole) $$,
  'no default privileges for anon/authenticated in public'
);

-- Every foreign key of an app table has a covering index (joins and deletes stay fast).
select is_empty(
  $$ select c.conrelid::regclass::text || '.' || c.conname
     from pg_constraint c join pg_class t on t.oid = c.conrelid join pg_namespace n on n.oid = t.relnamespace
     where c.contype = 'f' and n.nspname in ('public','private') and not t.relispartition
       and not exists (select 1 from pg_index i
                       where i.indrelid = c.conrelid
                         and (i.indkey::int2[])[0:cardinality(c.conkey) - 1] @> c.conkey) $$,
  'every foreign key has a covering index'
);

select * from finish();
rollback;
