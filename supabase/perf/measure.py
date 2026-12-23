#!/usr/bin/env python3
"""Times the hot queries on the LOCAL stack after generate.sh, as the real roles
with RLS on, in the largest center (worst case).

Prints a Markdown table. Exits 1 if a hot table is scanned sequentially or a
query passes its budget. `--plans` also prints every plan. `--small` allows
sequential scans, which are right for the small volume used in CI.
Budgets are database time only; the API targets also cover network and PostgREST.
"""
import json
import re
import statistics
import subprocess
import sys

RUNS = 7
READ_BUDGET_MS = 100  # leaves two thirds of the 300 ms API target
HOT = {"attendance", "class_sessions", "students", "enrollments", "subscriptions", "payments",
       "revenue_allocations", "cashbox_transactions", "exam_results", "notification_outbox"}


def k(expr):
    return f"md5({expr})::uuid"


C = k("'c1'")
TODAY = "(now() at time zone 'Africa/Cairo')::date"
MONTH = f"date_trunc('month', {TODAY})::date"

# name, caller, budget, sql. Callers are keys of generate.sql ({x} = a value looked up below).
QUERIES = [
    ("Today's sessions of a center", "w1.1", READ_BUDGET_MS,
     f"select id, subject_id, group_id, starts_at, status from class_sessions where center_id = {C} and business_date = {TODAY} order by starts_at"),
    ("Session roster (group of the session)", "w1.1", READ_BUDGET_MS,
     f"""select s.id, s.student_number, s.full_name from enrollments e join students s on s.center_id = e.center_id and s.id = e.student_id
         where e.center_id = {C} and e.subject_id = '{{subject}}' and e.group_id = '{{group}}' and e.ended_at is null order by s.student_number"""),
    ("Scan: student by number", "w1.1", READ_BUDGET_MS,
     f"select id, full_name, grade from students where center_id = {C} and student_number = 1042"),
    ("Scan: active subscriptions of a student", "w1.1", READ_BUDGET_MS,
     f"""select id, kind, subject_id, ends_on, sessions_total, sessions_used, price_piasters, paid_piasters from subscriptions
         where center_id = {C} and student_id = '{{student}}' and cancelled_at is null and ends_on >= {TODAY}"""),
    ("Attendance: record one student", "service", 50,
     f"""insert into attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
         values ({C}, '{{session}}', {TODAY}, '{{subject}}', '{{student}}', 'present', 'scan', now())
         on conflict (center_id, session_id, business_date, subject_id, student_id) do nothing"""),
    ("Attendance: batch of 200 (offline sync)", "service", 150,
     f"""insert into attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
         select {C}, '{{session}}', {TODAY}, '{{subject}}', student_id, 'present', 'scan', now()
         from enrollments where center_id = {C} and subject_id = '{{subject}}' and group_id = '{{group}}' limit 200
         on conflict (center_id, session_id, business_date, subject_id, student_id) do nothing"""),
    ("Students list (keyset page of 50)", "w1.1", READ_BUDGET_MS,
     f"select id, student_number, full_name, grade from students where center_id = {C} and student_number > 1500 and deleted_at is null order by student_number limit 50"),
    ("Students: search by name (RPC)", "w1.1", READ_BUDGET_MS, "select * from search_students('student 19')"),
    ("Students: search by phone, guardian included", "w1.1", READ_BUDGET_MS, "select * from search_students('0001999')"),
    ("Student page (RPC)", "w1.1", READ_BUDGET_MS, "select student_details('{student}')"),
    ("Scan a card: staff", "w1.1", 50, "select * from student_by_card('CP1.{token}')"),
    ("Scan a card: teacher", "t{tn}", 50, "select * from student_by_card('CP1.{token}')"),
    ("Student home (RPC)", "su{sn}", READ_BUDGET_MS, "select my_student_home()"),
    ("Teacher: search his students", "t{tn}", READ_BUDGET_MS, f"select * from my_teaching_students({C}, null, 0, 50, 'student 9')"),
    ("Teacher: his students (RPC)", "t{tn}", READ_BUDGET_MS,
     f"select * from my_teaching_students({C}, null, 1500, 50)"),
    ("Teacher: attendance of one session", "t{tn}", READ_BUDGET_MS,
     f"select student_id, status from attendance where center_id = {C} and session_id = '{{past}}' and business_date = '{{past_date}}'"),
    ("Attendance: scan a card (RPC)", "w1.1", 50,
     "select record_attendance('{session}', gen_random_uuid(), p_card => 'CP1.{token}', p_let_in => true)"),
    ("Attendance: scan a card, teacher", "t{tn}", 50,
     "select record_attendance('{session}', gen_random_uuid(), p_card => 'CP1.{token}')"),
    ("Attendance: today's sessions with counts (RPC)", "w1.1", READ_BUDGET_MS, f"select * from session_day({C})"),
    ("Attendance: today, teacher", "t{tn}", READ_BUDGET_MS, f"select * from session_day({C})"),
    ("Attendance: sheet of a session (RPC)", "w1.1", READ_BUDGET_MS, "select session_sheet('{past}')"),
    ("Attendance: close a session", "w1.1", 150, "select close_session('{session}')"),
    ("Attendance: phone sends 50 scans (RPC)", "w1.1", 500,
     f"""select sync_attendance({C}, (select jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'session_id', '{{session}}', 'student_id', student_id,
         'method', 'scan', 'recorded_at', now())) from (select student_id from enrollments where center_id = {C} and subject_id = '{{subject}}'
         and group_id = '{{group}}' limit 50) x))"""),
    ("Attendance: what a phone keeps, staff (RPC)", "w1.1", 500, f"select offline_pack({C})"),
    ("Attendance: what a phone keeps, teacher (RPC)", "t{tn}", 500, f"select offline_pack({C})"),
    ("Attendance: a student's month (RPC)", "su{sn}", READ_BUDGET_MS, "select student_attendance()"),
    ("Attendance: a subject's month (RPC)", "w1.1", READ_BUDGET_MS,
     f"select * from attendance_summary({C}, {MONTH}, {TODAY}, '{{subject}}')"),
    ("Attendance: absence list of the center, 3 months", "w1.1", 300,
     f"select * from attendance_summary({C}, {TODAY} - 92, {TODAY}, null, true)"),
    ("Student home: last 30 attendances", "su{sn}", READ_BUDGET_MS,
     f"select session_id, subject_id, business_date, status from attendance where center_id = {C} and student_id = '{{student}}' order by business_date desc limit 30"),
    ("Student: grade history", "su{sn}", READ_BUDGET_MS,
     "select student_exams()"),
    ("Cashbox: the drawer now", "w1.1", READ_BUDGET_MS, "select cash_today()"),
    ("Cashbox: entries of a month (page of 50)", "w1.1", READ_BUDGET_MS, f"select * from cash_entries({MONTH}, {TODAY})"),
    ("Cashbox: report of a month", "w1.1", READ_BUDGET_MS, f"select cash_report({MONTH}, {TODAY})"),
    ("Cashbox: report of a year", "w1.1", 300, f"select cash_report({TODAY} - 365, {TODAY})"),
    ("Cashbox: record an expense", "w1.1", 50, "select save_cash_entry(gen_random_uuid(), 'expense', 5000, 'cash', 'Paper')"),
    ("Exams: list of a center (page of 30)", "o1", READ_BUDGET_MS, f"select * from exam_list({C})"),
    ("Exams: list of a teacher (page of 30)", "t{tn}", READ_BUDGET_MS, f"select * from exam_list({C})"),
    ("Exams: sheet with ranks", "t{tn}", READ_BUDGET_MS, "select exam_sheet((select id from exams where subject_id = '{subject}' and held_on <= now()::date order by held_on desc limit 1))"),
    ("Exams: save one grade", "t{tn}", 50,
     """select save_grades((select id from exams where subject_id = '{subject}' and held_on <= now()::date order by held_on desc limit 1),
          jsonb_build_array(jsonb_build_object('student_id', '{student}', 'score', 33.5)), 'counted again')"""),
    ("Exams: save 200 grades", "t{tn}", 300,
     """select save_grades(e.id, (select jsonb_agg(jsonb_build_object('student_id', student_id, 'score', 34.5)) from (select student_id from exam_results where exam_id = e.id limit 200) x),
          'counted again') from (select id from exams where subject_id = '{subject}' and held_on <= now()::date order by held_on desc limit 1) e"""),
    ("Exams: report of a center, 90 days", "o1", 500, f"select grades_report({C}, {TODAY} - 90, {TODAY})"),
    ("Exams: report of a subject, 90 days", "t{tn}", 300, f"select grades_report({C}, {TODAY} - 90, {TODAY}, '{{subject}}')"),
    ("Notes of a student", "o1", READ_BUDGET_MS, "select * from student_notes('{student}')"),
    ("Payments list (keyset page of 50)", "o1", READ_BUDGET_MS,
     f"select id, receipt_number, amount_piasters, business_date from payments where center_id = {C} and business_date <= {TODAY} order by business_date desc, id limit 50"),
    ("احسبلي: money of one teacher, open month", "o1", READ_BUDGET_MS,
     f"""select subject_id, sum(gross_piasters), sum(teacher_piasters), sum(center_piasters), sum(pending_piasters) from revenue_allocations
         where center_id = {C} and teacher_user_id = '{{teacher}}' and business_date >= {MONTH} group by subject_id"""),
    ("احسبلي: attendance of one subject, open month", "o1", READ_BUDGET_MS,
     f"select count(*) from attendance where center_id = {C} and subject_id = '{{subject}}' and status = 'present' and business_date between {MONTH} and {TODAY}"),
    ("Unpaid subscriptions (page of 50)", "o1", READ_BUDGET_MS,
     f"""select id, student_id, price_piasters - paid_piasters from subscriptions
         where center_id = {C} and cancelled_at is null and paid_piasters < price_piasters order by id limit 50"""),
    ("Owner dashboard: this month (RPC)", "o1", READ_BUDGET_MS, f"select center_dashboard({MONTH}, {TODAY})"),
    ("Owner dashboard: a year (RPC)", "o1", READ_BUDGET_MS, f"select center_dashboard({TODAY} - 365, {TODAY})"),
    ("Teacher dashboard (RPC)", "t{tn}", READ_BUDGET_MS, "select teacher_dashboard()"),
    ("Outbox worker: next 100 due", "service", READ_BUDGET_MS,
     "select id, created_at from notification_outbox where status = 'pending' and next_attempt_at <= now() order by next_attempt_at limit 100 for update skip locked"),
    ("Subjects list with prices, groups, times", "o1", READ_BUDGET_MS,
     """select s.id, s.name, (select json_agg(p.amount_piasters) from subject_prices p where p.subject_id = s.id and p.valid_to is null),
         (select json_agg(g.name) from subject_groups g where g.subject_id = s.id and g.deleted_at is null),
         (select json_agg(x.starts_at) from schedule_slots x where x.subject_id = s.id)
         from subjects s where s.deleted_at is null order by s.name limit 500"""),
    ("Teacher home: subjects of all his centers", "t{tn}", READ_BUDGET_MS,
     "select s.id, s.name, (select json_agg(x.starts_at) from schedule_slots x where x.subject_id = s.id) from subjects s where s.deleted_at is null limit 500"),
    ("Admin: dashboard (all centers)", "a1", 200, "select admin_dashboard()"),
    ("Admin: centers (page of 30)", "a1", READ_BUDGET_MS, "select * from admin_centers()"),
    ("Admin: one center", "a1", READ_BUDGET_MS, f"select admin_center({C})"),
    ("Admin: search a center's students", "a1", READ_BUDGET_MS, f"select * from admin_students({C}, '10', 0)"),
    ("Admin: one student", "a1", READ_BUDGET_MS, "select admin_student('{student}')"),
    ("Money: a student's account (RPC)", "w1.1", READ_BUDGET_MS, "select student_account('{student}')"),
    ("Money: latest receipts (page of 50)", "w1.1", READ_BUDGET_MS, "select * from receipts()"),
    ("Money: receipts of one student", "w1.1", READ_BUDGET_MS, "select * from receipts('{student}')"),
    ("Money: own receipts", "su{sn}", READ_BUDGET_MS, "select * from receipts()"),
    ("Money: receipts of a day", "w1.1", READ_BUDGET_MS, f"select * from receipts(p_date => {TODAY} - 20)"),
    ("Money: students who owe (page of 50)", "w1.1", READ_BUDGET_MS, "select * from students_owing()"),
    ("Money: students to renew (page of 50)", "w1.1", READ_BUDGET_MS, "select * from renewals()"),
    ("Money: sell a bundle and collect", "w1.1", READ_BUDGET_MS,
     "select * from sell_subscription('{student}', gen_random_uuid(), (select id from subject_prices where subject_id = '{subject}' and model = 'session_bundle' and valid_to is null), p_pay_piasters => 100)"),
    ("احسبلي: one teacher, open month (RPC)", "o1", 150, f"select calc_report({C}, '{{teacher}}', {MONTH}, {TODAY})"),
    ("احسبلي: one teacher, last month, closed (RPC)", "o1", 50,
     f"select calc_report({C}, '{{teacher}}', ({MONTH} - interval '1 month')::date, {MONTH} - 1)"),
    ("احسبلي: one teacher, any 90 days (RPC)", "o1", 300, f"select calc_report({C}, '{{teacher}}', {TODAY} - 90, {TODAY})"),
    ("احسبلي: the center's month (RPC)", "o1", READ_BUDGET_MS, "select accounting_month()"),
    ("احسبلي: the teacher's dues (RPC)", "t{tn}", READ_BUDGET_MS, "select my_dues()"),
    ("احسبلي: pay a teacher", "o1", READ_BUDGET_MS, "select pay_teacher('{teacher}', 100, 'cash', gen_random_uuid())"),
    ("Guardian messages: home (RPC)", "w1.1", READ_BUDGET_MS, "select whatsapp_home()"),
    ("Guardian messages: log (page of 50)", "w1.1", READ_BUDGET_MS, "select * from message_log()"),
    ("Guardian messages: not agreed (page of 50)", "w1.1", READ_BUDGET_MS, "select * from consent_list('waiting')"),
    ("Guardian messages: weekly preview", "w1.1", READ_BUDGET_MS, "select preview_weekly_report('{student}')"),
    ("Guardian messages: a worker takes 50", "service", 150,
     "select svc_outbox_claim((select decrypted_secret from vault.decrypted_secrets where name = 'worker_key'), 50)"),
    ("Billing: the owner's month so far (RPC)", "o1", READ_BUDGET_MS, "select my_billing()"),
    ("Copy of the center: students (page of 1000)", "o1", 500, "select export_center_data('students')"),
    ("Copy of the center: subscriptions (page of 1000)", "o1", 500, "select export_center_data('subscriptions')"),
    ("Copy of the center: payments (page of 1000)", "o1", 500, "select export_center_data('payments')"),
    ("Copy of the center: attendance (page of 1000)", "o1", 500, "select export_center_data('attendance')"),
    ("Copy of the center: grades (page of 1000)", "o1", 500, "select export_center_data('grades')"),
    ("Account deletion requests (admin)", "a1", READ_BUDGET_MS, "select admin_deletion_requests()"),
    ("Billing: note on the owner's home page", "o1", 50, "select my_billing_due()"),
    ("Billing: counting a month of a center", "service", 500,
     f"select count(*) from private.center_usage({C}, ({MONTH} - interval '1 month')::date)"),
    ("Billing: one invoice", "o1", READ_BUDGET_MS, "select my_invoice((select id from my_invoices() limit 1))"),
    ("Billing: revenue (admin)", "a1", 200, "select admin_billing()"),
    ("Billing: usage this month (page of 30 centers)", "a1", 500, "select * from admin_usage()"),
    ("Billing: overdue invoices (page of 30)", "a1", READ_BUDGET_MS, "select * from admin_invoices('overdue')"),
    ("Admin: teachers (page of 30)", "a1", READ_BUDGET_MS, "select * from admin_teachers()"),
    ("Admin: audit log (page of 50)", "a1", READ_BUDGET_MS, "select * from admin_audit()"),
]


