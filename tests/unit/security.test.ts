import { describe, expect, it } from "vitest";
import { callerKey, classify, clientAddress, SlidingWindowLimiter } from "../../apps/api/src/security/rate-limit";
import { securityMiddleware } from "../../apps/api/src/security/middleware";

describe("F12 rate limiting", () => {
  const policy = { limit: 3, windowMs: 1000 };
  it("allows up to the limit, then answers with a wait, per key", () => {
    const limiter = new SlidingWindowLimiter();
    for (let i = 0; i < 3; i++) expect(limiter.hit("a", policy, 10_000 + i).allowed).toBe(true);
    const denied = limiter.hit("a", policy, 10_500);
    expect(denied.allowed).toBe(false);
    expect(denied.retryAfterSeconds).toBeGreaterThanOrEqual(1);
    expect(limiter.hit("b", policy, 10_500).allowed).toBe(true);
  });
  it("recovers after the window passes and weighs the previous window", () => {
    const limiter = new SlidingWindowLimiter();
    for (let i = 0; i < 3; i++) limiter.hit("a", policy, 10_000);
    expect(limiter.hit("a", policy, 10_900).allowed).toBe(false);
    expect(limiter.hit("a", policy, 13_000).allowed).toBe(true);
    // Right after a window rolls over the earlier burst still weighs almost fully.
    const burst = new SlidingWindowLimiter();
    for (let i = 0; i < 3; i++) burst.hit("k", policy, 10_900);
    expect(burst.hit("k", policy, 11_000).allowed).toBe(false);
  });
  it("keeps memory bounded under a flood of distinct keys", () => {
    const limiter = new SlidingWindowLimiter(100);
    for (let i = 0; i < 10_000; i++) limiter.hit("key" + i, policy, 1000);
    expect(limiter.size).toBeLessThanOrEqual(100);
  });
  it("classifies routes; health is never limited and secrets do not matter", () => {
    expect(classify("GET", "/api/health")).toBeNull();
    expect(classify("GET", "/health")).toBeNull();
    expect(classify("GET", "/api/v1/public/schedules/anything")).toBe("public");
    expect(classify("POST", "/api/v1/auth/session/start")).toBe("auth");
    expect(classify("POST", "/api/v1/institutions/x/campuses")).toBe("write");
    expect(classify("GET", "/api/v1/me/structure-scope")).toBe("read");
  });
  it("keys by session digest when a cookie exists and never stores the cookie", () => {
    const key = callerKey("write", "1.2.3.4", "vinclea_session=SECRETVALUE");
    expect(key).not.toContain("SECRETVALUE");
    expect(key).toBe(callerKey("write", "9.9.9.9", "vinclea_session=SECRETVALUE"));
    expect(callerKey("public", "1.2.3.4", "vinclea_session=x")).toBe("public:ip:1.2.3.4");
  });
  it("believes only the entry added by the trusted hop", () => {
    expect(clientAddress("6.6.6.6, 203.0.113.9", "10.0.0.1", 1)).toBe("203.0.113.9");
    expect(clientAddress("203.0.113.9", "10.0.0.1", 1)).toBe("203.0.113.9");
    expect(clientAddress("6.6.6.6, 203.0.113.9", "10.0.0.1", 0)).toBe("10.0.0.1");
    expect(clientAddress(undefined, "10.0.0.1", 1)).toBe("10.0.0.1");
    expect(clientAddress("<script>", "10.0.0.1", 1)).toBe("10.0.0.1");
    expect(clientAddress("a".repeat(100), "10.0.0.1", 1)).toBe("10.0.0.1");
  });
});

describe("F12 security middleware", () => {
  async function run(handler: ReturnType<typeof securityMiddleware>, request: { method?: string; path?: string; headers?: Record<string, string>; route?: string }) {
    const headers: Record<string, string> = {};
    let finish: () => void = () => undefined;
    let status = 200, body: unknown, passed = false;
    const res = {
      get statusCode() { return status; },
      setHeader: (name: string, value: string) => { headers[name.toLowerCase()] = value; },
      on: (_event: "finish", listener: () => void) => { finish = listener; },
      status: (code: number) => { status = code; return { json: (value: unknown) => { body = value; finish(); } }; },
    };
    const req = { method: request.method ?? "GET", path: request.path ?? "/", baseUrl: "", route: request.route ? { path: request.route } : undefined, headers: request.headers ?? {}, socket: { remoteAddress: "10.0.0.1" } };
    await handler(req, res, () => { passed = true; finish(); });
    return { headers, status, body, passed };
  }

  it("adds a request id, safe headers, and logs only the route pattern", async () => {
    const lines: string[] = [];
    const handler = securityMiddleware({ log: (line) => lines.push(line), now: () => 1_700_000_000_000 });
    const result = await run(handler, { path: "/api/v1/public/schedules/SECRETTOKENSECRETTOKEN", route: "/api/v1/public/schedules/:token", headers: { cookie: "vinclea_session=ABC", authorization: "Bearer XYZ" } });
    expect(result.passed).toBe(true);
    expect(result.headers["x-request-id"]).toMatch(/^[0-9a-f-]{36}$/);
    expect(result.headers["x-content-type-options"]).toBe("nosniff");
    expect(lines).toHaveLength(1);
    const log = lines[0];
    expect(log).toContain("/api/v1/public/schedules/:token");
    for (const secret of ["SECRETTOKEN", "ABC", "XYZ", "vinclea_session", "Bearer"]) expect(log).not.toContain(secret);
  });
  it("keeps a well-formed inbound request id and replaces a hostile one", async () => {
    const handler = securityMiddleware({ log: () => undefined });
    expect((await run(handler, { headers: { "x-request-id": "abc12345-ok" } })).headers["x-request-id"]).toBe("abc12345-ok");
    expect((await run(handler, { headers: { "x-request-id": "bad id\r\nInjected: 1" } })).headers["x-request-id"]).toMatch(/^[0-9a-f-]{36}$/);
  });
  it("answers 429 with Retry-After once a caller exceeds its policy, and only that caller", async () => {
    const handler = securityMiddleware({ log: () => undefined, policies: { public: { limit: 2, windowMs: 60_000 } }, now: () => 1_000_000 });
    const path = "/api/v1/public/schedules/x";
    expect((await run(handler, { path })).passed).toBe(true);
    expect((await run(handler, { path })).passed).toBe(true);
    const denied = await run(handler, { path });
    expect(denied.status).toBe(429);
    expect(denied.passed).toBe(false);
    expect(Number(denied.headers["retry-after"])).toBeGreaterThanOrEqual(1);
    expect(denied.headers["cache-control"]).toBe("no-store");
    expect((await run(handler, { path, headers: { "x-forwarded-for": "198.51.100.7" } })).passed).toBe(true);
    // Other classes and health are unaffected.
    expect((await run(handler, { path: "/api/health" })).passed).toBe(true);
    expect((await run(handler, { path: "/api/v1/me/structure-scope" })).passed).toBe(true);
  });
  it("scales limits without ever disabling them", async () => {
    const handler = securityMiddleware({ log: () => undefined, policies: { write: { limit: 1, windowMs: 60_000 } }, scale: 2, now: () => 5_000_000 });
    const request = { method: "POST", path: "/api/v1/x", headers: { cookie: "s=1" } };
    expect((await run(handler, request)).passed).toBe(true);
    expect((await run(handler, request)).passed).toBe(true);
    expect((await run(handler, request)).status).toBe(429);
  });
});
