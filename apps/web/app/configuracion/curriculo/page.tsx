"use client";
import { useEffect, useMemo, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { BlocksControl } from "@/components/structure/blocks-control";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Item = { id: string; code: string; name: string; active: boolean };
type Entry = { id: string; gradeId: string; subjectId: string; sessionsPerWeek: number; sessionMinutes: number; consecutiveBlocks: number; active: boolean };
const bounded = (text: unknown, min: number, max: number) => (typeof text === "string" && /^[0-9]+$/.test(text) && Number(text) >= min && Number(text) <= max ? Number(text) : null);

export default function CurriculumPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPlan), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const planning = useResource<{ planning: { subjects: Item[]; grades: Item[] } }>(institutionId ? `institutions/${institutionId}/academic/planning` : null);
  const base = `institutions/${institutionId}/academic/planning/curriculum`;
  const curriculum = useResource<{ curriculum: Entry[] }>(institutionId ? base : null);
  const subjects = planning.data?.planning.subjects ?? [];
  const grades = planning.data?.planning.grades ?? [];

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar el currículo. Se otorga de forma explícita.</p>;
  }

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
      <StructureFailure status={planning.failure ?? curriculum.failure} />
      {curriculum.data && (
        <>
          <Card>
            <CardHeader><CardTitle>Currículo por grado</CardTitle></CardHeader>
            <CardContent>
              {curriculum.data.curriculum.length === 0 ? <p className="text-sm text-muted-foreground">Sin materias asignadas a grados.</p> : (
                <ul className="space-y-2 text-sm">
                  {curriculum.data.curriculum.map((entry) => {
                    const grade = grades.find((item) => item.id === entry.gradeId);
                    const subject = subjects.find((item) => item.id === entry.subjectId);
                    return (
                      <li key={entry.id} className={entry.active ? "" : "opacity-60"}><strong>{grade?.code ?? "grado"}</strong> · {subject ? `${subject.code} — ${subject.name}` : "materia"} · {entry.sessionsPerWeek} sesiones por semana de {entry.sessionMinutes} min × {entry.consecutiveBlocks} {entry.consecutiveBlocks === 1 ? "bloque" : "bloques seguidos"}{entry.active ? "" : " (inactivo)"}
                        <BlocksControl path={`${base}/${entry.id}/blocks`} blocks={entry.consecutiveBlocks} name={`${grade?.code ?? ""} ${subject?.code ?? ""}`} onDone={curriculum.reload} />
                        <ActivationToggle path={`${base}/${entry.id}/activation`} active={entry.active} name={`currículo ${grade?.code ?? ""} ${subject?.code ?? ""}`} onDone={curriculum.reload} />
                      </li>
                    );
                  })}
                </ul>
              )}
            </CardContent>
          </Card>
          <CreateForm title="Definir materia de un grado" path={base} onDone={curriculum.reload}
            hint="Si el grado ya tiene esa materia, se actualizan sus sesiones y duración (y se reactiva)."
            fields={[
              { name: "gradeId", label: "Grado", kind: "select", required: true, options: grades.filter((grade) => grade.active).map((grade) => ({ value: grade.id, label: `${grade.code} — ${grade.name}` })) },
              { name: "subjectId", label: "Materia", kind: "select", required: true, options: subjects.filter((subject) => subject.active).map((subject) => ({ value: subject.id, label: `${subject.code} — ${subject.name}` })) },
              { name: "sessionsPerWeek", label: "Sesiones por semana (1 a 20)" }, { name: "sessionMinutes", label: "Minutos por sesión (15 a 240)" },
            ]}
            build={(v: Values) => {
              const sessionsPerWeek = bounded(v.sessionsPerWeek, 1, 20), sessionMinutes = bounded(v.sessionMinutes, 15, 240);
              return v.gradeId === "" || v.subjectId === "" || sessionsPerWeek === null || sessionMinutes === null ? null : { gradeId: v.gradeId, subjectId: v.subjectId, sessionsPerWeek, sessionMinutes };
            }} />
        </>
      )}
    </>
  );
}
