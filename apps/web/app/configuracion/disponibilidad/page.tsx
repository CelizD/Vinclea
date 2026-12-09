"use client";
import { useEffect, useMemo, useState } from "react";
import { ActivationToggle } from "@/components/structure/activation-toggle";
import { CreateForm, type Values } from "@/components/structure/create-form";
import { StructureFailure } from "@/components/structure/notice";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { useResource, type ScopeInstitution } from "@/lib/structure-api";

type Item = { id: string; code: string; name: string; active: boolean };
type Planning = { periods: Array<{ id: string; code: string; name: string; status: string }>; teachers: Item[] };
type Window = { id: string; weekday: number; start: string; end: string; active: boolean };
type Exception = { id: string; date: string; kind: "UNAVAILABLE" | "REPLACE"; reason: string; active: boolean; windows: Array<{ start: string; end: string }> };
const WEEKDAYS = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$/;
const short = (time: string) => time.slice(0, 5);

/** "08:00-10:00, 11:00-12:00" → windows; null when any piece is malformed or reversed. */
function parseWindows(text: string): Array<{ start: string; end: string }> | null {
  if (text.trim() === "") return [];
  const windows = text.split(",").map((piece) => piece.trim().split("-").map((part) => part.trim()));
  return windows.every((pair) => pair.length === 2 && TIME.test(pair[0]) && TIME.test(pair[1]) && pair[0] < pair[1]) ? windows.map(([start, end]) => ({ start, end })) : null;
}

