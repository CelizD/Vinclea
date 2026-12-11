import {
  Body, ConflictException, Controller, ForbiddenException, Get, Header, Headers, HttpCode, HttpException, Inject, NotFoundException, Optional,
  Param, Patch, Put, Post, Query, Req, Res, StreamableFile, UnprocessableEntityException, ServiceUnavailableException, UnauthorizedException,
} from "@nestjs/common";
import { createIdentityLookup, createOidcTransactionStore, createSessionStore, findAuthorizedCampus, PrismaClient, readPlatformCatalog, editPlatformInstitution, changePlatformInstitutionStatus, createPlatformPlanVersion, createPlatformSubscription, readPlatformSubscriptions, readPlatformAudit, recordPlatformDenial, type PlatformOperation, onboardInstitution, enrollInvitedIdentity, acceptInstitutionInvitation, manageInstitutionInvitation, createCampusBuilding, createCampusFloor, createAcademicLevel, createAcademicProgram, createAcademicGrade, createAcademicUnit, createCampusShift, createScheduleBlock, createCalendarException, readMyStructureScope, readCampusStructure, readAcademicCatalog, createInstitutionCampus, setStructureActive, updateStructureElement, readStructureAudit, type PlanningKind, createPlanningItem, updatePlanningItem, setPlanningActive, setPeriodStatus, readAcademicPlanning, createAcademicGroup, updateAcademicGroup, setAcademicGroupActive, readAcademicGroups, setCurriculumEntry, setCurriculumActive, readCurriculum, setTeachingAssignment, setAssignmentActive, createJointSession, setJointSessionActive, readTeachingPlan, addTeacherWindow, addTeacherException, setTeacherAvailabilityActive, readTeacherAvailability, setCurriculumBlocks, readSessionRequirements, suggestTeachingAssignments, createSpace, updateSpace, setSpaceActive, createEquipmentType, setEquipmentActive, setSpaceEquipment, addSpaceWindow, setSpaceWindowActive, createSpaceReservation, cancelSpaceReservation, setCurriculumSpaceRule, setGroupSpaceNeed, setSpaceAssignment, setSpaceAssignmentLock, setSpaceAssignmentActive, readSpaces, readSpaceRules, readSpacePlan, createSchedulingSnapshot, readSchedulingSnapshots, readSchedulingSnapshot, createSchedulingJob, cancelSchedulingJob, readSchedulingJobs, readSchedulingJob, createScheduleVersion, forkScheduleVersion, editScheduleVersion, discardScheduleVersion, publishScheduleVersion, readScheduleVersions, readScheduleVersion, readScheduleVersionForValidation, compareScheduleVersions, readPublishedSchedule, previewImportBatch, confirmImportBatch, readImportBatches, readSpaceOccupancy, createPortalShare, revokePortalShare, readPortalShares, readPublicSchedule, transitionSubscription, recordSubscriptionPayment, applySubscriptionLapse, readSubscriptionHistory, readMySubscription, exportInstitutionData } from "@vinclea/database";
import { allowsBrowserMutation } from "./csrf";
import { resolveIdentity } from "./resolve-identity";
import { authenticateToken } from "./introspection";
import { createBrowserOidc, OIDC_COOKIE } from "./oidc";
import { createHash, randomBytes } from "node:crypto";
import { SESSION_COOKIE, clearSessionCookie, sessionDigest } from "./session-policy";
import { createSessionService } from "./session-service";

type HeaderWriter = { setHeader(name: string, value: string): void };
type RedirectResponse = {
  setHeader(name: string, value: string | string[]): void;
  redirect(status: number, location: string): void;
};
import { parseElementEdit, parseActivation, parseAcademicKind, parseCampusKind, parseCodeName, parseFloor, parseLevel, parseGrade, parseUnit, parseBlock, parseCalendarException, parsePlanningKind, parsePlanningItem, parsePeriodStatus, parsePlanningActivationKind, parseGroup, parseGroupEdit, parseCurriculum, parseAssignment, parseJointSession, parseAvailabilityKind, parseTeacherWindow, parseTeacherException, parseCurriculumBlocks, parseSpace, parseSpaceEdit, parseEquipmentQuantity, parseSpaceWindow, parseReservation, parseSpaceRule, parseGroupNeed, parseSpaceAssignment, parseLock, parseSchedulingJob, parseEmpty, parseVersionName, parseRevision, parseScheduleEdits, parsePublishedFilters, parseImportKind, parseImportBody, parseReportFormat, type ReportFormat, parsePortalShare } from "../structure/input";
import { reportToCsv } from "../reports/csv";
import { reportToXlsx, templateToXlsx } from "../reports/xlsx";
import { reportToPdf } from "../reports/pdf";
import { occupancyReport, scheduleReport, type OccupancyDoc, type PublishedDoc, type Report } from "../reports/table";
import { ImportFileError, importTemplateRows, parseImportCsv, type ImportRow } from "../imports/csv";
import type { TenantQuota } from "../security/tenant-quota";
import { createSchedulingRunner } from "../scheduling/runner";
import { applyEdits, EditError, type Placement } from "../scheduling/edits";
import { parseInstitutionId, parsePage, parseIdempotencyKey, parseInstitutionEdit, parseStatusChange, parseOnboarding, parseNewPlanVersion, parseNewSubscription, parseSubscriptionTransition, parseSubscriptionPayment, parseLapse, parseAuditCursor, parseInvitationAction, PlatformInputError, record } from "../platform/input";
const AUTH = Symbol("auth");
export const TENANT_QUOTA = Symbol("tenant-quota");
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SECRET = /^[A-Za-z0-9_-]{43}$/;

function readSessionCookie(cookie: string | undefined, name = SESSION_COOKIE): string | undefined {
  const prefix = name + "=";
  const matches = cookie?.split(";").map((part) => part.trim()).filter((part) => part.startsWith(prefix));
  const secret = matches?.length === 1 ? matches[0].slice(prefix.length) : undefined;
  return secret && SECRET.test(secret) ? secret : undefined;
}

function oidcCookie(secret = "") {
  return `${OIDC_COOKIE}=${secret}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${secret ? 300 : 0}`;
}

