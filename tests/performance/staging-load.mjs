// Hardening (candidate): load against a REAL, pre-production environment. It only MEASURES and reports: there is no SLA yet, so no latency
// threshold fails it. It does stop itself (abort criteria) if the target starts to answer 5xx or to drop connections, and it refuses to run
// without guard rails. NEVER point it at production or at an environment holding real data. See docs/runbooks/LOAD_TEST.md.
//
// BASE_URL=https://staging.example LOAD_TARGET_CONFIRM=staging.example node tests/performance/staging-load.mjs
// Optional: PATHS=/health,/ready  STEPS=2,5,10  STEP_MS=15000  HEADERS='{"cookie":"..."}' (a session cookie of a SYNTHETIC user; never commit it)
//           WRITES=1 TENANT_ID=… CAMPUS_ID=… ORIGIN=https://staging.example   (creates buildings coded LOADTEST…; see the runbook for cleanup)
//           OUT=report.json
import process from "node:process";
import { writeFileSync } from "node:fs";
import { fileURLToPath, URL } from "node:url";
import { measure } from "./load-baseline.mjs";

export const LIMITS = { maxConcurrency: 50, maxTotalMs: 10 * 60_000 };
const LOCAL = new Set(["localhost", "127.0.0.1", "[::1]"]);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Guard rails: returns the problems that forbid the run (empty = allowed). Pure, so it is unit tested. */
export function checkTarget(env) {
  const problems = [];
  let url;
  try { url = new URL(env.BASE_URL ?? ""); } catch { return ["BASE_URL is required and must be a URL"]; }
  if (!/^https?:$/.test(url.protocol)) problems.push("BASE_URL must be http(s)");
  if (url.protocol !== "https:" && !LOCAL.has(url.hostname)) problems.push("a non-local target must use https");
  if (url.username || url.password) problems.push("BASE_URL must not carry credentials");
  if (env.LOAD_TARGET_CONFIRM !== url.hostname) problems.push(`LOAD_TARGET_CONFIRM must equal the target host (${url.hostname}): it confirms the environment is pre-production with synthetic data`);
  const steps = parseSteps(env.STEPS);
  const stepMs = Number(env.STEP_MS ?? 15_000);
  if (steps.length === 0) problems.push("STEPS must be a list of positive integers");
  if (Math.max(0, ...steps) > LIMITS.maxConcurrency && env.LOAD_ALLOW_HEAVY !== "1") problems.push(`concurrency above ${LIMITS.maxConcurrency} needs LOAD_ALLOW_HEAVY=1`);
  if (!(stepMs >= 1000)) problems.push("STEP_MS must be at least 1000");
  if (steps.length * stepMs > LIMITS.maxTotalMs && env.LOAD_ALLOW_HEAVY !== "1") problems.push("a run longer than 10 minutes needs LOAD_ALLOW_HEAVY=1");
  if (env.WRITES === "1") {
    if (!UUID.test(env.TENANT_ID ?? "") || !UUID.test(env.CAMPUS_ID ?? "")) problems.push("WRITES=1 needs TENANT_ID and CAMPUS_ID (UUIDs)");
    if (!env.ORIGIN) problems.push("WRITES=1 needs ORIGIN (the trusted web origin)");
    if (!env.HEADERS) problems.push("WRITES=1 needs HEADERS with the cookie of a synthetic user");
  }
  if (env.HEADERS) { try { JSON.parse(env.HEADERS); } catch { problems.push("HEADERS must be JSON"); } }
  return problems;
}

export function parseSteps(value = "2,5,10") {
  const steps = value.split(",").map((item) => Number(item.trim()));
  return steps.every((step) => Number.isInteger(step) && step > 0) ? steps : [];
}

/** Abort criteria: any 5xx, any dropped connection, or more than 5% of responses refused by rate limiting (the target is telling us to stop). */
export function shouldAbort(rows) {
  const reasons = [];
  for (const row of rows) {
    const total = Object.values(row.statuses).reduce((sum, count) => sum + count, 0) + row.errors;
    const serverErrors = Object.entries(row.statuses).filter(([status]) => Number(status) >= 500).reduce((sum, [, count]) => sum + count, 0);
    if (serverErrors > 0) reasons.push(`${row.path}: ${serverErrors} server error(s)`);
    if (row.errors > 0) reasons.push(`${row.path}: ${row.errors} dropped connection(s)`);
    if (total > 0 && (row.statuses[429] ?? 0) / total > 0.05) reasons.push(`${row.path}: more than 5% rate limited (429)`);
  }
  return reasons;
}

export async function run(env, log = (line) => process.stdout.write(line + "\n")) {
  const problems = checkTarget(env);
  if (problems.length > 0) return { refused: problems };
  const base = new URL(env.BASE_URL).origin;
  const headers = env.HEADERS ? JSON.parse(env.HEADERS) : {};
  const stepMs = Number(env.STEP_MS ?? 15_000);
  const stages = [];
  let abortedBecause = [];
  for (const concurrency of parseSteps(env.STEPS)) {
    const rows = await measure({ base, paths: (env.PATHS ?? "/health").split(",").map((item) => item.trim()).filter(Boolean), headers, concurrency, durationMs: stepMs });
    if (env.WRITES === "1") {
      const path = `/api/v1/institutions/${env.TENANT_ID}/campuses/${env.CAMPUS_ID}/buildings`;
      const run = `${Date.now().toString(36)}`;
      rows.push(...await measure({
        base, paths: [path], method: "POST", concurrency, durationMs: stepMs,
        headers: (n) => ({ ...headers, origin: env.ORIGIN, "content-type": "application/json", "idempotency-key": `loadtest-${run}-${concurrency}-${n}` }),
        body: (n) => JSON.stringify({ code: `LOADTEST${run}${concurrency}x${n.toString(36)}`.toUpperCase().slice(0, 40), name: "Prueba de carga" }),
      }));
    }
    stages.push({ concurrency, rows });
    log(`# stage ${concurrency}: ` + JSON.stringify(rows.map(({ method, path, requests, rps, p50Ms, p95Ms, p99Ms, statuses, errors }) => ({ method, path, requests, rps, p50Ms, p95Ms, p99Ms, statuses, errors }))));
    abortedBecause = shouldAbort(rows);
    if (abortedBecause.length > 0) break;
  }
  return { target: new URL(env.BASE_URL).host, writes: env.WRITES === "1", stages, abortedBecause };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const result = await run(process.env);
  if (result.refused) { process.stderr.write("refused:\n- " + result.refused.join("\n- ") + "\n"); process.exit(2); }
  const text = JSON.stringify(result, null, 2);
  if (process.env.OUT) writeFileSync(process.env.OUT, text + "\n"); else process.stdout.write(text + "\n");
  if (result.abortedBecause.length > 0) { process.stderr.write("stopped early:\n- " + result.abortedBecause.join("\n- ") + "\n"); process.exit(1); }
}
