"use client";
import { FailureNotice } from "@/components/platform/notice";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { usePagedList } from "@/lib/platform-api";

type AuditEvent = { id: string; occurredAt: string; actorUserId: string; operation: string; outcome: string; targetId: string | null };

const operations: Record<string, string> = {
  "catalog.read": "Consulta de catálogos", "institution.onboard": "Alta de institución", "institution.edit": "Edición de institución",
  "institution.status": "Cambio de estado", "plan.publish": "Publicación de plan", "subscription.create": "Asignación de suscripción",
  "subscription.read": "Consulta de suscripciones", "subscription.transition": "Cambio en la suscripción", "subscription.payment": "Evento de pago", "subscription.lapse": "Evaluación de vencimientos", "subscription.history": "Consulta del historial de suscripción", "audit.read": "Consulta de auditoría",
};
const outcomes: Record<string, string> = {
  applied: "Aplicada", "denied:permission": "Denegada: sin permiso", "denied:mfa_required": "Denegada: requiere MFA", "denied:origin": "Denegada: origen no válido",
};

export default function AuditPage() {
  const list = usePagedList<AuditEvent>("audit-events", 50);
  return (
    <>
      <h2 className="text-xl font-semibold">Auditoría de plataforma</h2>
      <p className="text-sm text-muted-foreground">Acciones privilegiadas aplicadas e intentos denegados, del más reciente al más antiguo. No muestra claves de idempotencia, correos ni datos de las solicitudes. Las horas están en UTC.</p>
      <FailureNotice status={list.failure} />
      {list.failure === null && (
        <Card>
          <CardContent className="pt-4">
            <Table>
              <TableHeader><TableRow><TableHead>Fecha (UTC)</TableHead><TableHead>Operación</TableHead><TableHead>Resultado</TableHead><TableHead>Actor</TableHead><TableHead>Destino</TableHead></TableRow></TableHeader>
              <TableBody>
                {list.items.map((event) => (
                  <TableRow key={event.id}>
                    <TableCell>{event.occurredAt.replace("T", " ").replace("Z", "")}</TableCell>
                    <TableCell>{operations[event.operation] ?? event.operation}</TableCell>
                    <TableCell><Badge variant={event.outcome === "applied" ? "default" : "destructive"}>{outcomes[event.outcome] ?? event.outcome}</Badge></TableCell>
                    <TableCell><code className="text-xs">{event.actorUserId}</code></TableCell>
                    <TableCell>{event.targetId ? <code className="text-xs">{event.targetId}</code> : "—"}</TableCell>
                  </TableRow>
                ))}
                {!list.loading && list.items.length === 0 && <TableRow><TableCell colSpan={5} className="text-muted-foreground">Aún no hay actividad registrada.</TableCell></TableRow>}
              </TableBody>
            </Table>
            {list.loading && <p role="status" className="py-2 text-sm text-muted-foreground">Cargando…</p>}
            {list.nextCursor && !list.loading && <Button variant="outline" onClick={list.more}>Cargar más</Button>}
          </CardContent>
        </Card>
      )}
    </>
  );
}
