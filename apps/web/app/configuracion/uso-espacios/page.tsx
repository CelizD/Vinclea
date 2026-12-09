"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureFailureMessage, structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

const KINDS = [{ value: "CLASSROOM", label: "Salón" }, { value: "LABORATORY", label: "Laboratorio" }, { value: "SPECIAL", label: "Espacio especial" }];
const kindLabel = (kind: string) => KINDS.find((item) => item.value === kind)?.label ?? kind;
type Item = { id: string; code: string; name: string; active: boolean };
type Planning = { periods: Array<{ id: string; code: string; name: string; status: string }>; subjects: Item[]; grades: Item[] };
type Group = { id: string; periodId: string; code: string; size: number; active: boolean };
type Entry = { id: string; gradeId: string; subjectId: string; active: boolean };
type Space = { id: string; code: string; name: string; kind: string; active: boolean };
type Rule = { id: string; entryId: string; kind: string; preferredFloor: number | null; equipment: Array<{ equipmentId: string; quantity: number }> };
type PlanAssignment = { id: string; groupId: string; subjectId: string; spaceId: string; locked: boolean; active: boolean; valid: boolean; issues: string[] };
type Plan = { assignments: PlanAssignment[]; needs: Array<{ groupId: string; requiresAccessible: boolean }>; missing: Array<{ groupId: string; subjectId: string; requiredKind: string }> };
const ISSUES: Record<string, string> = {
  inactive: "el espacio está inactivo", capacity: "el espacio es más pequeño que el grupo", kind: "el tipo de espacio no es el exigido",
  equipment: "falta equipamiento exigido", accessibility: "el grupo requiere un espacio accesible y este no lo es",
};

function LockButton({ path, locked, name, onDone }: { path: string; locked: boolean; name: string; onDone: () => void }) {
  const attempt = useRef<{ target: boolean; key: string } | null>(null);
  const [failure, setFailure] = useState<number | null>(null);
  async function toggle() {
    const target = !locked;
    if (attempt.current?.target !== target) attempt.current = { target, key: crypto.randomUUID() };
    const result = await structureRequest<unknown>(path, { body: { locked: target }, key: attempt.current.key });
    if (result.ok) { attempt.current = null; setFailure(null); onDone(); } else setFailure(result.status);
  }
  return (
    <span className="ml-2 inline-flex items-center gap-2">
      <Button type="button" variant="outline" size="sm" onClick={toggle} aria-label={`${locked ? "Desbloquear" : "Bloquear"} ${name}`}>{locked ? "Desbloquear" : "Bloquear"}</Button>
      {failure !== null && <span role="alert" className="text-xs text-destructive">{structureFailureMessage(failure)}</span>}
    </span>
  );
}

