-- Cashbox (step 15): who may, exact end-of-day math, closed days that cannot
-- change, reopening, undoing, and reports equal to the ledger.
begin;
select * from no_plan();
select tests.seed_world();
create function tests.err(p_who text, p_sql text) returns text language plpgsql as $$
begin
  if p_who = 'anon' then perform tests.as_anon(); else perform tests.as_user(p_who, 'aal2'); end if;
  execute p_sql;
  perform tests.as_postgres();
  return 'ok';
exception when others then perform tests.as_postgres(); return sqlstate; end $$;
create function tests.ask(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform tests.as_user(p_who);
  execute 'select to_jsonb(' || p_sql || ')' into r;
  perform tests.as_postgres();
  return r;
end $$;
create function tests.today() returns date language sql security definer as $$ select private.center_today(tests.id('A')) $$;
create function tests.entry(p_who text, p_type text, p_amount bigint, p_category text default null, p_date date default null, p_method text default 'cash',
                            p_request uuid default gen_random_uuid(), p_note text default null) returns text language sql as $$
  select tests.err(p_who, format('select public.save_cash_entry(%L, %L, %s, %L, %L, %L, %L)', p_request, p_type, p_amount, p_method, p_category, p_note, p_date)) $$;
create function tests.close(p_who text, p_date date, p_expected bigint, p_counted bigint, p_note text default null) returns text language sql as $$
  select tests.err(p_who, format('select public.close_cash_day(%L, %s, %s, %L)', p_date, p_expected, p_counted, p_note)) $$;
create function tests.problems() returns text language sql security definer as
  $$ select coalesce(string_agg(detail, '; '), 'none') from private.reconcile_cash(tests.id('A'), '-infinity') $$;
create function tests.entry_id(p_category text, p_undo boolean default false) returns bigint language sql security definer as
  $$ select max(id) from public.cashbox_transactions where category = p_category and (reverses_id is not null) = p_undo $$;
grant execute on all functions in schema tests to public;
grant usage on schema tests to public;
insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA3'), 'cashbox.manage'), (tests.id('A'), tests.id('staffA2'), 'accounting.view'), (tests.id('A'), tests.id('staffA2'), 'reports.view');

-- ============================================================ who may
create temp table calls (n int, sql text);
insert into calls values
  (1, 'select public.cash_today()'), (2, 'select * from public.cash_entries(current_date - 30, current_date)'),
  (3, 'select public.cash_report(current_date - 30, current_date)'), (4, 'select * from public.cash_days()'),
  (5, $$select public.save_cash_entry(gen_random_uuid(), 'expense', 100, 'cash', 'Paper')$$),
  (6, 'select public.cash_close_preview(tests.today())'), (7, 'select public.close_cash_day(tests.today(), 0, 0)'),
  (8, $$select public.undo_cash_entry(1, 'mistake')$$), (9, $$select public.reopen_cash_day(tests.today(), 'mistake')$$);
grant select on calls to public;
select is(tests.err(w, c.sql), case when w = 'anon' then '42501' else 'PT403' end, w || ' is refused: ' || c.sql)
  from unnest(array['anon', 'studentSA', 'teacherT', 'staffA2', 'admin']) w, calls c;
select is(tests.err('staffA3', $$select public.reopen_cash_day(tests.today(), 'mistake')$$), 'PT403', 'staff cannot reopen');

-- ============================================================ entries
select is(tests.entry('staffA3', t, a, c, d, m, r, n), 'PT422', 'refused: ' || why) from (values
  ('gift', 100, 'Paper', null::date, 'cash', gen_random_uuid(), null, 'unknown type'),
  ('expense', 0, 'Paper', null, 'cash', gen_random_uuid(), null, 'zero'),
  ('expense', -5, 'Paper', null, 'cash', gen_random_uuid(), null, 'negative'),
  ('expense', 10000000001, 'Paper', null, 'cash', gen_random_uuid(), null, 'too much'),
  ('expense', 100, null, null, 'cash', gen_random_uuid(), null, 'no category'),
  ('expense', 100, ' x ', null, 'cash', gen_random_uuid(), null, 'short category'),
  ('take_out', 100, 'Paper', null, 'cash', gen_random_uuid(), null, 'a transfer has no category'),
  ('take_out', 100, null, null, 'wallet', gen_random_uuid(), null, 'a transfer is cash'),
  ('take_out', 100, null, null, 'cash', gen_random_uuid(), E'a\tb', 'control characters'),
  ('expense', 100, 'Paper', null, 'cash', null, null, 'no request id')) x(t, a, c, d, m, r, n, why);
select is(tests.entry('ownerA', 'put_in', 50000), 'ok', 'opening cash');
select is(tests.entry('staffA3', 'expense', 12000, '  Paper   A4 ', p_request => '00000000-0000-4000-8000-000000000001'), 'ok', 'an expense');
select is(tests.entry('staffA3', 'expense', 12000, 'Paper A4', p_request => '00000000-0000-4000-8000-000000000001'), 'ok', 'sent again: nothing new');
select is(tests.entry('staffA3', 'expense', 12001, 'Paper A4', p_request => '00000000-0000-4000-8000-000000000001'), 'PT409', 'another amount under the same id');
select is(tests.entry('staffA3', 'income', 7000, 'Books', p_method => 'wallet'), 'ok', 'electronic income');
select is(tests.entry('ownerA', 'income', 3000, 'Books'), 'ok', 'cash income');
select is(tests.entry('ownerA', 'expense', 40000, 'Rent', tests.today() - 1), 'ok', 'yesterday is still open');
select is(tests.entry('ownerA', 'expense', 1, 'Rent', tests.today() + 1), 'PT409', 'not tomorrow');
select is(tests.entry('ownerA', 'expense', 1, 'Rent', tests.today() - 400), 'PT409', 'not years ago');
select is((select count(*)::int from public.cashbox_transactions where category = 'Paper A4'), 1, 'one entry, spaces cleaned');
select is(tests.ask('staffA3', 'public.cash_today()') - '{today,open_from,waiting_from,categories}'::text[],
  '{"closed_on": null, "opening": 0, "cash_in": 3000, "cash_out": 52000, "put_in": 50000, "taken_out": 0, "electronic": 7000, "expected": 1000}', 'the drawer');
select is(tests.ask('staffA3', 'public.cash_today()') -> 'waiting_from', to_jsonb(tests.today() - 1), 'yesterday waits for a close');
select is(tests.ask('staffA3', 'public.cash_today()') -> 'categories', '{"income": ["Books"], "expense": ["Paper A4", "Rent"]}', 'names to offer');
select is(tests.ask('ownerB', 'public.cash_today()') -> 'expected', '0', 'another center sees nothing of it');

-- ============================================================ undo
select is(tests.err('staffA3', format($$select public.undo_cash_entry(%s, 'mistake')$$, tests.entry_id('Rent'))), 'PT403', 'staff undo only their own');
select is(tests.err('ownerB', format($$select public.undo_cash_entry(%s, 'mistake')$$, tests.entry_id('Rent'))), 'PT404', 'not from another center');
select is(tests.err('staffA3', format($$select public.undo_cash_entry(%s, 'x')$$, tests.entry_id('Paper A4'))), 'PT422', 'a reason is needed');
select is(tests.err('staffA3', format($$select public.undo_cash_entry(%s, 'wrong amount')$$, tests.entry_id('Paper A4'))), 'ok', 'his own');
select is(tests.err('ownerA', format($$select public.undo_cash_entry(%s, 'wrong amount')$$, tests.entry_id('Paper A4'))), 'PT409', 'once only');
select is(tests.err('ownerA', format($$select public.undo_cash_entry(%s, 'wrong amount')$$, tests.entry_id('Paper A4', true))), 'PT404', 'an undo is not undone');
select is((select array_agg(x ->> 'undone_reason' order by (x ->> 'id')::bigint) from (select tests.ask('ownerA', '(select jsonb_agg(e) from public.cash_entries(tests.today() - 5, tests.today()) e)') j) q, jsonb_array_elements(q.j) x
           where x ->> 'category' = 'Paper A4'), array['wrong amount', null], 'both entries stay visible');

-- ============================================================ closing
select is(tests.close('staffA3', tests.today() - 1, 0, 0), 'PT409', 'the expected figure must be the real one');
select is(tests.ask('staffA3', 'public.cash_close_preview(tests.today() - 1)') -> 'expected', '-40000', 'yesterday alone');
select is(tests.close('staffA3', tests.today(), 13000, 12500), 'PT422', 'a difference needs a note');
select is(tests.close('staffA3', tests.today() + 1, 13000, 13000), 'PT422', 'the future cannot be closed');
select is(tests.close('staffA3', tests.today(), 13000, 12500, 'five pounds missing'), 'ok', 'closed with a difference');
select is(tests.close('staffA3', tests.today(), 13000, 12500, 'five pounds missing'), 'ok', 'sent again: fine');
select is(tests.close('ownerA', tests.today(), 13000, 13000), 'PT409', 'a closed day cannot be closed again');
select is((select (from_date, opening_cash_piasters, expected_cash_piasters, counted_cash_piasters, difference_piasters, electronic_piasters, closed_by)::text from public.cashbox_days),
  (tests.today() - 1, 0::bigint, 13000::bigint, 12500::bigint, -500::bigint, 7000::bigint, tests.id('staffA3'))::text, 'the close, exact');
select throws_ok('update public.cashbox_days set note = null', 'PT403', null, 'a close cannot be edited');
select throws_ok('delete from public.cashbox_days', 'PT403', null, 'nor deleted');
select throws_ok($$insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, category, created_by)
  values (tests.id('A'), tests.today(), 'income', 'cash', 5, 'Late', tests.id('ownerA'))$$, 'PT409', null, 'nothing lands in a closed day');
