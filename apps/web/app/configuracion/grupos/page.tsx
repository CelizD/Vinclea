"use client";
import { useEffect, useMemo, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { EditElement } from "@/components/structure/edit-element";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { periodStateLabel, type PeriodState } from "@/components/structure/period-status";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Planning = {
  periods: Array<{ id: string; code: string; name: string; status: PeriodState }>;
  grades: Array<{ id: string; code: string; name: string; active: boolean }>;
};
type Group = { id: string; periodId: string; gradeId: string; code: string; size: number; active: boolean };

export default function AcademicGroupsPage() {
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
  const base = institution && campusId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}/groups` : null;
  const groups = useResource<{ groups: Group[] }>(base);
  const periods = planning.data?.planning.periods ?? [];
  const grades = planning.data?.planning.grades ?? [];
  const archived = (periodId: string) => periods.find((period) => period.id === periodId)?.status === "ARCHIVED";

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar grupos o no tienes un campus concedido. Ambos se otorgan de forma explícita.</p>;
  }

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
      <StructureFailure status={planning.failure ?? groups.failure} />
      {groups.data && base && (
        <>
          <Card>
            <CardHeader><CardTitle>Grupos</CardTitle></CardHeader>
            <CardContent>
              {groups.data.groups.length === 0 ? <p className="text-sm text-muted-foreground">Sin grupos en este campus.</p> : (
                <ul className="space-y-2 text-sm">
                  {groups.data.groups.map((group) => {
                    const period = periods.find((item) => item.id === group.periodId);
                    const grade = grades.find((item) => item.id === group.gradeId);
                    return (
                      <li key={group.id} className={group.active ? "" : "opacity-60"}><strong>{group.code}</strong> · {group.size} alumnos · {grade ? `${grade.code} — ${grade.name}` : "grado"} · periodo {period ? `${period.code} (${periodStateLabel[period.status]})` : ""}{group.active ? "" : " (inactivo)"}
                        {archived(group.periodId) ? <span className="ml-2 text-xs text-muted-foreground">Periodo archivado: no se edita.</span> : (
                          <>
                            <ActivationToggle path={`${base}/${group.id}/activation`} active={group.active} name={`grupo ${group.code}`} onDone={groups.reload} />
                            <EditElement path={`${base}/${group.id}`} label={`grupo ${group.code}`} group initial={{ code: group.code, name: "", size: group.size }} onDone={groups.reload} />
                          </>
                        )}
                      </li>
                    );
                  })}
                </ul>
              )}
            </CardContent>
          </Card>
          <CreateForm title="Crear grupo" path={base} onDone={groups.reload}
            hint="Un grupo pertenece a este campus, a un periodo no archivado y a un grado activo."
            fields={[
              { name: "periodId", label: "Periodo", kind: "select", required: true, options: periods.filter((period) => period.status !== "ARCHIVED").map((period) => ({ value: period.id, label: `${period.code} — ${period.name}` })) },
              { name: "gradeId", label: "Grado", kind: "select", required: true, options: grades.filter((grade) => grade.active).map((grade) => ({ value: grade.id, label: `${grade.code} — ${grade.name}` })) },
              { name: "code", label: "Código", maxLength: 40 }, { name: "size", label: "Tamaño (1 a 1000)" },
            ]}
            build={(v: Values) => {
              const size = /^[0-9]+$/.test(String(v.size)) ? Number(v.size) : null;
              return v.periodId === "" || v.gradeId === "" || size === null || size < 1 || size > 1000 ? null : { periodId: v.periodId, gradeId: v.gradeId, code: v.code, size };
            }} />
        </>
      )}
    </>
  );
}
