"use client";
import { useRef, useState, type FormEvent } from "react";
import { SuccessNotice } from "@/components/platform/notice";
import { StructureFailure } from "@/components/structure/notice";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { structureRequest } from "@/lib/structure-api";

export type Field = {
  name: string; label: string; kind?: "text" | "number" | "time" | "date" | "datetime-local" | "select" | "checkbox";
  options?: Array<{ value: string; label: string }>; required?: boolean; maxLength?: number; placeholder?: string;
};
export type Values = Record<string, string | boolean>;

/**
 * One idempotent creation form. `build` turns the raw values into the request body (or null when a value
 * cannot be sent); the server validates and authorizes again. A retry after failure reuses the key.
 */
export function CreateForm({ title, hint, fields, path, build, onDone, method }: {
  title: string; hint?: string; fields: Field[]; path: string | ((values: Values) => string); method?: "POST" | "PATCH" | "PUT";
  build: (values: Values) => unknown | null; onDone: () => void;
}) {
  const last = useRef<{ fingerprint: string; key: string } | null>(null);
  const [failure, setFailure] = useState<number | null>(null);
  const [done, setDone] = useState(false);
  const [invalid, setInvalid] = useState(false);
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const values: Values = {};
    for (const field of fields) values[field.name] = field.kind === "checkbox" ? data.get(field.name) === "on" : String(data.get(field.name) ?? "").trim();
    const body = build(values);
    const target = typeof path === "function" ? path(values) : path;
    setDone(false);
    if (body === null) { setInvalid(true); return; }
    setInvalid(false);
    const fingerprint = target + JSON.stringify(body);
    if (last.current?.fingerprint !== fingerprint) last.current = { fingerprint, key: crypto.randomUUID() };
    setBusy(true);
    const result = await structureRequest<unknown>(target, { body, key: last.current.key, method });
    setBusy(false);
    if (!result.ok) { setFailure(result.status); return; }
    last.current = null; setFailure(null); setDone(true); form.reset(); onDone();
  }

  return (
    <Card>
      <CardHeader><CardTitle>{title}</CardTitle></CardHeader>
      <CardContent className="space-y-4">
        {hint && <p className="text-sm text-muted-foreground">{hint}</p>}
        <form onSubmit={submit} className="grid gap-4 sm:grid-cols-2" aria-label={title}>
          {fields.map((field) => {
            const id = `${title}-${field.name}`.replace(/[^a-z0-9-]/gi, "-");
            return (
              <div key={field.name} className={field.kind === "checkbox" ? "flex items-center gap-2 sm:col-span-2" : "space-y-1.5"}>
                {field.kind === "select" ? (
                  <>
                    <Label htmlFor={id}>{field.label}</Label>
                    <select id={id} name={field.name} required={field.required} defaultValue="" className="h-9 w-full rounded-md border bg-background px-3 text-sm">
                      <option value="">{field.required ? "Selecciona…" : "Ninguno"}</option>
                      {field.options?.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
                    </select>
                  </>
                ) : field.kind === "checkbox" ? (
                  <>
                    <input id={id} name={field.name} type="checkbox" className="size-4" />
                    <Label htmlFor={id}>{field.label}</Label>
                  </>
                ) : (
                  <>
                    <Label htmlFor={id}>{field.label}</Label>
                    <Input id={id} name={field.name} type={field.kind ?? "text"} required={field.required ?? true} maxLength={field.maxLength} placeholder={field.placeholder} />
                  </>
                )}
              </div>
            );
          })}
          <div className="sm:col-span-2"><Button type="submit" disabled={busy}>{busy ? "Guardando…" : method === undefined || method === "POST" ? "Crear" : "Guardar"}</Button></div>
        </form>
        {invalid && <p role="note" className="text-sm text-destructive">Revisa los valores: algún campo numérico, de hora o de fecha no es válido.</p>}
        <StructureFailure status={failure} />
        {done && <SuccessNotice>Guardado.</SuccessNotice>}
      </CardContent>
    </Card>
  );
}
