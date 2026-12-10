/**
 * Input boundary for F03 platform administration. These parsers do not authorize
 * requests; callers must enforce platform permission, verified MFA and origin.
 */
export class PlatformInputError extends Error {
  constructor(readonly field: string) {
    super(`Invalid platform input: ${field}`);
    this.name = "PlatformInputError";
  }
}

export function fail(field: string): never {
  throw new PlatformInputError(field);
}

export function record(value: unknown, fields: readonly string[]): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) fail("body");
  const input = value as Record<string, unknown>;
  if (Object.keys(input).some((key) => !fields.includes(key))
      || fields.some((key) => !Object.hasOwn(input, key))) fail("body");
  return input;
}

function nonblank(value: unknown, field: string): string {
  if (typeof value !== "string" || value.trim().length === 0 || value.includes("\0")) fail(field);
  return value;
}

export function boundedText(value: unknown, field: string, max: number): string {
  const text = nonblank(value, field);
  if (text.length > max || [...text].some((char) => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127)) fail(field);
  return text;
}

export function parsePage(cursor: unknown, limit: unknown) {
  const normalizedCursor = cursor === undefined ? undefined : nonblank(cursor, "cursor");
  const count = limit === undefined ? 25 :
    typeof limit === "string" && /^[0-9]+$/.test(limit) ? Number(limit) : limit;
  if (typeof count !== "number" || !Number.isInteger(count) || count < 1 || count > 100) fail("limit");
  return { cursor: normalizedCursor, limit: count };
}

export function parseIdempotencyKey(value: unknown): string {
  const key = nonblank(value, "Idempotency-Key");
  if (key.length > 128 || [...key].some((char) => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127)) {
    fail("Idempotency-Key");
  }
  return key;
}

export function parseInstitutionId(value: unknown): string {
  const id = nonblank(value, "id");
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) fail("id");
  return id;
}

export function parseOnboarding(value: unknown) {
  const input = record(value, ["slug", "name", "timezone", "administratorEmail"]);
  const slug = nonblank(input.slug, "slug");
  if (slug.length > 80 || !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(slug)) fail("slug");
  const name = parseInstitutionEdit({ name: input.name }).name;
  const timezone = nonblank(input.timezone, "timezone");
  // Reject numeric offsets; the contract requires a named IANA zone.
  if (timezone.length > 100 || !/^[A-Za-z][A-Za-z0-9_+/-]*$/.test(timezone)) fail("timezone");
  try {
    new Intl.DateTimeFormat("en", { timeZone: timezone });
  } catch {
    fail("timezone");
  }
  const administratorEmail = nonblank(input.administratorEmail, "administratorEmail").trim().toLowerCase();
  if (administratorEmail.length > 254 || [...administratorEmail].some(char => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127) || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(administratorEmail)) fail("administratorEmail");
  return { slug, name, timezone, administratorEmail };
}

export type InstitutionStatus = "INVITED" | "ACTIVE" | "SUSPENDED";

export function parseStatusChange(value: unknown): { status: InstitutionStatus } {
  const { status } = record(value, ["status"]);
  if (status !== "INVITED" && status !== "ACTIVE" && status !== "SUSPENDED") fail("status");
  return { status };
}

export function isoDate(value: unknown, field: string): string {
  const text = nonblank(value, field);
  if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(text)) fail(field);
  const parsed = new Date(text + "T00:00:00Z");
  // Reject impossible calendar dates (2026-02-30) and years outside the database range.
  if (Number.isNaN(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== text
      || text < "2000-01-01" || text > "2200-12-31") fail(field);
  return text;
}

/** Manual assignment of a plan version; the initial status is chosen by the server, never the client. */
export function parseNewSubscription(value: unknown) {
  const input = record(value, ["institutionId", "planVersionId", "periodStart", "periodEnd"]);
  const institutionId = parseInstitutionId(input.institutionId);
  const planVersionId = parseInstitutionId(input.planVersionId);
  const periodStart = isoDate(input.periodStart, "periodStart");
  const periodEnd = isoDate(input.periodEnd, "periodEnd");
  if (periodEnd <= periodStart) fail("periodEnd");
  return { institutionId, planVersionId, periodStart, periodEnd };
}

/** Audit cursors are opaque to clients: "<UTC millisecond timestamp>|<event id>" as issued by the server. */
export function parseAuditCursor(value: unknown): { at: string; id: string } | undefined {
  if (value === undefined) return undefined;
  const text = nonblank(value, "cursor");
  const separator = text.indexOf("|");
  const at = text.slice(0, separator), id = text.slice(separator + 1);
  if (separator < 0 || text.length > 400 || id.length === 0 || id.length > 300
      || [...text].some((char) => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127)
      || !/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$/.test(at)
      || Number.isNaN(new Date(at).getTime()) || new Date(at).toISOString() !== at) fail("cursor");
  return { at, id };
}

