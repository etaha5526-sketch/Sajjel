// Smoke test: the API gateway and auth service respond within budget.
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  vus: 5,
  duration: '20s',
  thresholds: {
    http_req_failed: ['rate<0.001'],
    http_req_duration: ['p(95)<300', 'p(99)<800'],
  },
};

const BASE_URL = __ENV.BASE_URL || 'http://127.0.0.1:54321';
// Publishable key only (safe for clients). Never pass a secret key here.
const API_KEY = __ENV.PUBLISHABLE_KEY || '';

export default function () {
  const res = http.get(`${BASE_URL}/auth/v1/health`, {
    headers: { apikey: API_KEY },
  });
  check(res, { 'auth health is 200': (r) => r.status === 200 });
}
