"use client";
import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { structureFailureMessage, structureRequest } from "@/lib/structure-api";

/** Sets how many back-to-back blocks one session of a curriculum entry needs (1 to 3). The server validates. */
export function BlocksControl({ path, blocks, name, onDone }: { path: string; blocks: number; name: string; onDone: () => void }) {
  const [value, setValue] = useState(String(blocks));
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<number | null>(null);
  const attempt = useRef<{ value: string; key: string } | null>(null);
  async function save() {
    setBusy(true); setFailure(null);
    if (attempt.current?.value !== value) attempt.current = { value, key: crypto.randomUUID() };
    const result = await structureRequest<unknown>(path, { body: { blocks: Number(value) }, key: attempt.current.key });
    setBusy(false);
    if (result.ok) { attempt.current = null; onDone(); } else setFailure(result.status);
  }
  return (
    <span className="ml-2 inline-flex flex-wrap items-center gap-2">
      <select aria-label={`Bloques consecutivos de ${name}`} value={value} onChange={(event) => setValue(event.target.value)} className="h-8 rounded-md border bg-background px-2 text-xs">
        {[1, 2, 3].map((count) => <option key={count} value={count}>{count} {count === 1 ? "bloque" : "bloques seguidos"}</option>)}
      </select>
      <Button type="button" variant="outline" size="sm" disabled={busy || value === String(blocks)} onClick={save} aria-label={`Guardar bloques de ${name}`}>Guardar bloques</Button>
      {failure !== null && <span role="alert" className="text-xs text-destructive">{structureFailureMessage(failure)}</span>}
    </span>
  );
}
