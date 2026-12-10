"use client";
import { useCallback, useEffect, useState } from "react";
import type { ApiResult } from "@/lib/platform-api";

/**
 * Same-origin calls to the institutional structure API. The server decides scope (session,
 * membership, permission, campus grant, MFA); the browser only sends the cookie and an idempotency key.
 */
export async function structureRequest<T>(path: string, options: { body?: unknown; key?: string; method?: "POST" | "PATCH" | "PUT" } = {}): Promise<ApiResult<T>> {
  try {
    const hasBody = options.body !== undefined;
    const response = await fetch("/api/v1/" + path, {
      method: hasBody ? (options.method ?? "POST") : "GET",
      credentials: "same-origin",
      cache: "no-store",
      headers: { ...(hasBody ? { "content-type": "application/json" } : {}), ...(options.key ? { "idempotency-key": options.key } : {}) },
      body: hasBody ? JSON.stringify(options.body) : undefined,
    });
    if (!response.ok) return { ok: false, status: response.status };
    return { ok: true, status: response.status, body: (await response.json()) as T };
  } catch {
    return { ok: false, status: 0 };
  }
}

/** Like `structureRequest` but keeps the JSON body of a refusal (e.g. the validator's violations on a 422). */
export async function structureAction<T>(path: string, body: unknown, key: string): Promise<{ ok: true; status: number; body: T } | { ok: false; status: number; body: unknown }> {
  try {
    const response = await fetch("/api/v1/" + path, {
      method: "POST", credentials: "same-origin", cache: "no-store",
      headers: { "content-type": "application/json", "idempotency-key": key }, body: JSON.stringify(body),
    });
    const parsed: unknown = await response.json().catch(() => null);
    return response.ok ? { ok: true, status: response.status, body: parsed as T } : { ok: false, status: response.status, body: parsed };
  } catch {
    return { ok: false, status: 0, body: null };
  }
}

export function structureFailureMessage(status: number): string {
  switch (status) {
    case 401: return "Tu sesión no está activa.";
    case 403: return "No tienes permiso para configurar este campus o catálogo, o tu sesión no cumple el nivel de verificación requerido.";
    case 402: return "El plan de la institución no incluye más campus o no está vigente (el primer campus no requiere suscripción). La activación de la suscripción se gestiona en plataforma.";
    case 404: return "No se encontró el elemento relacionado (por ejemplo, el edificio, turno o nivel indicado).";
    case 409: return "El cambio choca con lo existente: código o fecha repetidos, un periodo archivado o un cambio de estado no permitido, un elemento activo debajo o un elemento superior inactivo, horarios que se traslapan una clave usada con otros datos o el límite de campus del plan.";
    case 422: return "Los datos no son válidos. Revísalos e inténtalo de nuevo.";
    default: return "El servicio no está disponible. Inténtalo de nuevo en unos momentos.";
  }
}

export type ScopeCampus = { id: string; code: string; name: string };
export type ScopeInstitution = { id: string; name: string; timezone: string; canManageCatalog: boolean; canCreateCampus: boolean; canAudit: boolean; canPlan: boolean; canSpaces: boolean; canSchedule: boolean; canPublish: boolean; canViewSchedule: boolean; canPortal: boolean; canSubscription: boolean; canExport: boolean; campuses: ScopeCampus[] };

/** Loads a resource and exposes a reload; the failure status is kept for the notice. */
export function useResource<T>(path: string | null) {
  const [state, setState] = useState<{ loading: boolean; data: T | null; failure: number | null }>({ loading: path !== null, data: null, failure: null });
  const [version, setVersion] = useState(0);
  useEffect(() => {
    if (path === null) { setState({ loading: false, data: null, failure: null }); return; }
    let cancelled = false;
    setState((current) => ({ ...current, loading: true }));
    structureRequest<T>(path).then((result) => {
      if (cancelled) return;
      setState(result.ok ? { loading: false, data: result.body, failure: null } : { loading: false, data: null, failure: result.status });
    });
    return () => { cancelled = true; };
  }, [path, version]);
  const reload = useCallback(() => setVersion((value) => value + 1), []);
  return { ...state, reload };
}