export function parseNewPlanVersion(value: unknown) {
  const input = record(value, ["key", "name", "entitlements"]);
  const key = boundedText(input.key, "key", 100);
  const name = boundedText(input.name, "name", 200);
  if (input.entitlements instanceof Array && input.entitlements.length > 100) fail("entitlements");
  if (!Array.isArray(input.entitlements)) fail("entitlements");
  const seen = new Set<string>();
  const entitlements = (input.entitlements as unknown[]).map((value) => {
    const entry = record(value, ["key", "limit"]);
    const key = boundedText(entry.key, "entitlements.key", 100);
    if (seen.has(key)) fail("entitlements.key");
    seen.add(key);
    const limit = entry.limit;
    // PostgreSQL integer is signed 32-bit; reject out-of-range values before SQL.
    if (limit !== null && (typeof limit !== "number" || !Number.isInteger(limit)
        || limit < 0 || limit > 2147483647)) fail("entitlements.limit");
    return { key, limit };
  });
  return { key, name, entitlements };
}

/** An institution's slug, timezone and lifecycle are not editable here. */
export function parseInstitutionEdit(value: unknown) {
  const input = record(value, ["name"]);
  const name = nonblank(input.name, "name").trim();
  if (name.length > 200 || [...name].some((char) => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127)) fail("name");
  return { name };
}

export function parseInvitationAction(action: unknown, body?: unknown): "reissue" | "revoke" {
  if (action !== "reissue" && action !== "revoke") fail("action");
  if (body !== undefined) record(body, []);
  return action;
}

const TRANSITIONS = ["start_trial", "accept", "activate", "mark_past_due", "start_grace", "suspend", "reactivate", "cancel", "change_plan"] as const;

/** F11: an explicit lifecycle action with a reason; `graceEnd` only for start_grace and `planVersionId` only for change_plan. */
export function parseSubscriptionTransition(value: unknown) {
  const input = record(value, ["action", "reason", "graceEnd", "planVersionId"]);
  const action = nonblank(input.action, "action");
  if (!(TRANSITIONS as readonly string[]).includes(action)) fail("action");
  const reason = boundedText(input.reason, "reason", 300);
  const graceEnd = input.graceEnd === null ? null : isoDate(input.graceEnd, "graceEnd");
  const planVersionId = input.planVersionId === null ? null : parseInstitutionId(input.planVersionId);
  if ((action === "start_grace") !== (graceEnd !== null) || (action === "change_plan") !== (planVersionId !== null)) fail("body");
  return { action, reason, graceEnd, planVersionId };
}

/** F11: provider-neutral payment event; amounts are integer minor units with an explicit ISO currency. No card data is accepted. */
export function parseSubscriptionPayment(value: unknown) {
  const input = record(value, ["provider", "eventId", "kind", "amountMinor", "currency", "occurredAt", "coversTo"]);
  const provider = nonblank(input.provider, "provider");
  if (!/^[a-z0-9][a-z0-9_-]{0,39}$/.test(provider)) fail("provider");
  const eventId = boundedText(input.eventId, "eventId", 128);
  const kind = nonblank(input.kind, "kind");
  if (!["paid", "failed", "refunded"].includes(kind)) fail("kind");
  const amountMinor = input.amountMinor;
  if (typeof amountMinor !== "number" || !Number.isSafeInteger(amountMinor) || amountMinor < 0 || amountMinor > 1_000_000_000_000 || (kind !== "failed" && amountMinor < 1)) fail("amountMinor");
  const currency = nonblank(input.currency, "currency");
  if (!/^[A-Z]{3}$/.test(currency)) fail("currency");
  const occurredAt = nonblank(input.occurredAt, "occurredAt");
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?Z$/.test(occurredAt) || Number.isNaN(Date.parse(occurredAt))) fail("occurredAt");
  const coversTo = input.coversTo === null ? null : isoDate(input.coversTo, "coversTo");
  if ((kind === "paid") !== (coversTo !== null)) fail("coversTo");
  return { provider, eventId, kind, amountMinor, currency, occurredAt, coversTo };
}

/** F11: lapse evaluation is explicit and dated; it can never look into the future. */
export function parseLapse(value: unknown) {
  const input = record(value, ["asOf"]);
  return { asOf: isoDate(input.asOf, "asOf") };
}
