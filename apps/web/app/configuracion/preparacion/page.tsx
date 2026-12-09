"use client";
import { useEffect, useMemo, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Item = { id: string; code: string; name: string; active: boolean };
type Planning = { periods: Array<{ id: string; code: string; name: string; status: string }>; subjects: Item[]; teachers: Item[] };
type Requirement = { kind: "single" | "joint"; subjectId: string; teacherId: string; groupIds: string[]; occupants: number; sessionsPerWeek: number; minutesPerBlock: number; consecutiveBlocks: number; minutesPerSession: number; weeklyMinutes: number };
type Issue = { type: string; groupId?: string; subjectId?: string; teacherId?: string; jointSessionId?: string; requiredMinutes?: number; availableMinutes?: number };
type Proposal = { groupId: string; subjectId: string; teacherId: string; requiredMinutes: number; remainingMinutesAfter: number };
type Group = { id: string; periodId: string; code: string };

export default function PlanningReadinessPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPlan && item.campuses.length > 0), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  const [periodId, setPeriodId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => {
    if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? "");
  }, [institution, campusId]);
  const planning = useResource<{ planning: Planning }>(institution ? `institutions/${institution.id}/academic/planning` : null);
  const periods = planning.data?.planning.periods ?? [];
  useEffect(() => {
    if (periods.length > 0 && !periods.some((item) => item.id === periodId)) setPeriodId(periods[0].id);
  }, [periods, periodId]);
  const groups = useResource<{ groups: Group[] }>(institution && campusId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}/groups` : null);
  const report = useResource<{ readiness: { ready: boolean; requirements: Requirement[]; issues: Issue[] } }>(
    institution && campusId && periodId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}/requirements/${periodId}` : null);
  const suggestions = useResource<{ suggestions: { proposals: Proposal[]; unmatched: Array<{ groupId: string; subjectId: string; requiredMinutes: number }> } }>(
    institution && campusId && periodId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}/requirements/${periodId}/suggestions` : null);
  const subjects = planning.data?.planning.subjects ?? [];
  const teachers = planning.data?.planning.teachers ?? [];
  const groupCode = (id: string) => groups.data?.groups.find((group) => group.id === id)?.code ?? "grupo";
  const subjectCode = (id?: string) => subjects.find((item) => item.id === id)?.code ?? "materia";
  const teacherCode = (id?: string) => teachers.find((item) => item.id === id)?.code ?? "docente";

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para consultar la preparación de la planificación o no tienes un campus concedido.</p>;
  }

  const describe = (issue: Issue) => {
    switch (issue.type) {
      case "unassigned": return `El grupo ${groupCode(issue.groupId ?? "")} no tiene docente asignado para ${subjectCode(issue.subjectId)}.`;
      case "teacher_without_availability": return `El docente ${teacherCode(issue.teacherId)} no tiene disponibilidad declarada en este periodo.`;
      case "insufficient_availability": return `El docente ${teacherCode(issue.teacherId)} tiene ${issue.availableMinutes} min semanales disponibles y necesita ${issue.requiredMinutes}.`;
      case "joint_curriculum_mismatch": return `Los grupos de una sesión conjunta de ${subjectCode(issue.subjectId)} tienen currículos distintos.`;
      default: return "Hay un pendiente que el servidor no sabe describir.";
    }
  };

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
      <StructureFailure status={planning.failure ?? report.failure} />
      {report.data && (
        <>
          <Card>
            <CardHeader><CardTitle>Estado de preparación</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              <p role="status" className={report.data.readiness.ready ? "text-sm font-medium" : "text-sm font-medium text-destructive"}>
                {report.data.readiness.ready ? "Lista para generar horarios: no hay pendientes." : report.data.readiness.requirements.length === 0 && report.data.readiness.issues.length === 0
                  ? "Sin requisitos: aún no hay grupos con currículo en este periodo." : "No está lista: hay pendientes."}
              </p>
              {report.data.readiness.issues.length > 0 && (
                <ul aria-label="Pendientes" className="list-disc space-y-1 pl-5 text-sm">
                  {report.data.readiness.issues.map((issue, index) => <li key={index}>{describe(issue)}</li>)}
                </ul>
              )}
              <p className="text-xs text-muted-foreground">Este informe no genera horarios ni publica nada; solo muestra si los datos de planificación están completos.</p>
            </CardContent>
          </Card>
          <Card>
            <CardHeader><CardTitle>Sugerencias de docente (candidata)</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              <p className="text-xs text-muted-foreground">Propuesta automática solo de lectura: considera la disponibilidad semanal declarada y no la competencia del docente en la materia ni el choque de horas. No asigna nada; confirma cada una en Asignaciones.</p>
              {(suggestions.data?.suggestions.proposals.length ?? 0) === 0 && (suggestions.data?.suggestions.unmatched.length ?? 0) === 0
                ? <p className="text-sm text-muted-foreground">No hay grupos pendientes de docente.</p> : (
                <ul aria-label="Sugerencias" className="list-disc space-y-1 pl-5 text-sm">
                  {suggestions.data?.suggestions.proposals.map((item, index) => <li key={`p${index}`}>Grupo {groupCode(item.groupId)} · {subjectCode(item.subjectId)}: sugerido {teacherCode(item.teacherId)} ({item.requiredMinutes} min por semana; le quedarían {item.remainingMinutesAfter}).</li>)}
                  {suggestions.data?.suggestions.unmatched.map((item, index) => <li key={`u${index}`}>Grupo {groupCode(item.groupId)} · {subjectCode(item.subjectId)}: ningún docente tiene {item.requiredMinutes} min semanales libres.</li>)}
                </ul>
              )}
            </CardContent>
          </Card>
          <Card>
            <CardHeader><CardTitle>Sesiones requeridas por semana</CardTitle></CardHeader>
            <CardContent>
              {report.data.readiness.requirements.length === 0 ? <p className="text-sm text-muted-foreground">Sin sesiones requeridas.</p> : (
                <ul aria-label="Sesiones requeridas" className="space-y-2 text-sm">
                  {report.data.readiness.requirements.map((item, index) => (
                    <li key={index}>{item.kind === "joint" ? "Conjunta" : "Individual"} · {subjectCode(item.subjectId)} · docente {teacherCode(item.teacherId)} · grupos {item.groupIds.map(groupCode).join(", ")} · {item.occupants} ocupantes · {item.sessionsPerWeek} sesiones de {item.minutesPerSession} min ({item.consecutiveBlocks} {item.consecutiveBlocks === 1 ? "bloque" : "bloques seguidos"} de {item.minutesPerBlock}) = {item.weeklyMinutes} min por semana</li>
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
