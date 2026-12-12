"use client";

import { useEffect, useMemo, useRef, useState } from "react";

type Block = { id: string; shiftId: string; weekday: number; start: number; end: number };
type Placed = { requirementId: string; occurrence: number; blockIds: string[]; spaceId: string; locked: boolean; weekday: number; start: number; end: number; subject: string; teacher: string; space: string; groups: string[]; teacherId: string; groupIds: string[] };
export type PendingSessions = { total: number; items: Array<{ requirementId: string; occurrence: number; blocksPerSession: number; subject: string | null; teacher: string | null; groups: string[] }>; unassigned: Array<{ group: string | null; subject: string | null; reason: string }> };
export type CalendarMove = { op: "move" | "place"; requirementId: string; occurrence: number; blockIds: string[]; spaceId: string };

const DAYS = ["", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
const hhmm = (minutes: number) => `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
const labelOf = (row: Placed) => `${row.subject} ${row.groups.join(" ")} sesión ${row.occurrence + 1}`;
const keyOf = (row: Placed) => `${row.requirementId}#${row.occurrence}`;

/** Consecutive blocks of one day and shift starting at `first`: where a session of `size` blocks can begin. Null when it does not fit. */
export function runStartingAt(blocks: Block[], first: Block, size: number): string[] | null {
  const same = blocks.filter((item) => item.weekday === first.weekday && item.shiftId === first.shiftId).sort((a, b) => a.start - b.start);
  const at = same.findIndex((item) => item.id === first.id);
  const slice = same.slice(at, at + size);
  if (at < 0 || slice.length < size) return null;
  return slice.every((item, index) => index === 0 || slice[index - 1].end === item.start) ? slice.map((item) => item.id) : null;
}

/**
 * Weekly calendar of a draft (UI spec: drag and drop with a keyboard/form alternative). It is a grid operated with the
 * arrow keys: Enter or Space on a session picks it up, the arrows choose the destination, Enter or Space drops it and
 * Escape cancels. A click does the same and the pointer can also drag a session onto a cell (HTML5 drag and drop; touch screens use the click flow). The server validator still decides: this component
 * only proposes a `move` edit and the page shows the validator's verdict without losing context.
 */
export function WeekCalendar({ blocks, rows, editable, onMove, conflicts, pending, pendingList, spaces = [] }: { blocks: Block[]; rows: Placed[]; editable: boolean; onMove: (edit: CalendarMove) => void; conflicts: ReadonlyMap<string, string[]>; pending: number | null; pendingList?: PendingSessions; spaces?: Array<{ id: string; code: string }> }) {
  const days = useMemo(() => [...new Set(blocks.map((item) => item.weekday))].sort((a, b) => a - b), [blocks]);
  const starts = useMemo(() => [...new Set(blocks.map((item) => item.start))].sort((a, b) => a - b), [blocks]);
  const blockAt = useMemo(() => new Map(blocks.map((item) => [`${item.weekday}|${item.start}`, item])), [blocks]);
  const [kind, setKind] = useState<"" | "groupId" | "teacherId" | "spaceId">("");
  const [value, setValue] = useState("");
  const [held, setHeld] = useState<string | null>(null);
  const [cursor, setCursor] = useState<{ day: number; start: number } | null>(null);
  const [announcement, setAnnouncement] = useState("");
  const [over, setOver] = useState<string | null>(null);
  const [pendingSpace, setPendingSpace] = useState("");
  const wantFocus = useRef(false);
  const root = useRef<HTMLTableElement>(null);

  const options = useMemo(() => {
    const map = new Map<string, string>();
    for (const row of rows) {
      if (kind === "teacherId") map.set(row.teacherId, row.teacher);
      if (kind === "spaceId") map.set(row.spaceId, row.space);
      if (kind === "groupId") row.groupIds.forEach((id, index) => map.set(id, row.groups[index] ?? "grupo"));
    }
    return [...map.entries()].sort((a, b) => a[1].localeCompare(b[1]));
  }, [rows, kind]);
  const visible = useMemo(() => rows.filter((row) => !kind || !value || (kind === "teacherId" ? row.teacherId === value : kind === "spaceId" ? row.spaceId === value : row.groupIds.includes(value))), [rows, kind, value]);
  // Several sessions can start in the same cell (that is exactly what a teacher/group/space overlap looks like), so a cell holds a list.
  const sessionAt = useMemo(() => {
    const map = new Map<string, Placed[]>();
    for (const row of visible) { const first = blocks.find((item) => item.id === row.blockIds[0]); if (first) map.set(`${first.weekday}|${first.start}`, [...(map.get(`${first.weekday}|${first.start}`) ?? []), row]); }
    return map;
  }, [visible, blocks]);
  /** The session the keyboard takes in a cell: a movable one, preferring one in conflict. */
  const pick = (list: Placed[]) => list.find((row) => !row.locked && conflicts.has(keyOf(row))) ?? list.find((row) => !row.locked) ?? list[0];
  // Without the named list (older response) the live verdict still gives the count.
  const missing = pendingList ? pendingList.total : pending ?? 0;
  const unassignedCount = pendingList?.unassigned.length ?? 0;
  const pendingKey = (item: { requirementId: string; occurrence: number }) => `pending:${item.requirementId}#${item.occurrence}`;
  const heldRow = held ? rows.find((row) => keyOf(row) === held) ?? null : null;
  const heldPending = held ? pendingList?.items.find((item) => pendingKey(item) === held) ?? null : null;
  const holding = Boolean(heldRow || heldPending);
  const chosenSpace = spaces.some((item) => item.id === pendingSpace) ? pendingSpace : spaces[0]?.id ?? "";
  const active = cursor ?? { day: days[0], start: starts[0] };

  useEffect(() => {
    if (!wantFocus.current || !root.current) return;
    wantFocus.current = false;
    root.current.querySelector<HTMLElement>(`[data-cell="${active.day}|${active.start}"]`)?.focus();
  });
  useEffect(() => { if (held && !rows.some((row) => keyOf(row) === held) && !pendingList?.items.some((item) => pendingKey(item) === held)) setHeld(null); });

  function drop(day: number, start: number) {
    const target = blockAt.get(`${day}|${start}`);
    if (!target) return;
    if (heldPending) {
      const blockIds = runStartingAt(blocks, target, heldPending.blocksPerSession);
      const name = `${heldPending.subject ?? "materia"} ${heldPending.groups.join(" ")} sesión ${heldPending.occurrence + 1}`;
      if (!blockIds) { setAnnouncement(`No cabe una sesión de ${heldPending.blocksPerSession} bloque(s) a partir de ${DAYS[day]} ${hhmm(start)}. Elige otra celda o pulsa Escape.`); return; }
      if (!chosenSpace) { setAnnouncement("No hay un espacio activo donde colocar la sesión."); return; }
      setAnnouncement(`Se propuso colocar ${name} en ${DAYS[day]} ${hhmm(start)}; el validador decide si se guarda.`);
      onMove({ op: "place", requirementId: heldPending.requirementId, occurrence: heldPending.occurrence, blockIds, spaceId: chosenSpace });
      setHeld(null);
      return;
    }
    if (!heldRow) return;
    const blockIds = runStartingAt(blocks, target, heldRow.blockIds.length);
    if (!blockIds) { setAnnouncement(`No cabe una sesión de ${heldRow.blockIds.length} bloque(s) a partir de ${DAYS[day]} ${hhmm(start)}. Elige otra celda o pulsa Escape.`); return; }
    if (blockIds.join(",") === heldRow.blockIds.join(",")) { setAnnouncement(`${labelOf(heldRow)} ya está en ${DAYS[day]} ${hhmm(start)}; nada cambió.`); setHeld(null); return; }
    setAnnouncement(`Se propuso mover ${labelOf(heldRow)} a ${DAYS[day]} ${hhmm(start)}; el validador decide si se guarda.`);
    onMove({ op: "move", requirementId: heldRow.requirementId, occurrence: heldRow.occurrence, blockIds, spaceId: heldRow.spaceId });
    setHeld(null);
  }

  const fits = (day: number, start: number) => {
    const target = blockAt.get(`${day}|${start}`);
    const size = heldPending ? heldPending.blocksPerSession : heldRow?.blockIds.length;
    return Boolean(size && target && runStartingAt(blocks, target, size));
  };

  function take(row: Placed, many = false) {
    if (row.locked) { setAnnouncement(`${labelOf(row)} está bloqueada: desbloquéala para moverla.`); return; }
    setHeld(keyOf(row));
    setAnnouncement(`Tomaste ${labelOf(row)}${many ? " (hay varias sesiones en esta celda; se toma una movible, la que tiene conflicto primero)" : ""}. Usa las flechas para elegir el destino, Enter para soltar y Escape para cancelar.`);
  }

  function takePending(item: PendingSessions["items"][number]) {
    setHeld(pendingKey(item));
    setAnnouncement(`Tomaste ${item.subject ?? "materia"} ${item.groups.join(" ")} sesión ${item.occurrence + 1} (${item.blocksPerSession} bloque(s)). Se colocará en el espacio elegido. Usa las flechas para elegir la celda destino, Enter para soltar y Escape para cancelar.`);
    wantFocus.current = true;
    setCursor({ ...active });
  }

  function activate(day: number, start: number) {
    const list = sessionAt.get(`${day}|${start}`) ?? [];
    if (holding) { drop(day, start); return; }
    if (!editable || list.length === 0) return;
    take(pick(list), list.length > 1);
  }

  function onKey(event: React.KeyboardEvent, day: number, start: number) {
    const dayIndex = days.indexOf(day), startIndex = starts.indexOf(start);
    let next: { day: number; start: number } | null = null;
    if (event.key === "ArrowRight") next = { day: days[Math.min(days.length - 1, dayIndex + 1)], start };
    else if (event.key === "ArrowLeft") next = { day: days[Math.max(0, dayIndex - 1)], start };
    else if (event.key === "ArrowDown") next = { day, start: starts[Math.min(starts.length - 1, startIndex + 1)] };
    else if (event.key === "ArrowUp") next = { day, start: starts[Math.max(0, startIndex - 1)] };
    else if (event.key === "Home") next = { day: days[0], start };
    else if (event.key === "End") next = { day: days[days.length - 1], start };
    else if (event.key === "Enter" || event.key === " ") { event.preventDefault(); activate(day, start); return; }
    else if (event.key === "Escape" && held) { event.preventDefault(); setHeld(null); setAnnouncement("Cancelaste el movimiento; nada cambió."); return; }
    if (next) { event.preventDefault(); wantFocus.current = true; setCursor(next); }
  }

  if (days.length === 0 || starts.length === 0) return <p className="text-sm text-muted-foreground">Sin bloques horarios definidos.</p>;
  return (
    <section aria-label="Calendario semanal" className="space-y-2">
      <div className="flex flex-wrap items-end gap-3">
        <label className="text-sm">Ver por
          <select value={kind} onChange={(event) => { setKind(event.target.value as typeof kind); setValue(""); }} className="ml-2 h-9 rounded-md border bg-background px-2 text-sm">
            <option value="">Todo</option><option value="groupId">Grupo</option><option value="teacherId">Docente</option><option value="spaceId">Espacio</option>
          </select></label>
        {kind && <label className="text-sm">Elemento
          <select value={value} onChange={(event) => setValue(event.target.value)} className="ml-2 h-9 rounded-md border bg-background px-2 text-sm">
            <option value="">Todos</option>{options.map(([id, text]) => <option key={id} value={id}>{text}</option>)}
          </select></label>}
      </div>
      <p className="text-xs text-muted-foreground">
        {editable ? "Para mover una sesión sin arrastrar: ubícate en ella con las flechas, pulsa Enter o Espacio para tomarla, elige la celda destino con las flechas y pulsa Enter para soltarla (Escape cancela). También puedes arrastrar la sesión con el puntero hasta el destino o hacer clic en la sesión y luego en el destino. " : "Esta versión no se edita; el calendario es de consulta. "}
        Una sesión de «Sesiones por colocar» se coloca igual: botón «Colocar» (o arrastrarla) y luego la celda destino, en el espacio elegido. El validador revisa el movimiento antes de guardarlo. Leyenda: «⚠» sesión en conflicto según el validador (se indica el motivo); «bloqueada» no se puede mover.
      </p>
      <p className="text-sm" data-testid="calendar-summary" role="status" aria-live="polite">
        {conflicts.size === 0 ? "El validador no reporta conflictos en las sesiones colocadas." : `${conflicts.size} sesión(es) con conflicto marcadas con «⚠».`}
        {missing > 0 ? ` Faltan ${missing} sesión(es) por colocar: el horario está incompleto y no se puede publicar.` : ""}
        {unassignedCount > 0 ? ` ${unassignedCount} materia(s) de grupos no tienen docente asignado: el horario no se puede publicar completo.` : ""}
      </p>
      {pendingList && (pendingList.items.length > 0 || pendingList.unassigned.length > 0) && (
        <div className="space-y-1 text-sm">
          {pendingList.items.length > 0 && (
            <>
              <p className="font-medium">Sesiones por colocar{pendingList.total > pendingList.items.length ? ` (se muestran ${pendingList.items.length} de ${pendingList.total})` : ""}:</p>
              {editable && spaces.length > 0 && (
                <label className="block text-xs">Espacio para las sesiones que coloques
                  <select value={chosenSpace} onChange={(event) => setPendingSpace(event.target.value)} className="ml-2 h-8 rounded-md border bg-background px-2 text-sm">{spaces.map((item) => <option key={item.id} value={item.id}>{item.code}</option>)}</select>
                </label>
              )}
              <ul aria-label="Sesiones por colocar" className="list-disc pl-5">
                {pendingList.items.map((item) => {
                  const text = `${item.subject ?? "materia"} · ${item.groups.join(", ") || "grupo"} · ${item.teacher ?? "sin docente"} · sesión ${item.occurrence + 1} · ${item.blocksPerSession} bloque(s)`;
                  return (
                    <li key={pendingKey(item)} draggable={editable} data-pending={pendingKey(item)}
                      onDragStart={(event) => { event.dataTransfer.effectAllowed = "move"; event.dataTransfer.setData("text/plain", pendingKey(item)); setHeld(pendingKey(item)); setAnnouncement(`Arrastrando ${text}.`); }}
                      onDragEnd={() => { setOver(null); setHeld(null); }}>
                      {text}
                      {editable && <button type="button" aria-label={`Colocar ${text}`} aria-pressed={held === pendingKey(item)} onClick={() => takePending(item)} className="ml-2 rounded-md border px-2 py-0.5 text-xs hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2">Colocar</button>}
                    </li>
                  );
                })}
              </ul>
            </>
          )}
          {pendingList.unassigned.length > 0 && (
            <>
              <p className="font-medium">No entran al horario hasta resolver su asignación:</p>
              <ul aria-label="Sin asignación" className="list-disc pl-5">
                {pendingList.unassigned.map((item, index) => <li key={index}>{item.subject ?? "materia"} · {item.group ?? "grupo"} · {item.reason === "unassigned" ? "sin docente asignado" : item.reason}</li>)}
              </ul>
            </>
          )}
        </div>
      )}
      <p role="status" aria-live="polite" className="min-h-5 text-sm">{announcement}</p>
      <div className="overflow-x-auto">
        <table ref={root} role="grid" aria-label="Calendario semanal de sesiones" className="w-full border-collapse text-xs">
          <thead><tr><th scope="col" className="p-1 text-left">Hora</th>{days.map((day) => <th key={day} scope="col" className="p-1 text-left">{DAYS[day]}</th>)}</tr></thead>
          <tbody>
            {starts.map((start) => (
              <tr key={start} aria-label={`Hora ${hhmm(start)}`}>
                <th scope="row" className="p-1 text-left font-normal">{hhmm(start)}</th>
                {days.map((day) => {
                  const block = blockAt.get(`${day}|${start}`);
                  const list = sessionAt.get(`${day}|${start}`) ?? [];
                  const isActive = active.day === day && active.start === start;
                  const hasProblems = list.some((item) => conflicts.has(keyOf(item)));
                  const isHeld = list.some((item) => held === keyOf(item));
                  if (!block) return <td key={day} role="gridcell" aria-label={`${DAYS[day]} ${hhmm(start)}: fuera de horario`} className="border bg-muted/40 p-1" />;
                  const describe = (item: Placed) => `${labelOf(item)}, ${item.teacher}, ${item.space}${item.locked ? ", bloqueada" : ""}${conflicts.has(keyOf(item)) ? `, conflicto: ${conflicts.get(keyOf(item))!.join("; ")}` : ""}${held === keyOf(item) ? ", tomada" : ""}`;
                  const description = list.length === 0 ? "libre" : list.map(describe).join(" | ");
                  return (
                    <td key={day} role="gridcell" data-cell={`${day}|${start}`} tabIndex={isActive ? 0 : -1} aria-selected={isHeld}
                      aria-label={`${DAYS[day]} ${hhmm(start)}: ${description}`}
                      onKeyDown={(event) => onKey(event, day, start)} onFocus={() => setCursor({ day, start })} onClick={() => activate(day, start)}
                      onDragOver={(event) => { if (!holding) return; event.preventDefault(); event.dataTransfer.dropEffect = fits(day, start) ? "move" : "none"; setOver(`${day}|${start}`); }}
                      onDragLeave={() => setOver((current) => (current === `${day}|${start}` ? null : current))}
                      onDrop={(event) => { event.preventDefault(); setOver(null); drop(day, start); }}
                      onDragEnd={() => { setOver(null); setHeld(null); }}
                      className={`min-h-12 min-w-24 cursor-pointer border p-1 align-top focus-visible:outline-2 focus-visible:outline-offset-[-2px] ${hasProblems ? "border-2 border-destructive " : ""}${isHeld ? "bg-primary/20" : holding && list.length === 0 ? "hover:bg-primary/10" : ""} ${over === `${day}|${start}` ? (fits(day, start) ? "outline outline-2 outline-primary" : "cursor-not-allowed outline outline-2 outline-dashed outline-destructive") : ""}`}>
                      {list.map((item) => {
                        const problems = conflicts.get(keyOf(item));
                        return (
                          <div key={keyOf(item)} aria-hidden="true" data-session={keyOf(item)} className={list.length > 1 ? "mb-1 border-b pb-1 last:mb-0 last:border-b-0 last:pb-0" : ""}
                            draggable={Boolean(editable && !item.locked)}
                            onDragStart={(event) => { event.dataTransfer.effectAllowed = "move"; event.dataTransfer.setData("text/plain", keyOf(item)); setHeld(keyOf(item)); setAnnouncement(`Arrastrando ${labelOf(item)}.`); }}
                            onClick={(event) => { if (!holding && editable) { event.stopPropagation(); take(item, false); } }}>
                            <strong>{item.subject}</strong> {item.groups.join(", ")}<br />{item.space}{item.locked ? " · bloqueada" : ""}
                            {problems ? <><br /><span className="font-semibold text-destructive">⚠ {problems.join("; ")}</span></> : null}
                          </div>
                        );
                      })}
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}
