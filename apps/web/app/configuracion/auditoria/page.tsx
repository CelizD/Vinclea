"use client";
import { useEffect, useMemo, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

type AuditEvent = { id: string; at: string; kind: "operation" | "denial"; operation: string; actorUserId: string; campusId: string | null; elementId: string | null };
type AuditPage = { events: AuditEvent[]; nextCursor: string | null };

const OPERATIONS: Record<string, string> = {
  "campus.create": "Crear campus", "building.create": "Crear edificio", "floor.create": "Crear piso", "unit.create": "Crear unidad",
  "shift.create": "Crear turno", "block.create": "Crear bloque", "exception.create": "Crear excepción", "level.create": "Crear nivel",
  "program.create": "Crear programa", "grade.create": "Crear grado", "structure.set_active": "Activar o desactivar", "structure.update": "Editar", "planning.create": "Crear periodo, materia o docente", "planning.update": "Editar periodo, materia o docente", "planning.set_active": "Activar o desactivar materia o docente", "planning.period_status": "Cambiar estado de periodo", "group.create": "Crear grupo", "group.update": "Editar grupo", "group.set_active": "Activar o desactivar grupo", "curriculum.set": "Definir currículo", "curriculum.set_active": "Activar o desactivar currículo", "assignment.set": "Asignar docente", "assignment.set_active": "Activar o desactivar asignación", "joint.create": "Crear sesión conjunta", "joint.set_active": "Activar o desactivar sesión conjunta", "availability.window": "Definir disponibilidad semanal", "availability.exception": "Definir excepción de disponibilidad", "availability.set_active": "Activar o desactivar disponibilidad", "curriculum.blocks": "Definir bloques consecutivos", "space.create": "Crear espacio", "space.update": "Editar espacio", "space.set_active": "Activar o desactivar espacio", "equipment.create": "Crear equipamiento", "equipment.set_active": "Activar o desactivar equipamiento", "space.equipment": "Definir equipamiento de espacio", "space.window": "Definir disponibilidad de espacio", "space.window_active": "Activar o desactivar disponibilidad de espacio", "reservation.create": "Reservar o bloquear espacio", "reservation.cancel": "Cancelar reserva", "spacerule.set": "Definir regla de uso de espacio", "groupneed.set": "Definir necesidad de accesibilidad de grupo", "spaceassign.set": "Asignar espacio", "spaceassign.lock": "Bloquear o desbloquear asignación de espacio", "spaceassign.set_active": "Activar o desactivar asignación de espacio", "schedsnap.create": "Generar instantánea de planificación", "schedjob.create": "Solicitar generación de horario", "schedjob.cancel": "Cancelar generación de horario", "scheduleversion.create": "Crear borrador de horario", "scheduleversion.fork": "Bifurcar versión de horario", "scheduleversion.edit": "Editar borrador de horario", "scheduleversion.discard": "Descartar borrador de horario", "schedule.publish": "Publicar horario", "import.preview": "Previsualizar importación", "import.confirm": "Confirmar importación", "portalshare.create": "Crear enlace del portal", "portalshare.revoke": "Revocar enlace del portal", "institution.export": "Exportar datos de la institución",
};

export default function StructureAuditPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canAudit), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const first = useResource<AuditPage>(institutionId ? `institutions/${institutionId}/structure-audit?limit=25` : null);
  const [more, setMore] = useState<{ events: AuditEvent[]; nextCursor: string | null } | null>(null);
  const [moreFailure, setMoreFailure] = useState<number | null>(null);
  useEffect(() => { setMore(null); setMoreFailure(null); }, [institutionId, first.data]);

  const events = [...(first.data?.events ?? []), ...(more?.events ?? [])];
  const cursor = more ? more.nextCursor : first.data?.nextCursor ?? null;
  async function loadMore() {
    if (!cursor) return;
    const result = await structureRequest<AuditPage>(`institutions/${institutionId}/structure-audit?limit=25&cursor=${encodeURIComponent(cursor)}`);
    if (!result.ok) { setMoreFailure(result.status); return; }
    setMoreFailure(null);
    setMore((current) => ({ events: [...(current?.events ?? []), ...result.body.events], nextCursor: result.body.nextCursor }));
  }

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para consultar la auditoría de estructura. Este permiso es independiente del de configuración y se otorga de forma explícita en tu institución.</p>;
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
      <StructureFailure status={first.failure ?? moreFailure} />
      {first.data && (
        <Card>
          <CardHeader><CardTitle>Operaciones y denegaciones</CardTitle></CardHeader>
          <CardContent className="space-y-3">
            <p className="text-sm text-muted-foreground">Lo más reciente primero. Se muestran identificadores y tipo de operación; no se muestran datos capturados ni llaves de idempotencia. Las denegaciones solo se registran para miembros activos de la institución.</p>
            {events.length === 0 ? <p className="text-sm text-muted-foreground">Sin registros.</p> : (
              <ul className="space-y-2 text-sm">
                {events.map((event) => (
                  <li key={event.id} className="rounded-md border p-2">
                    <span className={event.kind === "denial" ? "font-medium text-destructive" : "font-medium"}>{event.kind === "denial" ? "Denegado" : "Realizado"}</span>
                    {" · "}{OPERATIONS[event.operation] ?? event.operation}
                    {" · "}<time dateTime={event.at}>{new Date(event.at).toLocaleString("es-MX", { timeZone: "UTC" })} UTC</time>
                    <div className="text-xs text-muted-foreground">Usuario {event.actorUserId}{event.campusId ? ` · campus ${event.campusId}` : ""}{event.elementId ? ` · elemento ${event.elementId}` : ""}</div>
                  </li>
                ))}
              </ul>
            )}
            {cursor && <Button type="button" variant="outline" onClick={loadMore}>Cargar más</Button>}
          </CardContent>
        </Card>
      )}
    </>
  );
}
