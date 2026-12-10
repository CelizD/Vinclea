"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureAction, structureFailureMessage, useResource, type ScopeInstitution } from "@/lib/structure-api";

type Share = { id: string; kind: "group" | "teacher"; label: string; showTeacher: boolean; showSpace: boolean; createdAt: string; expiresAt: string; status: "active" | "expired" | "revoked" };
type Group = { id: string; periodId: string; code: string; active: boolean };
type Teacher = { id: string; code: string; name: string; active: boolean };
const STATUS: Record<Share["status"], string> = { active: "vigente", expired: "vencido", revoked: "revocado" };
const stamp = (value: string) => new Date(value).toLocaleDateString("es-MX");

export default function PortalAdminPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPortal && item.campuses.length > 0), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [campusId, setCampusId] = useState("");
  const [periodId, setPeriodId] = useState("");
  useEffect(() => { if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id); }, [institutions, institutionId]);
  const institution = institutions.find((item) => item.id === institutionId);
  useEffect(() => { if (institution && !institution.campuses.some((item) => item.id === campusId)) setCampusId(institution.campuses[0]?.id ?? ""); }, [institution, campusId]);
  const planning = useResource<{ planning: { periods: Array<{ id: string; code: string; name: string }>; teachers: Teacher[] } }>(institution ? `institutions/${institution.id}/academic/planning` : null);
  const periods = planning.data?.planning.periods ?? [];
  useEffect(() => { if (periods.length > 0 && !periods.some((item) => item.id === periodId)) setPeriodId(periods[0].id); }, [periods, periodId]);
  const groups = useResource<{ groups: Group[] }>(institution && campusId ? `institutions/${institution.id}/academic/planning/campuses/${campusId}/groups` : null);
  const base = institution && campusId && periodId ? `institutions/${institution.id}/portal/campuses/${campusId}` : null;
  const shares = useResource<{ shares: Share[] }>(base ? `${base}/periods/${periodId}/shares` : null);
  const [kind, setKind] = useState<"group" | "teacher">("group");
  const [targetId, setTargetId] = useState("");
  const [showTeacher, setShowTeacher] = useState(false);
  const [showSpace, setShowSpace] = useState(true);
  const [days, setDays] = useState(90);
  const [message, setMessage] = useState<string | null>(null);
  const [created, setCreated] = useState<string | null>(null);
  const attempt = useRef<{ signature: string; key: string } | null>(null);

  const targets = kind === "group"
    ? (groups.data?.groups ?? []).filter((item) => item.periodId === periodId && item.active).map((item) => ({ id: item.id, label: item.code }))
    : (planning.data?.planning.teachers ?? []).filter((item) => item.active).map((item) => ({ id: item.id, label: `${item.code} — ${item.name}` }));
  useEffect(() => { if (!targets.some((item) => item.id === targetId)) setTargetId(targets[0]?.id ?? ""); }, [targets, targetId]);

  async function create() {
    if (!base || !targetId) return;
    const body = { kind, targetId, showTeacher, showSpace, days };
    const signature = JSON.stringify([periodId, body]);
    if (attempt.current?.signature !== signature) attempt.current = { signature, key: crypto.randomUUID() };
    setMessage(null); setCreated(null);
    const response = await structureAction<{ id: string; link: { token: string; path: string } | null }>(`${base}/periods/${periodId}/shares`, body, attempt.current.key);
    if (response.ok) {
      attempt.current = null;
      if (response.body.link) setCreated(`${window.location.origin}${response.body.link.path}`);
      else setMessage("Este envío ya se había procesado y el enlace solo se muestra una vez. Revoca el enlace y crea uno nuevo si lo perdiste.");
      shares.reload();
      return;
    }
    if (response.status >= 400 && response.status < 500) attempt.current = null;
    setMessage(response.status === 409 ? "Ya hay 10 enlaces vigentes para este grupo o docente (o 500 en la institución). Revoca alguno e inténtalo de nuevo." : structureFailureMessage(response.status));
  }

  async function revoke(share: Share) {
    if (!base) return;
    setMessage(null);
    const response = await structureAction<unknown>(`${base}/shares/${share.id}/revocation`, {}, crypto.randomUUID());
    if (response.ok) shares.reload(); else setMessage(response.status === 409 ? "Ese enlace ya estaba revocado." : structureFailureMessage(response.status));
  }

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar enlaces del portal, o no tienes un campus concedido.</p>;

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Campus y periodo</CardTitle></CardHeader>
        <CardContent className="grid gap-4 sm:grid-cols-3">
          <div className="space-y-1.5"><Label htmlFor="institution">Institución</Label>
            <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></div>
          <div className="space-y-1.5"><Label htmlFor="campus">Campus</Label>
            <select id="campus" value={campusId} onChange={(event) => setCampusId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{(institution?.campuses ?? []).map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}</select></div>
          <div className="space-y-1.5"><Label htmlFor="period">Periodo</Label>
            <select id="period" value={periodId} onChange={(event) => setPeriodId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{periods.map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}</select></div>
        </CardContent>
      </Card>
      <StructureFailure status={planning.failure ?? groups.failure ?? shares.failure} />
      {message && <p role="alert" className="rounded-md border border-destructive/40 p-3 text-sm text-destructive">{message}</p>}
      <Card>
        <CardHeader><CardTitle>Crear enlace del portal</CardTitle></CardHeader>
        <CardContent className="space-y-3">
          <p className="text-xs text-muted-foreground">Quien tenga el enlace ve, sin iniciar sesión, solo el horario <strong>publicado</strong> de un grupo o de un docente. No se muestran alumnos, correos ni identificadores. El enlace se muestra una sola vez, vence y puede revocarse.</p>
          <form aria-label="Crear enlace" className="grid gap-3 sm:grid-cols-2" onSubmit={(event) => { event.preventDefault(); create(); }}>
            <label className="text-sm">Tipo
              <select value={kind} onChange={(event) => { setKind(event.target.value as "group" | "teacher"); setTargetId(""); }} className="mt-1 h-9 w-full rounded-md border bg-background px-2 text-sm">
                <option value="group">Grupo (alumnos)</option><option value="teacher">Docente</option></select></label>
            <label className="text-sm">{kind === "group" ? "Grupo" : "Docente"}
              <select value={targetId} onChange={(event) => setTargetId(event.target.value)} className="mt-1 h-9 w-full rounded-md border bg-background px-2 text-sm">
                {targets.map((item) => <option key={item.id} value={item.id}>{item.label}</option>)}</select></label>
            <label className="text-sm">Vigencia (días, 1–180)
              <input type="number" min={1} max={180} step={1} value={days} onChange={(event) => setDays(Number(event.target.value))} className="mt-1 h-9 w-full rounded-md border bg-background px-3 text-sm" /></label>
            <div className="flex flex-col justify-end gap-1 text-sm">
              {kind === "group" && <label className="flex items-center gap-2"><input type="checkbox" checked={showTeacher} onChange={(event) => setShowTeacher(event.target.checked)} />Mostrar el nombre del docente</label>}
              <label className="flex items-center gap-2"><input type="checkbox" checked={showSpace} onChange={(event) => setShowSpace(event.target.checked)} />Mostrar el espacio</label>
            </div>
            <div><Button type="submit" disabled={!targetId || !Number.isInteger(days) || days < 1 || days > 180}>Crear enlace</Button></div>
          </form>
          {created && (
            <div role="status" className="rounded-md border p-3 text-sm">
              <p>Enlace creado. Cópialo ahora: no se volverá a mostrar.</p>
              <p className="mt-1 break-all font-mono text-xs" aria-label="Enlace del portal">{created}</p>
              <Button type="button" variant="outline" size="sm" className="mt-2" onClick={() => navigator.clipboard?.writeText(created)}>Copiar enlace</Button>
            </div>
          )}
        </CardContent>
      </Card>
      <Card>
        <CardHeader><CardTitle>Enlaces del periodo</CardTitle></CardHeader>
        <CardContent>
          {(shares.data?.shares ?? []).length === 0 ? <p className="text-sm text-muted-foreground">Sin enlaces.</p> : (
            <ul aria-label="Enlaces" className="space-y-2 text-sm">
              {shares.data!.shares.map((share) => (
                <li key={share.id} className="flex flex-wrap items-center gap-2">
                  <span>{share.kind === "group" ? "Grupo" : "Docente"} {share.label} · {STATUS[share.status]} · vence {stamp(share.expiresAt)}{share.showTeacher ? " · con docente" : ""}{share.showSpace ? " · con espacio" : ""}</span>
                  {share.status === "active" && <Button type="button" variant="outline" size="sm" aria-label={`Revocar enlace de ${share.label}`} onClick={() => revoke(share)}>Revocar</Button>}
                </li>
              ))}
            </ul>
          )}
        </CardContent>
      </Card>
    </>
  );
}