export default function SpaceUsagePage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canSpaces && item.campuses.length > 0), [scope.data]);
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
  const tenantBase = institution ? `institutions/${institution.id}/spaces` : null;
  const base = tenantBase && campusId ? `${tenantBase}/campuses/${campusId}` : null;
  const planning = useResource<{ planning: Planning }>(institution ? `institutions/${institution.id}/academic/planning` : null);
  const periods = planning.data?.planning.periods ?? [];
  useEffect(() => {
    if (periods.length > 0 && !periods.some((item) => item.id === periodId)) setPeriodId(periods[0].id);
  }, [periods, periodId]);
  const groups = useResource<{ groups: Group[] }>(institution && campusId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}/groups` : null);
  const curriculum = useResource<{ curriculum: Entry[] }>(institution ? `institutions/${institution.id}/academic/planning/curriculum` : null);
  const spacesData = useResource<{ spaces: { equipment: Item[]; spaces: Space[] } }>(base);
  const rules = useResource<{ rules: Rule[] }>(tenantBase ? `${tenantBase}/rules` : null);
  const plan = useResource<{ plan: Plan }>(base && periodId ? `${base}/plan/${periodId}` : null);
  const subjects = planning.data?.planning.subjects ?? [];
  const grades = planning.data?.planning.grades ?? [];
  const periodGroups = (groups.data?.groups ?? []).filter((group) => group.periodId === periodId && group.active);
  const entries = (curriculum.data?.curriculum ?? []).filter((entry) => entry.active);
  const spaces = (spacesData.data?.spaces.spaces ?? []).filter((space) => space.active);
  const equipment = spacesData.data?.spaces.equipment ?? [];
  const archived = periods.find((item) => item.id === periodId)?.status === "ARCHIVED";
  const groupCode = (id: string) => groups.data?.groups.find((group) => group.id === id)?.code ?? "grupo";
  const subjectCode = (id: string) => subjects.find((item) => item.id === id)?.code ?? "materia";
  const spaceCode = (id: string) => (spacesData.data?.spaces.spaces ?? []).find((space) => space.id === id)?.code ?? "espacio";
  const entryName = (entry: Entry) => `${grades.find((item) => item.id === entry.gradeId)?.code ?? "grado"} · ${subjectCode(entry.subjectId)}`;
  const reloadAll = () => { plan.reload(); rules.reload(); };

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar el uso de espacios o no tienes un campus concedido.</p>;
  }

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
      <StructureFailure status={planning.failure ?? plan.failure ?? rules.failure} />
      {plan.data && base && tenantBase && (
        <>
          <Card>
            <CardHeader><CardTitle>Asignaciones de espacio</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              <p className="text-xs text-muted-foreground">Una asignación bloqueada se conserva aunque deje de ser válida; el informe la muestra con su causa en lugar de ocultarla. Este informe no genera ni publica horarios.</p>
              {plan.data.plan.assignments.length === 0 ? <p className="text-sm text-muted-foreground">Sin asignaciones.</p> : (
                <ul aria-label="Asignaciones de espacio" className="space-y-2 text-sm">
                  {plan.data.plan.assignments.map((item) => (
                    <li key={item.id} className={item.active ? "" : "opacity-60"}>
                      Grupo {groupCode(item.groupId)} · {subjectCode(item.subjectId)} → {spaceCode(item.spaceId)}{item.locked ? " · bloqueada" : ""}{item.active ? "" : " (inactiva)"}
                      {" · "}{item.valid ? "válida" : `inválida: ${item.issues.map((issue) => ISSUES[issue] ?? issue).join("; ")}`}
                      {item.active && !archived && <LockButton path={`${base}/assignments/${item.id}/lock`} locked={item.locked} name={`asignación de ${groupCode(item.groupId)}`} onDone={plan.reload} />}
                      {!archived && <ActivationToggle path={`${base}/assignments/${item.id}/activation`} active={item.active} name={`asignación de ${groupCode(item.groupId)}`} onDone={plan.reload} />}
                    </li>
                  ))}
                </ul>
              )}
              {plan.data.plan.missing.length > 0 && (
                <div>
                  <p className="text-sm font-medium text-destructive">Falta asignar espacio:</p>
                  <ul aria-label="Sin espacio asignado" className="list-disc space-y-1 pl-5 text-sm">
                    {plan.data.plan.missing.map((item, index) => <li key={index}>El grupo {groupCode(item.groupId)} necesita un espacio de tipo {kindLabel(item.requiredKind).toLowerCase()} para {subjectCode(item.subjectId)}.</li>)}
                  </ul>
                </div>
              )}
              {archived && <p className="text-xs text-muted-foreground">Periodo archivado: las asignaciones no se editan.</p>}
            </CardContent>
          </Card>
          {!archived && (
            <CreateForm title="Asignar espacio a un grupo" path={`${base}/assignments`} onDone={reloadAll}
              hint="El servidor rechaza el espacio si es más pequeño que el grupo, es de otro tipo, le falta equipamiento exigido o no es accesible cuando el grupo lo requiere."
              fields={[
                { name: "groupId", label: "Grupo", kind: "select", required: true, options: periodGroups.map((group) => ({ value: group.id, label: `${group.code} (${group.size})` })) },
                { name: "subjectId", label: "Materia", kind: "select", required: true, options: subjects.filter((item) => item.active).map((item) => ({ value: item.id, label: item.code })) },
                { name: "spaceId", label: "Espacio", kind: "select", required: true, options: spaces.map((space) => ({ value: space.id, label: `${space.code} — ${kindLabel(space.kind)}` })) },
              ]}
              build={(v: Values) => (v.groupId === "" || v.subjectId === "" || v.spaceId === "" ? null : { groupId: v.groupId, subjectId: v.subjectId, spaceId: v.spaceId })} />
          )}
          <Card>
            <CardHeader><CardTitle>Reglas de uso por currículo</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              <p className="text-xs text-muted-foreground">Tipo de espacio y equipamiento son obligatorios; el piso preferido es solo una preferencia.</p>
              {(rules.data?.rules ?? []).length === 0 ? <p className="text-sm text-muted-foreground">Sin reglas de uso.</p> : (
                <ul aria-label="Reglas de uso" className="space-y-2 text-sm">
                  {(rules.data?.rules ?? []).map((rule) => {
                    const entry = (curriculum.data?.curriculum ?? []).find((item) => item.id === rule.entryId);
                    return (
                      <li key={rule.id}>{entry ? entryName(entry) : "currículo"} · {kindLabel(rule.kind)}{rule.preferredFloor !== null ? ` · piso preferido ${rule.preferredFloor}` : ""}
                        {rule.equipment.length > 0 ? ` · requiere ${rule.equipment.map((item) => `${equipment.find((eq) => eq.id === item.equipmentId)?.code ?? "equipo"} × ${item.quantity}`).join(", ")}` : ""}</li>
                    );
                  })}
                </ul>
              )}
            </CardContent>
          </Card>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Definir regla de uso" method="PUT" path={(v: Values) => `${tenantBase}/rules/${v.entryId}`} onDone={reloadAll}
              hint="Reemplaza la regla anterior de ese currículo. Equipamiento: códigos con cantidad, por ejemplo PC:25, PROY:1."
              fields={[
                { name: "entryId", label: "Currículo", kind: "select", required: true, options: entries.map((entry) => ({ value: entry.id, label: entryName(entry) })) },
                { name: "kind", label: "Tipo de espacio", kind: "select", required: true, options: KINDS },
                { name: "floor", label: "Piso preferido (opcional)", kind: "number", required: false },
                { name: "equipment", label: "Equipamiento exigido (opcional)", required: false, placeholder: "PC:25, PROY:1" },
              ]}
              build={(v: Values) => {
                if (v.entryId === "" || v.kind === "") return null;
                const floor = String(v.floor) === "" ? null : Number(v.floor);
                if (floor !== null && !Number.isInteger(floor)) return null;
                const items: Array<{ equipmentId: string; quantity: number }> = [];
                for (const part of String(v.equipment).split(",").map((item) => item.trim()).filter(Boolean)) {
                  const match = /^([^:]+):([0-9]{1,5})$/.exec(part);
                  const found = match ? equipment.find((item) => item.code === match[1].trim() && item.active) : undefined;
                  if (!match || !found) return null;
                  items.push({ equipmentId: found.id, quantity: Number(match[2]) });
                }
                return { kind: v.kind, preferredFloor: floor, equipment: items };
              }} />
            <CreateForm title="Necesidad de espacio accesible del grupo" method="PUT" path={(v: Values) => `${base}/groups/${v.groupId}/need`} onDone={reloadAll}
              hint="Solo se registra si el grupo requiere un espacio accesible; nunca diagnósticos ni datos de personas."
              fields={[
                { name: "groupId", label: "Grupo", kind: "select", required: true, options: periodGroups.map((group) => ({ value: group.id, label: group.code })) },
                { name: "requiresAccessible", label: "Requiere ubicación accesible", kind: "checkbox" },
              ]}
              build={(v: Values) => (v.groupId === "" ? null : { requiresAccessible: v.requiresAccessible })} />
          </div>
          {plan.data.plan.needs.length > 0 && (
            <ul aria-label="Grupos con necesidad de accesibilidad" className="list-disc space-y-1 pl-5 text-sm">
              {plan.data.plan.needs.filter((need) => need.requiresAccessible).map((need) => <li key={need.groupId}>El grupo {groupCode(need.groupId)} requiere un espacio accesible.</li>)}
            </ul>
          )}
        </>
      )}
    </>
  );
}
