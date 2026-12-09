"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { structureAction, structureFailureMessage, structureRequest, useResource, type ScopeInstitution } from "@/lib/structure-api";

type Kind = "subjects" | "teachers";
type RowError = { row: number; field: string; code: string };
type Batch = { id: string; kind: "subject" | "teacher"; status: "previewed" | "applied" | "expired"; totalRows: number; errorCount: number; createdCount: number; errors: RowError[]; canConfirm: boolean; createdAt?: string; appliedAt?: string | null };

const KIND_LABEL: Record<Kind, string> = { subjects: "Materias", teachers: "Docentes" };
const BATCH_KIND: Record<Batch["kind"], string> = { subject: "Materias", teacher: "Docentes" };
const STATUS: Record<Batch["status"], string> = { previewed: "previsualizado, sin aplicar", applied: "aplicado", expired: "caducado" };
const FIELD: Record<string, string> = { code: "código", name: "nombre", row: "fila" };
const ERROR: Record<string, string> = {
  required: "es obligatorio", invalid: "no es válido (vacío, demasiado largo o con caracteres de control)", duplicate_in_file: "está repetido en el archivo", already_exists: "ya existe en el catálogo",
};
const FILE_ERROR: Record<string, (row: number | null) => string> = {
  too_large: () => "El archivo supera 512 KiB.", empty: () => "El archivo no tiene filas de datos.", bad_encoding: () => "El archivo no está en UTF-8. Guárdalo como «CSV UTF-8».",
  bad_header: () => "El encabezado debe ser exactamente: codigo,nombre (primera fila).", too_many_rows: () => "El archivo tiene más de 1000 filas; divídelo.",
  malformed_quote: (row) => `Comillas mal formadas en la fila ${row ?? "?"}.`, column_count: (row) => `La fila ${row ?? "?"} no tiene exactamente dos columnas.`,
};
const stamp = (value: string) => new Date(value).toLocaleString("es-MX");

