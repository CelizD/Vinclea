import { PrismaClient, type Prisma } from "@prisma/client";
export { PrismaClient };
/** Only call with a tenant ID verified by server-side authorization. */
export async function withTenant<T>(client: PrismaClient, tenantId: string, operation: (tx: Prisma.TransactionClient) => Promise<T>): Promise<T> {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(tenantId)) throw new Error("Invalid tenant ID");
  return client.$transaction(async tx => {
    await tx.$queryRaw`SELECT set_config('vinclea.tenant_id', ${tenantId}, true)`;
    return operation(tx);
  });
}

/** Client must use separate credentials granted only vinclea_auth. */
export function createIdentityLookup(client: PrismaClient) {
  return async (issuer: string, subject: string) => {
    const rows = await client.$queryRaw<Array<{userId: string; status: "ACTIVE" | "SUSPENDED" | "INVITED"}>>`
      SELECT u.id AS "userId", u.status::text AS status
      FROM public.external_identities e JOIN public.users u ON u.id = e.user_id
      WHERE e.issuer = ${issuer} AND e.subject = ${subject}
    `;
    return rows.length === 1 ? rows[0] : null;
  };
}

/** Use only the dedicated authentication database client. */
export function createSessionStore(client: PrismaClient) {
  return {
    async create(digest: string, userId: string, createdAt: Date, expiresAt: Date, mfaVerified: boolean, verifiedEmail?: string | null) {
      const count = await client.$executeRaw`
        WITH issued AS (
          INSERT INTO public.browser_sessions (digest, user_id, created_at, expires_at, mfa_verified, verified_email)
          SELECT ${digest}, id, ${createdAt}, ${expiresAt}, ${mfaVerified}, ${verifiedEmail ?? null} FROM public.users
          WHERE id = ${userId}::uuid AND status = 'ACTIVE'
            AND (${mfaVerified} OR NOT public.user_requires_mfa(id))
          RETURNING user_id
        )
        INSERT INTO public.browser_session_audit (actor_user_id, action)
        SELECT user_id, 'issued' FROM issued
      `;
      return count === 1;
    },
    async find(digest: string) {
      const rows = await client.$queryRaw<Array<{userId:string;expiresAt:Date}>>`
        SELECT s.user_id AS "userId",s.expires_at AS "expiresAt"
        FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id
        WHERE s.digest=${digest} AND s.revoked_at IS NULL
          AND s.expires_at > now() AND u.status='ACTIVE'
          AND (s.mfa_verified OR NOT public.user_requires_mfa(u.id))
      `;
      return rows[0] ?? null;
    },
    async revoke(digest: string) {
      await client.$executeRaw`
        WITH revoked AS (
          UPDATE public.browser_sessions SET revoked_at = now()
          WHERE digest = ${digest} AND revoked_at IS NULL
          RETURNING user_id
        )
        INSERT INTO public.browser_session_audit (actor_user_id, action)
        SELECT user_id, 'revoked' FROM revoked
      `;
    }
  };
}

export { findAuthorizedCampus } from "./campus-access";
export { resolveTenantEntitlement, type EntitlementDecision } from "./entitlements";
export { createOidcTransactionStore } from "./oidc-transactions";

/** Only the auth client may invoke this session-bound read capability. */
export async function readPlatformCatalog(client: PrismaClient, digest: string, catalog: "tenants" | "plans", cursor: string | null, limit: number) {
  const rows = await client.$queryRaw<Array<{ page: Prisma.JsonValue | null }>>`SELECT public.read_platform_catalog(${digest}, ${catalog}, ${cursor}::uuid, ${limit}::integer) AS page`;
  return rows[0]?.page ?? null;
}

export async function readPlatformSubscriptions(client: PrismaClient, digest: string, cursor: string | null, limit: number) {
  const rows = await client.$queryRaw<Array<{ page: Prisma.JsonValue | null }>>`SELECT public.read_platform_subscriptions(${digest}, ${cursor}::uuid, ${limit}::integer) AS page`;
  return rows[0]?.page ?? null;
}

/** The cursor is the opaque "<UTC timestamp>|<event id>" value returned by the previous page. */
export async function readPlatformAudit(client: PrismaClient, digest: string, cursor: { at: string; id: string } | null, limit: number) {
  const rows = await client.$queryRaw<Array<{ page: Prisma.JsonValue | null }>>`SELECT public.read_platform_audit(${digest}, ${cursor?.at ?? null}::timestamptz, ${cursor?.id ?? null}, ${limit}::integer) AS page`;
  return rows[0]?.page ?? null;
}

