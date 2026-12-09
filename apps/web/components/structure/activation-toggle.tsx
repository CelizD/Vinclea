"use client";
import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { structureRequest, structureFailureMessage } from "@/lib/structure-api";

/**
 * Deactivates or reactivates one structure element. The server decides (permission, campus
 * grant, active children / inactive parent); a retry after a failure reuses the idempotency key
 * and a new click after a success uses a new one.
 */
export function ActivationToggle({ path, active, name, onDone }: { path: string; active: boolean; name: string; onDone: () => void }) {
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<number | null>(null);
  const attempt = useRef<{ target: boolean; key: string } | null>(null);
  const target = !active;
  async function toggle() {
    setBusy(true); setFailure(null);
    if (attempt.current?.target !== target) attempt.current = { target, key: crypto.randomUUID() };
    const result = await structureRequest<unknown>(path, { body: { active: target }, key: attempt.current.key });
    setBusy(false);
    if (result.ok) { attempt.current = null; onDone(); } else setFailure(result.status);
  }
  return (
    <span className="ml-2 inline-flex flex-wrap items-center gap-2">
      <Button type="button" variant="outline" size="sm" disabled={busy} onClick={toggle} aria-label={`${active ? "Desactivar" : "Reactivar"} ${name}`}>
        {active ? "Desactivar" : "Reactivar"}
      </Button>
      {failure !== null && (
        <span role="alert" className="text-xs text-destructive">
          {failure === 409 ? "No se puede: hay elementos activos debajo o el elemento superior está inactivo." : structureFailureMessage(failure)}
        </span>
      )}
    </span>
  );
}
