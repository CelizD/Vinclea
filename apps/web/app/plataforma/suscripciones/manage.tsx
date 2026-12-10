"use client";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { FailureNotice, SuccessNotice } from "@/components/platform/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { platformRequest, useIdempotency } from "@/lib/platform-api";

export type ManagedSubscription = { id: string; institutionId: string; planVersionId: string; status: string; periodStart: string; periodEnd: string; graceUntil: string | null; accepted: boolean };
type Plan = { id: string; key: string; version: number };
type HistoryEvent = { id: string; kind: string; action: string; from: string | null; to: string | null; detail: Record<string, unknown>; at: string };
type HistoryPayment = { id: string; provider: string; eventId: string; kind: string; amountMinor: number; currency: string; coversTo: string | null; at: string };

const ACTIONS: Record<string, string> = {
  start_trial: "Iniciar prueba", accept: "Registrar aceptación operativa", activate: "Activar", mark_past_due: "Marcar con adeudo", start_grace: "Iniciar gracia",
  suspend: "Suspender", reactivate: "Reactivar", cancel: "Cancelar", change_plan: "Cambiar plan",
};
const AVAILABLE: Record<string, string[]> = {
  pending_activation: ["start_trial", "accept", "activate", "cancel", "change_plan"],
  trial: ["accept", "activate", "cancel", "change_plan"],
  active: ["mark_past_due", "suspend", "cancel", "change_plan"],
  past_due: ["start_grace", "suspend", "cancel", "change_plan"],
  grace: ["suspend", "cancel", "change_plan"],
  suspended: ["reactivate", "cancel", "change_plan"],
  cancelled: [],
};
const selectClass = "h-8 w-full rounded-lg border border-input bg-transparent px-2.5 text-sm outline-none focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/50";
const money = (minor: number, currency: string) => `${(minor / 100).toFixed(2)} ${currency}`;

