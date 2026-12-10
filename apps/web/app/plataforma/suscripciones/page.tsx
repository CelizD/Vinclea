"use client";
import { useState, type FormEvent } from "react";
import { FailureNotice, SuccessNotice } from "@/components/platform/notice";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { platformRequest, useIdempotency, usePagedList } from "@/lib/platform-api";
import { LapseCard, SubscriptionManager, type ManagedSubscription } from "./manage";

type Subscription = ManagedSubscription;
type Institution = { id: string; name: string };
type Plan = { id: string; key: string; version: number };
const selectClass = "h-8 w-full rounded-lg border border-input bg-transparent px-2.5 text-sm outline-none focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/50";

function Assigner({ institutions, plans, onDone }: { institutions: Institution[]; plans: Plan[]; onDone: () => void }) {
  const idempotency = useIdempotency();
  const [failure, setFailure] = useState<number | null>(null);
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const body = {
      institutionId: String(data.get("institutionId") ?? ""), planVersionId: String(data.get("planVersionId") ?? ""),
      periodStart: String(data.get("periodStart") ?? ""), periodEnd: String(data.get("periodEnd") ?? ""),
    };
    setBusy(true); setDone(false);
    const result = await platformRequest("subscriptions", { method: "POST", body, key: idempotency.keyFor(JSON.stringify(body)) });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    idempotency.settled(); setFailure(null); setDone(true); onDone();
  }

  return (
    <Card>
      <CardHeader><CardTitle>Asignar plan a una institución</CardTitle></CardHeader>
      <CardContent className="space-y-4">
        <p className="text-sm text-muted-foreground">La suscripción se crea en «Pendiente de activación». Cada institución puede tener una sola suscripción vigente. Las fechas son de calendario, sin zona horaria.</p>
        <form onSubmit={submit} className="grid gap-4 sm:grid-cols-2" aria-label="Asignar plan">
          <div className="space-y-1.5"><Label htmlFor="institutionId">Institución</Label>
            <select id="institutionId" name="institutionId" required className={selectClass} defaultValue="">
              <option value="" disabled>Selecciona…</option>
              {institutions.map((institution) => <option key={institution.id} value={institution.id}>{institution.name}</option>)}
            </select></div>
          <div className="space-y-1.5"><Label htmlFor="planVersionId">Versión de plan</Label>
            <select id="planVersionId" name="planVersionId" required className={selectClass} defaultValue="">
              <option value="" disabled>Selecciona…</option>
              {plans.map((plan) => <option key={plan.id} value={plan.id}>{plan.key} v{plan.version}</option>)}
            </select></div>
          <div className="space-y-1.5"><Label htmlFor="periodStart">Inicio del periodo</Label><Input id="periodStart" name="periodStart" type="date" required min="2000-01-01" max="2200-12-31" /></div>
          <div className="space-y-1.5"><Label htmlFor="periodEnd">Fin del periodo</Label><Input id="periodEnd" name="periodEnd" type="date" required min="2000-01-01" max="2200-12-31" /></div>
          <div className="sm:col-span-2"><Button type="submit" disabled={busy}>{busy ? "Asignando…" : "Asignar plan"}</Button></div>
        </form>
        <FailureNotice status={failure} />
        {done && <SuccessNotice>Suscripción creada en «Pendiente de activación».</SuccessNotice>}
      </CardContent>
    </Card>
  );
}

const statusText: Record<string, string> = {
  trial: "Prueba", pending_activation: "Pendiente de activación", active: "Activa", past_due: "Con adeudo", grace: "En gracia", suspended: "Suspendida", cancelled: "Cancelada",
};

export default function SubscriptionsPage() {
  const [managing, setManaging] = useState<string | null>(null);
  const subscriptions = usePagedList<Subscription>("subscriptions");
  const institutions = usePagedList<Institution>("tenants", 100);
  const plans = usePagedList<Plan>("plans", 100);
  const institutionName = new Map(institutions.items.map((institution) => [institution.id, institution.name]));
  const planName = new Map(plans.items.map((plan) => [plan.id, plan.key + " v" + plan.version]));
  return (
    <>
      <h2 className="text-xl font-semibold">Suscripciones</h2>
      <FailureNotice status={subscriptions.failure} />
      {subscriptions.failure === null && (
        <>
          <Assigner institutions={institutions.items} plans={plans.items} onDone={subscriptions.reload} />
          <LapseCard onDone={subscriptions.reload} />
          {managing && subscriptions.items.find((item) => item.id === managing) && (
            <SubscriptionManager key={managing} subscription={subscriptions.items.find((item) => item.id === managing)!} plans={plans.items}
              institutionName={institutionName.get(subscriptions.items.find((item) => item.id === managing)!.institutionId) ?? managing} onChanged={subscriptions.reload} />
          )}
          <Card>
            <CardContent className="pt-4">
              <Table>
                <TableHeader><TableRow><TableHead>Institución</TableHead><TableHead>Plan</TableHead><TableHead>Estado</TableHead><TableHead>Periodo</TableHead><TableHead><span className="sr-only">Acciones</span></TableHead></TableRow></TableHeader>
                <TableBody>
                  {subscriptions.items.map((item) => (
                    <TableRow key={item.id}>
                      <TableCell>{institutionName.get(item.institutionId) ?? item.institutionId}</TableCell>
                      <TableCell>{planName.get(item.planVersionId) ?? item.planVersionId}</TableCell>
                      <TableCell><Badge variant={item.status === "active" ? "default" : "secondary"}>{statusText[item.status] ?? item.status}</Badge></TableCell>
                      <TableCell>{item.periodStart} a {item.periodEnd}</TableCell>
                      <TableCell><Button type="button" variant="outline" size="sm" aria-label={`Gestionar ${institutionName.get(item.institutionId) ?? item.institutionId}`} onClick={() => setManaging(item.id)}>Gestionar</Button></TableCell>
                    </TableRow>
                  ))}
                  {!subscriptions.loading && subscriptions.items.length === 0 && <TableRow><TableCell colSpan={5} className="text-muted-foreground">Aún no hay suscripciones.</TableCell></TableRow>}
                </TableBody>
              </Table>
              {subscriptions.loading && <p role="status" className="py-2 text-sm text-muted-foreground">Cargando…</p>}
              {subscriptions.nextCursor && !subscriptions.loading && <Button variant="outline" onClick={subscriptions.more}>Cargar más</Button>}
            </CardContent>
          </Card>
        </>
      )}
    </>
  );
}
