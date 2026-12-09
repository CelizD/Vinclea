/**
 * Input boundary for F04 institutional structure. Parsers only validate shape and
 * limits; PostgreSQL authorizes (session, membership, permission, campus, MFA) and
 * re-validates every value. Identifiers in the path are never trusted for scope.
 */
import { boundedText, fail, isoDate, parseInstitutionId, record } from "../platform/input";

const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$/;

function optionalId(value: unknown, field: string): string | null {
  if (value === null) return null;
  try { return parseInstitutionId(value); } catch { return fail(field); }
}

function code(value: unknown) { return boundedText(value, "code", 40).trim(); }
function name(value: unknown) { return boundedText(value, "name", 200).trim(); }

function position(value: unknown, field = "position"): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < 0 || value > 1000) fail(field);
  return value;
}

function time(value: unknown, field: string): string {
  if (typeof value !== "string" || !TIME.test(value)) fail(field);
  return value;
}

export function parseCodeName(value: unknown) {
  const input = record(value, ["code", "name"]);
  return { code: code(input.code), name: name(input.name) };
}

export function parseFloor(value: unknown) {
  const input = record(value, ["level", "label", "accessible"]);
  if (typeof input.level !== "number" || !Number.isInteger(input.level) || input.level < -10 || input.level > 200) fail("level");
  if (typeof input.accessible !== "boolean") fail("accessible");
  return { level: input.level, label: boundedText(input.label, "label", 100).trim(), accessible: input.accessible };
}

export function parseLevel(value: unknown) {
  const input = record(value, ["code", "name", "position"]);
  return { code: code(input.code), name: name(input.name), position: position(input.position) };
}

export function parseGrade(value: unknown) {
  const input = record(value, ["code", "name", "position", "programId"]);
  return {
    code: code(input.code), name: name(input.name), position: position(input.position),
    programId: optionalId(input.programId, "programId"),
  };
}

export function parseUnit(value: unknown) {
  const input = record(value, ["code", "name", "parentId"]);
  return { code: code(input.code), name: name(input.name), parentId: optionalId(input.parentId, "parentId") };
}

export function parseBlock(value: unknown) {
  const input = record(value, ["weekday", "start", "end"]);
  if (typeof input.weekday !== "number" || !Number.isInteger(input.weekday) || input.weekday < 1 || input.weekday > 7) fail("weekday");
  const start = time(input.start, "start"), end = time(input.end, "end");
  if (start.padEnd(8, ":00") >= end.padEnd(8, ":00")) fail("end");
  return { weekday: input.weekday, start, end };
}

export function parseCalendarException(value: unknown) {
  const input = record(value, ["date", "kind", "reason", "shiftId", "blocks"]);
  const kind: "NO_CLASSES" | "REPLACE" = input.kind === "REPLACE" ? "REPLACE" : input.kind === "NO_CLASSES" ? "NO_CLASSES" : fail("kind");
  if (!Array.isArray(input.blocks) || input.blocks.length > 30) fail("blocks");
  const blocks = input.blocks.map((item) => {
    const block = record(item, ["start", "end"]);
    const start = time(block.start, "start"), end = time(block.end, "end");
    if (start.padEnd(8, ":00") >= end.padEnd(8, ":00")) fail("end");
    return { start, end };
  });
  const shiftId = optionalId(input.shiftId, "shiftId");
  if (kind === "NO_CLASSES" && blocks.length > 0) fail("blocks");
  if (kind === "REPLACE" && (blocks.length === 0 || shiftId === null)) fail("blocks");
  return { date: isoDate(input.date, "date"), kind, reason: boundedText(input.reason, "reason", 300).trim(), shiftId, blocks };
}

const campusKinds = { buildings: "building", floors: "floor", units: "unit", shifts: "shift" } as const;
const academicKinds = { levels: "level", programs: "program", grades: "grade" } as const;

export function parseCampusKind(value: unknown) {
  if (typeof value === "string" && Object.hasOwn(campusKinds, value)) return campusKinds[value as keyof typeof campusKinds];
  return fail("Invalid element kind");
}

export function parseAcademicKind(value: unknown) {
  if (typeof value === "string" && Object.hasOwn(academicKinds, value)) return academicKinds[value as keyof typeof academicKinds];
  return fail("Invalid element kind");
}

export function parseActivation(body: unknown): { active: boolean } {
  const input = record(body, ["active"]);
  if (typeof input.active !== "boolean") return fail("Invalid activation");
  return { active: input.active };
}

/** Edit body: floors take { label, accessible } (the level number is fixed); every other kind { code, name }. */
export function parseElementEdit(kind: string, body: unknown): { code: string | null; name: string; accessible: boolean | null } {
  if (kind === "floor") {
    const input = record(body, ["label", "accessible"]);
    if (typeof input.accessible !== "boolean") fail("accessible");
    return { code: null, name: boundedText(input.label, "label", 100).trim(), accessible: input.accessible };
  }
  const input = parseCodeName(body);
  return { code: input.code, name: input.name, accessible: null };
}

const planningKinds = { periods: "period", subjects: "subject", teachers: "teacher" } as const;