def psql(sql):
    r = subprocess.run(["docker", "exec", "-i", "supabase_db_centers_app", "psql", "-U", "postgres", "-qAtX", "-F", "|",
                        "-v", "ON_ERROR_STOP=1"], input=sql, capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stderr)
    return r.stdout


def walk(node):
    yield node
    for child in node.get("Plans", []):
        yield from walk(child)


row = psql(f"""
select s.id, s.subject_id, s.group_id, s.teacher_user_id, st.id, st.student_number - 1000,
  (select n from generate_series(1, 20000) n where {k("'t' || n")} = s.teacher_user_id), p.id, p.business_date, st.qr_token
from class_sessions s
join lateral (select st.* from enrollments e join students st on st.id = e.student_id where e.group_id = s.group_id order by student_number limit 1) st on true
join lateral (select p.* from class_sessions p where p.group_id = s.group_id and p.business_date < s.business_date order by p.business_date desc limit 1) p on true
where s.center_id = {C} and s.business_date = {TODAY} order by s.id limit 1""").strip().split("|")
if len(row) != 10:
    sys.exit("no data: run generate.sh first (sessions are generated for the day it runs)")
values = dict(zip(["session", "subject", "group", "teacher", "student", "sn", "tn", "past", "past_date", "token"], row))

