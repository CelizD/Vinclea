"use client";
import { useEffect, useMemo, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { EditElement } from "@/components/structure/edit-element";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { PeriodStatus, periodStateLabel, type PeriodState } from "@/components/structure/period-status";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Period = { id: string; code: string; name: string; startDate: string; endDate: string; status: PeriodState };
type Item = { id: string; code: string; name: string; active: boolean };
type Planning = { periods: Period[]; subjects: Item[]; teachers: Item[] };

export default function AcademicPlanningPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPlan), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const planning = useResource<{ planning: Planning }>(institutionId ? `institutions/${institutionId}/academic/planning` : null);
  const data = planning.data?.planning;
  const base = `institutions/${institutionId}/academic/planning`;

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar la planificación académica (periodos, materias y docentes). Se otorga de forma explícita.</p>;
  }

  const list = (kind: "subjects" | "teachers", items: Item[], noun: string) => (
    <ul className="space-y-2 text-sm">
      {items.map((item) => (
        <li key={item.id} className={item.active ? "" : "opacity-60"}><strong>{item.code}</strong> — {item.name}{item.active ? "" : " (inactivo)"}
          <ActivationToggle path={`${base}/${kind}/${item.id}/activation`} active={item.active} name={`${noun} ${item.code}`} onDone={planning.reload} />
          <EditElement path={`${base}/${kind}/${item.id}`} label={`${noun} ${item.code}`} initial={{ code: item.code, name: item.name }} onDone={planning.reload} />
        </li>
      ))}
    </ul>
  );

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Institución</CardTitle></CardHeader>
        <CardContent className="space-y-1.5">
          <Label htmlFor="institution">Institución</Label>
          <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full max-w-md rounded-md border bg-background px-3 text-sm">
            {institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
          </select>
        </CardContent>
      </Card>
      <StructureFailure status={planning.failure} />
      {data && (
        <>
          <Card>
            <CardHeader><CardTitle>Periodos académicos</CardTitle></CardHeader>
            <CardContent>
              {data.periods.length === 0 ? <p className="text-sm text-muted-foreground">Sin periodos.</p> : (
                <ul className="space-y-2 text-sm">
                  {data.periods.map((period) => (
                    <li key={period.id} className={period.status === "ARCHIVED" ? "opacity-60" : ""}><strong>{period.code}</strong> — {period.name} · {period.startDate} a {period.endDate} · {periodStateLabel[period.status]}
                      <PeriodStatus path={`${base}/periods/${period.id}/status`} status={period.status} name={period.code} onDone={planning.reload} />
                      {period.status !== "ARCHIVED" && (
                        <EditElement path={`${base}/periods/${period.id}`} label={`periodo ${period.code}`} period
                          initial={{ code: period.code, name: period.name, startDate: period.startDate, endDate: period.endDate }} onDone={planning.reload} />
                      )}
                    </li>
                  ))}
                </ul>
              )}
              <p className="mt-3 text-xs text-muted-foreground">Un periodo avanza de borrador a activo y de activo a archivado; un periodo archivado no se edita.</p>
            </CardContent>
          </Card>
          <CreateForm title="Crear periodo" path={`${base}/periods`} onDone={planning.reload}
            hint="El periodo nace como borrador. Las fechas son de inicio y fin, ambas incluidas."
            fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 },
              { name: "startDate", label: "Inicio", kind: "date" }, { name: "endDate", label: "Fin", kind: "date" }]}
            build={(v: Values) => (v.startDate === "" || v.endDate === "" || v.endDate < v.startDate ? null : { code: v.code, name: v.name, startDate: v.startDate, endDate: v.endDate })} />
          <div className="grid gap-6 lg:grid-cols-2">
            <Card>
              <CardHeader><CardTitle>Materias</CardTitle></CardHeader>
              <CardContent>{data.subjects.length === 0 ? <p className="text-sm text-muted-foreground">Sin materias.</p> : list("subjects", data.subjects, "materia")}</CardContent>
            </Card>
            <Card>
              <CardHeader><CardTitle>Docentes</CardTitle></CardHeader>
              <CardContent>{data.teachers.length === 0 ? <p className="text-sm text-muted-foreground">Sin docentes.</p> : list("teachers", data.teachers, "docente")}</CardContent>
            </Card>
            <CreateForm title="Crear materia" path={`${base}/subjects`} onDone={planning.reload}
              fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }]}
              build={(v: Values) => ({ code: v.code, name: v.name })} />
            <CreateForm title="Crear docente" path={`${base}/teachers`} onDone={planning.reload}
              hint="Solo código y nombre: no se guardan datos personales ni de contacto."
              fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }]}
              build={(v: Values) => ({ code: v.code, name: v.name })} />
          </div>
        </>
      )}
    </>
  );
}
