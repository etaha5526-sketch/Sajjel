// A busy moment of the whole platform (CLAUDE.md §8): students, teachers and
// staff read their screens while desks scan and some people sign in. Start it
// with mix.sh, which prepares the data and tokens.
import http from 'k6/http';
import { check } from 'k6';
import exec from 'k6/execution';
import { SharedArray } from 'k6/data';
import { uuidv4 } from './uuid.js';

const env = (name, fallback) => Number(__ENV[name] || fallback);
const READS = env('READS', 300);
const SCANS = env('SCANS', 50);
const LOGINS = env('LOGINS', 2);
const SECONDS = env('SECONDS', 40);
const load = (name) => new SharedArray(name, () => JSON.parse(open(`/data/${name}.json`)));
const students = load('students');
const teachers = load('teachers');
const staff = load('staff');
const scans = load('scans');
const logins = load('logins');

const pick = (list) => list[Math.floor(Math.random() * list.length)];
const day = (offset) => new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);

// [weight, who, function, body]
const SCREENS = [
  [40, students, 'my_student_home', () => ({})],
  [6, students, 'student_attendance', () => ({})],
  [6, students, 'student_exams', () => ({})],
  [5, students, 'receipts', () => ({})],
  [6, teachers, 'teacher_dashboard', () => ({})],
  [6, teachers, 'my_teaching_students', (u) => ({ p_center_id: u.center })],
  [2, teachers, 'my_dues', () => ({ p_month: `${day(0).slice(0, 7)}-01` })],
  [9, staff, 'session_day', (u) => ({ p_center_id: u.center })],
  [6, staff, 'search_students', () => ({ p_search: `Student ${1 + Math.floor(Math.random() * 999)}` })],
  [4, staff, 'student_details', (u) => ({ p_student_id: u.student })],
  [3, staff, 'center_dashboard', () => ({ p_from: `${day(0).slice(0, 7)}-01`, p_to: day(0) })],
  [3, staff, 'renewals', () => ({})],
  [2, staff, 'receipts', () => ({ p_date: day(-1) })],
  [2, staff, 'cash_today', () => ({})],
];
const TOTAL = SCREENS.reduce((sum, s) => sum + s[0], 0);

const constant = (exec, rate, vus) => ({
  executor: 'constant-arrival-rate',
  exec,
  rate,
  timeUnit: '1s',
  duration: `${SECONDS}s`,
  preAllocatedVUs: vus,
  maxVUs: vus * 5,
});
export const options = {
  scenarios: {
    reads: constant('read', READS, 100),
    scans: constant('scan', SCANS, 40),
    logins: constant('login', LOGINS, 10),
  },
  summaryTrendStats: ['med', 'p(95)', 'p(99)', 'max'],
  // The targets of CLAUDE.md §8.
  thresholds: {
    http_req_failed: ['rate<0.001'],
    checks: ['rate>0.999'],
    dropped_iterations: ['count<1'],
    'http_req_duration{scenario:reads}': ['p(95)<300', 'p(99)<800'],
    'http_req_duration{scenario:scans}': ['p(95)<150', 'p(99)<800'],
    'http_req_duration{scenario:logins}': ['p(95)<1500'],
    ...Object.fromEntries([...new Set(SCREENS.map((s) => s[2]))].map((n) => [`http_req_duration{name:${n}}`, ['p(99)<5000']])),
  },
};

function post(path, body, token, name) {
  const headers = { apikey: __ENV.PUBLISHABLE_KEY, 'Content-Type': 'application/json' };
  if (token) headers.Authorization = `Bearer ${token}`;
  return http.post(`${__ENV.BASE_URL}${path}`, JSON.stringify(body), { headers, tags: { name } });
}

export function read() {
  let at = Math.random() * TOTAL;
  const [, who, name, body] = SCREENS.find((s) => (at -= s[0]) < 0) || SCREENS[0];
  const user = pick(who);
  check(post(`/rest/v1/rpc/${name}`, body(user), user.token, name), { 'screen answered': (r) => r.status === 200 });
}

export function scan() {
  const [desk, session, student] = scans[exec.scenario.iterationInTest];
  const res = post(
    '/rest/v1/rpc/record_attendance',
    { p_session_id: session, p_event_id: uuidv4(), p_student_id: student, p_let_in: true },
    staff[desk].token,
    'record_attendance',
  );
  check(res, { 'scan answered': (r) => r.status === 200 && r.json('result') === 'recorded' });
}

export function login() {
  const user = logins[exec.scenario.iterationInTest % logins.length];
  const res = post('/functions/v1/auth-login', { kind: 'username', ...user }, null, 'auth-login');
  check(res, { 'signed in': (r) => r.status === 200 });
}
