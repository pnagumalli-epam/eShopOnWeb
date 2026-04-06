/**
 * k6 load test for eShopOnWeb PublicApi.
 *
 * Usage:
 *   k6 run --vus 50 --duration 2m -e API_URL=https://<api-name>.azurewebsites.net scripts/k6-load-test.js
 *
 * This will ramp CPU on the API App Service plan to trigger autoscaling.
 * Monitor scaling in Azure Portal → App Service Plan → Scale Out (instances).
 */
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.API_URL || 'https://localhost:5099';

export const options = {
  stages: [
    { duration: '30s', target: 20 },   // ramp up
    { duration: '90s', target: 50 },   // sustain – triggers autoscale at CPU > 70%
    { duration: '30s', target: 0 },    // ramp down – triggers scale-in
  ],
  thresholds: {
    http_req_failed:   ['rate<0.05'],   // <5% errors acceptable
    http_req_duration: ['p(95)<3000'],  // 95% requests under 3 s
  },
};

export default function () {
  // Catalog items endpoint
  const catalogRes = http.get(`${BASE_URL}/api/catalog-items?pageIndex=0&pageSize=10`, {
    headers: { Accept: 'application/json' },
  });
  check(catalogRes, {
    'catalog status 200': (r) => r.status === 200,
  });

  // Catalog types
  const typesRes = http.get(`${BASE_URL}/api/catalog-types`, {
    headers: { Accept: 'application/json' },
  });
  check(typesRes, {
    'catalog-types status 200': (r) => r.status === 200,
  });

  sleep(0.5);
}