failed = False
print("| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |\n|---|---|---|---|---|---|---|")
for name, caller, budget, sql in QUERIES:
    caller, sql = caller.format(**values), sql.format(**values)
    if caller == "service":
        login = ""
        label = "server"
    else:
        aal = "aal2" if caller == "a1" else "aal1"
        login = (f"select set_config('request.jwt.claims', json_build_object('sub', {k(chr(39) + caller + chr(39))}, "
                 f"'role', 'authenticated', 'aal', '{aal}')::text, true) \\g /dev/null\nset local role authenticated;\n")
        label = {"w": "staff", "o": "owner", "t": "teacher", "s": "student", "a": "admin"}[caller[0]]
    out = psql(("begin;\n" + login + f"explain (analyze, buffers, format json) {sql};\nrollback;\n") * RUNS)
    plans = [json.loads(p)[0] for p in re.findall(r"^\[.*?^\]", out, re.S | re.M)]
    assert len(plans) == RUNS, out
    ms = [p["Execution Time"] + p["Planning Time"] for p in plans]
    top = plans[-1]["Plan"]
    rows = top["Actual Rows"]
    if top["Node Type"] == "ModifyTable":
        rows = top.get("Tuples Inserted", rows)
    scans = {re.sub(r"_y\d{4}m\d\d$", "", n["Relation Name"]) for n in walk(top) 
             if n["Node Type"] == "Seq Scan" and n["Shared Hit Blocks"] + n["Shared Read Blocks"] > 0} & HOT  # empty partitions are fine
    slow = statistics.median(ms) > budget
    failed |= slow or (bool(scans) and "--small" not in sys.argv)
    note = (" **SEQ SCAN: " + ", ".join(sorted(scans)) + "**" if scans else "") + (" **OVER BUDGET**" if slow else "")
    print(f"| {name}{note} | {label} | {statistics.median(ms):.1f} | {max(ms):.1f} | "
          f"{top['Shared Hit Blocks'] + top['Shared Read Blocks']} | {rows:g} | {budget} |")
    if "--plans" in sys.argv:
        print(json.dumps(top, indent=1), file=sys.stderr)
sys.exit(failed)
