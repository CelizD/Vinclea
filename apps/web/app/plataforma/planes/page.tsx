"use client";
import { useState, type FormEvent } from "react";
import { FailureNotice, SuccessNotice } from "@/components/platform/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { platformRequest, useIdempotency, usePagedList } from "@/lib/platform-api";

type Plan = { id: string; key: string; name: string; version: number; entitlements: Array<{ key: string; limit: number | null }> };
type Draft = { key: string; limit: string };

function Publisher({ onDone }: { onDone: () => void }) {
  const idempotency = useIdempotency();
  const [rows, setRows] = useState<Draft[]>([{ key: "", limit: "" }]);
  const [failure, setFailure] = useState<number | null>(null);
  const [published, setPublished] = useState<string | null>(null);
  const [invalid, setInvalid] = useState(false);
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const entitlements = rows.filter((row) => row.key.trim() !== "").map((row) => ({
      key: row.key.trim(), limit: row.limit.trim() === "" ? null : Number(row.limit),
    }));
    // Blank limit means "no numerical cap"; anything else must be a non-negative integer.
    if (entitlements.some((entry) => entry.limit !== null && (!Number.isInteger(entry.limit) || entry.limit < 0))) { setInvalid(true); return; }
    setInvalid(false);
    const body = { key: String(data.get("key") ?? "").trim(), name: String(data.get("name") ?? "").trim(), entitlements };
    setBusy(true); setPublished(null);
    const result = await platformRequest<Plan>("plans", { method: "POST", body, key: idempotency.keyFor(JSON.stringify(body)) });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    idempotency.settled(); setFailure(null); setPublished(result.body.key + " v" + result.body.version); onDone();
  }

  const update = (index: number, patch: Partial<Draft>) => setRows((current) => current.map((row, position) => (position === index ? { ...row, ...patch } : row)));

  return (
    <Card>
      <CardHeader><CardTitle>Publicar versión de plan</CardTitle></CardHeader>
      <CardContent className="space-y-4">
        <p className="text-sm text-muted-foreground">Cada publicación crea una versión nueva e inmutable de la clave de plan; las anteriores no cambian. No se definen precios.</p>
        <form onSubmit={submit} className="space-y-4" aria-label="Publicar versión de plan">
          <div className="grid gap-4 sm:grid-cols-2">
            <div className="space-y-1.5"><Label htmlFor="plan-key">Clave del plan</Label><Input id="plan-key" name="key" required maxLength={100} /></div>
            <div className="space-y-1.5"><Label htmlFor="plan-name">Nombre</Label><Input id="plan-name" name="name" required maxLength={200} /></div>
          </div>
          <fieldset className="space-y-2">
            <legend className="text-sm font-medium">Derechos de uso</legend>
            {rows.map((row, index) => (
              <div key={index} className="flex flex-wrap items-end gap-2">
                <div className="space-y-1.5"><Label htmlFor={"right-key-" + index}>Derecho {index + 1}</Label><Input id={"right-key-" + index} value={row.key} maxLength={100} onChange={(event) => update(index, { key: event.target.value })} /></div>
                <div className="space-y-1.5"><Label htmlFor={"right-limit-" + index}>Límite (vacío = sin tope)</Label><Input id={"right-limit-" + index} inputMode="numeric" value={row.limit} onChange={(event) => update(index, { limit: event.target.value })} /></div>
                {rows.length > 1 && <Button type="button" variant="ghost" size="sm" onClick={() => setRows((current) => current.filter((_, position) => position !== index))}>Quitar</Button>}
              </div>
            ))}
            {rows.length < 100 && <Button type="button" variant="outline" size="sm" onClick={() => setRows((current) => [...current, { key: "", limit: "" }])}>Agregar derecho</Button>}
          </fieldset>
          {invalid && <p role="alert" className="text-sm text-destructive">Cada límite debe ser un entero mayor o igual a 0, o quedar vacío.</p>}
          <Button type="submit" disabled={busy}>{busy ? "Publicando…" : "Publicar versión"}</Button>
        </form>
        <FailureNotice status={failure} />
        {published && <SuccessNotice>Versión publicada: <strong>{published}</strong>.</SuccessNotice>}
      </CardContent>
    </Card>
  );
}

export default function PlansPage() {
  const list = usePagedList<Plan>("plans");
  return (
    <>
      <h2 className="text-xl font-semibold">Planes</h2>
      <FailureNotice status={list.failure} />
      {list.failure === null && (
        <>
          <Publisher onDone={list.reload} />
          <Card>
            <CardContent className="pt-4">
              <Table>
                <TableHeader><TableRow><TableHead>Plan</TableHead><TableHead>Versión</TableHead><TableHead>Nombre</TableHead><TableHead>Derechos</TableHead></TableRow></TableHeader>
                <TableBody>
                  {list.items.map((plan) => (
                    <TableRow key={plan.id}>
                      <TableCell><code>{plan.key}</code></TableCell>
                      <TableCell>{plan.version}</TableCell>
                      <TableCell>{plan.name}</TableCell>
                      <TableCell className="whitespace-normal">{plan.entitlements.length === 0 ? "Sin derechos" : plan.entitlements.map((entry) => entry.key + ": " + (entry.limit === null ? "sin tope" : entry.limit)).join(", ")}</TableCell>
                    </TableRow>
                  ))}
                  {!list.loading && list.items.length === 0 && <TableRow><TableCell colSpan={4} className="text-muted-foreground">Aún no hay planes.</TableCell></TableRow>}
                </TableBody>
              </Table>
              {list.loading && <p role="status" className="py-2 text-sm text-muted-foreground">Cargando…</p>}
              {list.nextCursor && !list.loading && <Button variant="outline" onClick={list.more}>Cargar más</Button>}
            </CardContent>
          </Card>
        </>
      )}
    </>
  );
}
