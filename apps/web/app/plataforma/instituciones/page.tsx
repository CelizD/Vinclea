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

type Institution = { id: string; slug: string; name: string; timezone: string; status: "INVITED" | "ACTIVE" | "SUSPENDED" };
const statusLabel = { INVITED: "Invitada", ACTIVE: "Activa", SUSPENDED: "Suspendida" } as const;

function Onboarding({ onDone }: { onDone: () => void }) {
  const idempotency = useIdempotency();
  const [failure, setFailure] = useState<number | null>(null);
  const [invitation, setInvitation] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const body = {
      slug: String(data.get("slug") ?? "").trim(),
      name: String(data.get("name") ?? "").trim(),
      timezone: String(data.get("timezone") ?? "").trim(),
      administratorEmail: String(data.get("administratorEmail") ?? "").trim(),
    };
    setBusy(true); setInvitation(null);
    const result = await platformRequest<{ invitationId: string }>("tenants", { method: "POST", body, key: idempotency.keyFor(JSON.stringify(body)) });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    idempotency.settled(); setFailure(null); setInvitation(result.body.invitationId); form.reset(); onDone();
  }

  return (
    <Card>
      <CardHeader><CardTitle>Alta de institución</CardTitle></CardHeader>
      <CardContent className="space-y-4">
        <form onSubmit={submit} className="grid gap-4 sm:grid-cols-2" aria-label="Alta de institución">
          <div className="space-y-1.5"><Label htmlFor="slug">Identificador (slug)</Label><Input id="slug" name="slug" required maxLength={80} placeholder="colegio-demo" /></div>
          <div className="space-y-1.5"><Label htmlFor="name">Nombre</Label><Input id="name" name="name" required maxLength={200} /></div>
          <div className="space-y-1.5"><Label htmlFor="timezone">Zona horaria (IANA)</Label><Input id="timezone" name="timezone" required maxLength={100} placeholder="America/Tijuana" /></div>
          <div className="space-y-1.5"><Label htmlFor="administratorEmail">Correo del administrador invitado</Label><Input id="administratorEmail" name="administratorEmail" type="email" required maxLength={254} /></div>
          <div className="sm:col-span-2"><Button type="submit" disabled={busy}>{busy ? "Creando…" : "Crear institución"}</Button></div>
        </form>
        <FailureNotice status={failure} />
        {invitation && (
          <SuccessNotice>
            Institución creada en estado «Invitada». Identificador de la invitación: <code>{invitation}</code>. No se envía correo
            automáticamente: entrégalo por un canal autorizado. El identificador por sí solo no concede acceso.
          </SuccessNotice>
        )}
      </CardContent>
    </Card>
  );
}

function Row({ institution, onChanged }: { institution: Institution; onChanged: () => void }) {
  const rename = useIdempotency();
  const status = useIdempotency();
  const [editing, setEditing] = useState(false);
  const [name, setName] = useState(institution.name);
  const [confirming, setConfirming] = useState(false);
  const [failure, setFailure] = useState<number | null>(null);
  const [busy, setBusy] = useState(false);
  const target = institution.status === "ACTIVE" ? "SUSPENDED" : "ACTIVE";

  async function saveName(event: FormEvent) {
    event.preventDefault();
    const body = { name: name.trim() };
    setBusy(true);
    const result = await platformRequest("tenants/" + institution.id, { method: "PATCH", body, key: rename.keyFor(JSON.stringify(body)) });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    rename.settled(); setFailure(null); setEditing(false); onChanged();
  }

  async function changeStatus() {
    const body = { status: target };
    setBusy(true);
    const result = await platformRequest("tenants/" + institution.id + "/status", { method: "PATCH", body, key: status.keyFor(JSON.stringify(body)) });
    setBusy(false); setConfirming(false);
    if (!result.ok) { setFailure(result.status); return; }
    status.settled(); setFailure(null); onChanged();
  }

  return (
    <TableRow>
      <TableCell>
        {editing ? (
          <form onSubmit={saveName} className="flex gap-2" aria-label={"Renombrar " + institution.name}>
            <Label htmlFor={"name-" + institution.id} className="sr-only">Nuevo nombre</Label>
            <Input id={"name-" + institution.id} value={name} onChange={(event) => setName(event.target.value)} required maxLength={200} />
            <Button type="submit" size="sm" disabled={busy}>Guardar</Button>
            <Button type="button" size="sm" variant="ghost" onClick={() => { setEditing(false); setName(institution.name); }}>Cancelar</Button>
          </form>
        ) : institution.name}
        {failure !== null && <div className="mt-2"><FailureNotice status={failure} /></div>}
      </TableCell>
      <TableCell><code>{institution.slug}</code></TableCell>
      <TableCell>{institution.timezone}</TableCell>
      <TableCell><Badge variant={institution.status === "ACTIVE" ? "default" : "secondary"}>{statusLabel[institution.status]}</Badge></TableCell>
      <TableCell className="space-x-2 whitespace-normal">
        {!editing && <Button size="sm" variant="outline" onClick={() => setEditing(true)} aria-label={"Renombrar " + institution.name}>Renombrar</Button>}
        {institution.status !== "INVITED" && (confirming ? (
          <>
            <Button size="sm" variant="destructive" disabled={busy} onClick={changeStatus}>
              {target === "SUSPENDED" ? "Confirmar suspensión" : "Confirmar reactivación"}
            </Button>
            <Button size="sm" variant="ghost" onClick={() => setConfirming(false)}>Cancelar</Button>
          </>
        ) : (
          <Button size="sm" variant="outline" onClick={() => setConfirming(true)} aria-label={(target === "SUSPENDED" ? "Suspender " : "Reactivar ") + institution.name}>
            {target === "SUSPENDED" ? "Suspender" : "Reactivar"}
          </Button>
        ))}
        {confirming && target === "SUSPENDED" && <p className="text-xs text-muted-foreground">Se bloquea el acceso; los datos no se borran.</p>}
      </TableCell>
    </TableRow>
  );
}

export default function InstitutionsPage() {
  const list = usePagedList<Institution>("tenants");
  return (
    <>
      <h2 className="text-xl font-semibold">Instituciones</h2>
      <FailureNotice status={list.failure} />
      {list.failure === null && (
        <>
          <Onboarding onDone={list.reload} />
          <Card>
            <CardContent className="pt-4">
              <Table>
                <TableHeader>
                  <TableRow><TableHead>Nombre</TableHead><TableHead>Slug</TableHead><TableHead>Zona horaria</TableHead><TableHead>Estado</TableHead><TableHead>Acciones</TableHead></TableRow>
                </TableHeader>
                <TableBody>
                  {list.items.map((institution) => <Row key={institution.id + institution.name + institution.status} institution={institution} onChanged={list.reload} />)}
                  {!list.loading && list.items.length === 0 && <TableRow><TableCell colSpan={5} className="text-muted-foreground">Aún no hay instituciones.</TableCell></TableRow>}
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