export async function createPlatformSubscription(client: PrismaClient, digest: string, input: { institutionId: string; planVersionId: string; periodStart: string; periodEnd: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: string; subscription?: Prisma.JsonValue } }>>`SELECT public.create_platform_subscription(${digest}, ${input.institutionId}::uuid, ${input.planVersionId}::uuid, ${input.periodStart}::date, ${input.periodEnd}::date, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function editPlatformInstitution(client: PrismaClient, digest: string, id: string, name: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: string; institution?: Prisma.JsonValue } }>>`SELECT public.edit_platform_institution(${digest}, ${id}::uuid, ${name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function changePlatformInstitutionStatus(client: PrismaClient, digest: string, id: string, status: "ACTIVE" | "SUSPENDED", requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: string; institution?: Prisma.JsonValue } }>>`SELECT public.change_platform_institution_status(${digest}, ${id}::uuid, ${status}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createPlatformPlanVersion(client: PrismaClient, digest: string, plan: {key: string; name: string; entitlements: Array<{key: string; limit: number | null}>}, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: string; plan?: Prisma.JsonValue } }>>`SELECT public.create_platform_plan_version(${digest}, ${plan.key}, ${plan.name}, ${JSON.stringify(plan.entitlements)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export type PlatformOperation = "catalog.read" | "institution.onboard" | "institution.edit" | "institution.status" | "plan.publish" | "subscription.create" | "subscription.read" | "subscription.transition" | "subscription.payment" | "subscription.lapse" | "subscription.history" | "audit.read" | "invitation.manage";

/** Records a denied privileged attempt by an authenticated actor; a no-op for anything else. */
export async function recordPlatformDenial(client: PrismaClient, digest: string, operation: PlatformOperation, target: string | null, reason: "permission" | "origin") {
  const rows = await client.$queryRaw<Array<{ recorded: boolean }>>`SELECT public.record_platform_denial(${digest}, ${operation}, ${target}::uuid, ${reason}) AS recorded`;
  return rows[0]?.recorded === true;
}

export async function onboardInstitution(client: PrismaClient, digest: string, input: {slug: string; name: string; timezone: string; administratorEmail: string}, key: string) {
  const rows = await client.$queryRaw<Array<{result: {outcome: string; institution?: Prisma.JsonValue; invitationId?: string}}>>`SELECT public.onboard_institution(${digest}, ${input.slug}, ${input.name}, ${input.timezone}, ${input.administratorEmail}, ${key}) AS result`;
  return rows[0]?.result;
}
export async function enrollInvitedIdentity(client: PrismaClient, issuer: string, subject: string, email: string) {
  const rows = await client.$queryRaw<Array<{userId: string | null}>>`SELECT public.enroll_invited_identity(${issuer}, ${subject}, ${email})::text AS "userId"`;
  return rows[0]?.userId ?? null;
}
export async function acceptInstitutionInvitation(client: PrismaClient, digest: string, id: string) {
  const rows = await client.$queryRaw<Array<{result: {outcome: string; institution?: Prisma.JsonValue}}>>`SELECT public.accept_institution_invitation(${digest}, ${id}::uuid) AS result`;
  return rows[0]?.result;
}

export async function manageInstitutionInvitation(client: PrismaClient, digest: string, id: string, action: "reissue" | "revoke", key: string) {
  const rows = await client.$queryRaw<Array<{result: {outcome: string; invitationId?: string; previousInvitationId?: string | null; status?: "PENDING" | "REVOKED"}}>>`SELECT public.manage_institution_invitation(${digest}, ${id}::uuid, ${action}, ${key}) AS result`;
  return rows[0]?.result;
}

// F04: campus structure operations. Authorization (session, membership, permission,
// campus grant, MFA) is decided in PostgreSQL; callers pass the session digest only.
export type StructureOutcome = "ok" | "invalid" | "forbidden" | "conflict" | "duplicate" | "not_found";

export async function createCampusBuilding(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { code: string; name: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; building?: Prisma.JsonValue } }>>`SELECT public.create_campus_building(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.code}, ${input.name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createCampusFloor(client: PrismaClient, digest: string, tenantId: string, campusId: string, buildingId: string, input: { level: number; label: string; accessible: boolean }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; floor?: Prisma.JsonValue } }>>`SELECT public.create_campus_floor(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${buildingId}::uuid, ${input.level}::integer, ${input.label}, ${input.accessible}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export type ActivationKind = "building" | "floor" | "unit" | "shift" | "level" | "program" | "grade";

// F04: deactivate / reactivate a structure element. campusId is null for academic-catalog kinds.
export async function setStructureActive(client: PrismaClient, digest: string, tenantId: string, campusId: string | null, kind: ActivationKind, elementId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; element?: Prisma.JsonValue } }>>`SELECT public.set_structure_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${kind}, ${elementId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

// F04: edit names/codes. kind "campus" and the catalog kinds take a null campusId; floors send no code.
export async function updateStructureElement(client: PrismaClient, digest: string, tenantId: string, campusId: string | null, kind: ActivationKind | "campus", elementId: string, input: { code: string | null; name: string; accessible: boolean | null }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; element?: Prisma.JsonValue } }>>`SELECT public.update_structure_element(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${kind}, ${elementId}::uuid, ${input.code}, ${input.name}, ${input.accessible}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

// F04: audit of structure operations (operations and recorded denials), newest first.
export async function readStructureAudit(client: PrismaClient, digest: string, tenantId: string, cursor: { at: string; id: string } | null, pageSize: number) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; events?: Prisma.JsonValue; hasMore?: boolean } }>>`SELECT public.read_structure_audit(${digest}, ${tenantId}::uuid, ${cursor?.at ?? null}::timestamptz, ${cursor?.id ?? null}, ${pageSize}::integer) AS result`;
  return rows[0]?.result;
}

// F05: academic planning catalogs (periods, subjects, teachers). Dates are YYYY-MM-DD; dates only for periods.
export type PlanningKind = "period" | "subject" | "teacher";
type PlanningResult = { outcome: StructureOutcome; item?: Prisma.JsonValue };

export async function createPlanningItem(client: PrismaClient, digest: string, tenantId: string, kind: PlanningKind, input: { code: string; name: string; startDate: string | null; endDate: string | null }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: PlanningResult }>>`SELECT public.create_planning_item(${digest}, ${tenantId}::uuid, ${kind}, ${input.code}, ${input.name}, ${input.startDate}::date, ${input.endDate}::date, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function updatePlanningItem(client: PrismaClient, digest: string, tenantId: string, kind: PlanningKind, itemId: string, input: { code: string; name: string; startDate: string | null; endDate: string | null }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: PlanningResult }>>`SELECT public.update_planning_item(${digest}, ${tenantId}::uuid, ${kind}, ${itemId}::uuid, ${input.code}, ${input.name}, ${input.startDate}::date, ${input.endDate}::date, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setPlanningActive(client: PrismaClient, digest: string, tenantId: string, kind: "subject" | "teacher", itemId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: PlanningResult }>>`SELECT public.set_planning_active(${digest}, ${tenantId}::uuid, ${kind}, ${itemId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setPeriodStatus(client: PrismaClient, digest: string, tenantId: string, periodId: string, status: "DRAFT" | "ACTIVE" | "ARCHIVED", requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: PlanningResult }>>`SELECT public.set_period_status(${digest}, ${tenantId}::uuid, ${periodId}::uuid, ${status}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readAcademicPlanning(client: PrismaClient, digest: string, tenantId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; planning?: Prisma.JsonValue } }>>`SELECT public.read_academic_planning(${digest}, ${tenantId}::uuid) AS result`;
  return rows[0]?.result;
}

// F05 slice 2: groups (campus + period + grade) and curriculum (subject per grade).
export async function createAcademicGroup(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { periodId: string; gradeId: string; code: string; size: number }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; group?: Prisma.JsonValue } }>>`SELECT public.create_academic_group(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.periodId}::uuid, ${input.gradeId}::uuid, ${input.code}, ${input.size}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function updateAcademicGroup(client: PrismaClient, digest: string, tenantId: string, campusId: string, groupId: string, input: { code: string; size: number }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; group?: Prisma.JsonValue } }>>`SELECT public.update_academic_group(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${groupId}::uuid, ${input.code}, ${input.size}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setAcademicGroupActive(client: PrismaClient, digest: string, tenantId: string, campusId: string, groupId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; group?: Prisma.JsonValue } }>>`SELECT public.set_academic_group_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${groupId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readAcademicGroups(client: PrismaClient, digest: string, tenantId: string, campusId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; groups?: Prisma.JsonValue } }>>`SELECT public.read_academic_groups(${digest}, ${tenantId}::uuid, ${campusId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function setCurriculumEntry(client: PrismaClient, digest: string, tenantId: string, input: { gradeId: string; subjectId: string; sessionsPerWeek: number; sessionMinutes: number }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; entry?: Prisma.JsonValue } }>>`SELECT public.set_curriculum_entry(${digest}, ${tenantId}::uuid, ${input.gradeId}::uuid, ${input.subjectId}::uuid, ${input.sessionsPerWeek}::integer, ${input.sessionMinutes}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setCurriculumActive(client: PrismaClient, digest: string, tenantId: string, entryId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; entry?: Prisma.JsonValue } }>>`SELECT public.set_curriculum_active(${digest}, ${tenantId}::uuid, ${entryId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readCurriculum(client: PrismaClient, digest: string, tenantId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; curriculum?: Prisma.JsonValue } }>>`SELECT public.read_curriculum(${digest}, ${tenantId}::uuid) AS result`;
  return rows[0]?.result;
}

// F05 slice 3: teaching assignments and explicit joint sessions.
type AssignmentResult = { outcome: StructureOutcome; assignment?: Prisma.JsonValue };

export async function setTeachingAssignment(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { groupId: string; subjectId: string; teacherId: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: AssignmentResult }>>`SELECT public.set_teaching_assignment(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.groupId}::uuid, ${input.subjectId}::uuid, ${input.teacherId}::uuid, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setAssignmentActive(client: PrismaClient, digest: string, tenantId: string, campusId: string, assignmentId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: AssignmentResult }>>`SELECT public.set_assignment_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${assignmentId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createJointSession(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { periodId: string; subjectId: string; teacherId: string; code: string; groupIds: string[] }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; joint?: Prisma.JsonValue } }>>`SELECT public.create_joint_session(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.periodId}::uuid, ${input.subjectId}::uuid, ${input.teacherId}::uuid, ${input.code}, ${JSON.stringify(input.groupIds)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setJointSessionActive(client: PrismaClient, digest: string, tenantId: string, campusId: string, jointId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; joint?: Prisma.JsonValue } }>>`SELECT public.set_joint_session_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${jointId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readTeachingPlan(client: PrismaClient, digest: string, tenantId: string, campusId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; plan?: Prisma.JsonValue } }>>`SELECT public.read_teaching_plan(${digest}, ${tenantId}::uuid, ${campusId}::uuid) AS result`;
  return rows[0]?.result;
}

// F05 slice 4: teacher availability (weekly windows per period and dated exceptions).
export type AvailabilityOutcome = StructureOutcome | "overlap";

export async function addTeacherWindow(client: PrismaClient, digest: string, tenantId: string, teacherId: string, periodId: string, input: { weekday: number; start: string; end: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: AvailabilityOutcome; window?: Prisma.JsonValue } }>>`SELECT public.add_teacher_window(${digest}, ${tenantId}::uuid, ${teacherId}::uuid, ${periodId}::uuid, ${input.weekday}::integer, ${input.start}, ${input.end}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function addTeacherException(client: PrismaClient, digest: string, tenantId: string, teacherId: string, periodId: string, input: { date: string; kind: "UNAVAILABLE" | "REPLACE"; reason: string; windows: Array<{ start: string; end: string }> }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: AvailabilityOutcome; exception?: Prisma.JsonValue } }>>`SELECT public.add_teacher_exception(${digest}, ${tenantId}::uuid, ${teacherId}::uuid, ${periodId}::uuid, ${input.date}::date, ${input.kind}, ${input.reason}, ${JSON.stringify(input.windows)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setTeacherAvailabilityActive(client: PrismaClient, digest: string, tenantId: string, kind: "window" | "exception", itemId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: AvailabilityOutcome; item?: Prisma.JsonValue } }>>`SELECT public.set_teacher_availability_active(${digest}, ${tenantId}::uuid, ${kind}, ${itemId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readTeacherAvailability(client: PrismaClient, digest: string, tenantId: string, teacherId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; availability?: Prisma.JsonValue } }>>`SELECT public.read_teacher_availability(${digest}, ${tenantId}::uuid, ${teacherId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

// F05 slice 5: consecutive blocks and derived session requirements with honest readiness issues.
export async function setCurriculumBlocks(client: PrismaClient, digest: string, tenantId: string, entryId: string, blocks: number, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; entry?: Prisma.JsonValue } }>>`SELECT public.set_curriculum_blocks(${digest}, ${tenantId}::uuid, ${entryId}::uuid, ${blocks}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readSessionRequirements(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; readiness?: Prisma.JsonValue } }>>`SELECT public.read_session_requirements(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function suggestTeachingAssignments(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; suggestions?: Prisma.JsonValue } }>>`SELECT public.suggest_teaching_assignments(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

// F06: spaces, equipment, reservations, usage rules and manual assignment.
export async function createSpace(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { floorId: string; code: string; name: string; kind: string; capacity: number; accessible: boolean }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; space?: Prisma.JsonValue } }>>`SELECT public.create_space(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.floorId}::uuid, ${input.code}, ${input.name}, ${input.kind}, ${input.capacity}::integer, ${input.accessible}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function updateSpace(client: PrismaClient, digest: string, tenantId: string, campusId: string, spaceId: string, input: { name: string; kind: string; capacity: number; accessible: boolean }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; space?: Prisma.JsonValue } }>>`SELECT public.update_space(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${spaceId}::uuid, ${input.name}, ${input.kind}, ${input.capacity}::integer, ${input.accessible}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setSpaceActive(client: PrismaClient, digest: string, tenantId: string, campusId: string, spaceId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; space?: Prisma.JsonValue } }>>`SELECT public.set_space_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${spaceId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createEquipmentType(client: PrismaClient, digest: string, tenantId: string, input: { code: string; name: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; equipment?: Prisma.JsonValue } }>>`SELECT public.create_equipment_type(${digest}, ${tenantId}::uuid, ${input.code}, ${input.name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setEquipmentActive(client: PrismaClient, digest: string, tenantId: string, equipmentId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; equipment?: Prisma.JsonValue } }>>`SELECT public.set_equipment_active(${digest}, ${tenantId}::uuid, ${equipmentId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setSpaceEquipment(client: PrismaClient, digest: string, tenantId: string, campusId: string, spaceId: string, equipmentId: string, quantity: number, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; equipment?: Prisma.JsonValue } }>>`SELECT public.set_space_equipment(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${spaceId}::uuid, ${equipmentId}::uuid, ${quantity}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function addSpaceWindow(client: PrismaClient, digest: string, tenantId: string, campusId: string, spaceId: string, input: { weekday: number; start: string; end: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; window?: Prisma.JsonValue } }>>`SELECT public.add_space_window(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${spaceId}::uuid, ${input.weekday}::integer, ${input.start}, ${input.end}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setSpaceWindowActive(client: PrismaClient, digest: string, tenantId: string, campusId: string, windowId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; window?: Prisma.JsonValue } }>>`SELECT public.set_space_window_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${windowId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createSpaceReservation(client: PrismaClient, digest: string, tenantId: string, campusId: string, spaceId: string, input: { start: string; end: string; label: string; kind: string; seats: number | null }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; reservation?: Prisma.JsonValue } }>>`SELECT public.create_space_reservation(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${spaceId}::uuid, ${input.start}::timestamptz, ${input.end}::timestamptz, ${input.label}, ${input.kind}, ${input.seats}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function cancelSpaceReservation(client: PrismaClient, digest: string, tenantId: string, campusId: string, reservationId: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; reservation?: Prisma.JsonValue } }>>`SELECT public.cancel_space_reservation(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${reservationId}::uuid, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setCurriculumSpaceRule(client: PrismaClient, digest: string, tenantId: string, entryId: string, input: { kind: string; preferredFloor: number | null; equipment: Array<{ equipmentId: string; quantity: number }> }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; rule?: Prisma.JsonValue } }>>`SELECT public.set_curriculum_space_rule(${digest}, ${tenantId}::uuid, ${entryId}::uuid, ${input.kind}, ${input.preferredFloor}::integer, ${JSON.stringify(input.equipment)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setGroupSpaceNeed(client: PrismaClient, digest: string, tenantId: string, campusId: string, groupId: string, requiresAccessible: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; need?: Prisma.JsonValue } }>>`SELECT public.set_group_space_need(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${groupId}::uuid, ${requiresAccessible}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setSpaceAssignment(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { groupId: string; subjectId: string; spaceId: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; assignment?: Prisma.JsonValue } }>>`SELECT public.set_space_assignment(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.groupId}::uuid, ${input.subjectId}::uuid, ${input.spaceId}::uuid, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setSpaceAssignmentLock(client: PrismaClient, digest: string, tenantId: string, campusId: string, assignmentId: string, locked: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; assignment?: Prisma.JsonValue } }>>`SELECT public.set_space_assignment_lock(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${assignmentId}::uuid, ${locked}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function setSpaceAssignmentActive(client: PrismaClient, digest: string, tenantId: string, campusId: string, assignmentId: string, active: boolean, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; assignment?: Prisma.JsonValue } }>>`SELECT public.set_space_assignment_active(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${assignmentId}::uuid, ${active}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readSpaces(client: PrismaClient, digest: string, tenantId: string, campusId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; spaces?: Prisma.JsonValue } }>>`SELECT public.read_spaces(${digest}, ${tenantId}::uuid, ${campusId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readSpaceRules(client: PrismaClient, digest: string, tenantId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; rules?: Prisma.JsonValue } }>>`SELECT public.read_space_rules(${digest}, ${tenantId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readSpacePlan(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; plan?: Prisma.JsonValue } }>>`SELECT public.read_space_plan(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

// F04: academic structure operations (levels, programs, grades, campus units).
export async function createAcademicLevel(client: PrismaClient, digest: string, tenantId: string, input: { code: string; name: string; position: number }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; level?: Prisma.JsonValue } }>>`SELECT public.create_academic_level(${digest}, ${tenantId}::uuid, ${input.code}, ${input.name}, ${input.position}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createAcademicProgram(client: PrismaClient, digest: string, tenantId: string, levelId: string, input: { code: string; name: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; program?: Prisma.JsonValue } }>>`SELECT public.create_academic_program(${digest}, ${tenantId}::uuid, ${levelId}::uuid, ${input.code}, ${input.name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createAcademicGrade(client: PrismaClient, digest: string, tenantId: string, levelId: string, programId: string | null, input: { code: string; name: string; position: number }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; grade?: Prisma.JsonValue } }>>`SELECT public.create_academic_grade(${digest}, ${tenantId}::uuid, ${levelId}::uuid, ${programId}::uuid, ${input.code}, ${input.name}, ${input.position}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createAcademicUnit(client: PrismaClient, digest: string, tenantId: string, campusId: string, parentId: string | null, input: { code: string; name: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; unit?: Prisma.JsonValue } }>>`SELECT public.create_academic_unit(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${parentId}::uuid, ${input.code}, ${input.name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

// F04: calendar operations. Times are "HH:MM[:SS]" in the institution timezone; dates are ISO.
export type CalendarOutcome = StructureOutcome | "overlap";

export async function createCampusShift(client: PrismaClient, digest: string, tenantId: string, campusId: string, input: { code: string; name: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: CalendarOutcome; shift?: Prisma.JsonValue } }>>`SELECT public.create_campus_shift(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${input.code}, ${input.name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createScheduleBlock(client: PrismaClient, digest: string, tenantId: string, campusId: string, shiftId: string, input: { weekday: number; start: string; end: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: CalendarOutcome; block?: Prisma.JsonValue } }>>`SELECT public.create_schedule_block(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${shiftId}::uuid, ${input.weekday}::integer, ${input.start}, ${input.end}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function createCalendarException(client: PrismaClient, digest: string, tenantId: string, campusId: string, shiftId: string | null, input: { date: string; kind: "NO_CLASSES" | "REPLACE"; reason: string; blocks: Array<{ start: string; end: string }> }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: CalendarOutcome; exception?: Prisma.JsonValue } }>>`SELECT public.create_calendar_exception(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${shiftId}::uuid, ${input.date}::date, ${input.kind}, ${input.reason}, ${JSON.stringify(input.blocks)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

// F04: read side. Same server-side authorization as the write operations.
export async function readMyStructureScope(client: PrismaClient, digest: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: "ok" | "forbidden"; institutions?: Prisma.JsonValue } }>>`SELECT public.read_my_structure_scope(${digest}) AS result`;
  return rows[0]?.result;
}

export async function readCampusStructure(client: PrismaClient, digest: string, tenantId: string, campusId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: "ok" | "forbidden" | "invalid"; structure?: Prisma.JsonValue } }>>`SELECT public.read_campus_structure(${digest}, ${tenantId}::uuid, ${campusId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readAcademicCatalog(client: PrismaClient, digest: string, tenantId: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: "ok" | "forbidden" | "invalid"; levels?: Prisma.JsonValue } }>>`SELECT public.read_academic_catalog(${digest}, ${tenantId}::uuid) AS result`;
  return rows[0]?.result;
}

// F04: campus creation. Refused with not_entitled / limit_reached by the plan's `campuses` right (BR-18).
export async function createInstitutionCampus(client: PrismaClient, digest: string, tenantId: string, input: { code: string; name: string }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome | "not_entitled" | "limit_reached"; campus?: Prisma.JsonValue } }>>`SELECT public.create_institution_campus(${digest}, ${tenantId}::uuid, ${input.code}, ${input.name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

// F07: scheduling snapshots and solver jobs. The runner functions (claim/finish) take no session: only the API process calls them.
type SchedulingResult<K extends string> = { outcome: StructureOutcome } & { [key in K]?: Prisma.JsonValue };

export async function createSchedulingSnapshot(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'snapshot'> }>>`SELECT public.create_scheduling_snapshot(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readSchedulingSnapshots(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'snapshots'> }>>`SELECT public.read_scheduling_snapshots(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readSchedulingSnapshot(client: PrismaClient, digest: string, tenantId: string, campusId: string, snapshotId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'snapshot'> }>>`SELECT public.read_scheduling_snapshot(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${snapshotId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function createSchedulingJob(client: PrismaClient, digest: string, tenantId: string, campusId: string, snapshotId: string, input: { timeLimitSeconds: number; seed: number; requireComplete: boolean }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'job'> }>>`SELECT public.create_scheduling_job(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${snapshotId}::uuid, ${input.timeLimitSeconds}::integer, ${input.seed}::integer, ${input.requireComplete}::boolean, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function cancelSchedulingJob(client: PrismaClient, digest: string, tenantId: string, campusId: string, jobId: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'job'> }>>`SELECT public.cancel_scheduling_job(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${jobId}::uuid, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readSchedulingJobs(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'jobs'> }>>`SELECT public.read_scheduling_jobs(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readSchedulingJob(client: PrismaClient, digest: string, tenantId: string, campusId: string, jobId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'job'> }>>`SELECT public.read_scheduling_job(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${jobId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function claimSchedulingJob(client: PrismaClient, tenantId: string, jobId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'work'> }>>`SELECT public.claim_scheduling_job(${tenantId}::uuid, ${jobId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function finishSchedulingJob(client: PrismaClient, tenantId: string, jobId: string, input: { solverStatus: string | null; completeness: string | null; result: Prisma.JsonValue | null; validation: Prisma.JsonValue | null; failure: string | null }) {
  const result = input.result === null ? null : JSON.stringify(input.result);
  const validation = input.validation === null ? null : JSON.stringify(input.validation);
  const rows = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome } }>>`SELECT public.finish_scheduling_job(${tenantId}::uuid, ${jobId}::uuid, ${input.solverStatus}, ${input.completeness}, ${result}::jsonb, ${validation}::jsonb, ${input.failure}) AS result`;
  return rows[0]?.result;
}

// F08: schedule versions, manual editing, publication and consultation. The verdict comes from the independent validator (via the API).
export async function createScheduleVersion(client: PrismaClient, digest: string, tenantId: string, campusId: string, jobId: string, name: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'version'> }>>`SELECT public.create_schedule_version(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${jobId}::uuid, ${name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function forkScheduleVersion(client: PrismaClient, digest: string, tenantId: string, campusId: string, versionId: string, name: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'version'> }>>`SELECT public.fork_schedule_version(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${versionId}::uuid, ${name}, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function editScheduleVersion(client: PrismaClient, digest: string, tenantId: string, campusId: string, versionId: string, expectedRevision: number, edits: Prisma.JsonValue, verdict: Prisma.JsonValue, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'version'> }>>`SELECT public.edit_schedule_version(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${versionId}::uuid, ${expectedRevision}::integer, ${JSON.stringify(edits)}::jsonb, ${JSON.stringify(verdict)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function discardScheduleVersion(client: PrismaClient, digest: string, tenantId: string, campusId: string, versionId: string, expectedRevision: number, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'version'> }>>`SELECT public.discard_schedule_version(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${versionId}::uuid, ${expectedRevision}::integer, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function publishScheduleVersion(client: PrismaClient, digest: string, tenantId: string, campusId: string, versionId: string, expectedRevision: number, verdict: Prisma.JsonValue, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'version'> }>>`SELECT public.publish_schedule_version(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${versionId}::uuid, ${expectedRevision}::integer, ${JSON.stringify(verdict)}::jsonb, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readScheduleVersions(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'versions'> }>>`SELECT public.read_schedule_versions(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readScheduleVersion(client: PrismaClient, digest: string, tenantId: string, campusId: string, versionId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'version'> }>>`SELECT public.read_schedule_version(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${versionId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readScheduleVersionForValidation(client: PrismaClient, digest: string, tenantId: string, campusId: string, versionId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'work'> }>>`SELECT public.read_schedule_version_for_validation(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${versionId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function compareScheduleVersions(client: PrismaClient, digest: string, tenantId: string, campusId: string, baseId: string, otherId: string) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'comparison'> }>>`SELECT public.compare_schedule_versions(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${baseId}::uuid, ${otherId}::uuid) AS result`;
  return rows[0]?.result;
}

export async function readPublishedSchedule(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string, filters: { groupId: string | null; teacherId: string | null; spaceId: string | null; shiftId: string | null; programId: string | null }) {
  const rows = await client.$queryRaw<Array<{ result: SchedulingResult<'published'> }>>`SELECT public.read_published_schedule(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid, ${filters.groupId}::uuid, ${filters.teacherId}::uuid, ${filters.spaceId}::uuid, ${filters.shiftId}::uuid, ${filters.programId}::uuid) AS result`;
  return rows[0]?.result;
}


// F09: catalog import batches (preview, atomic confirmation, history).
export async function previewImportBatch(client: PrismaClient, digest: string, tenantId: string, kind: "subject" | "teacher", rows: Array<{ line: number; code: string; name: string }>, requestKey: string) {
  const payload = JSON.stringify(rows);
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; batch?: Prisma.JsonValue } }>>`SELECT public.preview_import_batch(${digest}, ${tenantId}::uuid, ${kind}, ${payload}::jsonb, ${requestKey}) AS result`;
  return result[0]?.result;
}

export async function confirmImportBatch(client: PrismaClient, digest: string, tenantId: string, batchId: string, requestKey: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; batch?: Prisma.JsonValue } }>>`SELECT public.confirm_import_batch(${digest}, ${tenantId}::uuid, ${batchId}::uuid, ${requestKey}) AS result`;
  return result[0]?.result;
}

export async function readImportBatches(client: PrismaClient, digest: string, tenantId: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; batches?: Prisma.JsonValue } }>>`SELECT public.read_import_batches(${digest}, ${tenantId}::uuid) AS result`;
  return result[0]?.result;
}

// F09 (RF-09.02): occupancy and location of the campus spaces under the published version.
export async function readSpaceOccupancy(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; occupancy?: Prisma.JsonValue } }>>`SELECT public.read_space_occupancy(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return result[0]?.result;
}

// F10: secret read-only portal links (the API passes only the SHA-256 digest of the secret).
export async function createPortalShare(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string, input: { kind: "group" | "teacher"; targetId: string; showTeacher: boolean; showSpace: boolean; days: number }, secretDigest: string, requestKey: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; share?: Prisma.JsonValue; created?: boolean } }>>`SELECT public.create_portal_share(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid, ${input.kind}, ${input.targetId}::uuid, ${input.showTeacher}::boolean, ${input.showSpace}::boolean, ${input.days}::integer, ${secretDigest}, ${requestKey}) AS result`;
  return result[0]?.result;
}

export async function revokePortalShare(client: PrismaClient, digest: string, tenantId: string, campusId: string, shareId: string, requestKey: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; share?: Prisma.JsonValue } }>>`SELECT public.revoke_portal_share(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${shareId}::uuid, ${requestKey}) AS result`;
  return result[0]?.result;
}

export async function readPortalShares(client: PrismaClient, digest: string, tenantId: string, campusId: string, periodId: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; shares?: Prisma.JsonValue } }>>`SELECT public.read_portal_shares(${digest}, ${tenantId}::uuid, ${campusId}::uuid, ${periodId}::uuid) AS result`;
  return result[0]?.result;
}

export async function readPublicSchedule(client: PrismaClient, secretDigest: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; schedule?: Prisma.JsonValue } }>>`SELECT public.read_public_schedule(${secretDigest}) AS result`;
  return result[0]?.result;
}

// RF-10.05 (candidate): an institution administrator exports the institution's own data (audited; allowed while suspended or cancelled).
export async function exportInstitutionData(client: PrismaClient, digest: string, tenantId: string, requestKey: string) {
  const result = await client.$queryRaw<Array<{ result: { outcome: StructureOutcome; export?: Prisma.JsonValue } }>>`SELECT public.export_institution_data(${digest}, ${tenantId}::uuid, ${requestKey}) AS result`;
  return result[0]?.result;
}

// F11: subscription lifecycle, payment ledger and the institution's own view (platform manager sessions only, except readMySubscription).
type BillingOutcome = "ok" | "forbidden" | "invalid" | "missing" | "conflict";
export async function transitionSubscription(client: PrismaClient, digest: string, subscriptionId: string, input: { action: string; reason: string; graceEnd: string | null; planVersionId: string | null }, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: BillingOutcome; subscription?: Prisma.JsonValue } }>>`SELECT public.transition_subscription(${digest}, ${subscriptionId}::uuid, ${input.action}, ${input.reason}, ${input.graceEnd}::date, ${input.planVersionId}::uuid, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function recordSubscriptionPayment(client: PrismaClient, digest: string, subscriptionId: string, input: { provider: string; eventId: string; kind: string; amountMinor: number; currency: string; occurredAt: string; coversTo: string | null }) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: BillingOutcome; duplicate?: boolean; payment?: Prisma.JsonValue } }>>`SELECT public.record_subscription_payment(${digest}, ${subscriptionId}::uuid, ${input.provider}, ${input.eventId}, ${input.kind}, ${input.amountMinor}::bigint, ${input.currency}, ${input.occurredAt}::timestamptz, ${input.coversTo}::date) AS result`;
  return rows[0]?.result;
}

export async function applySubscriptionLapse(client: PrismaClient, digest: string, asOf: string, requestKey: string) {
  const rows = await client.$queryRaw<Array<{ result: { outcome: BillingOutcome; result?: Prisma.JsonValue } }>>`SELECT public.apply_subscription_lapse(${digest}, ${asOf}::date, ${requestKey}) AS result`;
  return rows[0]?.result;
}

export async function readSubscriptionHistory(client: PrismaClient, digest: string, subscriptionId: string) {
  const rows = await client.$queryRaw<Array<{ history: Prisma.JsonValue | null }>>`SELECT public.read_subscription_history(${digest}, ${subscriptionId}::uuid) AS history`;
  return rows[0]?.history ?? null;
}

/** The institution's own subscription: forbidden without `subscription:view`. */
export async function readMySubscription(client: PrismaClient, digest: string, tenantId: string) {
  const rows = await client.$queryRaw<Array<{ mine: { subscription: Prisma.JsonValue } | null }>>`SELECT public.read_my_subscription(${digest}, ${tenantId}::uuid) AS mine`;
  const mine = rows[0]?.mine;
  return mine ? { outcome: "ok" as const, subscription: mine.subscription } : { outcome: "forbidden" as const };
}
