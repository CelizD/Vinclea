"use client";
import { useEffect, useState } from "react";

type Session = { weekday: number; start: number; end: number; subject: string; groups?: string[]; teacher?: string; space?: string };
type Schedule = { kind: "group" | "teacher"; title: string; institution: string; campus: string; period: string; published: boolean; publishedAt: string | null; expiresAt: string; sessions: Session[] };
type State = { phase: "loading" } | { phase: "ready"; schedule: Schedule } | { phase: "invalid" } | { phase: "unavailable" };

const DAYS = ["", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
const hhmm = (minutes: number) => `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;

/** Read-only and responsive: one column on a phone, the agenda grouped by day. Nothing here sends anything to the server except the one GET. */
export function PortalView({ token }: { token: string }) {
  const [state, setState] = useState<State>({ phase: "loading" });
  useEffect(() => {
    let live = true;
    fetch(`/api/v1/public/schedules/${encodeURIComponent(token)}`, { cache: "no-store", credentials: "omit", referrerPolicy: "no-referrer" })
      .then(async (response) => {
        if (!live) return;
        if (response.ok) setState({ phase: "ready", schedule: ((await response.json()) as { schedule: Schedule }).schedule });
        else setState({ phase: response.status === 404 ? "invalid" : "unavailable" });
      })
      .catch(() => { if (live) setState({ phase: "unavailable" }); });
    return () => { live = false; };
  }, [token]);

  if (state.phase === "loading") return <main className="mx-auto max-w-2xl p-4"><h1 className="mb-3 text-2xl font-semibold tracking-tight">Horario escolar</h1><p role="status">Cargando horario…</p></main>;
  if (state.phase === "invalid") return <main className="mx-auto max-w-2xl p-4"><h1 className="mb-3 text-2xl font-semibold tracking-tight">Horario escolar</h1><p role="alert" className="rounded-md border p-4">Este enlace no es válido, ya venció o fue revocado. Pide uno nuevo a tu institución.</p></main>;
  if (state.phase === "unavailable") return <main className="mx-auto max-w-2xl p-4"><h1 className="mb-3 text-2xl font-semibold tracking-tight">Horario escolar</h1><p role="alert" className="rounded-md border p-4">El horario no está disponible por ahora. Inténtalo de nuevo en unos momentos.</p></main>;

  const { schedule } = state;
  const days = [...new Set(schedule.sessions.map((item) => item.weekday))].sort((a, b) => a - b);
  return (
    <main className="mx-auto flex max-w-2xl flex-col gap-5 p-4 sm:p-8">
      <header>
        <p className="text-sm text-muted-foreground">{schedule.institution} · {schedule.campus} · {schedule.period}</p>
        <h1 className="text-2xl font-semibold tracking-tight">{schedule.kind === "group" ? `Horario del grupo ${schedule.title}` : `Horario de ${schedule.title}`}</h1>
        {schedule.publishedAt && <p className="text-xs text-muted-foreground">Versión publicada el {new Date(schedule.publishedAt).toLocaleDateString("es-MX")}. Este enlace vence el {new Date(schedule.expiresAt).toLocaleDateString("es-MX")}.</p>}
      </header>
      {!schedule.published && <p role="status" className="rounded-md border p-4">Aún no hay un horario publicado para este periodo.</p>}
      {schedule.published && schedule.sessions.length === 0 && <p role="status" className="rounded-md border p-4">No hay sesiones para mostrar.</p>}
      {days.map((day) => (
        <section key={day} aria-label={DAYS[day]} className="rounded-lg border">
          <h2 className="border-b px-4 py-2 text-base font-medium">{DAYS[day]}</h2>
          <ul className="divide-y">
            {schedule.sessions.filter((item) => item.weekday === day).map((item, index) => (
              <li key={index} className="flex flex-col gap-0.5 px-4 py-3 sm:flex-row sm:items-baseline sm:gap-4">
                <span className="w-28 shrink-0 font-mono text-sm">{hhmm(item.start)}–{hhmm(item.end)}</span>
                <span>
                  <strong>{item.subject}</strong>
                  <span className="block text-sm text-muted-foreground">
                    {[item.groups?.length ? `Grupos: ${item.groups.join(", ")}` : "", item.teacher ? `Docente: ${item.teacher}` : "", item.space ? `Espacio: ${item.space}` : ""].filter(Boolean).join(" · ")}
                  </span>
                </span>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </main>
  );
}
