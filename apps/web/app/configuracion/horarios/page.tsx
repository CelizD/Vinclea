"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureFailureMessage, structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

type Snapshot = { id: string; contentHash: string; createdAt: string; stats?: { requirements?: number; unscheduled?: number } };
type Job = {
  id: string; snapshotId: string; jobStatus: "queued" | "running" | "completed" | "cancelled" | "failed";
  solverStatus: "optimal" | "feasible" | "infeasible" | "unknown" | null; completeness: "complete" | "partial" | "none" | null;
  params: { timeLimitSeconds: number; seed: number; requireComplete: boolean }; failure: string | null; stale: boolean; createdAt: string;
};
type Placement = { requirementId: string; occurrence: number; blockIds: string[]; spaceId: string };
type JobDetail = Job & {
  result: { placements: Placement[]; unplaced: Array<{ requirementId: string; occurrence: number; reason: string }>; score: number | null } | null;
  validation: { valid: boolean; placed: number; expected: number; violations: Array<{ code: string }>; warnings: Array<{ code: string }> } | null;
};

const JOB_STATUS: Record<Job["jobStatus"], string> = { queued: "en cola", running: "en ejecución", completed: "terminado", cancelled: "cancelado", failed: "falló" };
const SOLVER: Record<string, string> = { optimal: "óptimo", feasible: "factible (no se demostró que sea el mejor)", infeasible: "infactible (demostrado)", unknown: "desconocido (el tiempo se agotó sin una conclusión)" };
const COMPLETENESS: Record<string, string> = { complete: "completo", partial: "parcial", none: "sin sesiones colocadas" };
const FAILURES: Record<string, string> = {
  scheduler_not_configured: "El servicio de horarios no está configurado.", scheduler_unreachable: "No se pudo contactar al servicio de horarios.",
  scheduler_malformed_response: "El servicio de horarios respondió algo inválido.", validator_rejected_solution: "El validador independiente rechazó la propuesta; se descartó.",
};
const UNPLACED: Record<string, string> = { no_candidates: "ninguna opción cumple las reglas duras", not_placed_in_best_solution: "no cupo en la mejor solución hallada", no_solution_found: "no se halló solución en el tiempo dado" };
const failureText = (value: string) => FAILURES[value] ?? (value.startsWith("scheduler_http_") ? `El servicio de horarios respondió con error (${value.slice(15)}).` : value);
const stamp = (value: string) => new Date(value).toLocaleString("es-MX");

function useAction() {
  const attempt = useRef<string | null>(null);
  const [failure, setFailure] = useState<number | null>(null);
  const [busy, setBusy] = useState(false);
  async function run(path: string, body: unknown, done: () => void) {
    attempt.current ??= crypto.randomUUID();
    setBusy(true);
    const result = await structureRequest<unknown>(path, { body, key: attempt.current });
    setBusy(false);
    if (result.ok) { attempt.current = null; setFailure(null); done(); } else setFailure(result.status);
  }
  return { run, failure, busy };
}

function JobResult({ base, job }: { base: string; job: Job }) {
  const detail = useResource<{ job: JobDetail }>(`${base}/jobs/${job.id}`);
  if (detail.loading) return <p role="status" className="text-xs">Cargando resultado…</p>;
  if (detail.failure !== null) return <StructureFailure status={detail.failure} />;
  const { result, validation } = detail.data!.job;
  if (!result || !validation) return <p className="text-xs text-muted-foreground">Este trabajo no guardó resultado.</p>;
  return (
    <div className="space-y-2 rounded-md border p-3 text-sm" aria-label={`Resultado del trabajo ${job.id}`}>
      <p>Sesiones colocadas: <strong>{validation.placed}</strong> de {validation.expected}. Validador independiente: {validation.valid ? "aprobó" : "rechazó"}.</p>
      {validation.warnings.length > 0 && <p className="text-xs text-muted-foreground">Avisos: {validation.warnings.map((item) => item.code).join(", ")}.</p>}
      {result.unplaced.length > 0 && (
        <div>
          <p className="font-medium text-destructive">Sin colocar ({result.unplaced.length}):</p>
          <ul className="list-disc pl-5">{result.unplaced.slice(0, 50).map((item, index) => <li key={index}>{item.requirementId} · sesión {item.occurrence + 1}: {UNPLACED[item.reason] ?? item.reason}</li>)}</ul>
        </div>
      )}
      <p className="text-xs text-muted-foreground">Esta propuesta es evidencia: no se publica ni se aplica a ningún horario.</p>
    </div>
  );
}

