import { describe, expect, it } from "vitest";
import {
  parseAcademicKind, parseActivation, parseBlock, parseCalendarException, parseCampusKind, parseElementEdit, parseCodeName, parseFloor, parseGrade, parseLevel, parseUnit,
  parsePlanningKind, parsePlanningItem, parsePeriodStatus, parsePlanningActivationKind, parseGroup, parseGroupEdit, parseCurriculum, parseAssignment, parseJointSession, parseAvailabilityKind, parseTeacherWindow, parseTeacherException, parseCurriculumBlocks,
  parseSpace, parseSpaceEdit, parseEquipmentQuantity, parseSpaceWindow, parseReservation, parseSpaceRule, parseGroupNeed, parseSpaceAssignment, parseLock, parseSchedulingJob, parseEmpty, parseVersionName, parseRevision, parseScheduleEdits, parsePublishedFilters, parsePortalShare,
} from "../../apps/api/src/structure/input";
import { PlatformInputError } from "../../apps/api/src/platform/input";

const id = "00000000-0000-4000-9000-000000000001";

describe("F04 structure input", () => {
  it("accepts and trims code/name, rejects extra, missing, blank or control characters", () => {
    expect(parseCodeName({ code: " A ", name: " Edificio " })).toEqual({ code: "A", name: "Edificio" });
    for (const bad of [null, [], {}, { code: "A" }, { code: "A", name: "x", extra: 1 }, { code: " ", name: "x" },
      { code: "A".repeat(41), name: "x" }, { code: "A", name: "x".repeat(201) }, { code: "A", name: "a\nb" }, { code: 1, name: "x" }]) {
      expect(() => parseCodeName(bad)).toThrow(PlatformInputError);
    }
  });

  it("validates floors", () => {
    expect(parseFloor({ level: -1, label: "Sótano", accessible: false })).toEqual({ level: -1, label: "Sótano", accessible: false });
    for (const bad of [{ level: 201, label: "x", accessible: true }, { level: 1.5, label: "x", accessible: true },
      { level: 0, label: "x", accessible: "yes" }, { level: 0, label: "", accessible: true }, { level: "0", label: "x", accessible: true }]) {
      expect(() => parseFloor(bad)).toThrow(PlatformInputError);
    }
  });

  it("validates levels, grades and units, including optional identifiers", () => {
    expect(parseLevel({ code: "PRIM", name: "Primaria", position: 1 })).toMatchObject({ position: 1 });
    expect(() => parseLevel({ code: "P", name: "P", position: -1 })).toThrow(PlatformInputError);
    expect(() => parseLevel({ code: "P", name: "P", position: 1001 })).toThrow(PlatformInputError);
    expect(parseGrade({ code: "1", name: "Primero", position: 1, programId: null }).programId).toBeNull();
    expect(parseGrade({ code: "1", name: "Primero", position: 1, programId: id }).programId).toBe(id);
    expect(() => parseGrade({ code: "1", name: "x", position: 1, programId: "nope" })).toThrow(PlatformInputError);
    expect(() => parseGrade({ code: "1", name: "x", position: 1 })).toThrow(PlatformInputError);
    expect(parseUnit({ code: "F", name: "Facultad", parentId: null }).parentId).toBeNull();
    expect(() => parseUnit({ code: "F", name: "Facultad", parentId: undefined })).toThrow(PlatformInputError);
  });

  it("validates weekly blocks as half-open local intervals", () => {
    expect(parseBlock({ weekday: 1, start: "07:00", end: "07:50" })).toEqual({ weekday: 1, start: "07:00", end: "07:50" });
    expect(parseBlock({ weekday: 7, start: "07:00:00", end: "07:00:30" }).weekday).toBe(7);
    for (const bad of [{ weekday: 0, start: "07:00", end: "08:00" }, { weekday: 8, start: "07:00", end: "08:00" },
      { weekday: 1, start: "08:00", end: "07:00" }, { weekday: 1, start: "07:00", end: "07:00" },
      { weekday: 1, start: "24:00", end: "25:00" }, { weekday: 1, start: "7:00", end: "08:00" }, { weekday: "1", start: "07:00", end: "08:00" }]) {
      expect(() => parseBlock(bad)).toThrow(PlatformInputError);
    }
  });

  it("validates dated exceptions against their kind", () => {
    const closure = { date: "2027-01-12", kind: "NO_CLASSES", reason: "Festivo", shiftId: null, blocks: [] };
    expect(parseCalendarException(closure)).toEqual(closure);
    const replace = { date: "2027-01-11", kind: "REPLACE", reason: "Junta", shiftId: id, blocks: [{ start: "09:00", end: "09:50" }] };
    expect(parseCalendarException(replace)).toEqual(replace);
    for (const bad of [
      { ...closure, date: "2027-02-30" }, { ...closure, kind: "OTHER" }, { ...closure, blocks: [{ start: "09:00", end: "09:50" }] },
      { ...replace, blocks: [] }, { ...replace, shiftId: null }, { ...replace, blocks: [{ start: "10:00", end: "09:00" }] },
      { ...replace, blocks: Array.from({ length: 31 }, () => ({ start: "09:00", end: "09:50" })) },
      { ...replace, blocks: [{ start: "09:00", end: "09:50", x: 1 }] }, { ...closure, reason: " " }, { ...closure, shiftId: undefined },
    ]) expect(() => parseCalendarException(bad)).toThrow(PlatformInputError);
  });

  it("parses activation requests and element kinds", () => {
    expect(parseActivation({ active: false })).toEqual({ active: false });
    expect(parseActivation({ active: true })).toEqual({ active: true });
    for (const bad of [{}, { active: "true" }, { active: null }, { active: 1 }, { active: true, x: 1 }, [], null, "x"])
      expect(() => parseActivation(bad)).toThrow(PlatformInputError);
    expect(parseCampusKind("buildings")).toBe("building");
    expect(parseCampusKind("shifts")).toBe("shift");
    expect(parseAcademicKind("grades")).toBe("grade");
    // Campuses are deliberately not deactivable here; catalog kinds are not campus kinds.
    for (const bad of ["campuses", "levels", "building", "__proto__", "constructor", "", 3, null])
      expect(() => parseCampusKind(bad)).toThrow(PlatformInputError);
    for (const bad of ["buildings", "campuses", "level", "toString", "", 3, undefined])
      expect(() => parseAcademicKind(bad)).toThrow(PlatformInputError);
  });

  it("parses element edits: code and name, or label and accessible for floors", () => {
    expect(parseElementEdit("building", { code: " A ", name: " Edificio " })).toEqual({ code: "A", name: "Edificio", accessible: null });
    expect(parseElementEdit("campus", { code: "N", name: "Norte" })).toEqual({ code: "N", name: "Norte", accessible: null });
    expect(parseElementEdit("floor", { label: " Planta baja ", accessible: true })).toEqual({ code: null, name: "Planta baja", accessible: true });
    for (const bad of [{}, { code: "A" }, { code: "A", name: "B", x: 1 }, { code: "", name: "B" }, { code: "A", name: " " }, { code: 1, name: "B" },
      { code: "A".repeat(41), name: "B" }, { code: "A", name: "B".repeat(201) }, { code: "A", name: "B\n" }, { label: "x", accessible: true }, null, []])
      expect(() => parseElementEdit("unit", bad)).toThrow(PlatformInputError);
    for (const bad of [{ code: "A", name: "B" }, { label: "x" }, { label: "x", accessible: "yes" }, { label: "", accessible: true },
      { label: "x".repeat(101), accessible: true }, { label: "x", accessible: true, level: 2 }])
      expect(() => parseElementEdit("floor", bad)).toThrow(PlatformInputError);
  });

  it("parses F05 planning kinds, items and period status", () => {
    expect(parsePlanningKind("periods")).toBe("period");
    expect(parsePlanningKind("subjects")).toBe("subject");
    expect(parsePlanningKind("teachers")).toBe("teacher");
    for (const bad of ["period", "groups", "__proto__", "constructor", "", 1, null, undefined]) expect(() => parsePlanningKind(bad)).toThrow(PlatformInputError);
    expect(parsePlanningItem("subject", { code: " MAT ", name: " Matemática " })).toEqual({ code: "MAT", name: "Matemática", startDate: null, endDate: null });
    expect(() => parsePlanningItem("teacher", { code: "D", name: "x", startDate: "2027-01-01" })).toThrow(PlatformInputError);
    const period = { code: "2027-A", name: "Semestre", startDate: "2027-02-01", endDate: "2027-06-30" };
    expect(parsePlanningItem("period", period)).toEqual(period);
    expect(parsePlanningItem("period", { ...period, endDate: "2027-02-01" })).toEqual({ ...period, endDate: "2027-02-01" });
    for (const bad of [{ ...period, endDate: "2027-01-31" }, { ...period, startDate: "2027-02-30" }, { ...period, startDate: "1999-12-31" },
      { ...period, endDate: "2201-01-01" }, { ...period, startDate: undefined }, { code: "A", name: "B" }, { ...period, extra: 1 }, { ...period, startDate: 20270201 }, null, []])
      expect(() => parsePlanningItem("period", bad)).toThrow(PlatformInputError);
    for (const status of ["DRAFT", "ACTIVE", "ARCHIVED"]) expect(parsePeriodStatus({ status })).toEqual({ status });
    for (const bad of [{ status: "active" }, { status: "" }, {}, { status: "ACTIVE", x: 1 }, null]) expect(() => parsePeriodStatus(bad)).toThrow(PlatformInputError);
    expect(parsePlanningActivationKind("subject")).toBe("subject");
    expect(() => parsePlanningActivationKind("period")).toThrow(PlatformInputError);
  });

  it("parses F05 groups and curriculum with strict bounds", () => {
    const group = { periodId: id, gradeId: id, code: " 1A ", size: 30 };
    expect(parseGroup(group)).toEqual({ ...group, code: "1A" });
    for (const bad of [{ ...group, size: 0 }, { ...group, size: 1001 }, { ...group, size: 1.5 }, { ...group, size: "30" }, { ...group, periodId: "x" },
      { ...group, gradeId: null }, { ...group, code: " " }, { ...group, extra: 1 }, { code: "A", size: 3 }, null, []])
      expect(() => parseGroup(bad)).toThrow(PlatformInputError);
    expect(parseGroupEdit({ code: "B", size: 1 })).toEqual({ code: "B", size: 1 });
    for (const bad of [{ code: "B" }, { code: "B", size: 0 }, { code: "B", size: 5, periodId: id }, { size: 5 }]) expect(() => parseGroupEdit(bad)).toThrow(PlatformInputError);
    const entry = { gradeId: id, subjectId: id, sessionsPerWeek: 4, sessionMinutes: 50 };
    expect(parseCurriculum(entry)).toEqual(entry);
    expect(parseCurriculum({ ...entry, sessionsPerWeek: 20, sessionMinutes: 15 })).toBeTruthy();
    for (const bad of [{ ...entry, sessionsPerWeek: 0 }, { ...entry, sessionsPerWeek: 21 }, { ...entry, sessionMinutes: 14 }, { ...entry, sessionMinutes: 241 },
      { ...entry, sessionMinutes: 45.5 }, { ...entry, subjectId: "x" }, { gradeId: id }, { ...entry, extra: true }])
      expect(() => parseCurriculum(bad)).toThrow(PlatformInputError);
  });

  it("parses F05 assignments and joint sessions", () => {
    const other = "00000000-0000-4000-9000-000000000002";
    const assignment = { groupId: id, subjectId: id, teacherId: id };
    expect(parseAssignment(assignment)).toEqual(assignment);
    for (const bad of [{ groupId: id, subjectId: id }, { ...assignment, teacherId: "x" }, { ...assignment, extra: 1 }, { ...assignment, groupId: null }, null, []])
      expect(() => parseAssignment(bad)).toThrow(PlatformInputError);
    const joint = { periodId: id, subjectId: id, teacherId: id, code: " TC ", groupIds: [id, other] };
    expect(parseJointSession(joint)).toEqual({ ...joint, code: "TC" });
    for (const bad of [{ ...joint, groupIds: [id] }, { ...joint, groupIds: [id, id] }, { ...joint, groupIds: [id, "x"] }, { ...joint, groupIds: "a" },
      { ...joint, groupIds: Array.from({ length: 21 }, (_, i) => `00000000-0000-4000-9000-${String(i + 10).padStart(12, "0")}`) }, { ...joint, code: "" }, { ...joint, extra: 1 }, { ...joint, periodId: undefined }])
      expect(() => parseJointSession(bad)).toThrow(PlatformInputError);
  });

  it("parses F05 teacher availability windows and exceptions", () => {
    expect(parseAvailabilityKind("windows")).toBe("window");
    expect(parseAvailabilityKind("exceptions")).toBe("exception");
    for (const bad of ["window", "groups", "__proto__", "", null, 1]) expect(() => parseAvailabilityKind(bad)).toThrow(PlatformInputError);
    expect(parseTeacherWindow({ weekday: 1, start: "08:00", end: "12:30:00" })).toEqual({ weekday: 1, start: "08:00", end: "12:30:00" });
    for (const bad of [{ weekday: 0, start: "08:00", end: "09:00" }, { weekday: 8, start: "08:00", end: "09:00" }, { weekday: 1.5, start: "08:00", end: "09:00" },
      { weekday: 1, start: "09:00", end: "08:00" }, { weekday: 1, start: "09:00", end: "09:00" }, { weekday: 1, start: "8:00", end: "09:00" },
      { weekday: 1, start: "24:00", end: "25:00" }, { weekday: 1, start: "08:00" }, { weekday: 1, start: "08:00", end: "09:00", x: 1 }, null])
      expect(() => parseTeacherWindow(bad)).toThrow(PlatformInputError);
    expect(parseTeacherException({ date: "2027-03-01", kind: "UNAVAILABLE", reason: " Congreso ", windows: [] }))
      .toEqual({ date: "2027-03-01", kind: "UNAVAILABLE", reason: "Congreso", windows: [] });
    const replace = { date: "2027-03-08", kind: "REPLACE", reason: "Medio día", windows: [{ start: "08:00", end: "10:00" }] };
    expect(parseTeacherException(replace)).toEqual(replace);
    for (const bad of [{ ...replace, windows: [] }, { ...replace, kind: "UNAVAILABLE" }, { ...replace, kind: "OTHER" }, { ...replace, date: "2027-02-30" }, { ...replace, reason: " " },
      { ...replace, windows: [{ start: "10:00", end: "08:00" }] }, { ...replace, windows: [{ start: "08:00" }] }, { ...replace, windows: "x" }, { ...replace, extra: 1 },
      { ...replace, windows: Array.from({ length: 21 }, () => ({ start: "08:00", end: "09:00" })) }, { ...replace, windows: [{ start: "08:00", end: "09:00", x: 1 }] }])
      expect(() => parseTeacherException(bad)).toThrow(PlatformInputError);
  });

  it("parses consecutive blocks between 1 and 3", () => {
    for (const blocks of [1, 2, 3]) expect(parseCurriculumBlocks({ blocks })).toEqual({ blocks });
    for (const bad of [{ blocks: 0 }, { blocks: 4 }, { blocks: 1.5 }, { blocks: "2" }, { blocks: 2, x: 1 }, {}, null, []]) expect(() => parseCurriculumBlocks(bad)).toThrow(PlatformInputError);
  });

  it("parses spaces with positive capacity, a known kind and a boolean accessibility indicator", () => {
    const space = { floorId: id, code: " LAB1 ", name: " Laboratorio ", kind: "LABORATORY", capacity: 30, accessible: true };
    expect(parseSpace(space)).toEqual({ floorId: id, code: "LAB1", name: "Laboratorio", kind: "LABORATORY", capacity: 30, accessible: true });
    for (const bad of [{ ...space, capacity: 0 }, { ...space, capacity: 10001 }, { ...space, capacity: 1.5 }, { ...space, kind: "GYM" }, { ...space, accessible: "yes" },
      { ...space, floorId: "x" }, { ...space, extra: 1 }, { ...space, code: " " }, { ...space, name: undefined }, null, []])
      expect(() => parseSpace(bad)).toThrow(PlatformInputError);
    expect(parseSpaceEdit({ name: "Aula", kind: "CLASSROOM", capacity: 40, accessible: false })).toEqual({ name: "Aula", kind: "CLASSROOM", capacity: 40, accessible: false });
    expect(() => parseSpaceEdit({ name: "Aula", kind: "CLASSROOM", capacity: 40 })).toThrow(PlatformInputError);
    expect(() => parseSpaceEdit({ name: "Aula", kind: "CLASSROOM", capacity: 40, accessible: false, code: "X" })).toThrow(PlatformInputError);
  });

  it("parses equipment quantities, space windows and group needs", () => {
    expect(parseEquipmentQuantity({ quantity: 0 })).toEqual({ quantity: 0 });
    for (const bad of [{ quantity: -1 }, { quantity: 10001 }, { quantity: "3" }, {}, { quantity: 1, x: 1 }]) expect(() => parseEquipmentQuantity(bad)).toThrow(PlatformInputError);
    expect(parseSpaceWindow({ weekday: 3, start: "08:00", end: "09:30" })).toEqual({ weekday: 3, start: "08:00", end: "09:30" });
    for (const bad of [{ weekday: 8, start: "08:00", end: "09:00" }, { weekday: 1, start: "09:00", end: "09:00" }, { weekday: 1, start: "10:00", end: "09:00" }, { weekday: 1, start: "8:00", end: "09:00" }])
      expect(() => parseSpaceWindow(bad)).toThrow(PlatformInputError);
    expect(parseGroupNeed({ requiresAccessible: true })).toEqual({ requiresAccessible: true });
    for (const bad of [{ requiresAccessible: "true" }, {}, { requiresAccessible: true, diagnosis: "x" }]) expect(() => parseGroupNeed(bad)).toThrow(PlatformInputError);
    expect(parseLock({ locked: false })).toEqual({ locked: false });
    expect(() => parseLock({ locked: 1 })).toThrow(PlatformInputError);
    expect(parseSpaceAssignment({ groupId: id, subjectId: id, spaceId: id })).toEqual({ groupId: id, subjectId: id, spaceId: id });
    expect(() => parseSpaceAssignment({ groupId: id, subjectId: id })).toThrow(PlatformInputError);
  });

  it("parses reservations: ISO instants with end after start, blocks never carry seats", () => {
    const base = { start: "2027-03-01T08:00:00Z", end: "2027-03-01T10:00:00-05:00", label: " Informática ", kind: "RESERVATION", seats: null };
    expect(parseReservation(base)).toEqual({ start: "2027-03-01T08:00:00.000Z", end: "2027-03-01T15:00:00.000Z", label: "Informática", kind: "RESERVATION", seats: null });
    expect(parseReservation({ ...base, seats: 10 }).seats).toBe(10);
    expect(parseReservation({ start: base.start, end: "2027-03-01T09:00:00Z", label: "Mantenimiento", kind: "BLOCK", seats: null }).seats).toBeNull();
    for (const bad of [{ ...base, end: "2027-03-01T08:00:00Z" }, { ...base, end: "2027-03-01T07:00:00Z" }, { ...base, start: "2027-03-01" }, { ...base, start: "mañana" },
      { ...base, end: "2027-13-01T10:00:00Z" }, { ...base, kind: "BLOCK", seats: 3 }, { ...base, seats: 0 }, { ...base, kind: "OTHER" }, { ...base, label: " " }, { ...base, extra: 1 }])
      expect(() => parseReservation(bad)).toThrow(PlatformInputError);
  });

  it("parses usage rules: known kind, optional preferred floor and unique equipment", () => {
    const equipment = [{ equipmentId: id, quantity: 25 }];
    expect(parseSpaceRule({ kind: "LABORATORY", preferredFloor: 1, equipment })).toEqual({ kind: "LABORATORY", preferredFloor: 1, equipment });
    expect(parseSpaceRule({ kind: "CLASSROOM", preferredFloor: null, equipment: [] })).toEqual({ kind: "CLASSROOM", preferredFloor: null, equipment: [] });
    for (const bad of [{ kind: "GYM", preferredFloor: null, equipment: [] }, { kind: "CLASSROOM", preferredFloor: null }, { kind: "CLASSROOM", equipment: [] }, { kind: "CLASSROOM", preferredFloor: null, equipment: [{ equipmentId: id, quantity: 0 }] },
      { kind: "CLASSROOM", preferredFloor: null, equipment: [...equipment, ...equipment] }, { kind: "CLASSROOM", preferredFloor: null, equipment: [{ equipmentId: "x", quantity: 1 }] }, { kind: "CLASSROOM", preferredFloor: 300, equipment: [] },
      { kind: "CLASSROOM", preferredFloor: null, equipment: Array.from({ length: 21 }, (_, index) => ({ equipmentId: `00000000-0000-4000-9000-${String(index).padStart(12, "0")}`, quantity: 1 })) },
      { kind: "CLASSROOM", preferredFloor: null, equipment: [{ equipmentId: id, quantity: 1, x: 1 }] }])
      expect(() => parseSpaceRule(bad)).toThrow(PlatformInputError);
  });

  it("F07 job parameters are bounded and exact; actions take an empty object", () => {
    const ok = { timeLimitSeconds: 30, seed: 7, requireComplete: true };
    expect(parseSchedulingJob(ok)).toEqual(ok);
    expect(parseSchedulingJob({ ...ok, timeLimitSeconds: 300, seed: 0 }).timeLimitSeconds).toBe(300);
    for (const bad of [{ ...ok, timeLimitSeconds: 0 }, { ...ok, timeLimitSeconds: 301 }, { ...ok, timeLimitSeconds: 1.5 }, { ...ok, seed: -1 }, { ...ok, seed: 2147483648 },
      { ...ok, requireComplete: "yes" }, { ...ok, requireComplete: 1 }, { timeLimitSeconds: 5, seed: 1 }, { ...ok, extra: 1 }, null, []])
      expect(() => parseSchedulingJob(bad)).toThrow(PlatformInputError);
    expect(parseEmpty({})).toEqual({});
    for (const bad of [{ a: 1 }, null, [], "x"]) expect(() => parseEmpty(bad)).toThrow(PlatformInputError);
  });

  it("F08 parses version names, revisions, edits and optional filters strictly", () => {
    expect(parseVersionName({ name: "  Propuesta 1 " })).toEqual({ name: "Propuesta 1" });
    for (const bad of [{}, { name: " " }, { name: "x".repeat(201) }, { name: "a", extra: 1 }, null]) expect(() => parseVersionName(bad)).toThrow(PlatformInputError);
    expect(parseRevision({ expectedRevision: 3 })).toEqual({ expectedRevision: 3 });
    for (const bad of [{}, { expectedRevision: 0 }, { expectedRevision: 1.5 }, { expectedRevision: "1" }, { expectedRevision: 1, x: 1 }]) expect(() => parseRevision(bad)).toThrow(PlatformInputError);
    const edits = [
      { op: "place", requirementId: "g:s", occurrence: 0, blockIds: ["b1", "b2"], spaceId: id },
      { op: "move", requirementId: "g:s", occurrence: 1, blockIds: ["b3"], spaceId: id },
      { op: "remove", requirementId: "g:s", occurrence: 2 },
      { op: "lock", requirementId: "g:s", occurrence: 3, locked: true },
    ];
    expect(parseScheduleEdits({ expectedRevision: 2, edits }).edits).toEqual(edits);
    const bad: unknown[] = [
      { expectedRevision: 2, edits: [] }, { expectedRevision: 2, edits: Array.from({ length: 201 }, () => edits[2]) }, { expectedRevision: 2 }, { edits },
      { expectedRevision: 2, edits: [{ op: "explode" }] }, { expectedRevision: 2, edits: [{ ...edits[0], blockIds: [] }] }, { expectedRevision: 2, edits: [{ ...edits[0], blockIds: Array(7).fill("b") }] },
      { expectedRevision: 2, edits: [{ ...edits[0], spaceId: "x" }] }, { expectedRevision: 2, edits: [{ ...edits[2], extra: 1 }] }, { expectedRevision: 2, edits: [{ ...edits[3], locked: "yes" }] },
      { expectedRevision: 2, edits: [{ ...edits[2], occurrence: -1 }] }, { expectedRevision: 2, edits: ["x"] }, { expectedRevision: 2, edits: [null] }, { expectedRevision: 2, edits, x: 1 },
    ];
    for (const item of bad) expect(() => parseScheduleEdits(item)).toThrow(PlatformInputError);
    expect(parsePublishedFilters({})).toEqual({});
    expect(parsePublishedFilters({ groupId: id, shiftId: id })).toEqual({ groupId: id, shiftId: id });
    for (const item of [{ groupId: "x" }, { teacherId: 5 }, { programId: "" }]) expect(() => parsePublishedFilters(item)).toThrow(PlatformInputError);
  });

  it("F10 portal links need an explicit kind, target and bounded validity", () => {
    const target = "11111111-1111-4111-8111-111111111111";
    expect(parsePortalShare({ kind: "group", targetId: target, showTeacher: true, showSpace: false, days: 30 })).toMatchObject({ kind: "group", targetId: target, days: 30 });
    expect(parsePortalShare({ kind: "teacher", targetId: target, showTeacher: false, showSpace: true, days: 180 })).toMatchObject({ kind: "teacher", days: 180 });
    const ok = { kind: "group", targetId: target, showTeacher: false, showSpace: false, days: 1 };
    for (const bad of [{ ...ok, kind: "student" }, { ...ok, targetId: "x" }, { ...ok, days: 0 }, { ...ok, days: 181 }, { ...ok, days: 1.5 }, { ...ok, showSpace: "yes" }, { ...ok, extra: 1 }, null, "x"])
      expect(() => parsePortalShare(bad)).toThrow(PlatformInputError);
  });
});
