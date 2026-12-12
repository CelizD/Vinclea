"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { WeekCalendar } from "./week-calendar";
import { structureAction, structureFailureMessage, structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

type Version = {
  id: string; name: string; status: "draft" | "published" | "superseded" | "discarded"; revision: number; parentId: string | null; assignments: number; stale: boolean;
  validation: { valid?: boolean; complete?: boolean; placed?: number; expected?: number } | null; createdAt: string; publishedAt: string | null;
};
type Job = { id: string; jobStatus: string; stale: boolean; createdAt: string; completeness: string | null };
type Block = { id: string; shiftId: string; weekday: number; start: number; end: number };
type Row = { requirementId: string; occurrence: number; blockIds: string[]; spaceId: string; locked: boolean; weekday: number; start: number; end: number; subject: string; teacher: string; space: string; groups: string[]; teacherId: string; groupIds: string[] };
type PendingList = { total: number; items: Array<{ requirementId: string; occurrence: number; blocksPerSession: number; subject: string | null; teacher: string | null; groups: string[] }>; unassigned: Array<{ group: string | null; subject: string | null; reason: string }> };
type Detail = Version & { pending?: PendingList; assignmentList: Row[]; blocks: Block[]; spaces: Array<{ id: string; code: string; kind: string }>; changes: Array<{ revision: number; at: string; edits: unknown[] }> };
type Verdict = { valid: boolean; complete: boolean; placed: number; expected: number; violations: Array<{ code: string; entity?: string; first?: string; second?: string }>; warnings: Array<{ code: string }> };
type Comparison = { added: unknown[]; removed: unknown[]; changed: Array<{ requirementId: string; occurrence: number; from: { weekday: number; start: number; spaceId: string }; to: { weekday: number; start: number; spaceId: string } }>; unchanged: number };

const STATUS: Record<Version["status"], string> = { draft: "borrador", published: "publicada", superseded: "reemplazada", discarded: "descartada" };
const DAYS = ["", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom"];
const hhmm = (minutes: number) => `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
const stamp = (value: string) => new Date(value).toLocaleString("es-MX");
const VIOLATIONS: Record<string, string> = {
  teacher_overlap: "el docente ya tiene otra sesión a esa hora", group_overlap: "el grupo ya tiene otra sesión a esa hora", space_overlap: "el espacio ya está ocupado a esa hora",
  teacher_unavailable: "el docente no está disponible", space_unavailable: "el espacio no está disponible", space_reserved: "el espacio está reservado o bloqueado", space_capacity: "el espacio es más pequeño que el grupo",
  space_kind: "el tipo de espacio no es el exigido", space_equipment: "falta equipamiento exigido", space_not_accessible: "el grupo requiere un espacio accesible",
  blocks_not_consecutive: "los bloques no son consecutivos", blocks_not_same_day_and_shift: "los bloques no son del mismo día y turno", locked_space_not_kept: "no se conservó el espacio bloqueado", incomplete: "faltan sesiones por colocar",
};
const violationText = (items: Array<{ code: string }>) => items.slice(0, 8).map((item) => VIOLATIONS[item.code] ?? item.code).join("; ");

/** Runs of N consecutive blocks of one shift and day: the places a session of N blocks can start. */
function runs(blocks: Block[], size: number) {
  const groups = new Map<string, Block[]>();
  for (const block of blocks) groups.set(`${block.weekday}|${block.shiftId}`, [...(groups.get(`${block.weekday}|${block.shiftId}`) ?? []), block]);
  const out: Array<{ key: string; label: string; blockIds: string[] }> = [];
  for (const list of groups.values()) {
    list.sort((a, b) => a.start - b.start);
    for (let i = 0; i + size <= list.length; i++) {
      const slice = list.slice(i, i + size);
      if (slice.every((item, j) => j === 0 || slice[j - 1].end === item.start)) out.push({ key: slice.map((item) => item.id).join(","), label: `${DAYS[slice[0].weekday]} ${hhmm(slice[0].start)}–${hhmm(slice[slice.length - 1].end)}`, blockIds: slice.map((item) => item.id) });
    }
  }
  return out.sort((a, b) => a.label.localeCompare(b.label));
}

/** Maps the validator's violations onto the sessions they name (`requirementId#occurrence`); the validator reports at most 50. */
function conflictsBySession(violations: Verdict["violations"]) {
  const map = new Map<string, string[]>();
  const add = (key: string | undefined, code: string) => {
    if (!key || !key.includes("#")) return;
    const text = VIOLATIONS[code] ?? code;
    const list = map.get(key) ?? [];
    if (!list.includes(text)) map.set(key, [...list, text]);
  };
  for (const item of violations) {
    if (item.first || item.second) { add(item.first, item.code); add(item.second, item.code); } else add(item.entity, item.code);
  }
  return map;
}

function useAttempt() {
  const attempt = useRef<string | null>(null);
  return { key: () => (attempt.current ??= crypto.randomUUID()), clear: () => { attempt.current = null; } };
}

function MoveForm({ row, detail, onSubmit }: { row: Row; detail: Detail; onSubmit: (edit: unknown) => void }) {
  const options = useMemo(() => runs(detail.blocks, row.blockIds.length), [detail.blocks, row.blockIds.length]);
  const [slot, setSlot] = useState(options.find((item) => item.blockIds.join(",") === row.blockIds.join(","))?.key ?? options[0]?.key ?? "");
  const [space, setSpace] = useState(row.spaceId);
  return (
    <form aria-label={`Mover ${row.subject} ${row.groups.join(" ")} sesión ${row.occurrence + 1}`} className="mt-2 flex flex-wrap items-end gap-2" onSubmit={(event) => {
      event.preventDefault();
      const chosen = options.find((item) => item.key === slot);
      if (chosen) onSubmit({ op: "move", requirementId: row.requirementId, occurrence: row.occurrence, blockIds: chosen.blockIds, spaceId: space });
    }}>
      <label className="text-xs">Horario<select value={slot} onChange={(event) => setSlot(event.target.value)} className="ml-1 h-8 rounded-md border bg-background px-2 text-sm">{options.map((item) => <option key={item.key} value={item.key}>{item.label}</option>)}</select></label>
      <label className="text-xs">Espacio<select value={space} onChange={(event) => setSpace(event.target.value)} className="ml-1 h-8 rounded-md border bg-background px-2 text-sm">{detail.spaces.map((item) => <option key={item.id} value={item.id}>{item.code}</option>)}</select></label>
      <Button type="submit" size="sm">Aplicar movimiento</Button>
    </form>
  );
}

export default function VersionsPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => (item.canSchedule || item.canViewSchedule) && item.campuses.length > 0), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  const [periodId, setPeriodId] = useState("");
  useEffect(() => { if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id); }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => { if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? ""); }, [institution, campusId]);
  const planning = useResource<{ planning: { periods: Array<{ id: string; code: string; name: string }> } }>(institution ? `institutions/${institution.id}/academic/planning` : null);
  const periods = planning.data?.planning.periods ?? [];
  useEffect(() => { if (periods.length > 0 && !periods.some((item) => item.id === periodId)) setPeriodId(periods[0].id); }, [periods, periodId]);
  const base = institution && campusId ? `institutions/${institution.id}/scheduling/campuses/${campusId}` : null;
  const canEdit = Boolean(institution?.canSchedule), canPublish = Boolean(institution?.canPublish), canView = Boolean(institution?.canViewSchedule);
  const versions = useResource<{ versions: Version[] }>(base && periodId && canEdit ? `${base}/periods/${periodId}/versions` : null);
  const jobs = useResource<{ jobs: Job[] }>(base && periodId && canEdit ? `${base}/periods/${periodId}/jobs` : null);
  const [openId, setOpenId] = useState<string | null>(null);
  const detail = useResource<{ version: Detail }>(base && openId ? `${base}/versions/${openId}` : null);
  const [jobId, setJobId] = useState("");
  const [name, setName] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  const [verdict, setVerdict] = useState<Verdict | null>(null);
  const [moving, setMoving] = useState<string | null>(null);
  const [compareTo, setCompareTo] = useState("");
  const [comparison, setComparison] = useState<Comparison | null>(null);
  const attempt = useAttempt();
  const usableJobs = (jobs.data?.jobs ?? []).filter((job) => job.jobStatus === "completed" && !job.stale);
  const open = detail.data?.version ?? null;
  const refresh = () => { versions.reload(); detail.reload(); };
  const [live, setLive] = useState<Verdict | null>(null);
  const draftOpenId = open?.id, openRevision = open?.revision, openStatus = open?.status;
  // The calendar shows the validator's verdict for the open draft; a failure here is silent (the explicit "Validar" explains errors).
  useEffect(() => {
    setLive(null);
    if (!base || !draftOpenId || openStatus !== "draft") return;
    let current = true;
    structureRequest<{ validation: Verdict }>(`${base}/versions/${draftOpenId}/validation`).then((result) => { if (current && result.ok) setLive(result.body.validation); }).catch(() => undefined);
    return () => { current = false; };
  }, [base, draftOpenId, openRevision, openStatus]);

  async function act(path: string, body: unknown, after?: () => void, description = "El cambio") {
    const result = await structureAction<unknown>(`${base}/${path}`, body, attempt.key());
    if (result.ok) { attempt.clear(); setMessage(null); after?.(); refresh(); return; }
    if (result.status >= 400 && result.status < 500) attempt.clear(); // a network or server failure keeps the key so the retry is idempotent
    const detailBody = result.body as { violations?: Array<{ code: string }>; complete?: boolean } | null;
    if (result.status === 422 && detailBody?.violations) setMessage(`${description} no se guardó: ${violationText(detailBody.violations) || "el validador lo rechazó"}.${detailBody.complete === false ? " El horario está incompleto: no se publica un horario parcial." : ""}`);
    else if (result.status === 422 && detailBody?.complete === false) setMessage(`${description} no se guardó: el horario está incompleto y no se publica un horario parcial.`);
    else if (result.status === 409) setMessage(`${description} choca con una versión más nueva, un bloqueo o un traslape. Recarga la versión e inténtalo de nuevo.`);
    else setMessage(structureFailureMessage(result.status));
  }

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para editar, publicar o consultar horarios, o no tienes un campus concedido.</p>;

  const rows = open?.assignmentList ?? [];
  return (
    <>
      <Card>
        <CardHeader><CardTitle>Campus y periodo</CardTitle></CardHeader>
        <CardContent className="grid gap-4 sm:grid-cols-3">
          <div className="space-y-1.5"><Label htmlFor="institution">Institución</Label>
            <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></div>
          <div className="space-y-1.5"><Label htmlFor="campus">Campus</Label>
            <select id="campus" value={campusId} onChange={(event) => setCampusId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{(institution?.campuses ?? []).map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}</select></div>
          <div className="space-y-1.5"><Label htmlFor="period">Periodo</Label>
            <select id="period" value={periodId} onChange={(event) => { setPeriodId(event.target.value); setOpenId(null); }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{periods.map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}</select></div>
        </CardContent>
      </Card>
      <StructureFailure status={planning.failure ?? versions.failure ?? jobs.failure} />
      {message && <p role="alert" className="rounded-md border border-destructive/40 p-3 text-sm text-destructive">{message}</p>}
      {canEdit && base && periodId && (
        <Card>
          <CardHeader><CardTitle>Versiones del horario</CardTitle></CardHeader>
          <CardContent className="space-y-3">
            <p className="text-xs text-muted-foreground">Un borrador nace de un trabajo terminado y vigente. Una versión publicada no se modifica: un cambio crea un borrador nuevo. Los borradores nunca son visibles para quien solo consulta.</p>
            <form aria-label="Crear borrador desde un trabajo" className="flex flex-wrap items-end gap-3" onSubmit={(event) => { event.preventDefault(); if (jobId && name.trim()) act(`jobs/${jobId}/versions`, { name: name.trim() }, () => setName(""), "El borrador"); }}>
              <label className="text-sm">Trabajo
                <select value={jobId} onChange={(event) => setJobId(event.target.value)} className="ml-2 h-9 rounded-md border bg-background px-2 text-sm">
                  <option value="">Elige un trabajo terminado</option>
                  {usableJobs.map((job) => <option key={job.id} value={job.id}>{stamp(job.createdAt)} · {job.completeness ?? ""}</option>)}
                </select></label>
              <label className="text-sm">Nombre<input value={name} onChange={(event) => setName(event.target.value)} maxLength={200} className="ml-2 h-9 rounded-md border bg-background px-3 text-sm" /></label>
              <Button type="submit" disabled={!jobId || !name.trim()}>Crear borrador</Button>
            </form>
            {(versions.data?.versions ?? []).length === 0 ? <p className="text-sm text-muted-foreground">Sin versiones.</p> : (
              <ul aria-label="Versiones" className="space-y-2 text-sm">
                {versions.data!.versions.map((item) => (
                  <li key={item.id} className="flex flex-wrap items-center gap-2">
                    <span><strong>{item.name}</strong> · {STATUS[item.status]} · revisión {item.revision} · {item.assignments} sesiones{item.stale ? " · datos desactualizados" : ""}</span>
                    <Button type="button" variant="outline" size="sm" aria-label={`Abrir ${item.name}`} onClick={() => { setOpenId(item.id); setVerdict(null); setComparison(null); setMoving(null); }}>Abrir</Button>
                    {item.status !== "discarded" && <Button type="button" variant="outline" size="sm" aria-label={`Bifurcar ${item.name}`} onClick={() => act(`versions/${item.id}/forks`, { name: `${item.name} (ajuste)`.slice(0, 200) }, undefined, "La bifurcación")}>Bifurcar</Button>}
                    {item.status === "draft" && <Button type="button" variant="outline" size="sm" aria-label={`Descartar ${item.name}`} onClick={() => act(`versions/${item.id}/discard`, { expectedRevision: item.revision }, () => { if (openId === item.id) setOpenId(null); }, "El descarte")}>Descartar</Button>}
                  </li>
                ))}
              </ul>
            )}
          </CardContent>
        </Card>
      )}
      {canEdit && open && base && (
        <Card>
          <CardHeader><CardTitle>{open.name} · {STATUS[open.status]} · revisión {open.revision}</CardTitle></CardHeader>
          <CardContent className="space-y-3">
            {open.status !== "draft" && <p className="text-xs text-muted-foreground">Esta versión no se edita. Bifúrcala para ajustar.</p>}
            {rows.length > 0 && <WeekCalendar blocks={open.blocks} rows={rows} editable={open.status === "draft"} conflicts={conflictsBySession(live?.violations ?? [])} pendingList={open.pending} spaces={open.spaces} pending={live ? Math.max(0, live.expected - live.placed) : null} onMove={(edit) => act(`versions/${open.id}/edits`, { expectedRevision: open.revision, edits: [edit] }, undefined, edit.op === "place" ? "La colocación" : "El movimiento")} />}
            {rows.length === 0 ? <p className="text-sm text-muted-foreground">Sin sesiones colocadas.</p> : (
              <ul aria-label="Sesiones colocadas" className="space-y-2 text-sm">
                {rows.map((row) => {
                  const rowKey = `${row.requirementId}#${row.occurrence}`;
                  const label = `${row.subject} ${row.groups.join(" ")} sesión ${row.occurrence + 1}`;
                  return (
                    <li key={rowKey}>
                      {DAYS[row.weekday]} {hhmm(row.start)}–{hhmm(row.end)} · {row.subject} · {row.groups.join(", ")} · {row.teacher} · {row.space}{row.locked ? " · bloqueada" : ""}
                      {open.status === "draft" && (
                        <span className="ml-2 inline-flex flex-wrap gap-2">
                          <Button type="button" variant="outline" size="sm" aria-label={`${row.locked ? "Desbloquear" : "Bloquear"} ${label}`} onClick={() => act(`versions/${open.id}/edits`, { expectedRevision: open.revision, edits: [{ op: "lock", requirementId: row.requirementId, occurrence: row.occurrence, locked: !row.locked }] }, undefined, "El bloqueo")}>{row.locked ? "Desbloquear" : "Bloquear"}</Button>
                          {!row.locked && <Button type="button" variant="outline" size="sm" aria-label={`Mover ${label}`} onClick={() => setMoving(moving === rowKey ? null : rowKey)}>Mover</Button>}
                          {!row.locked && <Button type="button" variant="outline" size="sm" aria-label={`Quitar ${label}`} onClick={() => act(`versions/${open.id}/edits`, { expectedRevision: open.revision, edits: [{ op: "remove", requirementId: row.requirementId, occurrence: row.occurrence }] }, undefined, "La eliminación")}>Quitar</Button>}
                        </span>
                      )}
                      {moving === rowKey && open.status === "draft" && <MoveForm row={row} detail={open} onSubmit={(edit) => act(`versions/${open.id}/edits`, { expectedRevision: open.revision, edits: [edit] }, () => setMoving(null), "El movimiento")} />}
                    </li>
                  );
                })}
              </ul>
            )}
            <div className="flex flex-wrap items-center gap-2">
              <Button type="button" variant="outline" onClick={async () => { const result = await structureRequest<{ validation: Verdict }>(`${base}/versions/${open.id}/validation`); setMessage(result.ok ? null : structureFailureMessage(result.status)); setVerdict(result.ok ? result.body.validation : null); }}>Validar</Button>
              {open.status === "draft" && canPublish && <Button type="button" onClick={() => act(`versions/${open.id}/publication`, { expectedRevision: open.revision }, undefined, "La publicación")}>Publicar</Button>}
            </div>
            {verdict && (
              <p role="status" className="text-sm">Validación: {verdict.valid ? "sin conflictos" : `con conflictos (${violationText(verdict.violations)})`} · colocadas {verdict.placed} de {verdict.expected} · {verdict.complete ? "completo" : "incompleto: no se puede publicar"}.</p>
            )}
            <div className="space-y-1.5">
              <Label htmlFor="compare">Comparar con otra versión</Label>
              <select id="compare" value={compareTo} onChange={async (event) => {
                setCompareTo(event.target.value); setComparison(null);
                if (!event.target.value) return;
                const result = await structureRequest<{ comparison: Comparison }>(`${base}/versions/${open.id}/comparison/${event.target.value}`);
                if (result.ok) setComparison(result.body.comparison); else setMessage(structureFailureMessage(result.status));
              }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
                <option value="">Sin comparar</option>
                {(versions.data?.versions ?? []).filter((item) => item.id !== open.id).map((item) => <option key={item.id} value={item.id}>{item.name} · {STATUS[item.status]}</option>)}
              </select>
              {comparison && <p role="status" className="text-sm">Diferencias: {comparison.added.length} agregadas, {comparison.removed.length} quitadas, {comparison.changed.length} movidas, {comparison.unchanged} sin cambios.</p>}
            </div>
            {open.changes.length > 0 && (
              <details><summary className="cursor-pointer text-sm">Bitácora de cambios ({open.changes.length})</summary>
                <ul aria-label="Bitácora" className="mt-2 space-y-1 text-xs">{open.changes.map((item) => <li key={item.revision}>Revisión {item.revision} · {stamp(item.at)} · {item.edits.length} cambio(s)</li>)}</ul></details>
            )}
          </CardContent>
        </Card>
      )}
      {canView && base && periodId && <Published base={base} periodId={periodId} />}
      {canView && base && periodId && <Occupancy base={base} periodId={periodId} />}
    </>
  );
}

type Published = { id: string; name: string; publishedAt: string; assignments: Row[] };
function Published({ base, periodId }: { base: string; periodId: string }) {
  const [kind, setKind] = useState<"" | "groupId" | "teacherId" | "spaceId">("");
  const [value, setValue] = useState("");
  const all = useResource<{ published: Published | null }>(`${base}/periods/${periodId}/published`);
  const filtered = useResource<{ published: Published | null }>(kind && value ? `${base}/periods/${periodId}/published?${kind}=${value}` : null);
  const shown = kind && value ? filtered.data?.published : all.data?.published;
  const options = useMemo(() => {
    const map = new Map<string, string>();
    for (const row of all.data?.published?.assignments ?? []) {
      if (kind === "teacherId") map.set(row.teacherId, row.teacher);
      if (kind === "spaceId") map.set(row.spaceId, row.space);
      if (kind === "groupId") row.groupIds.forEach((id, index) => map.set(id, row.groups[index] ?? "grupo"));
    }
    return [...map.entries()].sort((a, b) => a[1].localeCompare(b[1]));
  }, [all.data, kind]);
  return (
    <Card>
      <CardHeader><CardTitle>Horario publicado</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        <StructureFailure status={all.failure ?? filtered.failure} />
        {all.data && !all.data.published && <p className="text-sm text-muted-foreground">Este periodo aún no tiene un horario publicado. Los borradores no se muestran aquí.</p>}
        {all.data?.published && (
          <>
            <p className="text-xs text-muted-foreground">Versión «{all.data.published.name}» publicada el {stamp(all.data.published.publishedAt)}.</p>
            <div className="flex flex-wrap gap-3">
              <label className="text-sm">Ver por
                <select value={kind} onChange={(event) => { setKind(event.target.value as typeof kind); setValue(""); }} className="ml-2 h-9 rounded-md border bg-background px-2 text-sm">
                  <option value="">Todo</option><option value="groupId">Grupo</option><option value="teacherId">Docente</option><option value="spaceId">Espacio</option>
                </select></label>
              {kind && <label className="text-sm">Elemento
                <select value={value} onChange={(event) => setValue(event.target.value)} className="ml-2 h-9 rounded-md border bg-background px-2 text-sm">
                  <option value="">Elige</option>{options.map(([id, label]) => <option key={id} value={id}>{label}</option>)}
                </select></label>}
            </div>
            <ExportLinks label="Exportar horario" href={`/api/v1/${base}/periods/${periodId}/published/export`} query={kind && value ? `&${kind}=${value}` : ""} />
            <ul aria-label="Horario publicado" className="space-y-1 text-sm">
              {(shown?.assignments ?? []).map((row) => <li key={`${row.requirementId}#${row.occurrence}`}>{DAYS[row.weekday]} {hhmm(row.start)}–{hhmm(row.end)} · {row.subject} · {row.groups.join(", ")} · {row.teacher} · {row.space}</li>)}
            </ul>
          </>
        )}
      </CardContent>
    </Card>
  );
}

/** Downloads render the same authorized query on the server (RF-09.03); printing uses the screen with the navigation hidden. */
function ExportLinks({ label, href, query }: { label: string; href: string; query: string }) {
  return (
    <div className="flex flex-wrap items-center gap-2 print:hidden" role="group" aria-label={label}>
      <span className="text-sm">{label}:</span>
      {([["csv", "CSV"], ["xlsx", "Excel"], ["pdf", "PDF"]] as const).map(([format, text]) => (
        <a key={format} href={`${href}?format=${format}${query}`} download className="rounded-md border px-3 py-1 text-sm hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2">{text}</a>
      ))}
      <Button type="button" variant="outline" size="sm" onClick={() => window.print()}>Imprimir</Button>
    </div>
  );
}

type OccupancySpace = { spaceId: string; code: string; name: string; kind: string; capacity: number; buildingCode: string; buildingName: string; floorLevel: number; sessions: number; minutes: number };
type OccupancyData = { versionName: string; publishedAt: string; spaces: OccupancySpace[]; totalSessions: number; totalMinutes: number; assignmentsInVersion: number; spacesWithoutUse: number };
function Occupancy({ base, periodId }: { base: string; periodId: string }) {
  const data = useResource<{ occupancy: OccupancyData | null }>(`${base}/periods/${periodId}/space-occupancy`);
  const occupancy = data.data?.occupancy;
  return (
    <Card>
      <CardHeader><CardTitle>Ocupación de espacios (horario publicado)</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        <StructureFailure status={data.failure} />
        {data.data && !occupancy && <p className="text-sm text-muted-foreground">Sin horario publicado: no hay ocupación que reportar.</p>}
        {occupancy && (
          <>
            <p role="status" className="text-sm">Versión «{occupancy.versionName}». {occupancy.totalSessions} de {occupancy.assignmentsInVersion} sesiones de la versión están en espacios · {(occupancy.totalMinutes / 60).toFixed(2)} horas · {occupancy.spacesWithoutUse} espacios sin uso.</p>
            <ul aria-label="Ocupación por espacio" className="space-y-1 text-sm">
              {occupancy.spaces.map((space) => <li key={space.spaceId}>{space.buildingCode} · piso {space.floorLevel} · {space.code} ({space.name}) · {space.sessions} sesiones · {(space.minutes / 60).toFixed(2)} h</li>)}
            </ul>
            <ExportLinks label="Exportar ocupación" href={`/api/v1/${base}/periods/${periodId}/space-occupancy/export`} query="" />
          </>
        )}
      </CardContent>
    </Card>
  );
}
