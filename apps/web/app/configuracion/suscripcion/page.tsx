"use client";
import { useEffect, useMemo, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Badge } from "@/components/ui/badge";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Mine = { subscription: null | { status: string; planKey: string; planName: string; planVersion: number; periodStart: string; periodEnd: string; graceUntil: string | null; canChangeData: boolean; entitlements: Array<{ key: string; limit: number | null }> } };
const STATUS: Record<string, string> = {
  trial: "Prueba", pending_activation: "Pendiente de activación", active: "Activa", past_due: "Con adeudo", grace: "En periodo de gracia", suspended: "Suspendida", cancelled: "Cancelada",
};

export default function SubscriptionPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canSubscription), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  useEffect(() => { if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id); }, [institutions, institutionId]);
  const mine = useResource<Mine>(institutionId ? `institutions/${institutionId}/subscription` : null);
  const subscription = mine.data?.subscription ?? null;

  return (
    <div className="space-y-4">
      <h2 className="text-xl font-semibold">Suscripción</h2>
      <StructureFailure status={scope.failure ?? mine.failure} />
      {scope.data && institutions.length === 0 && <p className="text-sm text-muted-foreground">Tu cuenta no tiene permiso para ver la suscripción de una institución.</p>}
      {institutions.length > 1 && (
        <div className="max-w-sm space-y-1.5"><Label htmlFor="institution">Institución</Label>
          <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
            {institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></div>
      )}
      {mine.data && !subscription && <p className="text-sm text-muted-foreground">Esta institución aún no tiene una suscripción asignada.</p>}
      {subscription && (
        <Card>
          <CardHeader><CardTitle>Plan {subscription.planName} <span className="text-sm font-normal text-muted-foreground">({subscription.planKey} v{subscription.planVersion})</span></CardTitle></CardHeader>
          <CardContent className="space-y-3 text-sm">
            <p>Estado: <Badge variant={subscription.status === "active" ? "default" : "secondary"}>{STATUS[subscription.status] ?? subscription.status}</Badge></p>
            <p>Periodo: {subscription.periodStart} a {subscription.periodEnd}{subscription.graceUntil ? ` · gracia hasta ${subscription.graceUntil}` : ""}</p>
            {!subscription.canChangeData && (
              <p role="alert" className="rounded-md border border-destructive/40 p-2">
                La suscripción está {subscription.status === "cancelled" ? "cancelada" : "suspendida"}: puedes consultar tus datos, pero no modificarlos. Tus datos no se han borrado. Contacta a VORANTHEUS para regularizarla.
              </p>
            )}
            {subscription.status === "past_due" && <p role="status">Hay un adeudo pendiente. El servicio sigue activo mientras se regulariza.</p>}
            <div><h3 className="mb-1 font-medium">Derechos del plan</h3>
              <ul aria-label="Derechos del plan" className="list-disc pl-5">
                {subscription.entitlements.map((item) => <li key={item.key}>{item.key}: {item.limit === null ? "sin tope" : `hasta ${item.limit}`}</li>)}
                {subscription.entitlements.length === 0 && <li className="list-none text-muted-foreground">El plan no define derechos.</li>}
              </ul></div>
          </CardContent>
        </Card>
      )}
    </div>
  );
}
