// F12: informal load baseline. It MEASURES and reports; it asserts only that nothing answered 5xx. No SLA exists yet (TESTING_SPECIFICATION).
// Usage: BASE_URL=http://127.0.0.1:3001 PATHS=/health,/api/v1/public/schedules/<43 chars> CONCURRENCY=20 DURATION_MS=5000 node tests/performance/load-baseline.mjs
import process from "node:process";
import { performance } from "node:perf_hooks";
import { URL } from "node:url";
const { fetch } = globalThis;

const base = process.env.BASE_URL ?? "http://127.0.0.1:3001";
const paths = (process.env.PATHS ?? "/health").split(",").map((item) => item.trim()).filter(Boolean);
const concurrency = Math.max(1, Number(process.env.CONCURRENCY ?? 20));
const duration = Math.max(500, Number(process.env.DURATION_MS ?? 5000));

const percentile = (sorted, p) => sorted.length === 0 ? 0 : sorted[Math.min(sorted.length - 1, Math.floor((p / 100) * sorted.length))];
const report = [];
for (const path of paths) {
  const latencies = [], statuses = new Map();
  let errors = 0;
  const stopAt = Date.now() + duration;
  const started = Date.now();
  await Promise.all(Array.from({ length: concurrency }, async () => {
    while (Date.now() < stopAt) {
      const t0 = performance.now();
      try {
        const response = await fetch(base + path);
        await response.arrayBuffer();
        latencies.push(performance.now() - t0);
        statuses.set(response.status, (statuses.get(response.status) ?? 0) + 1);
      } catch { errors += 1; }
    }
  }));
  latencies.sort((a, b) => a - b);
  report.push({
    path: path.replace(/[A-Za-z0-9_-]{40,}/g, ":token"), concurrency, requests: latencies.length, errors,
    rps: Math.round(latencies.length / ((Date.now() - started) / 1000)),
    p50Ms: +percentile(latencies, 50).toFixed(2), p95Ms: +percentile(latencies, 95).toFixed(2), p99Ms: +percentile(latencies, 99).toFixed(2),
    statuses: Object.fromEntries(statuses),
  });
}
process.stdout.write(JSON.stringify({ base: new URL(base).origin, report }, null, 2) + "\n");
const serverErrors = report.flatMap((item) => Object.entries(item.statuses)).filter(([status]) => Number(status) >= 500).length;
if (serverErrors > 0 || report.some((item) => item.errors > 0 || item.requests === 0)) process.exit(1);