export function createAuthRuntime(env = process.env, request: typeof fetch = fetch) {
  if (env.VINCLEA_AUTH_ENABLED !== "true") return null;
  const required = (name: string) => {
    const value = env[name];
    if (!value?.trim()) throw new Error(`Missing configuration: ${name}`);
    return value;
  };
  const origin = required("VINCLEA_BROWSER_ORIGIN");
  if (!allowsBrowserMutation(origin, origin)) throw new Error("Invalid VINCLEA_BROWSER_ORIGIN");
  const config = {
    endpoint: required("OIDC_INTROSPECTION_URL"),
    issuer: required("OIDC_ISSUER"),
    audience: required("OIDC_AUDIENCE"),
    clientId: required("OIDC_INTROSPECTION_CLIENT_ID"),
    clientSecret: required("OIDC_INTROSPECTION_CLIENT_SECRET"),
  };
  const authClient = new PrismaClient({ datasourceUrl: required("AUTH_DATABASE_URL") });
  const runtimeClient = new PrismaClient({ datasourceUrl: required("RUNTIME_DATABASE_URL") });
  const lookup = createIdentityLookup(authClient);
  const oidc = createBrowserOidc({
    origin,
    issuer: config.issuer,
    clientId: required("OIDC_BROWSER_CLIENT_ID"),
    clientSecret: required("OIDC_BROWSER_CLIENT_SECRET"),
  }, createOidcTransactionStore(authClient), request);
  const schedulerUrl = env.SCHEDULER_URL?.trim(), schedulerToken = env.SCHEDULER_TOKEN?.trim();
  const scheduler = createSchedulingRunner(authClient, schedulerUrl && schedulerToken ? { url: schedulerUrl, token: schedulerToken } : null, request);
  // F13: readiness answers only booleans; a database failure never exposes its message.
  const ready = async () => {
    const probe = (client: PrismaClient) => client.$queryRaw`SELECT 1`.then(() => true, () => false);
    const [auth, runtime] = await Promise.all([probe(authClient), probe(runtimeClient)]);
    return { database: auth && runtime, scheduler: schedulerUrl && schedulerToken ? "configured" : "not_configured" };
  };
  return {
    origin,
    ready,
    oidc,
    scheduler,
    sessions: createSessionService(createSessionStore(authClient)),
    identify: (token: string, expectedSubject: string) =>
      resolveIdentity(token, config, (issuer, subject) =>
        subject === expectedSubject
          ? lookup(issuer, subject)
          : Promise.resolve(null), request),
    enroll: async (token: string, subject: string, email: string) => {
      const identity = await authenticateToken(token, config, request);
      if (!identity || identity.subject !== subject) return null;
      const userId = await enrollInvitedIdentity(authClient, identity.issuer, subject, email);
      return userId ? { userId, expiresAt: identity.expiresAt } : null;
    },
    onboard: (secret: string, input: ReturnType<typeof parseOnboarding>, key: string) =>
      onboardInstitution(authClient, sessionDigest(secret), input, key),
    manageInvitation: (secret: string, id: string, action: ReturnType<typeof parseInvitationAction>, key: string) =>
      manageInstitutionInvitation(authClient, sessionDigest(secret), id, action, key),
    acceptInvitation: (secret: string, id: string) =>
      acceptInstitutionInvitation(authClient, sessionDigest(secret), id),
    findCampus: (userId: string, tenantId: string, campusId: string) =>
      findAuthorizedCampus(runtimeClient, userId, tenantId, campusId),
    readPlatform: (secret: string, catalog: "tenants" | "plans" | "subscriptions", cursor: string | null, limit: number) =>
      catalog === "subscriptions"
        ? readPlatformSubscriptions(authClient, sessionDigest(secret), cursor, limit)
        : readPlatformCatalog(authClient, sessionDigest(secret), catalog, cursor, limit),
    readAudit: (secret: string, cursor: { at: string; id: string } | null, limit: number) =>
      readPlatformAudit(authClient, sessionDigest(secret), cursor, limit),
    createSubscription: (secret: string, input: ReturnType<typeof parseNewSubscription>, requestKey: string) =>
      createPlatformSubscription(authClient, sessionDigest(secret), input, requestKey),
    transitionSubscription: (secret: string, id: string, input: ReturnType<typeof parseSubscriptionTransition>, requestKey: string) =>
      transitionSubscription(authClient, sessionDigest(secret), id, input, requestKey),
    recordPayment: (secret: string, id: string, input: ReturnType<typeof parseSubscriptionPayment>) => recordSubscriptionPayment(authClient, sessionDigest(secret), id, input),
    applyLapse: (secret: string, asOf: string, requestKey: string) => applySubscriptionLapse(authClient, sessionDigest(secret), asOf, requestKey),
    subscriptionHistory: (secret: string, id: string) => readSubscriptionHistory(authClient, sessionDigest(secret), id),
    editInstitution: (secret: string, id: string, name: string, requestKey: string) =>
      editPlatformInstitution(authClient, sessionDigest(secret), id, name, requestKey),
    changeInstitutionStatus: (secret: string, id: string, status: "ACTIVE" | "SUSPENDED", requestKey: string) =>
      changePlatformInstitutionStatus(authClient, sessionDigest(secret), id, status, requestKey),
    createPlanVersion: (secret: string, plan: ReturnType<typeof parseNewPlanVersion>, requestKey: string) =>
      createPlatformPlanVersion(authClient, sessionDigest(secret), plan, requestKey),
    recordDenial: (secret: string, operation: PlatformOperation, target: string | null, reason: "permission" | "origin") =>
      recordPlatformDenial(authClient, sessionDigest(secret), operation, target, reason),
    structure: {
      scope: (secret: string) => readMyStructureScope(authClient, sessionDigest(secret)),
      campus: (secret: string, t: string, campus: string) => readCampusStructure(authClient, sessionDigest(secret), t, campus),
      catalog: (secret: string, t: string) => readAcademicCatalog(authClient, sessionDigest(secret), t),
      createCampus: (secret: string, t: string, input: ReturnType<typeof parseCodeName>, key: string) =>
        createInstitutionCampus(authClient, sessionDigest(secret), t, input, key),
      building: (secret: string, t: string, campus: string, input: ReturnType<typeof parseCodeName>, key: string) =>
        createCampusBuilding(authClient, sessionDigest(secret), t, campus, input, key),
      floor: (secret: string, t: string, campus: string, building: string, input: ReturnType<typeof parseFloor>, key: string) =>
        createCampusFloor(authClient, sessionDigest(secret), t, campus, building, input, key),
      level: (secret: string, t: string, input: ReturnType<typeof parseLevel>, key: string) =>
        createAcademicLevel(authClient, sessionDigest(secret), t, input, key),
      program: (secret: string, t: string, level: string, input: ReturnType<typeof parseCodeName>, key: string) =>
        createAcademicProgram(authClient, sessionDigest(secret), t, level, input, key),
      grade: (secret: string, t: string, level: string, input: ReturnType<typeof parseGrade>, key: string) =>
        createAcademicGrade(authClient, sessionDigest(secret), t, level, input.programId, input, key),
      unit: (secret: string, t: string, campus: string, input: ReturnType<typeof parseUnit>, key: string) =>
        createAcademicUnit(authClient, sessionDigest(secret), t, campus, input.parentId, input, key),
      shift: (secret: string, t: string, campus: string, input: ReturnType<typeof parseCodeName>, key: string) =>
        createCampusShift(authClient, sessionDigest(secret), t, campus, input, key),
      block: (secret: string, t: string, campus: string, shift: string, input: ReturnType<typeof parseBlock>, key: string) =>
        createScheduleBlock(authClient, sessionDigest(secret), t, campus, shift, input, key),
      exception: (secret: string, t: string, campus: string, input: ReturnType<typeof parseCalendarException>, key: string) =>
        createCalendarException(authClient, sessionDigest(secret), t, campus, input.shiftId, input, key),
      audit: (secret: string, t: string, cursor: { at: string; id: string } | null, size: number) =>
        readStructureAudit(authClient, sessionDigest(secret), t, cursor, size),
      edit: (secret: string, t: string, campus: string | null, kind: Parameters<typeof updateStructureElement>[4], element: string, input: ReturnType<typeof parseElementEdit>, key: string) =>
        updateStructureElement(authClient, sessionDigest(secret), t, campus, kind, element, input, key),
      groups: (secret: string, t: string, campus: string) => readAcademicGroups(authClient, sessionDigest(secret), t, campus),
      groupCreate: (secret: string, t: string, campus: string, input: ReturnType<typeof parseGroup>, key: string) =>
        createAcademicGroup(authClient, sessionDigest(secret), t, campus, input, key),
      groupUpdate: (secret: string, t: string, campus: string, group: string, input: ReturnType<typeof parseGroupEdit>, key: string) =>
        updateAcademicGroup(authClient, sessionDigest(secret), t, campus, group, input, key),
      groupActive: (secret: string, t: string, campus: string, group: string, active: boolean, key: string) =>
        setAcademicGroupActive(authClient, sessionDigest(secret), t, campus, group, active, key),
      teachingPlan: (secret: string, t: string, campus: string) => readTeachingPlan(authClient, sessionDigest(secret), t, campus),
      assignmentSet: (secret: string, t: string, campus: string, input: ReturnType<typeof parseAssignment>, key: string) =>
        setTeachingAssignment(authClient, sessionDigest(secret), t, campus, input, key),
      assignmentActive: (secret: string, t: string, campus: string, assignment: string, active: boolean, key: string) =>
        setAssignmentActive(authClient, sessionDigest(secret), t, campus, assignment, active, key),
      jointCreate: (secret: string, t: string, campus: string, input: ReturnType<typeof parseJointSession>, key: string) =>
        createJointSession(authClient, sessionDigest(secret), t, campus, input, key),
      jointActive: (secret: string, t: string, campus: string, joint: string, active: boolean, key: string) =>
        setJointSessionActive(authClient, sessionDigest(secret), t, campus, joint, active, key),
      availability: (secret: string, t: string, teacher: string, period: string) => readTeacherAvailability(authClient, sessionDigest(secret), t, teacher, period),
      availabilityWindow: (secret: string, t: string, teacher: string, period: string, input: ReturnType<typeof parseTeacherWindow>, key: string) =>
        addTeacherWindow(authClient, sessionDigest(secret), t, teacher, period, input, key),
      availabilityException: (secret: string, t: string, teacher: string, period: string, input: ReturnType<typeof parseTeacherException>, key: string) =>
        addTeacherException(authClient, sessionDigest(secret), t, teacher, period, input, key),
      availabilityActive: (secret: string, t: string, kind: "window" | "exception", item: string, active: boolean, key: string) =>
        setTeacherAvailabilityActive(authClient, sessionDigest(secret), t, kind, item, active, key),
      suggestions: (secret: string, t: string, campus: string, period: string) => suggestTeachingAssignments(authClient, sessionDigest(secret), t, campus, period),
      spaces: (secret: string, t: string, campus: string) => readSpaces(authClient, sessionDigest(secret), t, campus),
      spaceCreate: (secret: string, t: string, campus: string, input: ReturnType<typeof parseSpace>, key: string) => createSpace(authClient, sessionDigest(secret), t, campus, input, key),
      spaceUpdate: (secret: string, t: string, campus: string, space: string, input: ReturnType<typeof parseSpaceEdit>, key: string) => updateSpace(authClient, sessionDigest(secret), t, campus, space, input, key),
      spaceActive: (secret: string, t: string, campus: string, space: string, active: boolean, key: string) => setSpaceActive(authClient, sessionDigest(secret), t, campus, space, active, key),
      equipmentCreate: (secret: string, t: string, input: ReturnType<typeof parseCodeName>, key: string) => createEquipmentType(authClient, sessionDigest(secret), t, input, key),
      equipmentActive: (secret: string, t: string, equipment: string, active: boolean, key: string) => setEquipmentActive(authClient, sessionDigest(secret), t, equipment, active, key),
      spaceEquipment: (secret: string, t: string, campus: string, space: string, equipment: string, quantity: number, key: string) => setSpaceEquipment(authClient, sessionDigest(secret), t, campus, space, equipment, quantity, key),
      spaceWindow: (secret: string, t: string, campus: string, space: string, input: ReturnType<typeof parseSpaceWindow>, key: string) => addSpaceWindow(authClient, sessionDigest(secret), t, campus, space, input, key),
      spaceWindowActive: (secret: string, t: string, campus: string, window: string, active: boolean, key: string) => setSpaceWindowActive(authClient, sessionDigest(secret), t, campus, window, active, key),
      reservationCreate: (secret: string, t: string, campus: string, space: string, input: ReturnType<typeof parseReservation>, key: string) => createSpaceReservation(authClient, sessionDigest(secret), t, campus, space, input, key),
      reservationCancel: (secret: string, t: string, campus: string, reservation: string, key: string) => cancelSpaceReservation(authClient, sessionDigest(secret), t, campus, reservation, key),
      spaceRules: (secret: string, t: string) => readSpaceRules(authClient, sessionDigest(secret), t),
      spaceRuleSet: (secret: string, t: string, entry: string, input: ReturnType<typeof parseSpaceRule>, key: string) => setCurriculumSpaceRule(authClient, sessionDigest(secret), t, entry, input, key),
      groupNeed: (secret: string, t: string, campus: string, group: string, requiresAccessible: boolean, key: string) => setGroupSpaceNeed(authClient, sessionDigest(secret), t, campus, group, requiresAccessible, key),
      spacePlan: (secret: string, t: string, campus: string, period: string) => readSpacePlan(authClient, sessionDigest(secret), t, campus, period),
      spaceAssign: (secret: string, t: string, campus: string, input: ReturnType<typeof parseSpaceAssignment>, key: string) => setSpaceAssignment(authClient, sessionDigest(secret), t, campus, input, key),
      spaceAssignLock: (secret: string, t: string, campus: string, assignment: string, locked: boolean, key: string) => setSpaceAssignmentLock(authClient, sessionDigest(secret), t, campus, assignment, locked, key),
      spaceAssignActive: (secret: string, t: string, campus: string, assignment: string, active: boolean, key: string) => setSpaceAssignmentActive(authClient, sessionDigest(secret), t, campus, assignment, active, key),
      snapshotCreate: (secret: string, t: string, campus: string, period: string, key: string) => createSchedulingSnapshot(authClient, sessionDigest(secret), t, campus, period, key),
      snapshots: (secret: string, t: string, campus: string, period: string) => readSchedulingSnapshots(authClient, sessionDigest(secret), t, campus, period),
      snapshot: (secret: string, t: string, campus: string, snapshot: string) => readSchedulingSnapshot(authClient, sessionDigest(secret), t, campus, snapshot),
      jobCreate: (secret: string, t: string, campus: string, snapshot: string, input: ReturnType<typeof parseSchedulingJob>, key: string) => createSchedulingJob(authClient, sessionDigest(secret), t, campus, snapshot, input, key),
      jobCancel: (secret: string, t: string, campus: string, job: string, key: string) => cancelSchedulingJob(authClient, sessionDigest(secret), t, campus, job, key),
      jobs: (secret: string, t: string, campus: string, period: string) => readSchedulingJobs(authClient, sessionDigest(secret), t, campus, period),
      job: (secret: string, t: string, campus: string, job: string) => readSchedulingJob(authClient, sessionDigest(secret), t, campus, job),
      versions: (secret: string, t: string, campus: string, period: string) => readScheduleVersions(authClient, sessionDigest(secret), t, campus, period),
      version: (secret: string, t: string, campus: string, version: string) => readScheduleVersion(authClient, sessionDigest(secret), t, campus, version),
      versionWork: (secret: string, t: string, campus: string, version: string) => readScheduleVersionForValidation(authClient, sessionDigest(secret), t, campus, version),
      versionCreate: (secret: string, t: string, campus: string, job: string, name: string, key: string) => createScheduleVersion(authClient, sessionDigest(secret), t, campus, job, name, key),
      versionFork: (secret: string, t: string, campus: string, version: string, name: string, key: string) => forkScheduleVersion(authClient, sessionDigest(secret), t, campus, version, name, key),
      versionEdit: (secret: string, t: string, campus: string, version: string, revision: number, edits: unknown, verdict: unknown, key: string) =>
        editScheduleVersion(authClient, sessionDigest(secret), t, campus, version, revision, edits as never, verdict as never, key),
      versionDiscard: (secret: string, t: string, campus: string, version: string, revision: number, key: string) => discardScheduleVersion(authClient, sessionDigest(secret), t, campus, version, revision, key),
      versionPublish: (secret: string, t: string, campus: string, version: string, revision: number, verdict: unknown, key: string) =>
        publishScheduleVersion(authClient, sessionDigest(secret), t, campus, version, revision, verdict as never, key),
      versionCompare: (secret: string, t: string, campus: string, base: string, other: string) => compareScheduleVersions(authClient, sessionDigest(secret), t, campus, base, other),
      published: (secret: string, t: string, campus: string, period: string, filters: Parameters<typeof readPublishedSchedule>[5]) => readPublishedSchedule(authClient, sessionDigest(secret), t, campus, period, filters),
      requirements: (secret: string, t: string, campus: string, period: string) => readSessionRequirements(authClient, sessionDigest(secret), t, campus, period),
      curriculumBlocks: (secret: string, t: string, entry: string, blocks: number, key: string) =>
        setCurriculumBlocks(authClient, sessionDigest(secret), t, entry, blocks, key),
      curriculum: (secret: string, t: string) => readCurriculum(authClient, sessionDigest(secret), t),
      curriculumSet: (secret: string, t: string, input: ReturnType<typeof parseCurriculum>, key: string) =>
        setCurriculumEntry(authClient, sessionDigest(secret), t, input, key),
      curriculumActive: (secret: string, t: string, entry: string, active: boolean, key: string) =>
        setCurriculumActive(authClient, sessionDigest(secret), t, entry, active, key),
      portalShares: (secret: string, t: string, campus: string, period: string) => readPortalShares(authClient, sessionDigest(secret), t, campus, period),
      portalCreate: (secret: string, t: string, campus: string, period: string, input: ReturnType<typeof parsePortalShare>, secretDigest: string, key: string) =>
        createPortalShare(authClient, sessionDigest(secret), t, campus, period, input, secretDigest, key),
      exportData: (secret: string, t: string, key: string) => exportInstitutionData(authClient, sessionDigest(secret), t, key),
      portalRevoke: (secret: string, t: string, campus: string, share: string, key: string) => revokePortalShare(authClient, sessionDigest(secret), t, campus, share, key),
      publicSchedule: (secretDigest: string) => readPublicSchedule(authClient, secretDigest),
      mySubscription: (secret: string, t: string) => readMySubscription(authClient, sessionDigest(secret), t),
      occupancy: (secret: string, t: string, campus: string, period: string) => readSpaceOccupancy(authClient, sessionDigest(secret), t, campus, period),
      importPreview: (secret: string, t: string, kind: "subject" | "teacher", rows: ImportRow[], key: string) => previewImportBatch(authClient, sessionDigest(secret), t, kind, rows, key),
      importConfirm: (secret: string, t: string, batch: string, key: string) => confirmImportBatch(authClient, sessionDigest(secret), t, batch, key),
      importBatches: (secret: string, t: string) => readImportBatches(authClient, sessionDigest(secret), t),
      planning: (secret: string, t: string) => readAcademicPlanning(authClient, sessionDigest(secret), t),
      planningCreate: (secret: string, t: string, kind: PlanningKind, input: ReturnType<typeof parsePlanningItem>, key: string) =>
        createPlanningItem(authClient, sessionDigest(secret), t, kind, input, key),
      planningUpdate: (secret: string, t: string, kind: PlanningKind, item: string, input: ReturnType<typeof parsePlanningItem>, key: string) =>
        updatePlanningItem(authClient, sessionDigest(secret), t, kind, item, input, key),
      planningActive: (secret: string, t: string, kind: "subject" | "teacher", item: string, active: boolean, key: string) =>
        setPlanningActive(authClient, sessionDigest(secret), t, kind, item, active, key),
      periodStatus: (secret: string, t: string, period: string, status: "DRAFT" | "ACTIVE" | "ARCHIVED", key: string) =>
        setPeriodStatus(authClient, sessionDigest(secret), t, period, status, key),
      setActive: (secret: string, t: string, campus: string | null, kind: Parameters<typeof setStructureActive>[4], element: string, active: boolean, key: string) =>
        setStructureActive(authClient, sessionDigest(secret), t, campus, kind, element, active, key),
    },
    async onModuleDestroy() {
      await Promise.all([authClient.$disconnect(), runtimeClient.$disconnect()]);
    },
  };
}

