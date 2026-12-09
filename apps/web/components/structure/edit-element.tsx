"use client";
import { useRef, useState, type FormEvent } from "react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { structureFailureMessage, structureRequest } from "@/lib/structure-api";

type Initial = { code?: string; name: string; accessible?: boolean; startDate?: string; endDate?: string; size?: number };

/**
 * Inline editor for the name and code of one structure element (floors: label and accessibility).
 * The server authorizes and validates; a retry with the same values reuses the idempotency key.
 */
export function EditElement({ path, label, initial, floor = false, period = false, group = false, onDone }: { path: string; label: string; initial: Initial; floor?: boolean; period?: boolean; group?: boolean; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [code, setCode] = useState(initial.code ?? "");
  const [name, setName] = useState(initial.name);
  const [accessible, setAccessible] = useState(initial.accessible ?? false);
  const [startDate, setStartDate] = useState(initial.startDate ?? "");
  const [endDate, setEndDate] = useState(initial.endDate ?? "");
  const [size, setSize] = useState(String(initial.size ?? ""));
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<number | null>(null);
  const last = useRef<{ fingerprint: string; key: string } | null>(null);

  function start() { setCode(initial.code ?? ""); setName(initial.name); setAccessible(initial.accessible ?? false); setSize(String(initial.size ?? "")); setStartDate(initial.startDate ?? ""); setEndDate(initial.endDate ?? ""); setFailure(null); setOpen(true); }

  async function submit(event: FormEvent) {
    event.preventDefault();
    const sizeValue = /^[0-9]+$/.test(size) ? Number(size) : null;
    const body = group ? { code: code.trim(), size: sizeValue } : floor ? { label: name.trim(), accessible } : period ? { code: code.trim(), name: name.trim(), startDate, endDate } : { code: code.trim(), name: name.trim() };
    if ((!floor && code.trim() === "") || (!group && name.trim() === "") || (group && (sizeValue === null || sizeValue < 1 || sizeValue > 1000)) || (period && (startDate === "" || endDate === ""))) { setFailure(422); return; }
    const fingerprint = JSON.stringify(body);
    if (last.current?.fingerprint !== fingerprint) last.current = { fingerprint, key: crypto.randomUUID() };
    setBusy(true); setFailure(null);
    const result = await structureRequest<unknown>(path, { body, key: last.current.key, method: "PATCH" });
    setBusy(false);
    if (result.ok) { last.current = null; setOpen(false); onDone(); } else setFailure(result.status);
  }

  if (!open) return <Button type="button" variant="outline" size="sm" className="ml-2" onClick={start} aria-label={`Editar ${label}`}>Editar</Button>;
  return (
    <form aria-label={`Editar ${label}`} onSubmit={submit} className="mt-2 grid max-w-xl gap-3 rounded-md border p-3 sm:grid-cols-2">
      {!floor && (
        <div className="space-y-1.5">
          <Label htmlFor={`code-${path}`}>Código</Label>
          <Input id={`code-${path}`} value={code} maxLength={40} onChange={(event) => setCode(event.target.value)} />
        </div>
      )}
      {group ? (
        <div className="space-y-1.5">
          <Label htmlFor={`size-${path}`}>Tamaño</Label>
          <Input id={`size-${path}`} inputMode="numeric" value={size} maxLength={4} onChange={(event) => setSize(event.target.value)} />
        </div>
      ) : (
      <div className="space-y-1.5">
        <Label htmlFor={`name-${path}`}>{floor ? "Etiqueta" : "Nombre"}</Label>
        <Input id={`name-${path}`} value={name} maxLength={floor ? 100 : 200} onChange={(event) => setName(event.target.value)} />
      </div>
      )}
      {period && (
        <>
          <div className="space-y-1.5">
            <Label htmlFor={`start-${path}`}>Inicio</Label>
            <Input id={`start-${path}`} type="date" value={startDate} onChange={(event) => setStartDate(event.target.value)} />
          </div>
          <div className="space-y-1.5">
            <Label htmlFor={`end-${path}`}>Fin</Label>
            <Input id={`end-${path}`} type="date" value={endDate} onChange={(event) => setEndDate(event.target.value)} />
          </div>
        </>
      )}
      {floor && (
        <label className="flex items-center gap-2 text-sm sm:col-span-2">
          <input type="checkbox" checked={accessible} onChange={(event) => setAccessible(event.target.checked)} /> Accesible
        </label>
      )}
      <div className="flex items-center gap-2 sm:col-span-2">
        <Button type="submit" size="sm" disabled={busy}>Guardar cambios</Button>
        <Button type="button" variant="ghost" size="sm" onClick={() => setOpen(false)}>Cancelar</Button>
        {failure !== null && <span role="alert" className="text-xs text-destructive">{failure === 422 ? "Los datos no son válidos." : structureFailureMessage(failure)}</span>}
      </div>
    </form>
  );
}