export default function SchedulesPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canSchedule && item.campuses.length > 0), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  const [periodId, setPeriodId] = useState("");
  const [seconds, setSeconds] = useState("30");
  const [complete, setComplete] = useState(false);
  const [opened, setOpened] = useState<string | null>(null);
  useEffect(() => { if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id); }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => { if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? ""); }, [institution, campusId]);
  const planning = useResource<{ planning: { periods: Array<{ id: string; code: string; name: string }> } }>(institution ? `institutions/${institution.id}/academic/planning` : null);
  const periods = planning.data?.planning.periods ?? [];
  useEffect(() => { if (periods.length > 0 && !periods.some((item) => item.id === periodId)) setPeriodId(periods[0].id); }, [periods, periodId]);
  const base = institution && campusId ? `institutions/${institution.id}/scheduling/campuses/${campusId}` : null;
  const snapshots = useResource<{ snapshots: Snapshot[] }>(base && periodId ? `${base}/periods/${periodId}/snapshots` : null);
  const jobs = useResource<{ jobs: Job[] }>(base && periodId ? `${base}/periods/${periodId}/jobs` : null);
  const active = (jobs.data?.jobs ?? []).some((job) => job.jobStatus === "queued" || job.jobStatus === "running");
  const reloadJobs = jobs.reload;
  useEffect(() => {
    if (!active) return;
    const timer = setInterval(reloadJobs, 3000);
    return () => clearInterval(timer);
  }, [active, reloadJobs]);
  const snapshotAction = useAction();
  const jobAction = useAction();
  const cancelAction = useAction();
  const limit = Number(seconds);
  const limitValid = Number.isInteger(limit) && limit >= 1 && limit <= 300;

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para generar horarios o no tienes un campus concedido.</p>;

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Campus y periodo</CardTitle></CardHeader>
        <CardContent className="grid gap-4 sm:grid-cols-3">
          <div className="space-y-1.5">
            <Label htmlFor="institution">Institución</Label>
            <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="campus">Campus</Label>
            <select id="campus" value={campusId} onChange={(event) => setCampusId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {(institution?.campuses ?? []).map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}
            </select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="period">Periodo</Label>
            <select id="period" value={periodId} onChange={(event) => setPeriodId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {periods.map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}
            </select>
          </div>
        </CardContent>
      </Card>
      <StructureFailure status={planning.failure ?? snapshots.failure ?? jobs.failure} />
      {base && periodId && (
        <>
          <Card>
            <CardHeader><CardTitle>Instantáneas de datos</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              <p className="text-xs text-muted-foreground">Una instantánea congela los datos de planificación. Es inmutable y los trabajos siempre se ejecutan sobre una instantánea, nunca sobre datos que cambian.</p>
              <Button type="button" disabled={snapshotAction.busy} onClick={() => snapshotAction.run(`${base}/periods/${periodId}/snapshots`, {}, snapshots.reload)}>Generar instantánea</Button>
              {snapshotAction.failure !== null && <p role="alert" className="text-sm text-destructive">{structureFailureMessage(snapshotAction.failure)}</p>}
              {(snapshots.data?.snapshots ?? []).length === 0 ? <p className="text-sm text-muted-foreground">Sin instantáneas.</p> : (
                <ul aria-label="Instantáneas" className="space-y-2 text-sm">
                  {snapshots.data!.snapshots.map((item) => (
                    <li key={item.id} className="flex flex-wrap items-center gap-2">
                      <span>{stamp(item.createdAt)} · {item.contentHash.slice(0, 8)}</span>
                      <Button type="button" variant="outline" size="sm" disabled={jobAction.busy || !limitValid} aria-label={`Generar horario con la instantánea ${item.contentHash.slice(0, 8)}`}
                        onClick={() => jobAction.run(`${base}/snapshots/${item.id}/jobs`, { timeLimitSeconds: limit, seed: 0, requireComplete: complete }, jobs.reload)}>Generar horario</Button>
                    </li>
                  ))}
                </ul>
              )}
              <div className="flex flex-wrap items-end gap-4">
                <div className="space-y-1.5">
                  <Label htmlFor="limit">Tiempo máximo (segundos, 1–300)</Label>
                  <input id="limit" inputMode="numeric" value={seconds} onChange={(event) => setSeconds(event.target.value)} aria-invalid={!limitValid} className="h-9 w-32 rounded-md border bg-background px-3 text-sm" />
                </div>
                <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={complete} onChange={(event) => setComplete(event.target.checked)} />Exigir horario completo</label>
              </div>
              <p className="text-xs text-muted-foreground">El tiempo es solo un presupuesto: agotarlo no demuestra que no exista horario. Las reglas duras nunca se relajan; lo que no cabe queda sin colocar y se informa.</p>
              {jobAction.failure !== null && <p role="alert" className="text-sm text-destructive">{structureFailureMessage(jobAction.failure)}</p>}
            </CardContent>
          </Card>
          <Card>
            <CardHeader><CardTitle>Trabajos de generación</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              {cancelAction.failure !== null && <p role="alert" className="text-sm text-destructive">{structureFailureMessage(cancelAction.failure)}</p>}
              {(jobs.data?.jobs ?? []).length === 0 ? <p className="text-sm text-muted-foreground">Sin trabajos.</p> : (
                <ul aria-label="Trabajos" className="space-y-3 text-sm">
                  {jobs.data!.jobs.map((job) => (
                    <li key={job.id} className="space-y-2">
                      <div className="flex flex-wrap items-center gap-2">
                        <span>{stamp(job.createdAt)} · <strong>{JOB_STATUS[job.jobStatus]}</strong></span>
                        {job.stale && <span className="rounded bg-muted px-1.5 py-0.5 text-xs">obsoleto: hay una instantánea más nueva</span>}
                        {(job.jobStatus === "queued" || job.jobStatus === "running") && (
                          <Button type="button" variant="outline" size="sm" disabled={cancelAction.busy} aria-label={`Cancelar trabajo ${job.id}`} onClick={() => cancelAction.run(`${base}/jobs/${job.id}/cancellation`, {}, jobs.reload)}>Cancelar</Button>
                        )}
                        {job.jobStatus === "completed" && <Button type="button" variant="outline" size="sm" aria-label={`Ver resultado ${job.id}`} onClick={() => setOpened(opened === job.id ? null : job.id)}>{opened === job.id ? "Ocultar" : "Ver resultado"}</Button>}
                      </div>
                      {job.jobStatus === "completed" && job.solverStatus && job.completeness && (
                        <p className="text-xs text-muted-foreground">Solver: {SOLVER[job.solverStatus]} · Completitud: {COMPLETENESS[job.completeness]}</p>
                      )}
                      {job.jobStatus === "failed" && job.failure && <p role="alert" className="text-xs text-destructive">{failureText(job.failure)}</p>}
                      {opened === job.id && <JobResult base={base} job={job} />}
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
        </>
      )}
    </>
  );
}
