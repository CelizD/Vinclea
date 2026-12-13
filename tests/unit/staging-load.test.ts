import { describe, expect, it } from "vitest";
// @ts-expect-error plain ES module without types
import { checkTarget, parseSteps, shouldAbort, run } from "../../tests/performance/staging-load.mjs";

const ok = { BASE_URL: "https://staging.example.test", LOAD_TARGET_CONFIRM: "staging.example.test" };
const UUID = "11111111-1111-4111-8111-111111111111";

describe("staging load guard rails", () => {
  it("allows a confirmed https target with default steps", () => { expect(checkTarget(ok)).toEqual([]); });
  it("refuses without the explicit host confirmation or with a different one", () => {
    expect(checkTarget({ BASE_URL: ok.BASE_URL }).join()).toMatch(/LOAD_TARGET_CONFIRM/);
    expect(checkTarget({ ...ok, LOAD_TARGET_CONFIRM: "other.example.test" }).join()).toMatch(/LOAD_TARGET_CONFIRM/);
  });
  it("refuses missing or malformed targets, plain http outside localhost and embedded credentials", () => {
    expect(checkTarget({})[0]).toMatch(/BASE_URL/);
    expect(checkTarget({ BASE_URL: "http://staging.example.test", LOAD_TARGET_CONFIRM: "staging.example.test" }).join()).toMatch(/https/);
    expect(checkTarget({ BASE_URL: "https://u:p@staging.example.test", LOAD_TARGET_CONFIRM: "staging.example.test" }).join()).toMatch(/credentials/);
    expect(checkTarget({ BASE_URL: "http://127.0.0.1:3001", LOAD_TARGET_CONFIRM: "127.0.0.1" })).toEqual([]);
  });
  it("caps concurrency and duration unless explicitly allowed", () => {
    expect(checkTarget({ ...ok, STEPS: "10,80" }).join()).toMatch(/LOAD_ALLOW_HEAVY/);
    expect(checkTarget({ ...ok, STEPS: "10,80", LOAD_ALLOW_HEAVY: "1" })).toEqual([]);
    expect(checkTarget({ ...ok, STEPS: "5,5,5,5,5,5,5,5,5,5,5,5", STEP_MS: "60000" }).join()).toMatch(/10 minutes/);
    expect(checkTarget({ ...ok, STEPS: "0" }).join()).toMatch(/STEPS/);
    expect(checkTarget({ ...ok, STEP_MS: "10" }).join()).toMatch(/STEP_MS/);
  });
  it("writes need ids, the trusted origin and a synthetic user's session, all explicit", () => {
    expect(checkTarget({ ...ok, WRITES: "1" }).length).toBe(3);
    expect(checkTarget({ ...ok, WRITES: "1", TENANT_ID: UUID, CAMPUS_ID: UUID, ORIGIN: ok.BASE_URL, HEADERS: "{}" })).toEqual([]);
    expect(checkTarget({ ...ok, HEADERS: "{not json" }).join()).toMatch(/JSON/);
  });
  it("parses steps", () => { expect(parseSteps("2, 5,10")).toEqual([2, 5, 10]); expect(parseSteps("2,x")).toEqual([]); });
  it("aborts on 5xx, dropped connections or sustained rate limiting, not on slowness", () => {
    const row = (statuses: Record<string, number>, errors = 0) => ({ path: "/x", statuses, errors, p95Ms: 99999 });
    expect(shouldAbort([row({ 200: 100 })])).toEqual([]);
    expect(shouldAbort([row({ 200: 90, 503: 1 })]).join()).toMatch(/server error/);
    expect(shouldAbort([row({ 200: 100 }, 2)]).join()).toMatch(/dropped/);
    expect(shouldAbort([row({ 200: 80, 429: 20 })]).join()).toMatch(/rate limited/);
    expect(shouldAbort([row({ 200: 99, 429: 1 })])).toEqual([]);
  });
  it("a refused run sends no request at all", async () => {
    const originalFetch = globalThis.fetch;
    let calls = 0;
    globalThis.fetch = (() => { calls += 1; return Promise.reject(new Error("no network expected")); }) as typeof fetch;
    try {
      expect((await run({ BASE_URL: "https://staging.example.test" }, () => undefined)).refused).toBeTruthy();
      expect(calls).toBe(0);
    } finally { globalThis.fetch = originalFetch; }
  });
});