export default function TeacherAvailabilityPage() {
  const scope = useResource<{ institutions: ScopeInstitution[] }>("me/structure-scope");
  const institutions = useMemo(() => (scope.data?.institutions ?? []).filter((item) => item.canPlan), [scope.data]);
  const [institutionId, setInstitutionId] = useState("");
  const [teacherId, setTeacherId] = useState("");
  const [periodId, setPeriodId] = useState("");
  useEffect(() => {
    if (institutions.length > 0 && !institutions.some((item) => item.id === institutionId)) setInstitutionId(institutions[0].id);
  }, [institutions, institutionId]);
  const planning = useResource<{ planning: Planning }>(institutionId ? `institutions/${institutionId}/academic/planning` : null);
  const teachers = planning.data?.planning.teachers ?? [];
  const periods = planning.data?.planning.periods ?? [];
  useEffect(() => {
    if (teachers.length > 0 && !teachers.some((item) => item.id === teacherId)) setTeacherId(teachers[0].id);
    if (periods.length > 0 && !periods.some((item) => item.id === periodId)) setPeriodId(periods[0].id);
  }, [teachers, periods, teacherId, periodId]);
  const base = institutionId && teacherId && periodId ? `institutions/${institutionId}/academic/planning/teachers/${teacherId}/availability/${periodId}` : null;
  const availability = useResource<{ availability: { windows: Window[]; exceptions: Exception[] } }>(base);
  const period = periods.find((item) => item.id === periodId);
  const archived = period?.status === "ARCHIVED";
  const activation = (kind: "windows" | "exceptions", id: string) => `institutions/${institutionId}/academic/planning/availability/${kind}/${id}/activation`;

  if (scope.loading) return <p role="status">Cargando…</p>;
  if (scope.failure !== null) return <StructureFailure status={scope.failure} />;
  if (institutions.length === 0) {
    return <p role="status" className="text-sm text-muted-foreground">No tienes permiso para administrar la disponibilidad docente. Se otorga de forma explícita.</p>;
  }

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Docente y periodo</CardTitle></CardHeader>
        <CardContent className="grid gap-4 sm:grid-cols-3">
          <div className="space-y-1.5">
            <Label htmlFor="institution">Institución</Label>
            <select id="institution" value={institutionId} onChange={(event) => { setInstitutionId(event.target.value); setTeacherId(""); setPeriodId(""); }} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {institutions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="teacher">Docente</Label>
            <select id="teacher" value={teacherId} onChange={(event) => setTeacherId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {teachers.map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}{item.active ? "" : " (inactivo)"}</option>)}
            </select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="period">Periodo</Label>
            <select id="period" value={periodId} onChange={(event) => setPeriodId(event.target.value)} className="h-9 w-full rounded-md border bg-background px-3 text-sm">
              {periods.map((item) => <option key={item.id} value={item.id}>{item.code} — {item.name}</option>)}
            </select>
          </div>
        </CardContent>
      </Card>
      <StructureFailure status={planning.failure ?? availability.failure} />
      {availability.data && base && (
        <>
          <Card>
            <CardHeader><CardTitle>Disponibilidad semanal</CardTitle></CardHeader>
            <CardContent className="space-y-3">
              {availability.data.availability.windows.length === 0 ? (
                <p className="text-sm text-muted-foreground">Sin disponibilidad declarada: el docente no se considera disponible en ningún horario.</p>
              ) : (
                <ul className="space-y-2 text-sm">
                  {availability.data.availability.windows.map((window) => (
                    <li key={window.id} className={window.active ? "" : "opacity-60"}>{WEEKDAYS[window.weekday - 1]} {short(window.start)}–{short(window.end)}{window.active ? "" : " (inactiva)"}
                      {!archived && <ActivationToggle path={activation("windows", window.id)} active={window.active} name={`disponibilidad ${WEEKDAYS[window.weekday - 1]} ${short(window.start)}`} onDone={availability.reload} />}
                    </li>
                  ))}
                </ul>
              )}
              {archived && <p className="text-xs text-muted-foreground">Periodo archivado: la disponibilidad no se edita.</p>}
            </CardContent>
          </Card>
          <Card>
            <CardHeader><CardTitle>Excepciones por fecha</CardTitle></CardHeader>
            <CardContent>
              {availability.data.availability.exceptions.length === 0 ? <p className="text-sm text-muted-foreground">Sin excepciones.</p> : (
                <ul className="space-y-2 text-sm">
                  {availability.data.availability.exceptions.map((item) => (
                    <li key={item.id} className={item.active ? "" : "opacity-60"}>{item.date} · {item.kind === "UNAVAILABLE" ? "No disponible todo el día" : `Disponible solo ${item.windows.map((window) => `${short(window.start)}–${short(window.end)}`).join(", ")}`} · {item.reason}{item.active ? "" : " (inactiva)"}
                      {!archived && <ActivationToggle path={activation("exceptions", item.id)} active={item.active} name={`excepción ${item.date}`} onDone={availability.reload} />}
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
          {!archived && (
            <div className="grid gap-6 lg:grid-cols-2">
              <CreateForm title="Agregar horario semanal" path={`${base}/windows`} onDone={availability.reload}
                hint="Intervalos [inicio, fin) en la zona horaria de la institución. No pueden traslaparse."
                fields={[
                  { name: "weekday", label: "Día", kind: "select", required: true, options: WEEKDAYS.map((day, index) => ({ value: String(index + 1), label: day })) },
                  { name: "start", label: "Inicio", kind: "time" }, { name: "end", label: "Fin", kind: "time" },
                ]}
                build={(v: Values) => (v.weekday === "" || !TIME.test(String(v.start)) || !TIME.test(String(v.end)) || String(v.start) >= String(v.end) ? null : { weekday: Number(v.weekday), start: v.start, end: v.end })} />
              <CreateForm title="Agregar excepción por fecha" path={`${base}/exceptions`} onDone={availability.reload}
                hint="La fecha debe estar dentro del periodo. Sin horarios, el docente no está disponible ese día; con horarios (por ejemplo 08:00-10:00, 11:00-12:00), solo en ellos."
                fields={[
                  { name: "date", label: "Fecha", kind: "date" }, { name: "reason", label: "Motivo", maxLength: 200 },
                  { name: "windows", label: "Horarios disponibles (opcional)", required: false, placeholder: "08:00-10:00, 11:00-12:00" },
                ]}
                build={(v: Values) => {
                  const windows = parseWindows(String(v.windows));
                  return v.date === "" || windows === null ? null : { date: v.date, kind: windows.length === 0 ? "UNAVAILABLE" : "REPLACE", reason: v.reason, windows };
                }} />
            </div>
          )}
        </>
      )}
    </>
  );
}
