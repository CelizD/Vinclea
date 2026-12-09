"use client";
import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { structureFailureMessage, structureRequest } from "@/lib/structure-api";

export type PeriodState = "DRAFT" | "ACTIVE" | "ARCHIVED";
export const periodStateLabel: Record<PeriodState, string> = { DRAFT: "Borrador", ACTIVE: "Activo", ARCHIVED: "Archivado" };

/**
 * Moves a period forward: draft -> active -> archived (or draft -> archived). Going back is not offered and the
 * server refuses it anyway (BR-02); an archived period has no actions.
 */
export function PeriodStatus({ path, status, name, onDone }: { path: string; status: PeriodState; name: string; onDone: () => void }) {
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<number | null>(null);
  const attempt = useRef<{ target: PeriodState; key: string } | null>(null);
  async function move(target: PeriodState) {
    setBusy(true); setFailure(null);
    if (attempt.current?.target !== target) attempt.current = { target, key: crypto.randomUUID() };
    const result = await structureRequest<unknown>(path, { body: { status: target }, key: attempt.current.key });
    setBusy(false);
    if (result.ok) { attempt.current = null; onDone(); } else setFailure(result.status);
  }
  if (status === "ARCHIVED") return null;
  return (
    <span className="ml-2 inline-flex flex-wrap items-center gap-2">
      {status === "DRAFT" && <Button type="button" variant="outline" size="sm" disabled={busy} onClick={() => move("ACTIVE")} aria-label={`Activar periodo ${name}`}>Activar</Button>}
      <Button type="button" variant="outline" size="sm" disabled={busy} onClick={() => move("ARCHIVED")} aria-label={`Archivar periodo ${name}`}>Archivar</Button>
      {failure !== null && <span role="alert" className="text-xs text-destructive">{structureFailureMessage(failure)}</span>}
    </span>
  );
}