export default function ImportPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPlan), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  useEffect(() => { if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id); }, [institutions, institutionId]);
  const history = useResource<{ batches: Batch[] }>(institutionId ? `institutions/${institutionId}/imports/batches` : null);
  const [kind, setKind] = useState<Kind>("subjects");
  const [file, setFile] = useState<File | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [result, setResult] = useState<string | null>(null);
  const [preview, setPreview] = useState<Batch | null>(null);
  const [busy, setBusy] = useState(false);
  const attempt = useRef<{ file: File | null; kind: Kind; key: string } | null>(null);
  const confirmKey = useRef<{ batch: string; key: string } | null>(null);

  async function downloadTemplate() {
    const response = await structureRequest<{ template: { filename: string; csv: string } }>(`imports/templates/${kind}`);
    if (!response.ok) { setMessage(structureFailureMessage(response.status)); return; }
    const url = URL.createObjectURL(new Blob(["﻿" + response.body.template.csv], { type: "text/csv;charset=utf-8" }));
    const link = document.createElement("a");
    link.href = url; link.download = response.body.template.filename; link.click();
    URL.revokeObjectURL(url);
  }

  async function runPreview() {
    if (!file || !institutionId) return;
    setBusy(true); setMessage(null); setResult(null); setPreview(null);
    try {
      const csv = await file.text();
      // The same file and catalog keep one key, so a retry after a network failure never creates a second batch.
      if (!attempt.current || attempt.current.file !== file || attempt.current.kind !== kind) attempt.current = { file, kind, key: crypto.randomUUID() };
      const response = await structureAction<Batch>(`institutions/${institutionId}/imports/${kind}/previews`, { csv }, attempt.current.key);
      if (response.ok) { setPreview(response.body); history.reload(); return; }
      if (response.status >= 400 && response.status < 500) attempt.current = null; // a definitive refusal ends the attempt; a network or server failure keeps the key for the retry
      const body = response.body as { error?: string; row?: number | null } | null;
      if (response.status === 422 && body?.error && FILE_ERROR[body.error]) setMessage(FILE_ERROR[body.error](body.row ?? null));
      else if (response.status === 409) setMessage("Ya hay demasiadas previsualizaciones pendientes (máximo 20) o esta clave de envío ya se usó con otro archivo. Confirma o espera a que caduquen e inténtalo de nuevo.");
      else setMessage(structureFailureMessage(response.status));
    } finally { setBusy(false); }
  }

  async function confirm(batch: Batch) {
    setBusy(true); setMessage(null);
    try {
      if (!confirmKey.current || confirmKey.current.batch !== batch.id) confirmKey.current = { batch: batch.id, key: crypto.randomUUID() };
      const response = await structureAction<Batch>(`institutions/${institutionId}/imports/batches/${batch.id}/confirmation`, {}, confirmKey.current.key);
      if (response.ok) {
        confirmKey.current = null; setPreview(null); setFile(null);
        setResult(`Importación aplicada: ${response.body.createdCount} ${BATCH_KIND[batch.kind].toLowerCase()} creados.`); history.reload();
        return;
      }
      if (response.status >= 400 && response.status < 500) confirmKey.current = null;
      if (response.status === 409) setMessage("La previsualización ya no es válida: el catálogo cambió, caducó o el lote ya se aplicó. No se creó nada. Vuelve a previsualizar el archivo.");
      else if (response.status === 422) setMessage("El lote tiene errores y no se puede confirmar. Corrige el archivo y vuelve a previsualizar.");
      else setMessage(structureFailureMessage(response.status));
      history.reload();
    } finally { setBusy(false); }
  }

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) return <p role="status" className="text-sm text-muted-foreground">No tienes permiso de planificación académica para importar catálogos.</p>;

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Importar catálogo desde CSV</CardTitle></CardHeader>
        <CardContent className="space-y-4">
          <p className="text-xs text-muted-foreground">Formato CSV UTF-8 con las columnas <code>codigo,nombre</code>. Solo se crean registros nuevos: un código que ya existe es un error. Nada se aplica hasta que confirmes, y el lote se aplica completo o no se aplica. Máximo 1000 filas y 512 KiB. Para Excel, guarda la hoja como «CSV UTF-8».</p>
          <div className="grid gap-4 sm:grid-cols-3">
            <div className="space-y-1.5"><Label htmlFor="institution">Institución</Label>
              <select id="institution" value={institutionId} onChange={(event) => setInstitutionId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">{institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></div>
            <div className="space-y-1.5"><Label htmlFor="kind">Catálogo</Label>
              <select id="kind" value={kind} onChange={(event) => { setKind(event.target.value as Kind); setPreview(null); }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
                {(Object.keys(KIND_LABEL) as Kind[]).map((item) => <option key={item} value={item}>{KIND_LABEL[item]}</option>)}</select></div>
            <div className="space-y-1.5"><Label htmlFor="file">Archivo CSV</Label>
              <input id="file" type="file" accept=".csv,text/csv" onChange={(event) => { setFile(event.target.files?.[0] ?? null); setPreview(null); setMessage(null); }} className="block w-full text-sm" /></div>
          </div>
          <div className="flex flex-wrap gap-2">
            <Button type="button" variant="outline" onClick={downloadTemplate}>Descargar plantilla</Button>
            <a href={`/api/v1/imports/templates/${kind}/xlsx`} download className="inline-flex h-9 items-center rounded-md border px-3 text-sm hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2">Plantilla de Excel</a>
            <Button type="button" disabled={!file || busy} onClick={runPreview}>Previsualizar</Button>
          </div>
          {message && <p role="alert" className="rounded-md border border-destructive/40 p-3 text-sm text-destructive">{message}</p>}
          {result && <p role="status" className="rounded-md border p-3 text-sm">{result}</p>}
        </CardContent>
      </Card>
      {preview && (
        <Card>
          <CardHeader><CardTitle>Previsualización</CardTitle></CardHeader>
          <CardContent className="space-y-3">
            <p role="status" className="text-sm">{preview.totalRows} filas leídas · {preview.errorCount === 0 ? "sin errores" : `${preview.errorCount} errores`}. {preview.canConfirm ? "Aún no se ha aplicado nada." : "Con errores no se puede confirmar; corrige el archivo."}</p>
            {preview.errors.length > 0 && (
              <>
                <ul aria-label="Errores del archivo" className="space-y-1 text-sm">
                  {preview.errors.map((error, index) => <li key={index}>Fila {error.row}, campo {FIELD[error.field] ?? error.field}: {ERROR[error.code] ?? error.code}.</li>)}
                </ul>
                {preview.errorCount > preview.errors.length && <p className="text-xs text-muted-foreground">Se muestran los primeros {preview.errors.length} errores de {preview.errorCount}.</p>}
              </>
            )}
            <Button type="button" disabled={!preview.canConfirm || busy} onClick={() => confirm(preview)}>Confirmar importación</Button>
          </CardContent>
        </Card>
      )}
      <Card>
        <CardHeader><CardTitle>Historial de importaciones</CardTitle></CardHeader>
        <CardContent>
          <StructureFailure status={history.failure} />
          {(history.data?.batches ?? []).length === 0 ? <p className="text-sm text-muted-foreground">Sin importaciones.</p> : (
            <ul aria-label="Historial" className="space-y-2 text-sm">
              {history.data!.batches.map((batch) => (
                <li key={batch.id}>
                  {BATCH_KIND[batch.kind]} · {STATUS[batch.status]} · {batch.totalRows} filas · {batch.errorCount} errores{batch.status === "applied" ? ` · ${batch.createdCount} creados` : ""}
                  {batch.createdAt ? ` · ${stamp(batch.createdAt)}` : ""}
                </li>
              ))}
            </ul>
          )}
        </CardContent>
      </Card>
    </>
  );
}
