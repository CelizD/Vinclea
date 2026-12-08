"use client";
import { useCallback, useEffect, useRef, useState } from "react";

export type ApiResult<T> = { ok: true; status: number; body: T } | { ok: false; status: 0 | number };

/**
 * Same-origin calls to the platform API. Authorization, MFA, origin checks and tenant scope are
 * enforced by the server; the browser only sends the session cookie and an idempotency key.
 */
export async function platformRequest<T>(
  path: string,
  options: { method?: "GET" | "POST" | "PATCH"; body?: unknown; key?: string } = {},
): Promise<ApiResult<T>> {
  try {
    const hasBody = options.body !== undefined;
    const response = await fetch("/api/v1/platform/" + path, {
      method: options.method ?? "GET",
      credentials: "same-origin",
      cache: "no-store",
      headers: {
        ...(hasBody ? { "content-type": "application/json" } : {}),
        ...(options.key ? { "idempotency-key": options.key } : {}),
      },
      body: hasBody ? JSON.stringify(options.body) : undefined,
    });
    if (!response.ok) return { ok: false, status: response.status };
    return { ok: true, status: response.status, body: (await response.json()) as T };
  } catch {
    return { ok: false, status: 0 };
  }
}

export function failureMessage(status: number): string {
  switch (status) {
    case 401: return "Tu sesión no está activa.";
    case 403: return "No tienes permiso de plataforma para esta acción. Estos permisos son distintos de los de tu institución y se otorgan de forma explícita.";
    case 404: return "No se encontró el recurso solicitado.";
    case 409: return "La solicitud choca con el estado actual: por ejemplo, la institución ya tiene una suscripción vigente, o la clave se usó con otros datos.";
    case 422: return "Los datos no son válidos. Revísalos e inténtalo de nuevo.";
    default: return "El servicio no está disponible. Inténtalo de nuevo en unos momentos.";
  }
}

/**
 * One idempotency key per distinct request: a retry after a network or server failure reuses the key
 * (so it cannot apply twice), while edited data gets a fresh one (so it is not rejected as a conflict).
 */
export function useIdempotency() {
  const last = useRef<{ fingerprint: string; key: string } | null>(null);
  const keyFor = useCallback((fingerprint: string) => {
    if (last.current?.fingerprint !== fingerprint) last.current = { fingerprint, key: crypto.randomUUID() };
    return last.current.key;
  }, []);
  const settled = useCallback(() => { last.current = null; }, []);
  return { keyFor, settled };
}

export type Page<T> = { items: T[]; nextCursor: string | null };

/** Keyset-paginated list: loads the first page, then appends further pages on demand. */
export function usePagedList<T>(path: string, limit = 25) {
  const [items, setItems] = useState<T[]>([]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [failure, setFailure] = useState<number | null>(null);

  const load = useCallback(async (cursor: string | null) => {
    setLoading(true);
    const query = "limit=" + limit + (cursor ? "&cursor=" + encodeURIComponent(cursor) : "");
    const result = await platformRequest<Page<T>>(path + "?" + query);
    setLoading(false);
    if (!result.ok) { setFailure(result.status); return; }
    setFailure(null);
    setItems((current) => (cursor ? [...current, ...result.body.items] : result.body.items));
    setNextCursor(result.body.nextCursor);
  }, [path, limit]);

  useEffect(() => { void load(null); }, [load]);
  return { items, nextCursor, loading, failure, reload: () => load(null), more: () => load(nextCursor) };
}
