// Attendance under load (CLAUDE.md §8): staff of 200 centers scan 300 students a
// second, while phones that were offline send their batches and others load what
// they keep. Start it with attendance.sh, which prepares the data and tokens.
import http from 'k6/http';
import { check } from 'k6';
import exec from 'k6/execution';
import { SharedArray } from 'k6/data';
import { uuidv4 } from './uuid.js';

const RATE = Number(__ENV.RATE || 300);
const SECONDS = Number(__ENV.SECONDS || 40);
const desks = new SharedArray('desks', () => JSON.parse(open('/data/desks.json')));
// Every scan is a student not scanned before, one center after the other.
const scans = new SharedArray('scans', () => JSON.parse(open('/data/scans.json')));

export const options = {
  scenarios: {
    scans: {
      executor: 'constant-arrival-rate',
      exec: 'scan',
      rate: RATE,
      timeUnit: '1s',
      duration: `${SECONDS}s`,
      preAllocatedVUs: 100,
      maxVUs: 400,
    },
    batches: {
      executor: 'constant-arrival-rate',
      exec: 'batch',
      rate: 60,
      timeUnit: '1m',
      duration: `${SECONDS}s`,
      preAllocatedVUs: 5,
      maxVUs: 40,
    },
    packs: {
      executor: 'constant-arrival-rate',
      exec: 'pack',
      rate: 2,
      timeUnit: '1s',
      duration: `${SECONDS}s`,
      preAllocatedVUs: 5,
      maxVUs: 40,
    },
  },
  summaryTrendStats: ['med', 'p(95)', 'p(99)', 'max'],
  thresholds: {
    http_req_failed: ['rate<0.001'],
    checks: ['rate>0.999'],
    dropped_iterations: ['count<1'],
    'http_reqs{scenario:batches}': ['count>0'],
    'http_req_duration{scenario:scans}': ['p(95)<150', 'p(99)<800'],
    'http_req_duration{scenario:batches}': ['p(95)<800'],
    'http_req_duration{scenario:packs}': ['p(95)<800'],
  },
};

function rpc(desk, name, body) {
  return http.post(`${__ENV.BASE_URL}/rest/v1/rpc/${name}`, JSON.stringify(body), {
    headers: {
      apikey: __ENV.PUBLISHABLE_KEY,
      Authorization: `Bearer ${desk.token}`,
      'Content-Type': 'application/json',
    },
    tags: { name },
  });
}

const pick = (list) => list[Math.floor(Math.random() * list.length)];

export function scan() {
  const [d, student] = scans[exec.scenario.iterationInTest];
  const desk = desks[d];
  const res = rpc(desk, 'record_attendance', {
    p_session_id: desk.session,
    p_event_id: uuidv4(),
    p_student_id: student,
    p_let_in: true,
  });
  check(res, { 'scan answered': (r) => r.json('result') === 'recorded' });
}

export function batch() {
  // Batches come from centers of their own, so they do not take the scans' students.
  const desk = pick(desks.filter((d) => d.offline));
  const at = new Date().toISOString();
  const events = desk.students.slice(0, 50).map((id) => ({
    id: uuidv4(),
    session_id: desk.session,
    student_id: id,
    method: 'scan',
    recorded_at: at,
  }));
  const res = rpc(desk, 'sync_attendance', { p_center_id: desk.center, p_events: events });
  check(res, {
    'every event answered': (r) =>
      r.json().length === events.length && r.json().every((e) => ['recorded', 'already'].includes(e.result)),
  });
}

export function pack() {
  const desk = pick(desks);
  const res = rpc(desk, 'offline_pack', { p_center_id: desk.center });
  check(res, { 'pack has sessions': (r) => r.json('sessions').length > 0 });
}