select is(tests.entry('ownerA', 'expense', 100, 'Rent', tests.today() - 1), 'PT409', 'the days before are closed too');

-- ============================================================ reopening
select is(tests.err('ownerA', $$select public.reopen_cash_day(tests.today() - 1, 'counted wrong')$$), 'PT409', 'only the last close');
select is(tests.err('ownerA', $$select public.reopen_cash_day(tests.today(), '')$$), 'PT422', 'a reason is needed');
select is(tests.err('ownerA', $$select public.reopen_cash_day(tests.today(), 'counted wrong')$$), 'ok', 'reopened');
select is((select count(*)::int from public.cashbox_days), 0, 'the day is open');
select is(tests.close('ownerA', tests.today(), 13000, 13000), 'ok', 'closed again');
select is(tests.ask('staffA3', '(select d.reopened from public.cash_days() d)') #- '{0,at}',
  jsonb_build_array(jsonb_build_object('reason', 'counted wrong', 'by', (select display_name from public.accounts where user_id = tests.id('ownerA')), 'counted', 12500, 'expected', 13000)),
  'the first close stays visible');
select throws_ok('update public.cashbox_reopenings set reason = ''other''', 'PT403', null, 'and cannot be edited');
select is(tests.entry('ownerA', 'income', 2500, 'Late'), 'ok', 'money after the close');
select is((select business_date from public.cashbox_transactions where category = 'Late'), tests.today() + 1, 'counts tomorrow');
select is(tests.ask('ownerA', 'public.cash_today()') -> 'expected', '15500', 'and is in the drawer');
select is(tests.err('ownerA', $$select public.reopen_cash_day(tests.today(), 'counted wrong')$$), 'PT409', 'too late to reopen');
select is((select array_agg(action order by id) from public.audit_log where action in ('cash.close', 'cash.reopen')), array['cash.close', 'cash.reopen', 'cash.close'], 'audited');