type Runtime = NonNullable<ReturnType<typeof createAuthRuntime>>;
/** The validator sees only what it needs; `locked` is a property of the stored draft. */
const toPlacement = (item: Placement) => ({ requirementId: item.requirementId, occurrence: item.occurrence, blockIds: item.blockIds, spaceId: item.spaceId });

@Controller("api/v1/auth/session")
export class BrowserSessionsController {
  constructor(@Inject(AUTH) private readonly auth: Runtime) {}

  @Post("start")
  async start(
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Res() response: RedirectResponse,
  ) {
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) throw new ForbiddenException();
    response.setHeader("Cache-Control", "no-store");
    const authorization = await this.auth.oidc.start().catch(() => {
      throw new ServiceUnavailableException();
    });
    response.setHeader("Set-Cookie", oidcCookie(authorization.secret));
    response.redirect(303, authorization.target.href);
  }

  @Get("callback")
  async callback(
    @Req() request: { originalUrl: string },
    @Headers("cookie") cookie: string | undefined,
    @Res() response: RedirectResponse,
  ) {
    const secret = readSessionCookie(cookie, OIDC_COOKIE);
    if (!secret) throw new UnauthorizedException();
    const queryStart = request.originalUrl.indexOf("?");
    const query = queryStart < 0 ? "" : request.originalUrl.slice(queryStart + 1);
    if (query.length > 8192) throw new UnauthorizedException();
    response.setHeader("Cache-Control", "no-store");
    response.setHeader("Referrer-Policy", "no-referrer");
    const authorization = await this.auth.oidc.complete(secret, query).catch(() => null);
    if (!authorization) throw new UnauthorizedException();
    response.setHeader("Set-Cookie", oidcCookie());
    let identity = await this.auth.identify(authorization.token, authorization.subject);
    if (!identity && authorization.mfaVerified && authorization.verifiedEmail) {
      identity = await this.auth.enroll(authorization.token, authorization.subject, authorization.verifiedEmail).catch(() => null);
    }
    if (!identity) throw new UnauthorizedException();
    const previous = readSessionCookie(cookie);
    let issued: string | null;
    try {
      if (previous) await this.auth.sessions.logout(previous);
      issued = await this.auth.sessions.issue({ ...identity, mfaVerified: authorization.mfaVerified, verifiedEmail: authorization.verifiedEmail });
    } catch {
      throw new ServiceUnavailableException();
    }
    if (!issued) {
      throw new UnauthorizedException(
        "No se pudo iniciar sesión. Si acabas de configurar tu autenticador, vuelve a iniciar sesión desde /login.",
      );
    }
    response.setHeader("Set-Cookie", [oidcCookie(), issued]);
    response.redirect(303, "/");
  }

  @Post("logout")
  @HttpCode(204)
  @Header("Cache-Control", "no-store")
  async logout(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Res({ passthrough: true }) response: HeaderWriter,
  ) {
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) throw new ForbiddenException();
    const secret = readSessionCookie(cookie);
    try {
      response.setHeader("Set-Cookie", secret ? await this.auth.sessions.logout(secret) : clearSessionCookie());
    } catch {
      throw new ServiceUnavailableException();
    }
  }
}

@Controller("api/v1/institutions/:tenantId/campuses")
export class CampusController {
  constructor(@Inject(AUTH) private readonly auth: Runtime) {}

  @Get(":campusId")
  @Header("Cache-Control", "private, no-store")
  async read(
    @Headers("cookie") cookie: string | undefined,
    @Param("tenantId") tenantId: string,
    @Param("campusId") campusId: string,
  ) {
    const secret = readSessionCookie(cookie);
    const session = secret ? await this.auth.sessions.validate(secret) : null;
    if (!session) throw new UnauthorizedException();
    if (!UUID.test(tenantId) || !UUID.test(campusId)) throw new NotFoundException();
    const campus = await this.auth.findCampus(session.userId, tenantId, campusId).catch(() => {
      throw new ServiceUnavailableException();
    });
    if (!campus) throw new NotFoundException();
    return campus;
  }
}

@Controller("api/v1/platform")
export class PlatformCatalogController {
  constructor(@Inject(AUTH) private readonly auth: Runtime) {}

  /** Audits a denial by an authenticated actor (best effort) and always answers 403. */
  private async deny(secret: string, operation: PlatformOperation, target: string | null, reason: "permission" | "origin"): Promise<never> {
    await this.auth.recordDenial(secret, operation, target, reason).catch(() => undefined);
    throw new ForbiddenException();
  }