/** Lifecycle actions, payment ledger and history of one subscription. The server validates every transition. */
export function SubscriptionManager({ subscription, plans, institutionName, onChanged }: { subscription: ManagedSubscription; plans: Plan[]; institutionName: string; onChanged: () => void }) {
  const idempotency = useIdempotency();
  const [failure, setFailure] = useState<number | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [action, setAction] = useState<string>("");
  const [history, setHistory] = useState<{ events: HistoryEvent[]; payments: HistoryPayment[] } | null>(null);

  const loadHistory = useCallback(async () => {
    const result = await platformRequest<{ events: HistoryEvent[]; payments: HistoryPayment[] }>(`subscriptions/${subscription.id}/history`);
    if (result.ok) setHistory(result.body); else setFailure(result.status);
  }, [subscription.id]);
  useEffect(() => { void loadHistory(); }, [loadHistory, subscription.status, subscription.periodEnd]);

  async function submitAction(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const body = {
      action, reason: String(data.get("reason") ?? ""),
      graceEnd: action === "start_grace" ? String(data.get("graceEnd") ?? "") : null,
      planVersionId: action === "change_plan" ? String(data.get("planVersionId") ?? "") : null,
    };
    setBusy(true); setDone(null);
    const result = await platformRequest(`subscriptions/${subscription.id}/transitions`, { method: "POST", body, key: idempotency.keyFor(JSON.stringify([subscription.id, body])) });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    idempotency.settled(); setFailure(null); setDone(ACTIONS[action] + ": listo."); setAction(""); onChanged();
  }

  async function submitPayment(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const kind = String(data.get("kind") ?? "paid");
    const amount = Number(data.get("amount"));
    const body = {
      provider: String(data.get("provider") ?? ""), eventId: String(data.get("eventId") ?? ""), kind,
      amountMinor: Math.round(amount * 100), currency: String(data.get("currency") ?? "").toUpperCase(),
      occurredAt: new Date(String(data.get("occurredAt") ?? "")).toISOString(),
      coversTo: kind === "paid" ? String(data.get("coversTo") ?? "") : null,
    };
    setBusy(true); setDone(null);
    const result = await platformRequest<{ duplicate?: boolean }>(`subscriptions/${subscription.id}/payments`, { method: "POST", body });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    setFailure(null); setDone(result.body.duplicate ? "Ese evento ya estaba registrado: no se aplicó dos veces." : "Evento registrado."); form.reset(); onChanged(); void loadHistory();
  }

  const choices = AVAILABLE[subscription.status] ?? [];
  return (
    <Card aria-label={`Gestión de ${institutionName}`}>
      <CardHeader><CardTitle>Gestionar: {institutionName}</CardTitle></CardHeader>
      <CardContent className="space-y-5">
        <p className="text-sm text-muted-foreground">
          Estado «{subscription.status}», periodo {subscription.periodStart} a {subscription.periodEnd}
          {subscription.graceUntil ? `, gracia hasta ${subscription.graceUntil}` : ""}; aceptación operativa: {subscription.accepted ? "registrada" : "pendiente"}.
          Suspender o cancelar impide cambios de datos de la institución, pero no borra nada.
        </p>
        <div className="flex flex-wrap gap-2" role="group" aria-label="Acciones">
          {choices.map((name) => <Button key={name} type="button" variant={action === name ? "default" : "outline"} size="sm" onClick={() => { setAction(name); setDone(null); setFailure(null); }}>{ACTIONS[name]}</Button>)}
          {choices.length === 0 && <span className="text-sm text-muted-foreground">Una suscripción cancelada no admite más acciones.</span>}
        </div>
        {action && (
          <form onSubmit={submitAction} className="grid gap-3 sm:grid-cols-2" aria-label={ACTIONS[action]}>
            <div className="space-y-1.5 sm:col-span-2"><Label htmlFor="reason">Motivo (queda en el historial)</Label><Input id="reason" name="reason" required maxLength={300} /></div>
            {action === "start_grace" && <div className="space-y-1.5"><Label htmlFor="graceEnd">Fin de la gracia (máx. 60 días)</Label><Input id="graceEnd" name="graceEnd" type="date" required /></div>}
            {action === "change_plan" && <div className="space-y-1.5"><Label htmlFor="newPlan">Nueva versión de plan (sin prorrateo)</Label>
              <select id="newPlan" name="planVersionId" required className={selectClass} defaultValue="">
                <option value="" disabled>Selecciona…</option>
                {plans.filter((plan) => plan.id !== subscription.planVersionId).map((plan) => <option key={plan.id} value={plan.id}>{plan.key} v{plan.version}</option>)}
              </select></div>}
            <div className="sm:col-span-2"><Button type="submit" disabled={busy}>{busy ? "Aplicando…" : "Confirmar: " + ACTIONS[action]}</Button></div>
          </form>
        )}
        {subscription.status !== "cancelled" && (
          <form onSubmit={submitPayment} className="grid gap-3 sm:grid-cols-3" aria-label="Registrar evento de pago">
            <p className="text-sm text-muted-foreground sm:col-span-3">Registro de eventos de pago sin proveedor definido: la misma pareja proveedor + identificador solo se aplica una vez. No captures datos de tarjeta.</p>
            <div className="space-y-1.5"><Label htmlFor="provider">Proveedor</Label><Input id="provider" name="provider" required defaultValue="manual" pattern="[a-z0-9][a-z0-9_-]{0,39}" /></div>
            <div className="space-y-1.5"><Label htmlFor="eventId">Identificador del evento</Label><Input id="eventId" name="eventId" required maxLength={128} /></div>
            <div className="space-y-1.5"><Label htmlFor="kind">Tipo</Label>
              <select id="kind" name="kind" className={selectClass} defaultValue="paid"><option value="paid">Pago recibido</option><option value="failed">Pago fallido</option><option value="refunded">Reembolso</option></select></div>
            <div className="space-y-1.5"><Label htmlFor="amount">Importe</Label><Input id="amount" name="amount" type="number" min="0" step="0.01" required /></div>
            <div className="space-y-1.5"><Label htmlFor="currency">Moneda (ISO)</Label><Input id="currency" name="currency" required defaultValue="MXN" pattern="[A-Za-z]{3}" maxLength={3} /></div>
            <div className="space-y-1.5"><Label htmlFor="occurredAt">Fecha y hora del evento</Label><Input id="occurredAt" name="occurredAt" type="datetime-local" required /></div>
            <div className="space-y-1.5"><Label htmlFor="coversTo">Cubre hasta (solo pagos)</Label><Input id="coversTo" name="coversTo" type="date" /></div>
            <div className="sm:col-span-3"><Button type="submit" variant="outline" disabled={busy}>Registrar evento</Button></div>
          </form>
        )}
        <FailureNotice status={failure} />
        {done && <SuccessNotice>{done}</SuccessNotice>}
        {history && (
          <div className="grid gap-4 md:grid-cols-2">
            <div><h3 className="mb-1 text-sm font-medium">Historial</h3>
              <ul aria-label="Historial" className="space-y-1 text-sm">
                {history.events.map((item) => <li key={item.id}>{item.at.slice(0, 16).replace("T", " ")} · {item.action}{item.from || item.to ? ` (${item.from ?? "—"} → ${item.to ?? "—"})` : ""}{typeof item.detail.reason === "string" ? ` — ${item.detail.reason}` : ""}</li>)}
                {history.events.length === 0 && <li className="text-muted-foreground">Sin movimientos.</li>}
              </ul></div>
            <div><h3 className="mb-1 text-sm font-medium">Pagos</h3>
              <ul aria-label="Pagos" className="space-y-1 text-sm">
                {history.payments.map((item) => <li key={item.id}>{item.at.slice(0, 10)} · {item.kind} · {money(item.amountMinor, item.currency)} · {item.provider}/{item.eventId}{item.coversTo ? ` · cubre hasta ${item.coversTo}` : ""}</li>)}
                {history.payments.length === 0 && <li className="text-muted-foreground">Sin pagos registrados.</li>}
              </ul></div>
          </div>
        )}
      </CardContent>
    </Card>
  );
}

/** Evaluates lapses as of today: active past its period → past due; grace past its end → suspended. */
export function LapseCard({ onDone }: { onDone: () => void }) {
  const idempotency = useIdempotency();
  const [failure, setFailure] = useState<number | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  async function run() {
    const asOf = new Date().toISOString().slice(0, 10);
    setBusy(true); setDone(null);
    const result = await platformRequest<{ result: { pastDue: number; suspended: number } }>("subscriptions/lapse", { method: "POST", body: { asOf }, key: idempotency.keyFor(asOf) });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    idempotency.settled(); setFailure(null); setDone(`Evaluación al ${asOf}: ${result.body.result.pastDue} con adeudo, ${result.body.result.suspended} suspendidas.`); onDone();
  }
  return (
    <Card>
      <CardHeader><CardTitle>Evaluar vencimientos</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        <p className="text-sm text-muted-foreground">No hay tarea automática: esta acción marca con adeudo las suscripciones activas cuyo periodo terminó y suspende las que agotaron su gracia. Queda en el historial.</p>
        <Button type="button" variant="outline" disabled={busy} onClick={run}>{busy ? "Evaluando…" : "Evaluar vencimientos de hoy"}</Button>
        <FailureNotice status={failure} />
        {done && <SuccessNotice>{done}</SuccessNotice>}
      </CardContent>
    </Card>
  );
}