-- ============================================================ report
select is(tests.ask('staffA3', 'public.cash_report(tests.today() - 1, tests.today() + 1)') - '{staff,days,categories,methods}'::text[],
  '{"collected": 0, "returned": 0, "other_income": 12500, "expenses": 40000, "payouts": 0, "net": -27500, "put_in": 50000, "taken_out": 0, "difference": 0, "by_month": false}', 'totals');
select is(tests.ask('staffA3', 'public.cash_report(tests.today() - 1, tests.today() + 1)') -> 'categories',
  '[{"kind": "income", "name": "Books", "amount": 10000}, {"kind": "income", "name": "Late", "amount": 2500}, {"kind": "expense", "name": "Rent", "amount": 40000}]', 'by category, the undone one is gone');
select is((select sum((d ->> 'income')::bigint - (d ->> 'expenses')::bigint) from jsonb_array_elements(tests.ask('ownerA', 'public.cash_report(tests.today() - 1, tests.today() + 1)') -> 'days') d), -27500::numeric, 'the days add up');
select is((select jsonb_array_length(tests.ask('ownerA', 'public.cash_report(tests.today() - 100, tests.today())') -> 'days')),
  (select count(distinct date_trunc('month', d))::int from unnest(array[tests.today(), tests.today() - 1]) d), 'a long period goes by month');
select is(tests.err('ownerA', 'select public.cash_report(tests.today() - 400, tests.today())'), 'PT422', 'a year at most');

-- ============================================================ payments feed it
select tests.as_postgres();
select is(tests.problems(), 'none', 'the rollup equals the ledger, and closes add up');
update public.cashbox_daily_stats set in_piasters = in_piasters + 1 where category = 'Late';
select is(tests.problems(), format('day %s income cash: rollup differs from the cashbox', tests.today() + 1), 'a wrong rollup is found');

-- ============================================================ tables
create temp table t140 as select unnest(array['cashbox_categories', 'cashbox_daily_stats', 'cashbox_reopenings', 'cashbox_days', 'cashbox_transactions']) as t; grant select on t140 to public;
select is(tests.err(w, format('insert into public.%I default values', t)), '42501', w || ' cannot write ' || t) from t140, unnest(array['ownerA', 'staffA3', 'admin']) w;
create function tests.seen(p_who text, p_table text) returns bigint language plpgsql as $$
declare n bigint;
begin
  perform tests.as_user(p_who, 'aal2');
  execute format('select count(*) from public.%I', p_table) into n;
  perform tests.as_postgres();
  return n;
end $$;
select ok(tests.seen(w, t) > 0, w || ' reads ' || t) from t140, unnest(array['ownerA', 'staffA3']) w;
select is(tests.seen(w, t), 0::bigint, w || ' reads nothing of ' || t) from t140, unnest(array['ownerB', 'staffA2', 'teacherT', 'studentSA', 'admin']) w;
select * from finish();
rollback;