  private async list(catalog: "tenants" | "plans" | "subscriptions", cookie: string | undefined, cursor: unknown, limit: unknown) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    let page: ReturnType<typeof parsePage>;
    try {
      page = parsePage(cursor, limit);
      if (page.cursor !== undefined) parseInstitutionId(page.cursor);
    } catch (error) {
      if (error instanceof PlatformInputError) throw new UnprocessableEntityException();
      throw error;
    }
    const result = await this.auth.readPlatform(secret, catalog, page.cursor ?? null, page.limit)
      .catch(() => { throw new ServiceUnavailableException(); });
    if (!result) return this.deny(secret, catalog === "subscriptions" ? "subscription.read" : "catalog.read", null, "permission");
    return result;
  }

  @Get("tenants")
  @Header("Cache-Control", "private, no-store")
  tenants(@Headers("cookie") cookie: string | undefined, @Query("cursor") cursor: unknown, @Query("limit") limit: unknown) {
    return this.list("tenants", cookie, cursor, limit);
  }

  @Post("tenants")
  @Header("Cache-Control", "private, no-store")
  async onboard(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Headers("idempotency-key") requestKey: unknown,
    @Body() body: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) return this.deny(secret, "institution.onboard", null, "origin");
    let input: ReturnType<typeof parseOnboarding>, key: string;
    try { input = parseOnboarding(body); key = parseIdempotencyKey(requestKey); }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await this.auth.onboard(secret, input, key).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, "institution.onboard", null, "permission");
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return { institution: result.institution, invitationId: result.invitationId };
      default: throw new ServiceUnavailableException();
    }
  }

  @Post("invitations/:id/:action")
  @HttpCode(200)
  @Header("Cache-Control", "private, no-store")
  async manageInvitation(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Headers("idempotency-key") requestKey: unknown,
    @Param("id") id: unknown,
    @Param("action") action: unknown,
    @Body() body: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) return this.deny(secret, "invitation.manage", null, "origin");
    let target: string, key: string, operation: ReturnType<typeof parseInvitationAction>;
    try {
      target = parseInstitutionId(id);
      key = parseIdempotencyKey(requestKey);
      operation = parseInvitationAction(action, body);
    } catch (error) {
      if (error instanceof PlatformInputError) throw new UnprocessableEntityException();
      throw error;
    }
    const result = await this.auth.manageInvitation(secret, target, operation, key)
      .catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, "invitation.manage", target, "permission");
      case "missing": throw new NotFoundException();
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return { invitationId: result.invitationId, previousInvitationId: result.previousInvitationId, status: result.status };
      default: throw new ServiceUnavailableException();
    }
  }

  @Patch("tenants/:id")
  @Header("Cache-Control", "private, no-store")
  async edit(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Headers("idempotency-key") requestKey: unknown,
    @Param("id") id: unknown,
    @Body() body: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) return this.deny(secret, "institution.edit", null, "origin");
    let target: string, key: string, name: string;
    try {
      target = parseInstitutionId(id);
      key = parseIdempotencyKey(requestKey);
      name = parseInstitutionEdit(body).name;
    } catch (error) {
      if (error instanceof PlatformInputError) throw new UnprocessableEntityException();
      throw error;
    }
    const result = await this.auth.editInstitution(secret, target, name, key)
      .catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, "institution.edit", target, "permission");
      case "missing": throw new NotFoundException();
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return result.institution;
      default: throw new ServiceUnavailableException();
    }
  }

  @Patch("tenants/:id/status")
  @Header("Cache-Control", "private, no-store")
  async changeStatus(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Headers("idempotency-key") requestKey: unknown,
    @Param("id") id: unknown,
    @Body() body: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) return this.deny(secret, "institution.status", null, "origin");
    let target: string, key: string, status: "ACTIVE" | "SUSPENDED";
    try {
      target = parseInstitutionId(id);
      key = parseIdempotencyKey(requestKey);
      const requested = parseStatusChange(body).status;
      if (requested === "INVITED") throw new PlatformInputError("status");
      status = requested;
    } catch (error) {
      if (error instanceof PlatformInputError) throw new UnprocessableEntityException();
      throw error;
    }
    const result = await this.auth.changeInstitutionStatus(secret, target, status, key)
      .catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, "institution.status", target, "permission");
      case "missing": throw new NotFoundException();
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return result.institution;
      default: throw new ServiceUnavailableException();
    }
  }

  @Post("plans")
  @HttpCode(201)
  @Header("Cache-Control", "private, no-store")
  async createPlan(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Headers("idempotency-key") requestKey: unknown,
    @Body() body: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) return this.deny(secret, "plan.publish", null, "origin");
    let plan: ReturnType<typeof parseNewPlanVersion>, key: string;
    try { plan = parseNewPlanVersion(body); key = parseIdempotencyKey(requestKey); }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await this.auth.createPlanVersion(secret, plan, key).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, "plan.publish", null, "permission");
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return result.plan;
      default: throw new ServiceUnavailableException();
    }
  }

  @Get("audit-events")
  @Header("Cache-Control", "private, no-store")
  async auditEvents(@Headers("cookie") cookie: string | undefined, @Query("cursor") cursor: unknown, @Query("limit") limit: unknown) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    let at: ReturnType<typeof parseAuditCursor>, size: number;
    try { at = parseAuditCursor(cursor); size = parsePage(undefined, limit).limit; }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await this.auth.readAudit(secret, at ?? null, size).catch(() => { throw new ServiceUnavailableException(); });
    if (!result) return this.deny(secret, "audit.read", null, "permission");
    return result;
  }

  @Post("subscriptions")
  @HttpCode(201)
  @Header("Cache-Control", "private, no-store")
  async createSubscription(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Headers("idempotency-key") requestKey: unknown,
    @Body() body: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) return this.deny(secret, "subscription.create", null, "origin");
    let input: ReturnType<typeof parseNewSubscription>, key: string;
    try { input = parseNewSubscription(body); key = parseIdempotencyKey(requestKey); }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await this.auth.createSubscription(secret, input, key).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, "subscription.create", input.institutionId, "permission");
      case "missing": throw new NotFoundException();
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return result.subscription;
      default: throw new ServiceUnavailableException();
    }
  }

  /** F11: shared guard for platform subscription mutations (session, MFA/permission in the database, same-origin browser request). */
  private async billing<T>(operation: PlatformOperation, target: string | null, headers: { cookie?: string; origin?: string; site?: string }, parse: () => T,
    run: (secret: string, input: T) => Promise<{ outcome: string; [key: string]: unknown } | undefined>, resultKey: string) {
    const secret = readSessionCookie(headers.cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(headers.origin, this.auth.origin, headers.site)) return this.deny(secret, operation, target, "origin");
    let input: T;
    try { input = parse(); }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await run(secret, input).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": return this.deny(secret, operation, target, "permission");
      case "missing": throw new NotFoundException();
      case "conflict": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      case "ok": return { [resultKey]: result[resultKey], ...(typeof result.duplicate === "boolean" ? { duplicate: result.duplicate } : {}) };
      default: throw new ServiceUnavailableException();
    }
  }

  @Post("subscriptions/lapse")
  @HttpCode(201)
  @Header("Cache-Control", "private, no-store")
  async lapse(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") requestKey: unknown, @Body() body: unknown) {
    let key = "";
    return this.billing("subscription.lapse", null, { cookie, origin, site }, () => { key = parseIdempotencyKey(requestKey); return parseLapse(body); }, (secret, input) => this.auth.applyLapse(secret, input.asOf, key), "result");
  }

  @Post("subscriptions/:id/transitions")
  @HttpCode(201)
  @Header("Cache-Control", "private, no-store")
  async transition(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") requestKey: unknown, @Param("id") id: unknown, @Body() body: unknown) {
    let key = "", target = "";
    return this.billing("subscription.transition", null, { cookie, origin, site }, () => { target = parseInstitutionId(id); key = parseIdempotencyKey(requestKey); return parseSubscriptionTransition(body); },
      (secret, input) => this.auth.transitionSubscription(secret, target, input, key), "subscription");
  }

  /** Idempotent by (provider, eventId): the same event twice has no second effect. A signed provider webhook is not implemented (no provider selected). */
  @Post("subscriptions/:id/payments")
  @HttpCode(201)
  @Header("Cache-Control", "private, no-store")
  async payment(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Param("id") id: unknown, @Body() body: unknown) {
    let target = "";
    return this.billing("subscription.payment", null, { cookie, origin, site }, () => { target = parseInstitutionId(id); return parseSubscriptionPayment(body); },
      (secret, input) => this.auth.recordPayment(secret, target, input), "payment");
  }

  @Get("subscriptions/:id/history")
  @Header("Cache-Control", "private, no-store")
  async subscriptionHistory(@Headers("cookie") cookie: string | undefined, @Param("id") id: unknown) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    let target: string;
    try { target = parseInstitutionId(id); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const history = await this.auth.subscriptionHistory(secret, target).catch(() => { throw new ServiceUnavailableException(); });
    if (!history) return this.deny(secret, "subscription.history", target, "permission");
    if ((history as Record<string, unknown>).missing) throw new NotFoundException();
    return history;
  }

  @Get("subscriptions")
  @Header("Cache-Control", "private, no-store")
  subscriptions(@Headers("cookie") cookie: string | undefined, @Query("cursor") cursor: unknown, @Query("limit") limit: unknown) {
    return this.list("subscriptions", cookie, cursor, limit);
  }

  @Get("plans")
  @Header("Cache-Control", "private, no-store")
  plans(@Headers("cookie") cookie: string | undefined, @Query("cursor") cursor: unknown, @Query("limit") limit: unknown) {
    return this.list("plans", cookie, cursor, limit);
  }
}

@Controller("api/v1/invitations")
export class InstitutionInvitationController {
  constructor(@Inject(AUTH) private readonly auth: Runtime) {}

  @Post(":id/accept")
  @HttpCode(200)
  @Header("Cache-Control", "private, no-store")
  async accept(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Param("id") id: unknown,
  ) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) throw new ForbiddenException();
    let invitationId: string;
    try { invitationId = parseInstitutionId(id); }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await this.auth.acceptInvitation(secret, invitationId).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "forbidden": throw new ForbiddenException();
      case "missing": throw new NotFoundException();
      case "conflict": throw new ConflictException();
      case "ok": return result.institution;
      default: throw new ServiceUnavailableException();
    }
  }
}

type StructureResult = { outcome: string; [key: string]: unknown } | undefined;

/** F04 institutional structure. Authorization is decided in PostgreSQL; this layer validates shape and origin only. */
@Controller("api/v1")
export class InstitutionStructureController {
  constructor(@Inject(AUTH) private readonly auth: Runtime, @Optional() @Inject(TENANT_QUOTA) private readonly quota?: TenantQuota) {}

  /** Institution quota (hardening, candidate): checked before the work, charged only when the database authorized the caller. */
  private async underQuota(tenantId: string | undefined) {
    const wait = tenantId ? await this.quota?.exceeded(tenantId) : 0;
    if (wait) throw new HttpException({ statusCode: 429, message: "Too Many Requests", retryAfterSeconds: wait }, 429);
  }

