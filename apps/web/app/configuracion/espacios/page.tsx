"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureFailureMessage, structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

const WEEKDAYS = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
const KINDS = [{ value: "CLASSROOM", label: "Salón" }, { value: "LABORATORY", label: "Laboratorio" }, { value: "SPECIAL", label: "Espacio especial" }];
const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9]$/;
type Equipment = { id: string; code: string; name: string; active: boolean };
type Space = {
  id: string; floorId: string; code: string; name: string; kind: string; capacity: number; accessible: boolean; active: boolean;
  equipment: Array<{ equipmentId: string; quantity: number }>; windows: Array<{ id: string; weekday: number; start: string; end: string; active: boolean }>;
};
type Reservation = { id: string; spaceId: string; start: string; end: string; label: string; kind: string; seats: number | null };
type Structure = { buildings: Array<{ id: string; code: string; floors: Array<{ id: string; label: string; active: boolean }> }> };
const short = (value: string) => value.slice(0, 5);
const kindLabel = (kind: string) => KINDS.find((item) => item.value === kind)?.label ?? kind;

function CancelReservation({ path, name, onDone }: { path: string; name: string; onDone: () => void }) {
  const key = useRef<string | null>(null);
  const [failure, setFailure] = useState<number | null>(null);
  async function cancel() {
    key.current ??= crypto.randomUUID();
    const result = await structureRequest<unknown>(path, { body: {}, key: key.current });
    if (result.ok) { key.current = null; setFailure(null); onDone(); } else setFailure(result.status);
  }
  return (
    <span className="ml-2 inline-flex items-center gap-2">
      <Button type="button" variant="outline" size="sm" onClick={cancel} aria-label={`Cancelar ${name}`}>Cancelar</Button>
      {failure !== null && <span role="alert" className="text-xs text-destructive">{structureFailureMessage(failure)}</span>}
    </span>
  );
}

