/**
 * F07 job runner. The API claims a queued job, sends the stored snapshot to the internal scheduler service and stores the outcome
 * ONLY when the independent validator (inside the scheduler response) accepted the proposal. Anything else makes the job `failed`
 * with an honest reason. A timeout of the HTTP call is a failure of the call, never proof that no schedule exists (BR-11).
 * Nothing is published here: the job result is evidence for a later, explicit publication (F08).
 */
import { claimSchedulingJob, finishSchedulingJob, type PrismaClient } from "@vinclea/database";

type Json = Parameters<typeof finishSchedulingJob>[3]["result"];

const SOLVER_STATUS = new Set(["optimal", "feasible", "infeasible", "unknown"]);
const COMPLETENESS = new Set(["complete", "partial", "none"]);

export interface Verdict { valid: boolean; complete: boolean; placed: number; expected: number; violations: unknown[]; warnings: unknown[] }
export interface SchedulerConfig { url: string; token: string }

export function createSchedulingRunner(client: PrismaClient, config: SchedulerConfig | null, request: typeof fetch = fetch) {
  const inflight = new Set<Promise<void>>();

  async function fail(tenantId: string, jobId: string, reason: string, validation: Json = null) {
    await finishSchedulingJob(client, tenantId, jobId, { solverStatus: null, completeness: null, result: null, validation, failure: reason.slice(0, 500) });
  }

  async function run(tenantId: string, jobId: string) {
    const claimed = await claimSchedulingJob(client, tenantId, jobId);
    if (claimed?.outcome !== "ok") return; // already taken, cancelled or unknown: nothing to do
    const work = claimed.work as { params: { timeLimitSeconds: number; seed: number; requireComplete: boolean }; document: unknown };
    if (!config) return fail(tenantId, jobId, "scheduler_not_configured");
    try {
      const response = await request(new URL("/v1/solve", config.url), {
        method: "POST",
        headers: { "content-type": "application/json", authorization: `Bearer ${config.token}` },
        body: JSON.stringify({ snapshot: work.document, params: work.params }),
        signal: AbortSignal.timeout((work.params.timeLimitSeconds + 60) * 1000),
      });
      if (!response.ok) return fail(tenantId, jobId, `scheduler_http_${response.status}`);
      const body = await response.json() as { result?: { solverStatus?: string; completeness?: string }; validation?: { valid?: boolean } };
      const result = body.result, validation = body.validation;
      if (!result || !validation || !SOLVER_STATUS.has(String(result.solverStatus)) || !COMPLETENESS.has(String(result.completeness))) return fail(tenantId, jobId, "scheduler_malformed_response");
      if (validation.valid !== true) return fail(tenantId, jobId, "validator_rejected_solution", validation as Json);
      await finishSchedulingJob(client, tenantId, jobId, { solverStatus: result.solverStatus!, completeness: result.completeness!, result: result as Json, validation: validation as Json, failure: null });
    } catch {
      await fail(tenantId, jobId, "scheduler_unreachable");
    }
  }

  /** The independent validator, used for manual edits and publication (BR-12, BR-13). Any failure to obtain a verdict is an error: nothing is saved without one. */
  async function validate(snapshot: unknown, placements: unknown[], requireComplete: boolean): Promise<Verdict> {
    if (!config) throw new Error("scheduler_not_configured");
    const response = await request(new URL("/v1/validate", config.url), {
      method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${config.token}` },
      body: JSON.stringify({ snapshot, placements, requireComplete }),
      signal: AbortSignal.timeout(60_000),
    });
    if (!response.ok) throw new Error(`scheduler_http_${response.status}`);
    const body = await response.json() as Partial<Verdict>;
    if (typeof body.valid !== "boolean" || typeof body.complete !== "boolean" || !Array.isArray(body.violations)) throw new Error("scheduler_malformed_response");
    return { valid: body.valid, complete: body.complete, placed: Number(body.placed ?? 0), expected: Number(body.expected ?? 0), violations: body.violations, warnings: Array.isArray(body.warnings) ? body.warnings : [] };
  }

  return {
    validate,
    /** Fire and forget; failures are recorded on the job. A replayed create is harmless because claim only takes `queued` jobs. */
    start(tenantId: string, jobId: string) {
      const task = run(tenantId, jobId).catch(() => undefined).finally(() => inflight.delete(task));
      inflight.add(task);
    },
    /** Lets tests and shutdown wait for running jobs. */
    async idle() { while (inflight.size) await Promise.all([...inflight]); },
  };
}
