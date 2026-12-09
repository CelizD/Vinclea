"use client";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureFailureMessage, structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

type Item = { id: string; code: string; name: string; active: boolean };
type Planning = { periods: Array<{ id: string; code: string; status: string }>; subjects: Item[]; teachers: Item[] };
type Group = { id: string; periodId: string; code: string; size: number; active: boolean };
type Assignment = { id: string; periodId: string; groupId: string; subjectId: string; teacherId: string; active: boolean };
type Joint = { id: string; periodId: string; subjectId: string; teacherId: string; code: string; active: boolean; groupIds: string[]; totalSize: number };

/** Joint session form: several groups are ticked, so it keeps its own state (one idempotency key per attempt). */
function JointForm({ base, periods, subjects, teachers, groups, assignments, onDone }: {
  base: string; periods: Planning["periods"]; subjects: Item[]; teachers: Item[]; groups: Group[]; assignments: Assignment[]; onDone: () => void;
}) {
  const [periodId, setPeriodId] = useState("");
  const [subjectId, setSubjectId] = useState("");
  const [teacherId, setTeacherId] = useState("");
  const [code, setCode] = useState("");
  const [picked, setPicked] = useState<string[]>([]);
  const [failure, setFailure] = useState<number | null>(null);
  const [invalid, setInvalid] = useState(false);
  const [busy, setBusy] = useState(false);
  const last = useRef<{ fingerprint: string; key: string } | null>(null);
  // Only groups whose active assignment matches the chosen subject and teacher can be linked.
  const eligible = groups.filter((group) => group.active && group.periodId === periodId
    && assignments.some((item) => item.active && item.groupId === group.id && item.subjectId === subjectId && item.teacherId === teacherId));

  async function submit(event: FormEvent) {
    event.preventDefault();
    const groupIds = picked.filter((id) => eligible.some((group) => group.id === id));
    if (periodId === "" || subjectId === "" || teacherId === "" || code.trim() === "" || groupIds.length < 2) { setInvalid(true); return; }
    setInvalid(false);
    const body = { periodId, subjectId, teacherId, code: code.trim(), groupIds };
    const fingerprint = JSON.stringify(body);
    if (last.current?.fingerprint !== fingerprint) last.current = { fingerprint, key: crypto.randomUUID() };
    setBusy(true);
    const result = await structureRequest<unknown>(base, { body, key: last.current.key });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    last.current = null; setFailure(null); setPicked([]); setCode(""); onDone();
  }

  return (
    <Card>
      <CardHeader><CardTitle>Crear sesión conjunta</CardTitle></CardHeader>
      <CardContent className="space-y-4">
        <p className="text-sm text-muted-foreground">Un currículo común no junta grupos: la sesión conjunta se vincula de forma explícita. Los grupos deben tener asignada la misma materia y el mismo docente.</p>
        <form aria-label="Crear sesión conjunta" onSubmit={submit} className="grid gap-4 sm:grid-cols-2">
          <div className="space-y-1.5"><Label htmlFor="joint-period">Periodo</Label>
            <select id="joint-period" value={periodId} onChange={(event) => { setPeriodId(event.target.value); setPicked([]); }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              <option value="">Selecciona…</option>
              {periods.filter((period) => period.status !== "ARCHIVED").map((period) => <option key={period.id} value={period.id}>{period.code}</option>)}
            </select></div>
          <div className="space-y-1.5"><Label htmlFor="joint-subject">Materia</Label>
            <select id="joint-subject" value={subjectId} onChange={(event) => { setSubjectId(event.target.value); setPicked([]); }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              <option value="">Selecciona…</option>
              {subjects.filter((item) => item.active).map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}
            </select></div>
          <div className="space-y-1.5"><Label htmlFor="joint-teacher">Docente</Label>
            <select id="joint-teacher" value={teacherId} onChange={(event) => { setTeacherId(event.target.value); setPicked([]); }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              <option value="">Selecciona…</option>
              {teachers.filter((item) => item.active).map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}
            </select></div>
          <div className="space-y-1.5"><Label htmlFor="joint-code">Código</Label>
            <input id="joint-code" value={code} maxLength={40} onChange={(event) => setCode(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm" /></div>
          <fieldset className="sm:col-span-2">
            <legend className="text-sm font-medium">Grupos a vincular (mínimo 2)</legend>
            {eligible.length === 0 ? <p className="text-sm text-muted-foreground">Elige periodo, materia y docente con grupos asignados.</p> : (
              <ul className="mt-2 flex flex-wrap gap-4 text-sm">
                {eligible.map((group) => (
                  <li key={group.id}><label className="flex items-center gap-2">
                    <input type="checkbox" checked={picked.includes(group.id)} onChange={(event) => setPicked(event.target.checked ? [...picked, group.id] : picked.filter((id) => id !== group.id))} /> {group.code} ({group.size})
                  </label></li>
                ))}
              </ul>
            )}
          </fieldset>
          <div className="sm:col-span-2"><Button type="submit" disabled={busy}>{busy ? "Guardando…" : "Crear sesión conjunta"}</Button></div>
        </form>
        {invalid && <p role="note" className="text-sm text-destructive">Completa periodo, materia, docente, código y al menos dos grupos.</p>}
        {failure !== null && <p role="alert" className="text-sm text-destructive">{structureFailureMessage(failure)}</p>}
      </CardContent>
    </Card>
  );
}

export default function AssignmentsPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPlan && item.campuses.length > 0), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => {
    if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? "");
  }, [institution, campusId]);
  const planning = useResource<{ planning: Planning }>(institution ? `institutions/${institution.id}/academic/planning` : null);
  const base = institution && campusId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}` : null;
  const groups = useResource<{ groups: Group[] }>(base ? base + "/groups" : null);
  const plan = useResource<{ plan: { assignments: Assignment[]; jointSessions: Joint[] } }>(base ? base + "/teaching-plan" : null);
  const periods = planning.data?.planning.periods ?? [];
  const subjects = planning.data?.planning.subjects ?? [];
  const teachers = planning.data?.planning.teachers ?? [];
  const groupList = groups.data?.groups ?? [];
  const groupName = (id: string) => groupList.find((group) => group.id === id)?.code ?? "grupo";
  const subjectName = (id: string) => subjects.find((item) => item.id === id)?.code ?? "materia";
  const teacherName = (id: string) => teachers.find((item) => item.id === id)?.code ?? "docente";

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar asignaciones o no tienes un campus concedido. Ambos se otorgan de forma explícita.</p>;
  }
  const refresh = () => { plan.reload(); groups.reload(); };

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Campus</CardTitle></CardHeader>
        <CardContent className="grid gap-4 sm:grid-cols-2">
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
        </CardContent>
      </Card>
      <StructureFailure status={planning.failure ?? groups.failure ?? plan.failure} />
      {plan.data && base && (
        <>
          <Card>
            <CardHeader><CardTitle>Asignaciones de docentes</CardTitle></CardHeader>
            <CardContent>
              {plan.data.plan.assignments.length === 0 ? <p className="text-sm text-muted-foreground">Sin asignaciones en este campus.</p> : (
                <ul className="space-y-2 text-sm">
                  {plan.data.plan.assignments.map((item) => (
                    <li key={item.id} className={item.active ? "" : "opacity-60"}>Grupo <strong>{groupName(item.groupId)}</strong> · {subjectName(item.subjectId)} · docente {teacherName(item.teacherId)}{item.active ? "" : " (inactiva)"}
                      <ActivationToggle path={`${base}/assignments/${item.id}/activation`} active={item.active} name={`asignación ${groupName(item.groupId)} ${subjectName(item.subjectId)}`} onDone={refresh} />
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <CreateForm title="Asignar docente a un grupo" path={`${base}/assignments`} onDone={refresh}
            hint="La materia debe estar en el currículo del grado del grupo. Asignar de nuevo cambia el docente (salvo que el grupo esté en una sesión conjunta)."
            fields={[
              { name: "groupId", label: "Grupo", kind: "select", required: true, options: groupList.filter((group) => group.active && periods.find((period) => period.id === group.periodId)?.status !== "ARCHIVED").map((group) => ({ value: group.id, label: group.code })) },
              { name: "subjectId", label: "Materia", kind: "select", required: true, options: subjects.filter((item) => item.active).map((item) => ({ value: item.id, label: `${item.code} — ${item.name}` })) },
              { name: "teacherId", label: "Docente", kind: "select", required: true, options: teachers.filter((item) => item.active).map((item) => ({ value: item.id, label: `${item.code} — ${item.name}` })) },
            ]}
            build={(v: Values) => (v.groupId === "" || v.subjectId === "" || v.teacherId === "" ? null : { groupId: v.groupId, subjectId: v.subjectId, teacherId: v.teacherId })} />
          <Card>
            <CardHeader><CardTitle>Sesiones conjuntas</CardTitle></CardHeader>
            <CardContent>
              {plan.data.plan.jointSessions.length === 0 ? <p className="text-sm text-muted-foreground">Sin sesiones conjuntas.</p> : (
                <ul className="space-y-2 text-sm">
                  {plan.data.plan.jointSessions.map((item) => (
                    <li key={item.id} className={item.active ? "" : "opacity-60"}><strong>{item.code}</strong> · {subjectName(item.subjectId)} · docente {teacherName(item.teacherId)} · grupos {item.groupIds.map(groupName).join(", ")} · capacidad conjunta {item.totalSize}{item.active ? "" : " (inactiva)"}
                      <ActivationToggle path={`${base}/joint-sessions/${item.id}/activation`} active={item.active} name={`sesión conjunta ${item.code}`} onDone={refresh} />
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <JointForm base={`${base}/joint-sessions`} periods={periods} subjects={subjects} teachers={teachers} groups={groupList} assignments={plan.data.plan.assignments} onDone={refresh} />
        </>
      )}
    </>
  );
}