export default function SpacesPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canSpaces && item.campuses.length > 0), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => {
    if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? "");
  }, [institution, campusId]);
  const base = institution && campusId ? `institutions/${institution.id}/spaces/campuses/${campusId}` : null;
  const tenantBase = institution ? `institutions/${institution.id}/spaces` : null;
  const data = useResource<{ spaces: { equipment: Equipment[]; spaces: Space[]; reservations: Reservation[] } }>(base);
  const structure = useResource<{ structure: Structure }>(institution && campusId ? `institutions/${institution.id}/campuses/${campusId}/structure` : null);
  const spaces = data.data?.spaces.spaces ?? [];
  const equipment = data.data?.spaces.equipment ?? [];
  const reservations = data.data?.spaces.reservations ?? [];
  const floors = (structure.data?.structure.buildings ?? []).flatMap((building) => building.floors.filter((floor) => floor.active).map((floor) => ({ value: floor.id, label: `${building.code} · ${floor.label}` })));
  const spaceOptions = spaces.map((space) => ({ value: space.id, label: `${space.code} — ${space.name}` }));
  const equipmentName = (id: string) => equipment.find((item) => item.id === id)?.code ?? "equipo";
  const spaceCode = (id: string) => spaces.find((space) => space.id === id)?.code ?? "espacio";

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar espacios o no tienes un campus concedido.</p>;
  }

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Institución y campus</CardTitle></CardHeader>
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
      <StructureFailure status={data.failure} />
      {data.data && base && tenantBase && (
        <>
          <Card>
            <CardHeader><CardTitle>Espacios</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              {spaces.length === 0 ? <p className="text-sm text-muted-foreground">Aún no hay espacios en este campus.</p> : (
                <ul aria-label="Espacios" className="space-y-3 text-sm">
                  {spaces.map((space) => (
                    <li key={space.id} className={space.active ? "" : "opacity-60"}>
                      <strong>{space.code}</strong> · {space.name} · {kindLabel(space.kind)} · capacidad {space.capacity} · {space.accessible ? "accesible" : "no accesible"}{space.active ? "" : " (inactivo)"}
                      <ActivationToggle path={`${base}/spaces/${space.id}/activation`} active={space.active} name={`espacio ${space.code}`} onDone={data.reload} />
                      <div className="text-xs text-muted-foreground">
                        Equipamiento: {space.equipment.length === 0 ? "ninguno" : space.equipment.map((item) => `${equipmentName(item.equipmentId)} × ${item.quantity}`).join(", ")}
                      </div>
                      <div className="text-xs text-muted-foreground">
                        Disponibilidad semanal: {space.windows.length === 0 ? "sin declarar (el espacio no se considera disponible)" : space.windows.map((window) => `${WEEKDAYS[window.weekday - 1]} ${short(window.start)}–${short(window.end)}${window.active ? "" : " (inactiva)"}`).join("; ")}
                      </div>
                      {space.windows.map((window) => (
                        <span key={window.id} className="mr-2 text-xs">
                          <ActivationToggle path={`${base}/windows/${window.id}/activation`} active={window.active} name={`horario ${WEEKDAYS[window.weekday - 1]} ${short(window.start)} de ${space.code}`} onDone={data.reload} />
                        </span>
                      ))}
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Crear espacio" path={`${base}/spaces`} onDone={data.reload}
              hint="La capacidad debe ser mayor que cero. «Accesible» es solo un indicador del espacio; no se registran datos de personas."
              fields={[
                { name: "floorId", label: "Piso", kind: "select", required: true, options: floors },
                { name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 },
                { name: "kind", label: "Tipo", kind: "select", required: true, options: KINDS },
                { name: "capacity", label: "Capacidad", kind: "number" }, { name: "accessible", label: "Es accesible", kind: "checkbox" },
              ]}
              build={(v: Values) => (v.floorId === "" || v.kind === "" || !/^[0-9]{1,5}$/.test(String(v.capacity)) || Number(v.capacity) < 1 ? null
                : { floorId: v.floorId, code: v.code, name: v.name, kind: v.kind, capacity: Number(v.capacity), accessible: v.accessible })} />
            <CreateForm title="Editar espacio" method="PATCH" path={(v: Values) => `${base}/spaces/${v.spaceId}`} onDone={data.reload}
              hint="El código no cambia. Reducir la capacidad o el equipamiento puede dejar inválida una asignación existente; el informe de uso la mostrará."
              fields={[
                { name: "spaceId", label: "Espacio", kind: "select", required: true, options: spaceOptions },
                { name: "name", label: "Nombre", maxLength: 200 }, { name: "kind", label: "Tipo", kind: "select", required: true, options: KINDS },
                { name: "capacity", label: "Capacidad", kind: "number" }, { name: "accessible", label: "Es accesible", kind: "checkbox" },
              ]}
              build={(v: Values) => (v.spaceId === "" || v.kind === "" || !/^[0-9]{1,5}$/.test(String(v.capacity)) || Number(v.capacity) < 1 ? null
                : { name: v.name, kind: v.kind, capacity: Number(v.capacity), accessible: v.accessible })} />
          </div>
          <Card>
            <CardHeader><CardTitle>Equipamiento (catálogo)</CardTitle></CardHeader>
            <CardContent>
              {equipment.length === 0 ? <p className="text-sm text-muted-foreground">Sin equipamiento definido.</p> : (
                <ul aria-label="Equipamiento" className="space-y-2 text-sm">
                  {equipment.map((item) => (
                    <li key={item.id} className={item.active ? "" : "opacity-60"}>{item.code} — {item.name}{item.active ? "" : " (inactivo)"}
                      <ActivationToggle path={`${tenantBase}/equipment/${item.id}/activation`} active={item.active} name={`equipamiento ${item.code}`} onDone={data.reload} />
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Crear equipamiento" path={`${tenantBase}/equipment`} onDone={data.reload}
              fields={[{ name: "code", label: "Código", maxLength: 40 }, { name: "name", label: "Nombre", maxLength: 200 }]}
              build={(v: Values) => ({ code: v.code, name: v.name })} />
            <CreateForm title="Equipar espacio" method="PUT" path={(v: Values) => `${base}/spaces/${v.spaceId}/equipment/${v.equipmentId}`} onDone={data.reload}
              hint="Cantidad 0 quita el equipamiento del espacio."
              fields={[
                { name: "spaceId", label: "Espacio", kind: "select", required: true, options: spaceOptions },
                { name: "equipmentId", label: "Equipamiento", kind: "select", required: true, options: equipment.filter((item) => item.active).map((item) => ({ value: item.id, label: item.code })) },
                { name: "quantity", label: "Cantidad", kind: "number" },
              ]}
              build={(v: Values) => (v.spaceId === "" || v.equipmentId === "" || !/^[0-9]{1,5}$/.test(String(v.quantity)) ? null : { quantity: Number(v.quantity) })} />
          </div>
          <div className="grid gap-6 lg:grid-cols-2">
            <CreateForm title="Agregar horario semanal de espacio" path={(v: Values) => `${base}/spaces/${v.spaceId}/windows`} onDone={data.reload}
              hint="Intervalos [inicio, fin) en la zona horaria de la institución. No pueden traslaparse."
              fields={[
                { name: "spaceId", label: "Espacio", kind: "select", required: true, options: spaceOptions },
                { name: "weekday", label: "Día", kind: "select", required: true, options: WEEKDAYS.map((day, index) => ({ value: String(index + 1), label: day })) },
                { name: "start", label: "Inicio", kind: "time" }, { name: "end", label: "Fin", kind: "time" },
              ]}
              build={(v: Values) => (v.spaceId === "" || v.weekday === "" || !TIME.test(String(v.start)) || !TIME.test(String(v.end)) || String(v.start) >= String(v.end) ? null : { weekday: Number(v.weekday), start: v.start, end: v.end })} />
            <CreateForm title="Reservar o bloquear espacio" path={(v: Values) => `${base}/spaces/${v.spaceId}/reservations`} onDone={data.reload}
              hint="Un bloqueo ocupa todo el espacio. Una reserva parcial (plazas) solo se admite en laboratorios, y la suma de plazas no puede superar la capacidad. Las horas se toman de la zona horaria de tu navegador."
              fields={[
                { name: "spaceId", label: "Espacio", kind: "select", required: true, options: spaceOptions },
                { name: "kind", label: "Tipo de ocupación", kind: "select", required: true, options: [{ value: "RESERVATION", label: "Reserva" }, { value: "BLOCK", label: "Bloqueo" }] },
                { name: "start", label: "Inicio", kind: "datetime-local" }, { name: "end", label: "Fin", kind: "datetime-local" },
                { name: "label", label: "Motivo", maxLength: 200 }, { name: "seats", label: "Plazas (reserva parcial, opcional)", kind: "number", required: false },
              ]}
              build={(v: Values) => {
                const start = new Date(String(v.start)), end = new Date(String(v.end));
                const seats = String(v.seats) === "" ? null : Number(v.seats);
                if (v.spaceId === "" || v.kind === "" || Number.isNaN(start.getTime()) || Number.isNaN(end.getTime()) || start >= end) return null;
                if (seats !== null && (!Number.isInteger(seats) || seats < 1 || v.kind !== "RESERVATION")) return null;
                return { start: start.toISOString(), end: end.toISOString(), label: v.label, kind: v.kind, seats };
              }} />
          </div>
          <Card>
            <CardHeader><CardTitle>Reservas y bloqueos vigentes</CardTitle></CardHeader>
            <CardContent>
              {reservations.length === 0 ? <p className="text-sm text-muted-foreground">Sin reservas ni bloqueos.</p> : (
                <ul aria-label="Reservas" className="space-y-2 text-sm">
                  {reservations.map((item) => (
                    <li key={item.id}>{spaceCode(item.spaceId)} · {item.kind === "BLOCK" ? "Bloqueo" : item.seats === null ? "Reserva" : `Reserva parcial (${item.seats} plazas)`} · {item.label} · {new Date(item.start).toLocaleString()} – {new Date(item.end).toLocaleString()}
                      <CancelReservation path={`${base}/reservations/${item.id}/cancel`} name={`${item.label} de ${spaceCode(item.spaceId)}`} onDone={data.reload} />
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
