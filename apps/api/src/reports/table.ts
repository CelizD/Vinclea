/**
 * F09: a report is a titled table. The same table feeds CSV, XLSX and PDF, so every format carries exactly the authorized query
 * (RF-09.03). Cells are plain text; spreadsheet formulas are neutralized at output (CWE-1236).
 */
export type Report = { title: string; subtitle: string[]; columns: string[]; rows: string[][]; footer: string[] };

const DAYS = ["", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
export const hhmm = (minutes: number) => `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;

/** A cell that a spreadsheet could execute starts with = + - @ tab or CR: prefix a quote so it stays text. */
export function neutralize(cell: string): string {
  return /^[=+\-@\t\r]/.test(cell) ? `'${cell}` : cell;
}

/** Control characters other than tab and newline are dropped (they are invalid in XML and noise in PDF). */
export function clean(value: unknown): string {
  const text = String(value ?? "").replace(/\r\n?/g, "\n");
  let out = "";
  for (const ch of text) {
    const code = ch.codePointAt(0)!;
    if ((code < 32 && code !== 9 && code !== 10) || code === 127) continue;
    out += ch;
  }
  return out;
}

type PublishedAssignment = { weekday: number; start: number; end: number; subject: string; teacher: string; space: string; groups: string[]; locked?: boolean };
export type PublishedDoc = { name: string; publishedAt: string; assignments: PublishedAssignment[] };

/** RF-09.01: the published schedule, with version and filters stated. */
export function scheduleReport(doc: PublishedDoc, filters: string[]): Report {
  const rows = doc.assignments.map((a) => [DAYS[a.weekday] ?? String(a.weekday), hhmm(a.start), hhmm(a.end), a.subject, a.groups.join(", "), a.teacher, a.space]);
  return {
    title: "Horario publicado",
    subtitle: [`Versión: ${doc.name} (publicada ${doc.publishedAt.slice(0, 10)})`, `Filtros: ${filters.length ? filters.join("; ") : "ninguno (horario completo)"}`],
    columns: ["Día", "Inicio", "Fin", "Materia", "Grupos", "Docente", "Espacio"],
    rows,
    footer: [`Sesiones: ${rows.length}`],
  };
}

type OccupancySpace = { code: string; name: string; kind: string; capacity: number; buildingCode: string; buildingName: string; floorLevel: number; sessions: number; minutes: number };
export type OccupancyDoc = { versionName: string; publishedAt: string; spaces: OccupancySpace[]; totalSessions: number; totalMinutes: number; assignmentsInVersion: number; spacesWithoutUse: number };

/** RF-09.02: occupancy and location per space; the total equals the assignments of the published version. */
export function occupancyReport(doc: OccupancyDoc): Report {
  return {
    title: "Ocupación de espacios",
    subtitle: [`Versión: ${doc.versionName} (publicada ${doc.publishedAt.slice(0, 10)})`],
    columns: ["Edificio", "Piso", "Espacio", "Nombre", "Tipo", "Capacidad", "Sesiones", "Horas"],
    rows: doc.spaces.map((s) => [`${s.buildingCode} ${s.buildingName}`, String(s.floorLevel), s.code, s.name, s.kind, String(s.capacity), String(s.sessions), (s.minutes / 60).toFixed(2)]),
    footer: [`Total de sesiones: ${doc.totalSessions} de ${doc.assignmentsInVersion} asignaciones de la versión`, `Horas ocupadas: ${(doc.totalMinutes / 60).toFixed(2)}`, `Espacios sin uso: ${doc.spacesWithoutUse}`],
  };
}
