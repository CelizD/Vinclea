"use client";
import { useEffect, useMemo, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { EditElement } from "@/components/structure/edit-element";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Level = {
  id: string; code: string; name: string; position: number; active: boolean;
  programs: Array<{ id: string; code: string; name: string; active: boolean }>;
  grades: Array<{ id: string; code: string; name: string; position: number; programId: string | null; active: boolean }>;
};
const integer = (text: unknown) => (typeof text === "string" && /^[0-9]+$/.test(text) ? Number(text) : null);

export default function AcademicCatalogPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canManageCatalog), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const catalog = useResource<{ levels: Level[] }>(institutionId ? `institutions/${institutionId}/academic/catalog` : null);
  const levels = catalog.data?.levels;
  const base = `institutions/${institutionId}/academic/levels`;

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar el catálogo académico. Este permiso es independiente del de estructura de campus y se otorga de forma explícita.</p>;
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
      <StructureFailure status={catalog.failure} />
      {levels && (
        <>
          <Card>
            <CardHeader><CardTitle>Niveles, programas y grados</CardTitle></CardHeader>
            <CardContent>
              {levels.length === 0 ? <p className="text-sm text-muted-foreground">Sin niveles.</p> : (
                <ul className="space-y-3 text-sm">
                  {levels.map((level) => (
                    <li key={level.id} className={level.active ? "" : "opacity-60"}><strong>{level.code}</strong> — {level.name}{level.active ? "" : " (inactivo)"}
                      <ActivationToggle path={`institutions/${institutionId}/academic/levels/${level.id}/activation`} active={level.active} name={`nivel ${level.code}`} onDone={catalog.reload} />
                      <EditElement path={`institutions/${institutionId}/academic/levels/${level.id}`} label={`nivel ${level.code}`} initial={{ code: level.code, name: level.name }} onDone={catalog.reload} />
                      {level.programs.length > 0 && (
                        <ul className="ml-4 list-disc">
                          {level.programs.map((program) => (
                            <li key={program.id} className={program.active ? "" : "opacity-60"}>Programa {program.code} — {program.name}{program.active ? "" : " (inactivo)"}
                              <ActivationToggle path={`institutions/${institutionId}/academic/programs/${program.id}/activation`} active={program.active} name={`programa ${program.code}`} onDone={catalog.reload} />
                              <EditElement path={`institutions/${institutionId}/academic/programs/${program.id}`} label={`programa ${program.code}`} initial={{ code: program.code, name: program.name }} onDone={catalog.reload} />
                            </li>
                          ))}
                        </ul>
                      )}
                      {level.grades.length > 0 && (
                        <ul className="ml-4 list-disc">
                          {level.grades.map((grade) => (
                            <li key={grade.id} className={grade.active ? "" : "opacity-60"}>Grado {grade.code} — {grade.name}{grade.programId ? ` · ${level.programs.find((program) => program.id === grade.programId)?.code ?? "programa"}` : ""}{grade.active ? "" : " (inactivo)"}
                              <ActivationToggle path={`institutions/${institutionId}/academic/grades/${grade.id}/activation`} active={grade.active} name={`grado ${grade.code}`} onDone={catalog.reload} />
                              <EditElement path={`institutions/${institutionId}/academic/grades/${grade.id}`} label={`grado ${grade.code}`} initial={{ code: grade.code, name: grade.name }} onDone={catalog.reload} />
                            </li>
                          ))}
                        </ul>
                      )}
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Crear nivel" path={base} onDone={catalog.reload}
              hint="Por ejemplo primaria o licenciatura. La posición ordena los niveles."
              fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }, { name: "position", label: "Posición (0 a 1000)" }]}
              build={(v: Values) => { const position = integer(v.position); return position === null || position > 1000 ? null : { code: v.code, name: v.name, position }; }} />
            <CreateForm title="Crear programa" path={(v: Values) => `${base}/${v.level}/programs`} onDone={catalog.reload}
              hint="Los programas son opcionales: una primaria puede no tener ninguno."
              fields={[
                { name: "level", label: "Nivel", kind: "select", required: true, options: levels.filter((level) => level.active).map((level) => ({ value: level.id, label: `${level.code} — ${level.name}` })) },
                { name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 },
              ]}
              build={(v: Values) => (v.level === "" ? null : { code: v.code, name: v.name })} />
          </div>
          <CreateForm title="Crear grado o semestre" path={(v: Values) => `${base}/${v.level}/grades`} onDone={catalog.reload}
            hint="El programa, si se elige, debe pertenecer al mismo nivel."
            fields={[
              { name: "level", label: "Nivel", kind: "select", required: true, options: levels.filter((level) => level.active).map((level) => ({ value: level.id, label: `${level.code} — ${level.name}` })) },
              { name: "programId", label: "Programa", kind: "select", options: levels.flatMap((level) => level.programs.filter((program) => program.active).map((program) => ({ value: program.id, label: `${level.code} · ${program.code} — ${program.name}` }))) },
              { name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 },
              { name: "position", label: "Posición (0 a 1000)" },
            ]}
            build={(v: Values) => { const position = integer(v.position); return v.level === "" || position === null || position > 1000 ? null : { code: v.code, name: v.name, position, programId: v.programId === "" ? null : v.programId }; }} />
        </>
      )}
    </>
  );
}
