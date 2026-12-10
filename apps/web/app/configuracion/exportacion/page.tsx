"use client";
import { useEffect, useMemo, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureAction, useResource, type ScopeInstitution } from "@/lib/structure-api";

export default function ExportPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canExport), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState<{ kind: "ok" | "error"; text: string } | null>(null);
  useEffect(() => { if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id); }, [institutions, institutionId]);

  async function download() {
    setBusy(true); setStatus(null);
    const result = await structureAction<Record<string, unknown>>(`institutions/${institutionId}/export`, {}, crypto.randomUUID());
    setBusy(false);
    if (!result.ok) { setStatus({ kind: "error", text: result.status === 403 ? "Tu cuenta no tiene permiso para exportar los datos de esta institución." : "No se pudo generar la exportación. Intenta de nuevo." }); return; }
    const url = URL.createObjectURL(new Blob([JSON.stringify(result.body, null, 2)], { type: "application/json" }));
    const link = document.createElement("a");
    link.href = url; link.download = "vinclea-institution-export.json";
    document.body.append(link); link.click(); link.remove();
    URL.revokeObjectURL(url);
    setStatus({ kind: "ok", text: "Exportación descargada. Queda registrada en la auditoría." });
  }

  return (
    <div className="space-y-4">
      <h2 className="text-xl font-semibold">Exportación de datos</h2>
      <StructureFailure status={scope.failure} />
      {scope.data && institutions.length === 0 && <p className="text-sm text-muted-foreground">Tu cuenta no tiene permiso para exportar los datos de una institución.</p>}
      {institutions.length > 1 && (
        <div className="max-w-sm space-y-1.5"><Label htmlFor="institution">Institución</Label>
          <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
            {institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></div>
      )}
      {institutions.length > 0 && (
        <Card>
          <CardHeader><CardTitle>Descargar los datos de la institución</CardTitle></CardHeader>
          <CardContent className="space-y-3 text-sm">
            <p>Genera un único archivo JSON con la estructura de campus y espacios, el catálogo y la planificación académica, y los horarios con sus versiones. Está disponible aunque la suscripción esté suspendida o cancelada.</p>
            <p>No incluye cuentas ni correos de usuarios, enlaces del portal, datos de suscripción o pagos, ni la bitácora de auditoría. Contiene nombres de docentes: trátalo como información personal y no lo compartas por canales inseguros.</p>
            <Button type="button" onClick={() => void download()} disabled={busy || !institutionId}>{busy ? "Generando…" : "Descargar exportación"}</Button>
            {status && <p role={status.kind === "error" ? "alert" : "status"}>{status.text}</p>}
          </CardContent>
        </Card>
      )}
    </div>
  );
}