export function parsePlanningKind(value: unknown) {
  if (typeof value === "string" && Object.hasOwn(planningKinds, value)) return planningKinds[value as keyof typeof planningKinds];
  return fail("Invalid planning kind");
}

/** F05: periods take { code, name, startDate, endDate }; subjects and teachers { code, name }. */
export function parsePlanningItem(kind: "period" | "subject" | "teacher", body: unknown): { code: string; name: string; startDate: string | null; endDate: string | null } {
  if (kind !== "period") return { ...parseCodeName(body), startDate: null, endDate: null };
  const input = record(body, ["code", "name", "startDate", "endDate"]);
  const startDate = isoDate(input.startDate, "startDate");
  const endDate = isoDate(input.endDate, "endDate");
  if (endDate < startDate) fail("endDate");
  return { code: code(input.code), name: name(input.name), startDate, endDate };
}

export function parsePeriodStatus(body: unknown): { status: "DRAFT" | "ACTIVE" | "ARCHIVED" } {
  const input = record(body, ["status"]);
  if (input.status !== "DRAFT" && input.status !== "ACTIVE" && input.status !== "ARCHIVED") return fail("status");
  return { status: input.status };
}

export function parsePlanningActivationKind(kind: "period" | "subject" | "teacher"): "subject" | "teacher" {
  return kind === "period" ? fail("Invalid planning kind") : kind;
}

function boundedInteger(value: unknown, field: string, min: number, max: number): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < min || value > max) return fail(field);
  return value;
}

/** F05 groups: the period and grade are chosen by id; the server verifies they belong to the institution. */
export function parseGroup(body: unknown) {
  const input = record(body, ["periodId", "gradeId", "code", "size"]);
  return {
    periodId: parseInstitutionId(input.periodId), gradeId: parseInstitutionId(input.gradeId),
    code: code(input.code), size: boundedInteger(input.size, "size", 1, 1000),
  };
}

export function parseGroupEdit(body: unknown) {
  const input = record(body, ["code", "size"]);
  return { code: code(input.code), size: boundedInteger(input.size, "size", 1, 1000) };
}

export function parseCurriculum(body: unknown) {
  const input = record(body, ["gradeId", "subjectId", "sessionsPerWeek", "sessionMinutes"]);
  return {
    gradeId: parseInstitutionId(input.gradeId), subjectId: parseInstitutionId(input.subjectId),
    sessionsPerWeek: boundedInteger(input.sessionsPerWeek, "sessionsPerWeek", 1, 20),
    sessionMinutes: boundedInteger(input.sessionMinutes, "sessionMinutes", 15, 240),
  };
}

export function parseAssignment(body: unknown) {
  const input = record(body, ["groupId", "subjectId", "teacherId"]);
  return { groupId: parseInstitutionId(input.groupId), subjectId: parseInstitutionId(input.subjectId), teacherId: parseInstitutionId(input.teacherId) };
}

/** A joint session links 2 to 20 distinct groups; the database verifies assignments, campus and period. */
export function parseJointSession(body: unknown) {
  const input = record(body, ["periodId", "subjectId", "teacherId", "code", "groupIds"]);
  if (!Array.isArray(input.groupIds) || input.groupIds.length < 2 || input.groupIds.length > 20) fail("groupIds");
  const groupIds = input.groupIds.map((value) => parseInstitutionId(value));
  if (new Set(groupIds).size !== groupIds.length) fail("groupIds");
  return { periodId: parseInstitutionId(input.periodId), subjectId: parseInstitutionId(input.subjectId), teacherId: parseInstitutionId(input.teacherId), code: code(input.code), groupIds };
}

export function parseAvailabilityKind(value: unknown) {
  if (value === "windows") return "window" as const;
  if (value === "exceptions") return "exception" as const;
  return fail("Invalid availability kind");
}

export function parseTeacherWindow(body: unknown) {
  const input = record(body, ["weekday", "start", "end"]);
  const start = time(input.start, "start"), end = time(input.end, "end");
  if (start >= end) fail("end");
  return { weekday: boundedInteger(input.weekday, "weekday", 1, 7), start, end };
}

/** UNAVAILABLE takes no windows; REPLACE takes 1 to 20 non-overlapping windows (the database re-checks). */
export function parseTeacherException(body: unknown) {
  const input = record(body, ["date", "kind", "reason", "windows"]);
  const kind: "UNAVAILABLE" | "REPLACE" = input.kind === "UNAVAILABLE" ? "UNAVAILABLE" : input.kind === "REPLACE" ? "REPLACE" : fail("kind");
  if (!Array.isArray(input.windows) || input.windows.length > 20) fail("windows");
  const windows = input.windows.map((entry) => {
    const window = record(entry, ["start", "end"]);
    const start = time(window.start, "start"), end = time(window.end, "end");
    if (start >= end) fail("end");
    return { start, end };
  });
  if ((kind === "UNAVAILABLE") !== (windows.length === 0)) fail("windows");
  return { date: isoDate(input.date, "date"), kind, reason: boundedText(input.reason, "reason", 200).trim(), windows };
}

export function parseCurriculumBlocks(body: unknown) {
  const input = record(body, ["blocks"]);
  return { blocks: boundedInteger(input.blocks, "blocks", 1, 3) };
}
