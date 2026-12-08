import { describe, expect, it } from "vitest";
import {
  parseIdempotencyKey, parseInstitutionId, parseNewPlanVersion, parseNewSubscription, parseAuditCursor,
  parseOnboarding, parseInvitationAction, parsePage, parseStatusChange, PlatformInputError,
} from "../../apps/api/src/platform/input";

describe("F03 platform input", () => {
  const institution = {
    slug: "demo-campus", name: "Institución de prueba",
    timezone: "America/Tijuana", administratorEmail: "admin@example.test",
  };
  const plan = {
    key: "pilot", name: "Piloto",
    entitlements: [{ key: "campuses", limit: 2 }, { key: "courses", limit: null }],
  };

  it("accepts valid institution and rejects malformed or injected properties", () => {
    expect(parseOnboarding(institution)).toEqual(institution);
    expect(parseOnboarding({...institution, administratorEmail: " ADMIN@EXAMPLE.TEST ", name: " Test "})).toMatchObject({administratorEmail:"admin@example.test",name:"Test"});
    for (const invalid of [
      null, [], { ...institution, slug: "Demo" }, { ...institution, slug: "a".repeat(81) }, { ...institution, name: "a".repeat(201) }, { ...institution, name: " " },
      { ...institution, timezone: "+01:00" }, { ...institution, timezone: "Fake/Zone" },
      { ...institution, administratorEmail: "not-an-email" },
      { ...institution, status: "ACTIVE" }, { ...institution, administratorEmail: undefined },
    ]) expect(() => parseOnboarding(invalid)).toThrow(PlatformInputError);
  });

  it("validates pagination without coercing duplicate parameters", () => {
    expect(parsePage(undefined, undefined)).toEqual({ cursor: undefined, limit: 25 });
    expect(parsePage("next", "100")).toEqual({ cursor: "next", limit: 100 });
    for (const limit of [0, 101, -1, 1.5, "1e1", " ", ["1"], null, true])
      expect(() => parsePage(undefined, limit)).toThrow(PlatformInputError);
    expect(() => parsePage("", 1)).toThrow(PlatformInputError);
    expect(() => parsePage(["one", "two"], 1)).toThrow(PlatformInputError);
  });

  it("checks mutation identifiers and status", () => {
    expect(parseInstitutionId("11111111-1111-4111-8111-111111111111")).toBe("11111111-1111-4111-8111-111111111111");
    expect(() => parseInstitutionId("not-a-uuid")).toThrow(PlatformInputError);
    expect(parseIdempotencyKey("retry-1")).toBe("retry-1");
    for (const key of [undefined, "", " ", "a".repeat(129), "a\nb", ["a", "b"]])
      expect(() => parseIdempotencyKey(key)).toThrow(PlatformInputError);
    for (const status of ["INVITED", "ACTIVE", "SUSPENDED"])
      expect(parseStatusChange({ status })).toEqual({ status });
    expect(() => parseStatusChange({ status: "DELETED" })).toThrow(PlatformInputError);
    expect(() => parseStatusChange({ status: "ACTIVE", tenantId: "other" })).toThrow(PlatformInputError);
  });

  it("supports unlimited rights and rejects duplicates, overflow and invalid values", () => {
    expect(parseNewPlanVersion(plan)).toEqual(plan);
    expect(parseNewPlanVersion({ ...plan, entitlements: [] }).entitlements).toEqual([]);
    for (const limit of [-1, 1.5, "3", 2147483648, undefined, Infinity])
      expect(() => parseNewPlanVersion({ ...plan, entitlements: [{ key: "campuses", limit }] })).toThrow(PlatformInputError);
    expect(() => parseNewPlanVersion({ ...plan, entitlements: [plan.entitlements[0], plan.entitlements[0]] })).toThrow(PlatformInputError);
    expect(() => parseNewPlanVersion({ ...plan, version: 3 })).toThrow(PlatformInputError);
    for (const bad of ["x".repeat(101), "a\nb", "a\u0000b", "  "])
      expect(() => parseNewPlanVersion({ ...plan, key: bad })).toThrow(PlatformInputError);
    expect(() => parseNewPlanVersion({ ...plan, name: "x".repeat(201) })).toThrow(PlatformInputError);
    expect(() => parseNewPlanVersion({ ...plan, entitlements: [{ key: "a\tb", limit: 1 }] })).toThrow(PlatformInputError);
    const many = Array.from({ length: 101 }, (_, index) => ({ key: `k${index}`, limit: 1 }));
    expect(() => parseNewPlanVersion({ ...plan, entitlements: many })).toThrow(PlatformInputError);
    expect(parseNewPlanVersion({ ...plan, entitlements: many.slice(0, 100) }).entitlements).toHaveLength(100);
  });

  it("validates manual subscription assignment", () => {
    const id = "00000000-0000-4000-8000-000000000041";
    const plan = "00000000-0000-4000-8000-000000000031";
    const valid = { institutionId: id, planVersionId: plan, periodStart: "2027-01-01", periodEnd: "2027-02-01" };
    expect(parseNewSubscription(valid)).toEqual(valid);
    // Status is chosen by the server; unknown and missing fields are rejected.
    expect(() => parseNewSubscription({ ...valid, status: "active" })).toThrow(PlatformInputError);
    expect(() => parseNewSubscription({ ...valid, periodEnd: undefined })).toThrow(PlatformInputError);
    for (const periodStart of ["2027-02-30", "2027-1-01", "2027-01-01T00:00:00Z", "1999-12-31", "2201-01-01", 20270101])
      expect(() => parseNewSubscription({ ...valid, periodStart })).toThrow(PlatformInputError);
    for (const periodEnd of ["2027-01-01", "2026-12-31"])
      expect(() => parseNewSubscription({ ...valid, periodEnd })).toThrow(PlatformInputError);
    for (const bad of ["not-a-uuid", "", 5])
      expect(() => parseNewSubscription({ ...valid, institutionId: bad })).toThrow(PlatformInputError);
    expect(() => parseNewSubscription({ ...valid, planVersionId: "x" })).toThrow(PlatformInputError);
    expect(parseNewSubscription({ ...valid, periodStart: "2028-02-29", periodEnd: "2028-03-29" }).periodStart).toBe("2028-02-29");
    expect(() => parseNewSubscription({ ...valid, periodStart: "2027-02-29", periodEnd: "2027-03-29" })).toThrow(PlatformInputError);
  });

  it("validates opaque audit cursors", () => {
    const id = "plan.publish:00000000-0000-4000-8000-000000000033:" + "a".repeat(64);
    expect(parseAuditCursor(undefined)).toBeUndefined();
    expect(parseAuditCursor("2026-12-08T12:00:00.123Z|" + id)).toEqual({ at: "2026-12-08T12:00:00.123Z", id });
    for (const bad of ["", "   ", "2026-12-08T12:00:00.123Z", "2026-12-08T12:00:00.123Z|", "2026-12-08|x", "2026-12-08T12:00:00Z|x",
      "2026-13-08T12:00:00.000Z|x", "2026-02-30T12:00:00.000Z|x", "2026-12-08T12:00:00.123Z|a\nb",
      "2026-12-08T12:00:00.123Z|" + "x".repeat(301), 5])
      expect(() => parseAuditCursor(bad)).toThrow(PlatformInputError);
  });
});

describe("Invitation lifecycle input", () => {
  it("allows only revoke and reissue with no editable fields", () => {
    expect(parseInvitationAction("reissue", {})).toBe("reissue");
    expect(parseInvitationAction("revoke")).toBe("revoke");
    for (const action of ["accept", "delete", null, 1]) {
      expect(() => parseInvitationAction(action)).toThrow(PlatformInputError);
    }
    for (const body of [{ email: "another@example.test" }, [], null]) {
      expect(() => parseInvitationAction("reissue", body)).toThrow(PlatformInputError);
    }
  });
});
