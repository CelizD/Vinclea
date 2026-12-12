// F12/hardening: informal load baseline. It MEASURES and reports; it asserts only that nothing answered 5xx. No SLA exists yet (TESTING_SPECIFICATION).
// CLI: BASE_URL=http://127.0.0.1:3001 PATHS=/health,/api/v1/public/schedules/<43 chars> CONCURRENCY=20 DURATION_MS=5000 node tests/performance/load-baseline.mjs
// Routes that need a session: HEADERS='{"cookie":"..."}' (never commit a real value). `measure` is also used in-process by the HTTP integration test.
import process from "node:process";
import { performance } from "node:perf_hooks";
import { fileURLToPath, URL } from "node:url";
const { fetch } = globalThis;

const percentile = (sorted, p) => sorted.length === 0 ? 0 : sorted[Math.min(sorted.length - 1, Math.floor((p / 100) * sorted.length))];

/**
 * Hits each path with `concurrency` workers for `durationMs` and returns one row per path (secrets in paths are masked).
 * Writes: pass `method` and `body`/`headers` as functions of a per-path request counter (e.g. a fresh Idempotency-Key and a unique code each time).
 */
export async function measure({ base, paths, headers = {}, method = "GET", body, concurrency = 20, durationMs = 5000 }) {
  const report = [];
  for (const path of paths) {
    const latencies = [], statuses = new Map();
    let errors = 0, counter = 0;
    const started = Date.now();
    const stopAt = started + Math.max(200, durationMs);
    await Promise.all(Array.from({ length: Math.max(1, concurrency) }, async () => {
      while (Date.now() < stopAt) {
        const n = counter++;
        const t0 = performance.now();
        try {
          const response = await fetch(base + path, { method, headers: typeof headers === "function" ? headers(n) : headers, ...(body === undefined ? {} : { body: typeof body === "function" ? body(n) : body }) });
          await response.arrayBuffer();
          latencies.push(performance.now() - t0);
          statuses.set(response.status, (statuses.get(response.status) ?? 0) + 1);
        } catch { errors += 1; }
      }
    }));
    latencies.sort((a, b) => a - b);
    report.push({
      method, path: path.replace(/[A-Za-z0-9_-]{40,}/g, ":token").replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g, ":id"), concurrency, requests: latencies.length, errors,
      rps: Math.round(latencies.length / ((Date.now() - started) / 1000)),
      p50Ms: +percentile(latencies, 50).toFixed(2), p95Ms: +percentile(latencies, 95).toFixed(2), p99Ms: +percentile(latencies, 99).toFixed(2),
      statuses: Object.fromEntries(statuses),
    });
  }
  return report;
}

export function hasFailures(report) {
  return report.some((item) => item.errors > 0 || item.requests === 0 || Object.keys(item.statuses).some((status) => Number(status) >= 500));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const base = process.env.BASE_URL ?? "http://127.0.0.1:3001";
  const report = await measure({
    base, paths: (process.env.PATHS ?? "/health").split(",").map((item) => item.trim()).filter(Boolean),
    headers: process.env.HEADERS ? JSON.parse(process.env.HEADERS) : {},
    concurrency: Number(process.env.CONCURRENCY ?? 20), durationMs: Number(process.env.DURATION_MS ?? 5000),
  });
  process.stdout.write(JSON.stringify({ base: new URL(base).origin, report }, null, 2) + "\n");
  if (hasFailures(report)) process.exit(1);
}