  private async read(cookie: string | undefined, ids: Record<string, unknown>, resultKey: string, run: (secret: string, ids: Record<string, string>) => Promise<StructureResult>) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    const checked: Record<string, string> = {};
    try {
      for (const [name, value] of Object.entries(ids)) checked[name] = parseInstitutionId(value);
    } catch (error) {
      if (error instanceof PlatformInputError) throw new UnprocessableEntityException();
      throw error;
    }
    await this.underQuota(checked.tenantId);
    const result = await run(secret, checked).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "ok": if (checked.tenantId) await this.quota?.record(checked.tenantId); return { [resultKey]: result[resultKey] };
      case "forbidden": throw new ForbiddenException();
      case "not_found": throw new NotFoundException();
      case "invalid": throw new UnprocessableEntityException();
      default: throw new ServiceUnavailableException();
    }
  }

  /** Institutions and campuses the signed-in user can configure. */
  @Get("me/structure-scope")
  @Header("Cache-Control", "private, no-store")
  scope(@Headers("cookie") cookie: string | undefined) {
    return this.read(cookie, {}, "institutions", (secret) => this.auth.structure.scope(secret));
  }

  @Get("institutions/:tenantId/campuses/:campusId/structure")
  @Header("Cache-Control", "private, no-store")
  campusStructure(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown) {
    return this.read(cookie, { tenantId, campusId }, "structure", (secret, id) => this.auth.structure.campus(secret, id.tenantId, id.campusId));
  }

  /** Newest first; `nextCursor` is passed back as `cursor` for the following page. */
  @Get("institutions/:tenantId/structure-audit")
  @Header("Cache-Control", "private, no-store")
  async structureAudit(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Query("cursor") cursor: unknown, @Query("limit") limit: unknown) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    let tenant: string, at: ReturnType<typeof parseAuditCursor>, size: number;
    try { tenant = parseInstitutionId(tenantId); at = parseAuditCursor(cursor); size = parsePage(undefined, limit).limit; }
    catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const result = await this.auth.structure.audit(secret, tenant, at ?? null, size).catch(() => { throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "ok": {
        const events = (result.events ?? []) as Array<{ at: string; id: string }>;
        const last = events[events.length - 1];
        return { events, nextCursor: result.hasMore && last ? `${new Date(last.at).toISOString()}|${last.id}` : null };
      }
      case "forbidden": throw new ForbiddenException();
      case "invalid": throw new UnprocessableEntityException();
      default: throw new ServiceUnavailableException();
    }
  }

  @Get("institutions/:tenantId/academic/planning")
  @Header("Cache-Control", "private, no-store")
  academicPlanning(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown) {
    return this.read(cookie, { tenantId }, "planning", (secret, id) => this.auth.structure.planning(secret, id.tenantId));
  }

  @Get("institutions/:tenantId/academic/catalog")
  @Header("Cache-Control", "private, no-store")
  academicCatalog(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown) {
    return this.read(cookie, { tenantId }, "levels", (secret, id) => this.auth.structure.catalog(secret, id.tenantId));
  }

  private async mutate<T>(
    resultKey: string,
    headers: { cookie?: string; origin?: string; site?: string; key: unknown },
    ids: Record<string, unknown>,
    body: unknown,
    parse: (body: unknown) => T,
    run: (secret: string, ids: Record<string, string>, input: T, key: string) => Promise<StructureResult>,
  ) {
    const secret = readSessionCookie(headers.cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    if (!allowsBrowserMutation(headers.origin, this.auth.origin, headers.site)) throw new ForbiddenException();
    let parsed: T, key: string;
    const checked: Record<string, string> = {};
    try {
      for (const [name, value] of Object.entries(ids)) checked[name] = parseInstitutionId(value);
      key = parseIdempotencyKey(headers.key);
      parsed = parse(body);
    } catch (error) {
      if (error instanceof PlatformInputError) throw new UnprocessableEntityException();
      throw error;
    }
    await this.underQuota(checked.tenantId);
    const result = await run(secret, checked, parsed, key).catch((error) => { if (error instanceof HttpException) throw error; throw new ServiceUnavailableException(); });
    switch (result?.outcome) {
      case "ok": if (checked.tenantId) await this.quota?.record(checked.tenantId); return result[resultKey];
      case "forbidden": throw new ForbiddenException();
      case "not_found": throw new NotFoundException();
      case "not_entitled": throw new HttpException("Payment Required", 402);
      case "conflict": case "duplicate": case "overlap": case "limit_reached": throw new ConflictException();
      case "invalid": throw new UnprocessableEntityException();
      default: throw new ServiceUnavailableException();
    }
  }

  @Patch("institutions/:tenantId/campuses/:campusId")
  @Header("Cache-Control", "private, no-store")
  editCampus(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("element", { cookie, origin, site, key }, { tenantId, campusId }, body, (value) => parseElementEdit("campus", value),
      (secret, id, input, k) => this.auth.structure.edit(secret, id.tenantId, null, "campus", id.campusId, input, k));
  }

  @Patch("institutions/:tenantId/campuses/:campusId/:kind/:elementId")
  @Header("Cache-Control", "private, no-store")
  editCampusElement(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("kind") kind: unknown, @Param("elementId") elementId: unknown, @Body() body: unknown) {
    let parsedKind: ReturnType<typeof parseCampusKind>;
    try { parsedKind = parseCampusKind(kind); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.mutate("element", { cookie, origin, site, key }, { tenantId, campusId, elementId }, body, (value) => parseElementEdit(parsedKind, value),
      (secret, id, input, k) => this.auth.structure.edit(secret, id.tenantId, id.campusId, parsedKind, id.elementId, input, k));
  }

  @Patch("institutions/:tenantId/academic/:kind/:elementId")
  @Header("Cache-Control", "private, no-store")
  editAcademicElement(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Param("elementId") elementId: unknown, @Body() body: unknown) {
    let parsedKind: ReturnType<typeof parseAcademicKind>;
    try { parsedKind = parseAcademicKind(kind); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.mutate("element", { cookie, origin, site, key }, { tenantId, elementId }, body, (value) => parseElementEdit(parsedKind, value),
      (secret, id, input, k) => this.auth.structure.edit(secret, id.tenantId, null, parsedKind, id.elementId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/:kind/:elementId/activation")
  @Header("Cache-Control", "private, no-store")
  campusActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("kind") kind: unknown, @Param("elementId") elementId: unknown, @Body() body: unknown) {
    let parsedKind: ReturnType<typeof parseCampusKind>;
    try { parsedKind = parseCampusKind(kind); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.mutate("element", { cookie, origin, site, key }, { tenantId, campusId, elementId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.setActive(secret, id.tenantId, id.campusId, parsedKind, id.elementId, input.active, k));
  }

  @Post("institutions/:tenantId/academic/:kind/:elementId/activation")
  @Header("Cache-Control", "private, no-store")
  academicActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Param("elementId") elementId: unknown, @Body() body: unknown) {
    let parsedKind: ReturnType<typeof parseAcademicKind>;
    try { parsedKind = parseAcademicKind(kind); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.mutate("element", { cookie, origin, site, key }, { tenantId, elementId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.setActive(secret, id.tenantId, null, parsedKind, id.elementId, input.active, k));
  }

  // Registered before the generic `planning/:kind` routes so "curriculum" and "campuses" are never read as a kind.
  @Get("institutions/:tenantId/academic/planning/campuses/:campusId/groups")
  @Header("Cache-Control", "private, no-store")
  academicGroups(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown) {
    return this.read(cookie, { tenantId, campusId }, "groups", (secret, id) => this.auth.structure.groups(secret, id.tenantId, id.campusId));
  }

  @Post("institutions/:tenantId/academic/planning/campuses/:campusId/groups")
  @Header("Cache-Control", "private, no-store")
  createGroup(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("group", { cookie, origin, site, key }, { tenantId, campusId }, body, parseGroup,
      (secret, id, input, k) => this.auth.structure.groupCreate(secret, id.tenantId, id.campusId, input, k));
  }

  @Patch("institutions/:tenantId/academic/planning/campuses/:campusId/groups/:groupId")
  @Header("Cache-Control", "private, no-store")
  editGroup(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("groupId") groupId: unknown, @Body() body: unknown) {
    return this.mutate("group", { cookie, origin, site, key }, { tenantId, campusId, groupId }, body, parseGroupEdit,
      (secret, id, input, k) => this.auth.structure.groupUpdate(secret, id.tenantId, id.campusId, id.groupId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/campuses/:campusId/groups/:groupId/activation")
  @Header("Cache-Control", "private, no-store")
  groupActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("groupId") groupId: unknown, @Body() body: unknown) {
    return this.mutate("group", { cookie, origin, site, key }, { tenantId, campusId, groupId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.groupActive(secret, id.tenantId, id.campusId, id.groupId, input.active, k));
  }

  @Get("institutions/:tenantId/academic/planning/campuses/:campusId/teaching-plan")
  @Header("Cache-Control", "private, no-store")
  teachingPlan(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown) {
    return this.read(cookie, { tenantId, campusId }, "plan", (secret, id) => this.auth.structure.teachingPlan(secret, id.tenantId, id.campusId));
  }

  @Post("institutions/:tenantId/academic/planning/campuses/:campusId/assignments")
  @Header("Cache-Control", "private, no-store")
  setAssignment(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("assignment", { cookie, origin, site, key }, { tenantId, campusId }, body, parseAssignment,
      (secret, id, input, k) => this.auth.structure.assignmentSet(secret, id.tenantId, id.campusId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/campuses/:campusId/assignments/:assignmentId/activation")
  @Header("Cache-Control", "private, no-store")
  assignmentActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("assignmentId") assignmentId: unknown, @Body() body: unknown) {
    return this.mutate("assignment", { cookie, origin, site, key }, { tenantId, campusId, assignmentId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.assignmentActive(secret, id.tenantId, id.campusId, id.assignmentId, input.active, k));
  }

  @Post("institutions/:tenantId/academic/planning/campuses/:campusId/joint-sessions")
  @Header("Cache-Control", "private, no-store")
  createJoint(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("joint", { cookie, origin, site, key }, { tenantId, campusId }, body, parseJointSession,
      (secret, id, input, k) => this.auth.structure.jointCreate(secret, id.tenantId, id.campusId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/campuses/:campusId/joint-sessions/:jointId/activation")
  @Header("Cache-Control", "private, no-store")
  jointActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("jointId") jointId: unknown, @Body() body: unknown) {
    return this.mutate("joint", { cookie, origin, site, key }, { tenantId, campusId, jointId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.jointActive(secret, id.tenantId, id.campusId, id.jointId, input.active, k));
  }

  @Get("institutions/:tenantId/academic/planning/teachers/:teacherId/availability/:periodId")
  @Header("Cache-Control", "private, no-store")
  teacherAvailability(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("teacherId") teacherId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, teacherId, periodId }, "availability", (secret, id) => this.auth.structure.availability(secret, id.tenantId, id.teacherId, id.periodId));
  }

  @Post("institutions/:tenantId/academic/planning/teachers/:teacherId/availability/:periodId/windows")
  @Header("Cache-Control", "private, no-store")
  teacherWindow(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("teacherId") teacherId: unknown, @Param("periodId") periodId: unknown, @Body() body: unknown) {
    return this.mutate("window", { cookie, origin, site, key }, { tenantId, teacherId, periodId }, body, parseTeacherWindow,
      (secret, id, input, k) => this.auth.structure.availabilityWindow(secret, id.tenantId, id.teacherId, id.periodId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/teachers/:teacherId/availability/:periodId/exceptions")
  @Header("Cache-Control", "private, no-store")
  teacherException(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("teacherId") teacherId: unknown, @Param("periodId") periodId: unknown, @Body() body: unknown) {
    return this.mutate("exception", { cookie, origin, site, key }, { tenantId, teacherId, periodId }, body, parseTeacherException,
      (secret, id, input, k) => this.auth.structure.availabilityException(secret, id.tenantId, id.teacherId, id.periodId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/availability/:kind/:itemId/activation")
  @Header("Cache-Control", "private, no-store")
  availabilityActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Param("itemId") itemId: unknown, @Body() body: unknown) {
    let parsedKind: ReturnType<typeof parseAvailabilityKind>;
    try { parsedKind = parseAvailabilityKind(kind); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.mutate("item", { cookie, origin, site, key }, { tenantId, itemId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.availabilityActive(secret, id.tenantId, parsedKind, id.itemId, input.active, k));
  }

  @Get("institutions/:tenantId/academic/planning/campuses/:campusId/requirements/:periodId")
  @Header("Cache-Control", "private, no-store")
  sessionRequirements(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "readiness", (secret, id) => this.auth.structure.requirements(secret, id.tenantId, id.campusId, id.periodId));
  }

  // F07: snapshots and generation jobs. Results are evidence for a later explicit publication; nothing is published here.
  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/snapshots")
  @Header("Cache-Control", "private, no-store")
  listSchedulingSnapshots(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "snapshots", (secret, id) => this.auth.structure.snapshots(secret, id.tenantId, id.campusId, id.periodId));
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/snapshots")
  @Header("Cache-Control", "private, no-store")
  createSnapshot(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown, @Body() body: unknown) {
    return this.mutate("snapshot", { cookie, origin, site, key }, { tenantId, campusId, periodId }, body, parseEmpty,
      (secret, id, _input, k) => this.auth.structure.snapshotCreate(secret, id.tenantId, id.campusId, id.periodId, k));
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/snapshots/:snapshotId")
  @Header("Cache-Control", "private, no-store")
  readSnapshot(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("snapshotId") snapshotId: unknown) {
    return this.read(cookie, { tenantId, campusId, snapshotId }, "snapshot", (secret, id) => this.auth.structure.snapshot(secret, id.tenantId, id.campusId, id.snapshotId));
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/jobs")
  @Header("Cache-Control", "private, no-store")
  listSchedulingJobs(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "jobs", (secret, id) => this.auth.structure.jobs(secret, id.tenantId, id.campusId, id.periodId));
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/jobs/:jobId")
  @Header("Cache-Control", "private, no-store")
  readJob(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("jobId") jobId: unknown) {
    return this.read(cookie, { tenantId, campusId, jobId }, "job", (secret, id) => this.auth.structure.job(secret, id.tenantId, id.campusId, id.jobId));
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/snapshots/:snapshotId/jobs")
  @Header("Cache-Control", "private, no-store")
  async createJob(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("snapshotId") snapshotId: unknown, @Body() body: unknown) {
    const job = await this.mutate("job", { cookie, origin, site, key }, { tenantId, campusId, snapshotId }, body, parseSchedulingJob,
      (secret, id, input, k) => this.auth.structure.jobCreate(secret, id.tenantId, id.campusId, id.snapshotId, input, k)) as { id?: string; jobStatus?: string };
    if (job?.id && job.jobStatus === "queued") this.auth.scheduler.start(parseInstitutionId(tenantId), job.id);
    return job;
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/jobs/:jobId/cancellation")
  @Header("Cache-Control", "private, no-store")
  cancelJob(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("jobId") jobId: unknown, @Body() body: unknown) {
    return this.mutate("job", { cookie, origin, site, key }, { tenantId, campusId, jobId }, body, parseEmpty,
      (secret, id, _input, k) => this.auth.structure.jobCancel(secret, id.tenantId, id.campusId, id.jobId, k));
  }

  // F08: schedule versions, manual edits, publication and consultation. Every save carries the revision the client saw; the independent
  // validator decides before anything is stored and the database re-checks revision, locks and overlaps.
  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/versions")
  @Header("Cache-Control", "private, no-store")
  listScheduleVersions(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "versions", (secret, id) => this.auth.structure.versions(secret, id.tenantId, id.campusId, id.periodId));
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId")
  @Header("Cache-Control", "private, no-store")
  readScheduleVersionDetail(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown) {
    return this.read(cookie, { tenantId, campusId, versionId }, "version", (secret, id) => this.auth.structure.version(secret, id.tenantId, id.campusId, id.versionId));
  }

  /** Validates the stored draft without changing anything (RF-07.01: integral validation before publishing). */
  @Get("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId/validation")
  @Header("Cache-Control", "private, no-store")
  validateScheduleVersion(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown) {
    return this.read(cookie, { tenantId, campusId, versionId }, "validation", async (secret, id) => {
      const loaded = await this.auth.structure.versionWork(secret, id.tenantId, id.campusId, id.versionId);
      if (loaded?.outcome !== "ok") return loaded as StructureResult;
      const work = loaded.work as unknown as { document: unknown; placements: Placement[] };
      const verdict = await this.auth.scheduler.validate(work.document, work.placements.map(toPlacement), false);
      return { outcome: "ok", validation: { ...verdict, violations: verdict.violations.slice(0, 50) } } as unknown as StructureResult;
    });
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId/comparison/:otherId")
  @Header("Cache-Control", "private, no-store")
  compareScheduleVersionPair(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown, @Param("otherId") otherId: unknown) {
    return this.read(cookie, { tenantId, campusId, versionId, otherId }, "comparison", (secret, id) => this.auth.structure.versionCompare(secret, id.tenantId, id.campusId, id.versionId, id.otherId));
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/jobs/:jobId/versions")
  @Header("Cache-Control", "private, no-store")
  createScheduleVersionFromJob(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("jobId") jobId: unknown, @Body() body: unknown) {
    return this.mutate("version", { cookie, origin, site, key }, { tenantId, campusId, jobId }, body, parseVersionName,
      (secret, id, input, k) => this.auth.structure.versionCreate(secret, id.tenantId, id.campusId, id.jobId, input.name, k));
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId/forks")
  @Header("Cache-Control", "private, no-store")
  forkScheduleVersionDraft(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown, @Body() body: unknown) {
    return this.mutate("version", { cookie, origin, site, key }, { tenantId, campusId, versionId }, body, parseVersionName,
      (secret, id, input, k) => this.auth.structure.versionFork(secret, id.tenantId, id.campusId, id.versionId, input.name, k));
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId/discard")
  @Header("Cache-Control", "private, no-store")
  discardScheduleVersionDraft(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown, @Body() body: unknown) {
    return this.mutate("version", { cookie, origin, site, key }, { tenantId, campusId, versionId }, body, parseRevision,
      (secret, id, input, k) => this.auth.structure.versionDiscard(secret, id.tenantId, id.campusId, id.versionId, input.expectedRevision, k));
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId/edits")
  @Header("Cache-Control", "private, no-store")
  editScheduleVersionDraft(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown, @Body() body: unknown) {
    return this.mutate("version", { cookie, origin, site, key }, { tenantId, campusId, versionId }, body, parseScheduleEdits, async (secret, id, input, k) => {
      const loaded = await this.auth.structure.versionWork(secret, id.tenantId, id.campusId, id.versionId);
      if (loaded?.outcome !== "ok") return loaded as StructureResult;
      const work = loaded.work as unknown as { status: string; revision: number; document: unknown; placements: Placement[] };
      // A replay of an applied edit finds the draft already advanced: the database answers it from its operation log (never a new save).
      const replayOr = async (outcome: string) => {
        const replay = await this.auth.structure.versionEdit(secret, id.tenantId, id.campusId, id.versionId, input.expectedRevision, input.edits, { valid: false }, k);
        return replay?.outcome === "ok" ? replay : { outcome } as StructureResult;
      };
      if (work.status !== "draft" || work.revision !== input.expectedRevision) return replayOr("conflict");
      let proposed: Placement[];
      try { proposed = applyEdits(work.placements, input.edits); } catch (error) { if (error instanceof EditError) return replayOr(error.outcome); throw error; }
      const verdict = await this.auth.scheduler.validate(work.document, proposed.map(toPlacement), false);
      if (!verdict.valid) throw new UnprocessableEntityException({ valid: false, violations: verdict.violations.slice(0, 50) });
      return this.auth.structure.versionEdit(secret, id.tenantId, id.campusId, id.versionId, input.expectedRevision, input.edits, verdict, k);
    });
  }

  @Post("institutions/:tenantId/scheduling/campuses/:campusId/versions/:versionId/publication")
  @Header("Cache-Control", "private, no-store")
  publishScheduleVersionDraft(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("versionId") versionId: unknown, @Body() body: unknown) {
    return this.mutate("version", { cookie, origin, site, key }, { tenantId, campusId, versionId }, body, parseRevision, async (secret, id, input, k) => {
      const loaded = await this.auth.structure.versionWork(secret, id.tenantId, id.campusId, id.versionId);
      if (loaded?.outcome !== "ok") return loaded as StructureResult;
      const work = loaded.work as unknown as { status: string; revision: number; document: unknown; placements: Placement[] };
      if (work.status !== "draft" || work.revision !== input.expectedRevision) {
        const replay = await this.auth.structure.versionPublish(secret, id.tenantId, id.campusId, id.versionId, input.expectedRevision, { valid: false }, k);
        return replay?.outcome === "ok" ? replay : { outcome: "conflict" } as StructureResult;
      }
      // BR-13 / BR-22: the whole schedule is validated and must be complete; the database counts the sessions again.
      const verdict = await this.auth.scheduler.validate(work.document, work.placements.map(toPlacement), true);
      if (!verdict.valid || !verdict.complete) throw new UnprocessableEntityException({ valid: verdict.valid, complete: verdict.complete, placed: verdict.placed, expected: verdict.expected, violations: verdict.violations.slice(0, 50) });
      return this.auth.structure.versionPublish(secret, id.tenantId, id.campusId, id.versionId, input.expectedRevision, verdict, k);
    });
  }

  /** The published schedule of a period; filters by group, teacher, space, shift and program. Drafts are never served here (RF-07.01). */
  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/published")
  @Header("Cache-Control", "private, no-store")
  readPublishedScheduleOfPeriod(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown, @Query() query: Record<string, unknown>) {
    let filters: ReturnType<typeof parsePublishedFilters>;
    try { filters = parsePublishedFilters(query ?? {}); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.read(cookie, { tenantId, campusId, periodId }, "published", (secret, id) => this.auth.structure.published(secret, id.tenantId, id.campusId, id.periodId, {
      groupId: filters.groupId ?? null, teacherId: filters.teacherId ?? null, spaceId: filters.spaceId ?? null, shiftId: filters.shiftId ?? null, programId: filters.programId ?? null }));
  }

  // F09: reports (RF-09). Exports render the same authorized query the screens use; nothing is exported without the read permission.
  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/published/export")
  @Header("Cache-Control", "private, no-store")
  async exportPublishedSchedule(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown, @Query() query: Record<string, unknown>, @Res({ passthrough: true }) res: HeaderWriter) {
    let filters: ReturnType<typeof parsePublishedFilters>, format: ReportFormat;
    try { filters = parsePublishedFilters(query ?? {}); format = parseReportFormat(query?.format); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const data = await this.read(cookie, { tenantId, campusId, periodId }, "published", (secret, id) => this.auth.structure.published(secret, id.tenantId, id.campusId, id.periodId, {
      groupId: filters.groupId ?? null, teacherId: filters.teacherId ?? null, spaceId: filters.spaceId ?? null, shiftId: filters.shiftId ?? null, programId: filters.programId ?? null }));
    const doc = data.published as (PublishedDoc & { assignments: Array<PublishedDoc["assignments"][number] & { groupIds: string[]; groups: string[]; teacherId: string; spaceId: string }> }) | null;
    if (!doc) throw new NotFoundException();
    const first = doc.assignments[0];
    const labels = [
      filters.groupId ? `Grupo: ${first?.groups[first.groupIds.indexOf(filters.groupId)] ?? "sin sesiones"}` : "",
      filters.teacherId ? `Docente: ${first?.teacher ?? "sin sesiones"}` : "",
      filters.spaceId ? `Espacio: ${first?.space ?? "sin sesiones"}` : "",
      filters.shiftId ? "Turno seleccionado" : "", filters.programId ? "Carrera seleccionada" : "",
    ].filter(Boolean);
    return this.sendReport(scheduleReport(doc, labels), format, "horario-publicado", res);
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/space-occupancy")
  @Header("Cache-Control", "private, no-store")
  readSpaceOccupancyOfPeriod(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "occupancy", (secret, id) => this.auth.structure.occupancy(secret, id.tenantId, id.campusId, id.periodId));
  }

  @Get("institutions/:tenantId/scheduling/campuses/:campusId/periods/:periodId/space-occupancy/export")
  @Header("Cache-Control", "private, no-store")
  async exportSpaceOccupancy(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown, @Query() query: Record<string, unknown>, @Res({ passthrough: true }) res: HeaderWriter) {
    let format: ReportFormat;
    try { format = parseReportFormat(query?.format); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    const data = await this.read(cookie, { tenantId, campusId, periodId }, "occupancy", (secret, id) => this.auth.structure.occupancy(secret, id.tenantId, id.campusId, id.periodId));
    if (!data.occupancy) throw new NotFoundException();
    return this.sendReport(occupancyReport(data.occupancy as unknown as OccupancyDoc), format, "ocupacion-espacios", res);
  }

  private sendReport(report: Report, format: ReportFormat, base: string, res: HeaderWriter) {
    const kinds = {
      csv: { type: "text/csv; charset=utf-8", build: reportToCsv },
      xlsx: { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", build: reportToXlsx },
      pdf: { type: "application/pdf", build: reportToPdf },
    } as const;
    const kind = kinds[format];
    res.setHeader("Content-Type", kind.type);
    res.setHeader("Content-Disposition", `attachment; filename="${base}.${format}"`);
    res.setHeader("X-Content-Type-Options", "nosniff");
    return new StreamableFile(kind.build(report));
  }

  /** F11: the institution sees its own plan, status and period (needs subscription:view); never payments or other institutions. */
  @Get("institutions/:tenantId/subscription")
  @Header("Cache-Control", "private, no-store")
  readOwnSubscription(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown) {
    return this.read(cookie, { tenantId }, "subscription", (secret, id) => this.auth.structure.mySubscription(secret, id.tenantId));
  }

  /** RF-10.05 (candidate): the institution's own data as one JSON document. Needs `institution:export`; audited; works for suspended or cancelled institutions. */
  @Post("institutions/:tenantId/export")
  @Header("Cache-Control", "private, no-store")
  @Header("Content-Disposition", "attachment; filename=\"vinclea-institution-export.json\"")
  exportInstitution(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Body() body: unknown) {
    return this.mutate("export", { cookie, origin, site, key }, { tenantId }, body, parseEmpty, (secret, id, _input, k) => this.auth.structure.exportData(secret, id.tenantId, k));
  }

  // F10: read-only portal through secret links (RF-07.03). The administration needs `portal:manage`; the public read is authorized by the secret alone.
  @Get("institutions/:tenantId/portal/campuses/:campusId/periods/:periodId/shares")
  @Header("Cache-Control", "private, no-store")
  listPortalShares(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "shares", (secret, id) => this.auth.structure.portalShares(secret, id.tenantId, id.campusId, id.periodId));
  }

  /** The link is shown once: only its digest is stored. A replayed request returns the share without a link. */
  @Post("institutions/:tenantId/portal/campuses/:campusId/periods/:periodId/shares")
  @Header("Cache-Control", "private, no-store")
  createPortalLink(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown, @Body() body: unknown) {
    return this.mutate("share", { cookie, origin, site, key }, { tenantId, campusId, periodId }, body, parsePortalShare, async (secret, id, input, k) => {
      const token = randomBytes(32).toString("base64url");
      const result = await this.auth.structure.portalCreate(secret, id.tenantId, id.campusId, id.periodId, input, createHash("sha256").update(token).digest("hex"), k);
      if (result?.outcome !== "ok") return result;
      return { outcome: "ok", share: { ...(result.share as Record<string, unknown>), link: result.created ? { token, path: `/portal/${token}` } : null } };
    });
  }

  @Post("institutions/:tenantId/portal/campuses/:campusId/shares/:shareId/revocation")
  @Header("Cache-Control", "private, no-store")
  revokePortalLink(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("shareId") shareId: unknown, @Body() body: unknown) {
    return this.mutate("share", { cookie, origin, site, key }, { tenantId, campusId, shareId }, body, (value) => { record(value, []); return {}; },
      (secret, id, _input, k) => this.auth.structure.portalRevoke(secret, id.tenantId, id.campusId, id.shareId, k));
  }

  /** Public, read-only, no session: the secret is the only authority. Every failure is the same 404. */
  @Get("public/schedules/:token")
  @Header("Cache-Control", "no-store")
  @Header("Referrer-Policy", "no-referrer")
  @Header("X-Robots-Tag", "noindex, nofollow")
  @Header("X-Content-Type-Options", "nosniff")
  async readPublicPortal(@Param("token") token: unknown) {
    if (typeof token !== "string" || !SECRET.test(token)) throw new NotFoundException();
    const result = await this.auth.structure.publicSchedule(createHash("sha256").update(token).digest("hex")).catch(() => { throw new ServiceUnavailableException(); });
    if (result?.outcome === "ok") return { schedule: result.schedule };
    if (result?.outcome === "not_found") throw new NotFoundException();
    throw new ServiceUnavailableException();
  }

  @Get("institutions/:tenantId/spaces/campuses/:campusId")
  @Header("Cache-Control", "private, no-store")
  readSpacesOfCampus(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown) {
    return this.read(cookie, { tenantId, campusId }, "spaces", (secret, id) => this.auth.structure.spaces(secret, id.tenantId, id.campusId));
  }

  @Get("institutions/:tenantId/spaces/campuses/:campusId/plan/:periodId")
  @Header("Cache-Control", "private, no-store")
  readSpacePlanOfCampus(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "plan", (secret, id) => this.auth.structure.spacePlan(secret, id.tenantId, id.campusId, id.periodId));
  }

  @Get("institutions/:tenantId/spaces/rules")
  @Header("Cache-Control", "private, no-store")
  readSpaceUsageRules(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown) {
    return this.read(cookie, { tenantId }, "rules", (secret, id) => this.auth.structure.spaceRules(secret, id.tenantId));
  }

  @Post("institutions/:tenantId/spaces/equipment")
  @Header("Cache-Control", "private, no-store")
  createEquipment(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Body() body: unknown) {
    return this.mutate("equipment", { cookie, origin, site, key }, { tenantId }, body, parseCodeName,
      (secret, id, input, k) => this.auth.structure.equipmentCreate(secret, id.tenantId, input, k));
  }

  @Post("institutions/:tenantId/spaces/equipment/:equipmentId/activation")
  @Header("Cache-Control", "private, no-store")
  equipmentActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("equipmentId") equipmentId: unknown, @Body() body: unknown) {
    return this.mutate("equipment", { cookie, origin, site, key }, { tenantId, equipmentId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.equipmentActive(secret, id.tenantId, id.equipmentId, input.active, k));
  }

  @Put("institutions/:tenantId/spaces/rules/:entryId")
  @Header("Cache-Control", "private, no-store")
  putSpaceRule(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("entryId") entryId: unknown, @Body() body: unknown) {
    return this.mutate("rule", { cookie, origin, site, key }, { tenantId, entryId }, body, parseSpaceRule,
      (secret, id, input, k) => this.auth.structure.spaceRuleSet(secret, id.tenantId, id.entryId, input, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/spaces")
  @Header("Cache-Control", "private, no-store")
  createSpaceInCampus(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("space", { cookie, origin, site, key }, { tenantId, campusId }, body, parseSpace,
      (secret, id, input, k) => this.auth.structure.spaceCreate(secret, id.tenantId, id.campusId, input, k));
  }

  @Patch("institutions/:tenantId/spaces/campuses/:campusId/spaces/:spaceId")
  @Header("Cache-Control", "private, no-store")
  editSpace(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("spaceId") spaceId: unknown, @Body() body: unknown) {
    return this.mutate("space", { cookie, origin, site, key }, { tenantId, campusId, spaceId }, body, parseSpaceEdit,
      (secret, id, input, k) => this.auth.structure.spaceUpdate(secret, id.tenantId, id.campusId, id.spaceId, input, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/spaces/:spaceId/activation")
  @Header("Cache-Control", "private, no-store")
  spaceActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("spaceId") spaceId: unknown, @Body() body: unknown) {
    return this.mutate("space", { cookie, origin, site, key }, { tenantId, campusId, spaceId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.spaceActive(secret, id.tenantId, id.campusId, id.spaceId, input.active, k));
  }

  @Put("institutions/:tenantId/spaces/campuses/:campusId/spaces/:spaceId/equipment/:equipmentId")
  @Header("Cache-Control", "private, no-store")
  putSpaceEquipment(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("spaceId") spaceId: unknown, @Param("equipmentId") equipmentId: unknown, @Body() body: unknown) {
    return this.mutate("equipment", { cookie, origin, site, key }, { tenantId, campusId, spaceId, equipmentId }, body, parseEquipmentQuantity,
      (secret, id, input, k) => this.auth.structure.spaceEquipment(secret, id.tenantId, id.campusId, id.spaceId, id.equipmentId, input.quantity, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/spaces/:spaceId/windows")
  @Header("Cache-Control", "private, no-store")
  addWindow(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("spaceId") spaceId: unknown, @Body() body: unknown) {
    return this.mutate("window", { cookie, origin, site, key }, { tenantId, campusId, spaceId }, body, parseSpaceWindow,
      (secret, id, input, k) => this.auth.structure.spaceWindow(secret, id.tenantId, id.campusId, id.spaceId, input, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/windows/:windowId/activation")
  @Header("Cache-Control", "private, no-store")
  windowActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("windowId") windowId: unknown, @Body() body: unknown) {
    return this.mutate("window", { cookie, origin, site, key }, { tenantId, campusId, windowId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.spaceWindowActive(secret, id.tenantId, id.campusId, id.windowId, input.active, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/spaces/:spaceId/reservations")
  @Header("Cache-Control", "private, no-store")
  addReservation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("spaceId") spaceId: unknown, @Body() body: unknown) {
    return this.mutate("reservation", { cookie, origin, site, key }, { tenantId, campusId, spaceId }, body, parseReservation,
      (secret, id, input, k) => this.auth.structure.reservationCreate(secret, id.tenantId, id.campusId, id.spaceId, input, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/reservations/:reservationId/cancel")
  @Header("Cache-Control", "private, no-store")
  cancelReservation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("reservationId") reservationId: unknown, @Body() body: unknown) {
    return this.mutate("reservation", { cookie, origin, site, key }, { tenantId, campusId, reservationId }, body, () => ({}),
      (secret, id, input, k) => this.auth.structure.reservationCancel(secret, id.tenantId, id.campusId, id.reservationId, k));
  }

  @Put("institutions/:tenantId/spaces/campuses/:campusId/groups/:groupId/need")
  @Header("Cache-Control", "private, no-store")
  putGroupNeed(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("groupId") groupId: unknown, @Body() body: unknown) {
    return this.mutate("need", { cookie, origin, site, key }, { tenantId, campusId, groupId }, body, parseGroupNeed,
      (secret, id, input, k) => this.auth.structure.groupNeed(secret, id.tenantId, id.campusId, id.groupId, input.requiresAccessible, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/assignments")
  @Header("Cache-Control", "private, no-store")
  assignSpace(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("assignment", { cookie, origin, site, key }, { tenantId, campusId }, body, parseSpaceAssignment,
      (secret, id, input, k) => this.auth.structure.spaceAssign(secret, id.tenantId, id.campusId, input, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/assignments/:assignmentId/lock")
  @Header("Cache-Control", "private, no-store")
  lockSpaceAssignment(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("assignmentId") assignmentId: unknown, @Body() body: unknown) {
    return this.mutate("assignment", { cookie, origin, site, key }, { tenantId, campusId, assignmentId }, body, parseLock,
      (secret, id, input, k) => this.auth.structure.spaceAssignLock(secret, id.tenantId, id.campusId, id.assignmentId, input.locked, k));
  }

  @Post("institutions/:tenantId/spaces/campuses/:campusId/assignments/:assignmentId/activation")
  @Header("Cache-Control", "private, no-store")
  spaceAssignmentActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("assignmentId") assignmentId: unknown, @Body() body: unknown) {
    return this.mutate("assignment", { cookie, origin, site, key }, { tenantId, campusId, assignmentId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.spaceAssignActive(secret, id.tenantId, id.campusId, id.assignmentId, input.active, k));
  }

  @Get("institutions/:tenantId/academic/planning/campuses/:campusId/requirements/:periodId/suggestions")
  @Header("Cache-Control", "private, no-store")
  assignmentSuggestions(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("periodId") periodId: unknown) {
    return this.read(cookie, { tenantId, campusId, periodId }, "suggestions", (secret, id) => this.auth.structure.suggestions(secret, id.tenantId, id.campusId, id.periodId));
  }

  @Post("institutions/:tenantId/academic/planning/curriculum/:entryId/blocks")
  @Header("Cache-Control", "private, no-store")
  curriculumBlocks(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("entryId") entryId: unknown, @Body() body: unknown) {
    return this.mutate("entry", { cookie, origin, site, key }, { tenantId, entryId }, body, parseCurriculumBlocks,
      (secret, id, input, k) => this.auth.structure.curriculumBlocks(secret, id.tenantId, id.entryId, input.blocks, k));
  }

  @Get("institutions/:tenantId/academic/planning/curriculum")
  @Header("Cache-Control", "private, no-store")
  curriculum(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown) {
    return this.read(cookie, { tenantId }, "curriculum", (secret, id) => this.auth.structure.curriculum(secret, id.tenantId));
  }

  @Post("institutions/:tenantId/academic/planning/curriculum")
  @Header("Cache-Control", "private, no-store")
  setCurriculum(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Body() body: unknown) {
    return this.mutate("entry", { cookie, origin, site, key }, { tenantId }, body, parseCurriculum,
      (secret, id, input, k) => this.auth.structure.curriculumSet(secret, id.tenantId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/curriculum/:entryId/activation")
  @Header("Cache-Control", "private, no-store")
  curriculumActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("entryId") entryId: unknown, @Body() body: unknown) {
    return this.mutate("entry", { cookie, origin, site, key }, { tenantId, entryId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.curriculumActive(secret, id.tenantId, id.entryId, input.active, k));
  }

  // F09: catalog import (RF-08). The CSV is parsed here, validated again by the database and nothing is applied until confirmation.
  @Get("institutions/:tenantId/imports/batches")
  @Header("Cache-Control", "private, no-store")
  listImportBatches(@Headers("cookie") cookie: string | undefined, @Param("tenantId") tenantId: unknown) {
    return this.read(cookie, { tenantId }, "batches", (secret, id) => this.auth.structure.importBatches(secret, id.tenantId));
  }

  /** Template with the documented columns (RF-08.01). It holds no institution data, so a signed-in session is enough. */
  @Get("imports/templates/:kind")
  @Header("Cache-Control", "private, no-store")
  async importTemplate(@Headers("cookie") cookie: string | undefined, @Param("kind") kind: unknown) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    let parsed: "subject" | "teacher";
    try { parsed = parseImportKind(kind); } catch { throw new UnprocessableEntityException(); }
    const csv = importTemplateRows(parsed).map((cells) => cells.map((cell) => (/[",\n]/.test(cell) ? `"${cell.replace(/"/g, '""')}"` : cell)).join(",")).join("\r\n") + "\r\n";
    return { template: { kind: parsed, filename: `plantilla-${parsed === "subject" ? "materias" : "docentes"}.csv`, csv } };
  }

  /** Excel template with the same columns as the CSV one (RF-08.01). The importer reads CSV: save the sheet as «CSV UTF-8». */
  @Get("imports/templates/:kind/xlsx")
  @Header("Cache-Control", "private, no-store")
  async importTemplateWorkbook(@Headers("cookie") cookie: string | undefined, @Param("kind") kind: unknown, @Res({ passthrough: true }) res: HeaderWriter) {
    const secret = readSessionCookie(cookie);
    if (!secret || !await this.auth.sessions.validate(secret)) throw new UnauthorizedException();
    let parsed: "subject" | "teacher";
    try { parsed = parseImportKind(kind); } catch { throw new UnprocessableEntityException(); }
    res.setHeader("Content-Type", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
    res.setHeader("Content-Disposition", `attachment; filename="plantilla-${parsed === "subject" ? "materias" : "docentes"}.xlsx"`);
    res.setHeader("X-Content-Type-Options", "nosniff");
    return new StreamableFile(templateToXlsx(parsed === "subject" ? "Materias" : "Docentes", importTemplateRows(parsed)));
  }

  @Post("institutions/:tenantId/imports/:kind/previews")
  @Header("Cache-Control", "private, no-store")
  previewImport(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Body() body: unknown) {
    let parsedKind: "subject" | "teacher";
    try { parsedKind = parseImportKind(kind); } catch { throw new UnprocessableEntityException(); }
    return this.mutate("batch", { cookie, origin, site, key }, { tenantId }, body, parseImportBody, (secret, id, input, k) => {
      let rows: ImportRow[];
      try { rows = parseImportCsv(input.csv); } catch (error) {
        if (error instanceof ImportFileError) throw new UnprocessableEntityException({ error: error.code, row: error.row });
        throw error;
      }
      return this.auth.structure.importPreview(secret, id.tenantId, parsedKind, rows, k);
    });
  }

  @Post("institutions/:tenantId/imports/batches/:batchId/confirmation")
  @Header("Cache-Control", "private, no-store")
  confirmImport(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("batchId") batchId: unknown, @Body() body: unknown) {
    return this.mutate("batch", { cookie, origin, site, key }, { tenantId, batchId }, body, (value) => { record(value, []); return {}; },
      (secret, id, _input, k) => this.auth.structure.importConfirm(secret, id.tenantId, id.batchId, k));
  }

  @Post("institutions/:tenantId/academic/planning/:kind")
  @Header("Cache-Control", "private, no-store")
  createPlanning(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Body() body: unknown) {
    const parsedKind = this.planningKind(kind);
    return this.mutate("item", { cookie, origin, site, key }, { tenantId }, body, (value) => parsePlanningItem(parsedKind, value),
      (secret, id, input, k) => this.auth.structure.planningCreate(secret, id.tenantId, parsedKind, input, k));
  }

  @Patch("institutions/:tenantId/academic/planning/:kind/:itemId")
  @Header("Cache-Control", "private, no-store")
  editPlanning(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Param("itemId") itemId: unknown, @Body() body: unknown) {
    const parsedKind = this.planningKind(kind);
    return this.mutate("item", { cookie, origin, site, key }, { tenantId, itemId }, body, (value) => parsePlanningItem(parsedKind, value),
      (secret, id, input, k) => this.auth.structure.planningUpdate(secret, id.tenantId, parsedKind, id.itemId, input, k));
  }

  @Post("institutions/:tenantId/academic/planning/:kind/:itemId/activation")
  @Header("Cache-Control", "private, no-store")
  planningActivation(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("kind") kind: unknown, @Param("itemId") itemId: unknown, @Body() body: unknown) {
    let parsedKind: "subject" | "teacher";
    try { parsedKind = parsePlanningActivationKind(parsePlanningKind(kind)); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
    return this.mutate("item", { cookie, origin, site, key }, { tenantId, itemId }, body, parseActivation,
      (secret, id, input, k) => this.auth.structure.planningActive(secret, id.tenantId, parsedKind, id.itemId, input.active, k));
  }

  @Post("institutions/:tenantId/academic/planning/periods/:periodId/status")
  @Header("Cache-Control", "private, no-store")
  periodStatus(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("periodId") periodId: unknown, @Body() body: unknown) {
    return this.mutate("item", { cookie, origin, site, key }, { tenantId, periodId }, body, parsePeriodStatus,
      (secret, id, input, k) => this.auth.structure.periodStatus(secret, id.tenantId, id.periodId, input.status, k));
  }

  private planningKind(kind: unknown) {
    try { return parsePlanningKind(kind); } catch (error) { if (error instanceof PlatformInputError) throw new UnprocessableEntityException(); throw error; }
  }

  @Post("institutions/:tenantId/campuses")
  @Header("Cache-Control", "private, no-store")
  createCampus(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Body() body: unknown) {
    return this.mutate("campus", { cookie, origin, site, key }, { tenantId }, body, parseCodeName,
      (secret, id, input, k) => this.auth.structure.createCampus(secret, id.tenantId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/buildings")
  @Header("Cache-Control", "private, no-store")
  building(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("building", { cookie, origin, site, key }, { tenantId, campusId }, body, parseCodeName,
      (secret, id, input, k) => this.auth.structure.building(secret, id.tenantId, id.campusId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/buildings/:buildingId/floors")
  @Header("Cache-Control", "private, no-store")
  floor(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("buildingId") buildingId: unknown, @Body() body: unknown) {
    return this.mutate("floor", { cookie, origin, site, key }, { tenantId, campusId, buildingId }, body, parseFloor,
      (secret, id, input, k) => this.auth.structure.floor(secret, id.tenantId, id.campusId, id.buildingId, input, k));
  }

  @Post("institutions/:tenantId/academic/levels")
  @Header("Cache-Control", "private, no-store")
  level(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Body() body: unknown) {
    return this.mutate("level", { cookie, origin, site, key }, { tenantId }, body, parseLevel,
      (secret, id, input, k) => this.auth.structure.level(secret, id.tenantId, input, k));
  }

  @Post("institutions/:tenantId/academic/levels/:levelId/programs")
  @Header("Cache-Control", "private, no-store")
  program(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("levelId") levelId: unknown, @Body() body: unknown) {
    return this.mutate("program", { cookie, origin, site, key }, { tenantId, levelId }, body, parseCodeName,
      (secret, id, input, k) => this.auth.structure.program(secret, id.tenantId, id.levelId, input, k));
  }

  @Post("institutions/:tenantId/academic/levels/:levelId/grades")
  @Header("Cache-Control", "private, no-store")
  grade(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("levelId") levelId: unknown, @Body() body: unknown) {
    return this.mutate("grade", { cookie, origin, site, key }, { tenantId, levelId }, body, parseGrade,
      (secret, id, input, k) => this.auth.structure.grade(secret, id.tenantId, id.levelId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/units")
  @Header("Cache-Control", "private, no-store")
  unit(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("unit", { cookie, origin, site, key }, { tenantId, campusId }, body, parseUnit,
      (secret, id, input, k) => this.auth.structure.unit(secret, id.tenantId, id.campusId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/shifts")
  @Header("Cache-Control", "private, no-store")
  shift(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("shift", { cookie, origin, site, key }, { tenantId, campusId }, body, parseCodeName,
      (secret, id, input, k) => this.auth.structure.shift(secret, id.tenantId, id.campusId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/shifts/:shiftId/blocks")
  @Header("Cache-Control", "private, no-store")
  block(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Param("shiftId") shiftId: unknown, @Body() body: unknown) {
    return this.mutate("block", { cookie, origin, site, key }, { tenantId, campusId, shiftId }, body, parseBlock,
      (secret, id, input, k) => this.auth.structure.block(secret, id.tenantId, id.campusId, id.shiftId, input, k));
  }

  @Post("institutions/:tenantId/campuses/:campusId/calendar-exceptions")
  @Header("Cache-Control", "private, no-store")
  exception(@Headers("cookie") cookie: string | undefined, @Headers("origin") origin: string | undefined, @Headers("sec-fetch-site") site: string | undefined, @Headers("idempotency-key") key: unknown, @Param("tenantId") tenantId: unknown, @Param("campusId") campusId: unknown, @Body() body: unknown) {
    return this.mutate("exception", { cookie, origin, site, key }, { tenantId, campusId }, body, parseCalendarException,
      (secret, id, input, k) => this.auth.structure.exception(secret, id.tenantId, id.campusId, input, k));
  }
}

export function authModuleOptions(runtime: ReturnType<typeof createAuthRuntime>) {
  if (!runtime) return { controllers: [], providers: [] };
  return {
    controllers: [BrowserSessionsController, CampusController, PlatformCatalogController, InstitutionInvitationController, InstitutionStructureController],
    providers: [{ provide: AUTH, useValue: runtime }],
  };
}
