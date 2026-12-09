"use client";
import { useEffect, useMemo, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { EditElement } from "@/components/structure/edit-element";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Structure = {
  campus: { id: string; code: string; name: string };
  buildings: Array<{ id: string; code: string; name: string; active: boolean; floors: Array<{ id: string; level: number; label: string; accessible: boolean; active: boolean }> }>;
  units: Array<{ id: string; code: string; name: string; parentId: string | null; active: boolean }>;
  shifts: Array<{ id: string; code: string; name: string; active: boolean; blocks: Array<{ id: string; weekday: number; start: string; end: string }> }>;
  exceptions: Array<{ id: string; date: string; kind: "NO_CLASSES" | "REPLACE"; reason: string; shiftId: string | null; blocks: Array<{ start: string; end: string }> }>;
};
const WEEKDAYS = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$/;
const integer = (text: unknown) => (typeof text === "string" && /^-?[0-9]+$/.test(text) ? Number(text) : null);
const option = (item: { id: string; code: string; name: string }) => ({ value: item.id, label: `${item.code} — ${item.name}` });

/** "09:00-09:50, 10:00-10:50" → blocks; null when any piece is malformed. */
function parseBlocks(text: string): Array<{ start: string; end: string }> | null {
  if (text.trim() === "") return [];
  const blocks = text.split(",").map((piece) => piece.trim().split("-").map((part) => part.trim()));
  return blocks.every((pair) => pair.length === 2 && TIME.test(pair[0]) && TIME.test(pair[1])) ? blocks.map(([start, end]) => ({ start, end })) : null;
}

export default function CampusStructurePage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.campuses.length > 0 || item.canCreateCampus), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => {
    if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? "");
  }, [institution, campusId]);

  const base = institution && campusId ? `institutions/${institution.id}/campuses/${campusId}` : null;
  const structure = useResource<{ structure: Structure }>(base ? base + "/structure" : null);
  const view = structure.data?.structure;

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes campus configurables. El permiso de estructura y la concesión del campus se otorgan de forma explícita en tu institución.</p>;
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
          {institution && institution.campuses.length > 0 && <div className="space-y-1.5">
            <Label htmlFor="campus">Campus</Label>
            <select id="campus" value={campusId} onChange={(event) => setCampusId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {institution?.campuses.map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}
            </select>
          </div>}
          {institution?.canCreateCampus && campusId && (() => {
            const selected = institution.campuses.find((item) => item.id === campusId);
            return selected ? <div className="sm:col-span-2"><EditElement key={selected.id} path={`institutions/${institution.id}/campuses/${selected.id}`} label={`campus ${selected.code}`} initial={{ code: selected.code, name: selected.name }} onDone={scope.reload} /></div> : null;
          })()}
          {institution && <p className="text-sm text-muted-foreground sm:col-span-2">Zona horaria de la institución: {institution.timezone}. Las horas y fechas se interpretan en esa zona.</p>}
        </CardContent>
      </Card>
      {institution?.canCreateCampus && (
        <CreateForm title="Crear campus" path={`institutions/${institution.id}/campuses`} onDone={scope.reload}
          hint="El campus que crees se te concede automáticamente. El primer campus se puede crear sin suscripción activa; los siguientes dependen del plan de la institución y de su límite."
          fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }]}
          build={(v: Values) => ({ code: v.code, name: v.name })} />
      )}
      <StructureFailure status={structure.failure} />
      {view && base && (
        <>
          <Card>
            <CardHeader><CardTitle>Edificios y pisos</CardTitle></CardHeader>
            <CardContent>
              {view.buildings.length === 0 ? <p className="text-sm text-muted-foreground">Sin edificios.</p> : (
                <ul className="space-y-2 text-sm">
                  {view.buildings.map((building) => (
                    <li key={building.id} className={building.active ? "" : "opacity-60"}><strong>{building.code}</strong> — {building.name}{building.active ? "" : " (inactivo)"}
                      <ActivationToggle path={`${base}/buildings/${building.id}/activation`} active={building.active} name={`edificio ${building.code}`} onDone={structure.reload} />
                      <EditElement path={`${base}/buildings/${building.id}`} label={`edificio ${building.code}`} initial={{ code: building.code, name: building.name }} onDone={structure.reload} />
                      <ul className="ml-4 list-disc">
                        {building.floors.map((floor) => (
                          <li key={floor.id} className={floor.active ? "" : "opacity-60"}>Nivel {floor.level}: {floor.label}{floor.accessible ? " (accesible)" : ""}{floor.active ? "" : " (inactivo)"}
                            <ActivationToggle path={`${base}/floors/${floor.id}/activation`} active={floor.active} name={`piso ${floor.label} de ${building.code}`} onDone={structure.reload} />
                            <EditElement path={`${base}/floors/${floor.id}`} label={`piso ${floor.label} de ${building.code}`} floor initial={{ name: floor.label, accessible: floor.accessible }} onDone={structure.reload} />
                          </li>
                        ))}
                      </ul>
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Crear edificio" path={base + "/buildings"} onDone={structure.reload}
              fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }]}
              build={(v: Values) => ({ code: v.code, name: v.name })} />
            <CreateForm title="Crear piso" path={(v: Values) => `${base}/buildings/${v.building}/floors`} onDone={structure.reload}
              hint="El piso se crea dentro del edificio elegido."
              fields={[
                { name: "building", label: "Edificio", kind: "select", required: true, options: view.buildings.filter((item) => item.active).map(option) },
                { name: "level", label: "Nivel (−10 a 200)" }, { name: "label", label: "Etiqueta", maxLength: 100 },
                { name: "accessible", label: "Accesible", kind: "checkbox" },
              ]}
              build={(v: Values) => { const level = integer(v.level); return level === null || v.building === "" ? null : { level, label: v.label, accessible: v.accessible }; }} />
          </div>
          <Card>
            <CardHeader><CardTitle>Unidades académicas</CardTitle></CardHeader>
            <CardContent>
              {view.units.length === 0 ? <p className="text-sm text-muted-foreground">Sin unidades.</p> : (
                <ul className="list-disc space-y-1 pl-5 text-sm">
                  {view.units.map((unit) => (
                    <li key={unit.id} className={unit.active ? "" : "opacity-60"}>{unit.code} — {unit.name}{unit.parentId ? ` (dentro de ${view.units.find((parent) => parent.id === unit.parentId)?.code ?? "?"})` : ""}{unit.active ? "" : " (inactiva)"}
                      <ActivationToggle path={`${base}/units/${unit.id}/activation`} active={unit.active} name={`unidad ${unit.code}`} onDone={structure.reload} />
                      <EditElement path={`${base}/units/${unit.id}`} label={`unidad ${unit.code}`} initial={{ code: unit.code, name: unit.name }} onDone={structure.reload} />
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <CreateForm title="Crear unidad académica" path={base + "/units"} onDone={structure.reload}
            hint="La unidad superior debe pertenecer al mismo campus; la jerarquía no admite ciclos."
            fields={[
              { name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 },
              { name: "parentId", label: "Unidad superior", kind: "select", options: view.units.filter((item) => item.active).map(option) },
            ]}
            build={(v: Values) => ({ code: v.code, name: v.name, parentId: v.parentId === "" ? null : v.parentId })} />
          <Card>
            <CardHeader><CardTitle>Turnos y bloques semanales</CardTitle></CardHeader>
            <CardContent>
              {view.shifts.length === 0 ? <p className="text-sm text-muted-foreground">Sin turnos.</p> : (
                <ul className="space-y-2 text-sm">
                  {view.shifts.map((shift) => (
                    <li key={shift.id} className={shift.active ? "" : "opacity-60"}><strong>{shift.code}</strong> — {shift.name}{shift.active ? "" : " (inactivo)"}
                      <ActivationToggle path={`${base}/shifts/${shift.id}/activation`} active={shift.active} name={`turno ${shift.code}`} onDone={structure.reload} />
                      <EditElement path={`${base}/shifts/${shift.id}`} label={`turno ${shift.code}`} initial={{ code: shift.code, name: shift.name }} onDone={structure.reload} />
                      <ul className="ml-4 list-disc">
                        {shift.blocks.map((block) => <li key={block.id}>{WEEKDAYS[block.weekday - 1]} {block.start.slice(0, 5)}–{block.end.slice(0, 5)}</li>)}
                      </ul>
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Crear turno" path={base + "/shifts"} onDone={structure.reload}
              fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }]}
              build={(v: Values) => ({ code: v.code, name: v.name })} />
            <CreateForm title="Crear bloque semanal" path={(v: Values) => `${base}/shifts/${v.shift}/blocks`} onDone={structure.reload}
              hint="Los bloques de un mismo turno y día no pueden traslaparse."
              fields={[
                { name: "shift", label: "Turno", kind: "select", required: true, options: view.shifts.filter((item) => item.active).map(option) },
                { name: "weekday", label: "Día", kind: "select", required: true, options: WEEKDAYS.map((label, index) => ({ value: String(index + 1), label })) },
                { name: "start", label: "Inicio", kind: "time" }, { name: "end", label: "Fin", kind: "time" },
              ]}
              build={(v: Values) => { const weekday = integer(v.weekday); return weekday === null || v.shift === "" || !TIME.test(String(v.start)) || !TIME.test(String(v.end)) ? null : { weekday, start: v.start, end: v.end }; }} />
          </div>
          <Card>
            <CardHeader><CardTitle>Excepciones fechadas</CardTitle></CardHeader>
            <CardContent>
              {view.exceptions.length === 0 ? <p className="text-sm text-muted-foreground">Sin excepciones.</p> : (
                <ul className="list-disc space-y-1 pl-5 text-sm">
                  {view.exceptions.map((item) => (
                    <li key={item.id}>{item.date}: {item.kind === "NO_CLASSES" ? "sin clases" : "horario sustituto " + item.blocks.map((block) => `${block.start.slice(0, 5)}–${block.end.slice(0, 5)}`).join(", ")}
                      {" "}({item.shiftId ? view.shifts.find((shift) => shift.id === item.shiftId)?.code ?? "turno" : "todo el campus"}) — {item.reason}</li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <CreateForm title="Crear excepción fechada" path={base + "/calendar-exceptions"} onDone={structure.reload}
            hint="Una excepción prevalece sobre el patrón semanal ese día. Sin turno cierra todo el campus; un horario sustituto requiere turno y bloques como 09:00-09:50, 10:00-10:50."
            fields={[
              { name: "date", label: "Fecha", kind: "date" },
              { name: "kind", label: "Tipo", kind: "select", required: true, options: [{ value: "NO_CLASSES", label: "Sin clases" }, { value: "REPLACE", label: "Horario sustituto" }] },
              { name: "shiftId", label: "Turno", kind: "select", options: view.shifts.map(option) },
              { name: "reason", label: "Motivo", maxLength: 300 },
              { name: "blocks", label: "Bloques (solo horario sustituto)", kind: "text", required: false, placeholder: "09:00-09:50, 10:00-10:50" },
            ]}
            build={(v: Values) => {
              const blocks = parseBlocks(String(v.blocks));
              return blocks === null ? null : { date: v.date, kind: v.kind, reason: v.reason, shiftId: v.shiftId === "" ? null : v.shiftId, blocks };
            }} />
        </>
      )}
    </>
  );
}
