import assert from "node:assert/strict";
import process from "node:process";
import { Buffer } from "node:buffer";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import test from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { URL, URLSearchParams } from "node:url";
import { measure, hasFailures } from "../performance/load-baseline.mjs";
import main from "../../apps/api/dist/main.js";
import auth from "../../apps/api/dist/auth/http.js";
import database from "../../packages/database/dist/index.js";
const { Response, fetch } = globalThis;

const fixture = (id) => `00000000-0000-4000-9000-${String(id).padStart(12, "0")}`;
const campus = (tenantId, campusId) => `/api/v1/institutions/${fixture(tenantId)}/campuses/${fixture(campusId)}`;
const sessionPath = "/api/v1/auth/session";
const trustedOrigin = "https://vinclea.example.invalid";
const issuer = "https://identity.example.invalid";

function fixtureDatabaseUrl(user, password) {
  const url = new URL(process.env.DATABASE_URL);
  url.username = user;
  url.password = password;
  return url.href;
}

test("browser sign-in uses the provider code, PKCE, state and nonce", async (t) => {
  const browserClientId = "vinclea-browser-ci";
  const encoded = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const jwk = { ...publicKey.export({ format: "jwk" }), kid: "fixture-rsa", alg: "RS256" };
  let authorization;
  let exchanges = 0;
  let amr;
  let subject = "ci-subject";
  let email;
  let emailVerified;
  // Fake scheduler service for F07: the mode decides what the "solver" answers; `gate` holds a job in `running`.
  const scheduler = { mode: "ok", validate: "ok", calls: [], validations: [], gate: null };
  // A fake "engine": places every session of the snapshot on its own consecutive blocks (unique per session, so no teacher, group or space clashes).
  const place = (snapshot) => {
    const days = new Map();
    for (const block of snapshot.blocks) { const key = `${block.weekday}|${block.shiftId}`; days.set(key, [...(days.get(key) ?? []), block]); }
    for (const list of days.values()) list.sort((a, b) => a.start - b.start);
    const used = new Set(), placements = [];
    for (const req of snapshot.requirements) {
      const space = snapshot.spaces.find((item) => item.kind === (req.rule?.kind ?? "CLASSROOM") && item.capacity >= req.occupants);
      for (let occurrence = 0; occurrence < req.sessionsPerWeek && space; occurrence++) {
        for (const list of days.values()) {
          const at = list.findIndex((_, i) => list.slice(i, i + req.blocksPerSession).length === req.blocksPerSession
            && list.slice(i, i + req.blocksPerSession).every((b, j, all) => !used.has(b.id) && (j === 0 || all[j - 1].end === b.start)));
          if (at < 0) continue;
          const blockIds = list.slice(at, at + req.blocksPerSession).map((b) => b.id);
          blockIds.forEach((id) => used.add(id));
          placements.push({ requirementId: req.id, occurrence, blockIds, spaceId: space.id });
          break;
        }
      }
    }
    return placements;
  };
  const runtime = auth.createAuthRuntime({
    SCHEDULER_URL: "https://scheduler.invalid",
    SCHEDULER_TOKEN: "ci-scheduler-token-0123456789",
    VINCLEA_AUTH_ENABLED: "true",
    VINCLEA_BROWSER_ORIGIN: trustedOrigin,
    OIDC_INTROSPECTION_URL: issuer + "/introspect",
    OIDC_ISSUER: issuer,
    OIDC_AUDIENCE: "vinclea-ci",
    OIDC_BROWSER_CLIENT_ID: browserClientId,
    OIDC_BROWSER_CLIENT_SECRET: "ci-browser-only",
    OIDC_INTROSPECTION_CLIENT_ID: "ci-user",
    OIDC_INTROSPECTION_CLIENT_SECRET: "ci-integration-only",
    AUTH_DATABASE_URL: fixtureDatabaseUrl("vinclea_ci_auth", "ci-only-auth"),
    RUNTIME_DATABASE_URL: fixtureDatabaseUrl("vinclea_ci_runtime", "ci-only-runtime"),
  }, async (url, init) => {
    const now = Math.floor(Date.now() / 1000);
    switch (new URL(url).pathname) {
      case "/.well-known/openid-configuration":
        return Response.json({
          issuer,
          authorization_endpoint: issuer + "/authorize",
          token_endpoint: issuer + "/token",
          jwks_uri: issuer + "/jwks",
          response_types_supported: ["code"],
          subject_types_supported: ["public"],
          id_token_signing_alg_values_supported: ["RS256"],
          code_challenge_methods_supported: ["S256"],
          token_endpoint_auth_methods_supported: ["client_secret_basic"],
        });
      case "/jwks":
        return Response.json({ keys: [jwk] });
      case "/token": {
        exchanges++;
        const form = new URLSearchParams(init.body);
        assert.equal(form.get("grant_type"), "authorization_code");
        assert.equal(form.get("redirect_uri"), trustedOrigin + sessionPath + "/callback");
        const verifier = createHash("sha256").update(form.get("code_verifier")).digest("base64url");
        assert.equal(verifier, authorization.searchParams.get("code_challenge"));
        const nonce = form.get("code") === "wrong-nonce" ? "different" : authorization.searchParams.get("nonce");
        const unsigned = encoded({ alg: "RS256", kid: jwk.kid }) + "." + encoded({
          iss: issuer, aud: browserClientId, sub: subject, iat: now, exp: now + 120, nonce, amr, email, email_verified: emailVerified,
        });
        const signedInput = form.get("code") === "tampered-id-token" ? unsigned + "." : unsigned;
        const signature = sign("sha256", Buffer.from(signedInput), privateKey).toString("base64url");
        return Response.json({
          access_token: "fixture-access", token_type: "Bearer", id_token: unsigned + "." + signature,
        });
      }
      case "/introspect":
        return Response.json({
          active: new URLSearchParams(init.body).get("token") === "fixture-access",
          iss: issuer, aud: "vinclea-ci", sub: subject, exp: now + 120, amr: ["pwd", "otp"],
        });
      case "/v1/validate": {
        const body = JSON.parse(init.body);
        scheduler.validations.push({ authorization: init.headers.authorization, requireComplete: body.requireComplete, placements: body.placements.length });
        if (scheduler.validate === "down") throw new Error("connection refused");
        const expected = body.snapshot.requirements.reduce((sum, item) => sum + item.sessionsPerWeek, 0);
        const reject = scheduler.validate === "reject";
        return Response.json({ valid: !reject, complete: !reject && scheduler.validate !== "incomplete" && body.placements.length === expected, placed: body.placements.length, expected,
          violations: reject ? [{ code: "teacher_overlap", requirementId: "x" }] : [], warnings: [] });
      }
      case "/v1/solve": {
        scheduler.calls.push({ authorization: init.headers.authorization, body: JSON.parse(init.body) });
        if (scheduler.gate) await scheduler.gate;
        if (scheduler.mode === "down") throw new Error("connection refused");
        if (scheduler.mode === "http500") return new Response(null, { status: 500 });
        if (scheduler.mode === "malformed") return Response.json({ nothing: true });
        const placements = scheduler.mode === "place" ? place(JSON.parse(init.body).snapshot) : [];
        const result = { jobStatus: "completed", solverStatus: "feasible", completeness: "partial", placements, unplaced: [], score: 0, solver: "fake", stats: {} };
        return Response.json({ result, validation: { valid: scheduler.mode !== "invalid", violations: scheduler.mode === "invalid" ? [{ code: "teacher_overlap" }] : [] }, solverVersion: "fake" });
      }
      default:
        return new Response(null, { status: 404 });
    }
  });

  // F12: this long scenario fires thousands of requests; the limits are scaled up here and verified separately below.
  const logged = [];
  const app = await main.createApp(runtime, { scale: 1000, log: (line) => logged.push(line) });
  t.after(() => app.close());
  const fixtureAdmin = new database.PrismaClient();
  t.after(async () => {
    try {
      await fixtureAdmin.$executeRaw`
        DELETE FROM public.membership_roles
        WHERE membership_id = ${fixture(12)}::uuid AND role_id = ${fixture(13)}::uuid
      `;
      await fixtureAdmin.$executeRaw`
        UPDATE public.users SET requires_mfa = false WHERE id = ${fixture(1)}::uuid
      `;
    } finally {
      await fixtureAdmin.$disconnect();
    }
  });
  await app.listen(0, "127.0.0.1");
  const base = await app.getUrl();
  const post = (path, headers) => fetch(base + path, { method: "POST", headers, redirect: "manual" });
  assert.equal((await post(sessionPath, { origin: trustedOrigin, authorization: "Bearer fixture-access" })).status, 404);
  assert.equal((await post(sessionPath + "/start", {})).status, 403);
  // F12: every response carries a request id and API security headers; the access log holds route patterns only.
  {
    const health = await fetch(base + "/health", { headers: { "x-request-id": "ci-request-0001" } });
    assert.equal(health.headers.get("x-request-id"), "ci-request-0001");
    assert.equal(health.headers.get("x-content-type-options"), "nosniff");
    assert.match(health.headers.get("content-security-policy"), /frame-ancestors 'none'/);
    const hostile = await fetch(base + "/health", { headers: { "x-request-id": "bad id" } });
    assert.match(hostile.headers.get("x-request-id"), /^[0-9a-f-]{36}$/);
    await fetch(base + "/api/v1/public/schedules/" + "S".repeat(43));
    const lines = logged.map((line) => JSON.parse(line));
    assert.ok(lines.some((line) => line.route === "/api/v1/public/schedules/:token" && line.status === 404 && typeof line.ms === "number"));
    assert.ok(!logged.join("\n").includes("S".repeat(43)));
  }
  // F13: readiness reports booleans only; metrics exist only with a configured token and never carry identifiers.
  {
    const ready = await fetch(base + "/ready");
    assert.equal(ready.status, 200);
    const readyBody = await ready.json();
    assert.equal(readyBody.status, "ready");
    assert.equal(readyBody.checks.database, true);
    assert.equal((await fetch(base + "/internal/metrics")).status, 404);
    const down = await main.createApp({ ...runtime, ready: async () => ({ database: false, scheduler: "unknown" }) }, { log: () => undefined });
    const token = "m".repeat(40);
    const instrumented = await main.createApp(runtime, { log: () => undefined }, { METRICS_TOKEN: token });
    try {
      await down.listen(0, "127.0.0.1");
      const failing = await fetch((await down.getUrl()) + "/ready");
      assert.equal(failing.status, 503);
      assert.deepEqual(await failing.json(), { status: "unavailable", checks: { database: false, scheduler: "unknown" } });
      await instrumented.listen(0, "127.0.0.1");
      const root = await instrumented.getUrl();
      await fetch(root + "/api/v1/public/schedules/" + "M".repeat(43));
      assert.equal((await fetch(root + "/internal/metrics")).status, 401);
      assert.equal((await fetch(root + "/internal/metrics", { headers: { authorization: "Bearer " + "x".repeat(40) } })).status, 401);
      const scrape = await fetch(root + "/internal/metrics", { headers: { authorization: "Bearer " + token } });
      assert.equal(scrape.status, 200);
      assert.match(scrape.headers.get("content-type"), /text\/plain/);
      const text = await scrape.text();
      assert.match(text, /vinclea_http_requests_total\{method="GET",route="\/api\/v1\/public\/schedules\/:token",status="4xx"\} 1/);
      assert.ok(!text.includes("M".repeat(43)) && !text.includes(token));
    } finally { await down.close(); await instrumented.close(); }
  }
  // F12: limits apply per caller and answer 429 with Retry-After; the public portal route is the strictest.
  {
    const limited = await main.createApp(runtime, { policies: { public: { limit: 4, windowMs: 60_000 }, write: { limit: 3, windowMs: 60_000 } }, trustedProxyHops: 0, log: () => undefined });
    try {
      await limited.listen(0, "127.0.0.1");
      const root = await limited.getUrl();
      const statuses = [];
      for (let i = 0; i < 6; i++) statuses.push((await fetch(root + "/api/v1/public/schedules/" + "L".repeat(43))).status);
      assert.deepEqual(statuses, [404, 404, 404, 404, 429, 429]);
      const denied = await fetch(root + "/api/v1/public/schedules/" + "L".repeat(43));
      assert.ok(Number(denied.headers.get("retry-after")) >= 1);
      assert.equal(denied.headers.get("cache-control"), "no-store");
      // Without a trusted proxy a client-supplied X-Forwarded-For cannot pick a fresh bucket (behind the web proxy only its last entry counts).
      const evaded = await fetch(root + "/api/v1/public/schedules/" + "L".repeat(43), { headers: { "x-forwarded-for": "198.51.100." + 7 } });
      assert.equal(evaded.status, 429);
      // Health and other classes are unaffected; sessions are separate buckets from addresses.
      assert.equal((await fetch(root + "/health")).status, 200);
      const writes = [];
      for (let i = 0; i < 5; i++) writes.push((await fetch(root + "/api/v1/institutions/" + fixture(7) + "/campuses", { method: "POST", headers: { cookie: "vinclea_session=a", "content-type": "application/json" }, body: "{}" })).status);
      assert.deepEqual(writes.map((status) => status === 429), [false, false, false, true, true]);
      const other = await fetch(root + "/api/v1/institutions/" + fixture(7) + "/campuses", { method: "POST", headers: { cookie: "vinclea_session=b", "content-type": "application/json" }, body: "{}" });
      assert.notEqual(other.status, 429);
    } finally { await limited.close(); }
  }

  // F12: deny by default. Every registered route, called with no session, must be refused (401/403) or hidden (404); only the
  // reviewed public routes may answer otherwise. A new route that forgets authorization fails here.
  {
    const instance = app.getHttpAdapter().getInstance();
    const stack = (instance.router ?? instance._router).stack;
    const routes = [];
    for (const layer of stack) if (layer.route) for (const method of Object.keys(layer.route.methods)) routes.push({ method: method.toUpperCase(), path: layer.route.path });
    assert.ok(routes.length > 100, "route enumeration found " + routes.length);
    const publicRoutes = new Map([
      ["GET /health", [200]],
      ["GET /ready", [200]],
      ["GET /internal/metrics", [404]],
      ["GET /api/v1/public/schedules/:token", [404]],
      ["POST /api/v1/auth/session/start", [303, 403]],
      ["POST /api/v1/auth/session/logout", [204]],
    ]);
    // Path segments such as :kind are validated before authorization (a closed list, nothing to learn), so try real values.
    const kinds = ["levels", "programs", "grades", "units", "buildings", "floors", "shifts", "blocks", "subjects", "teachers", "subject", "teacher", "equipment", "spaces", "window", "windows", "exception", "exceptions"];
    const unexpected = [];
    for (const route of routes) {
      const key = route.method + " " + route.path;
      const hasKind = route.path.includes(":kind");
      const statuses = [];
      for (const kind of hasKind ? kinds : [null]) {
        const url = base + route.path.replace(/:[A-Za-z]+/g, (name) => name === ":token" ? "A".repeat(43) : name === ":kind" ? kind : fixture(7)) + (route.path.endsWith("/export") ? "?format=csv" : "");
        const response = await fetch(url, { method: route.method, redirect: "manual", headers: route.method === "GET" ? {} : { "content-type": "application/json", "idempotency-key": "sweep", origin: trustedOrigin }, body: route.method === "GET" ? undefined : "{}" });
        statuses.push(response.status);
      }
      const allowed = publicRoutes.get(key) ?? [401, 403, 404];
      const refused = statuses.filter((status) => allowed.includes(status));
      if (refused.length === 0 || statuses.some((status) => !allowed.includes(status) && !(hasKind && status === 422))) unexpected.push(`${key} -> ${[...new Set(statuses)].join(",")}`);
    }
    assert.deepEqual(unexpected, []);
  }

  async function start() {
    const fromStart = await post(sessionPath + "/start", { origin: trustedOrigin });
    assert.equal(fromStart.status, 303);
    authorization = new URL(fromStart.headers.get("location"));
    assert.equal(authorization.searchParams.get("code_challenge_method"), "S256");
    assert.equal(authorization.searchParams.get("redirect_uri"), trustedOrigin + sessionPath + "/callback");
    return fromStart.headers.get("set-cookie").split(";")[0];
  }

  const callback = (code, cookie, state = authorization.searchParams.get("state")) =>
    fetch(base + sessionPath + "/callback?" + new URLSearchParams({ code, state }), {
      headers: { cookie }, redirect: "manual",
    });

  const failureCookie = await start();
  assert.equal((await callback("valid-code", failureCookie, "a".repeat(43))).status, 401);
  assert.equal(exchanges, 0);
  assert.equal((await callback("wrong-nonce", failureCookie)).status, 401);
  assert.equal(exchanges, 1);
  assert.equal((await callback("valid-code", failureCookie)).status, 401);
  assert.equal(exchanges, 1);

  amr = ["pwd", "otp"];
  assert.equal((await callback("tampered-id-token", await start())).status, 401);
  amr = undefined;
  const successCookie = await start();
  const signedIn = await callback("valid-code", successCookie);
  assert.equal(signedIn.status, 303);
  assert.equal(signedIn.headers.get("location"), "/");
  const cookie = signedIn.headers.getSetCookie().find((value) => value.startsWith("__Host-vinclea_session=")).split(";")[0];
  const readCampus = (tenant, id, session = cookie) =>
    fetch(base + campus(tenant, id), { headers: session ? { cookie: session } : {} });
  assert.equal((await readCampus(2, 4, "")).status, 401);
  const authorized = await readCampus(2, 4);
  assert.equal(authorized.status, 200);
  assert.deepEqual(await authorized.json(), { id: fixture(4), code: "ONE", name: "Campus One" });
  assert.equal((await readCampus(2, 5)).status, 404);
  assert.equal((await readCampus(3, 6)).status, 404);
  assert.equal((await readCampus(2, 6)).status, 404);
  await fixtureAdmin.$executeRaw`
    UPDATE public.memberships SET status = 'SUSPENDED' WHERE id = ${fixture(7)}::uuid
  `;
  assert.equal((await readCampus(2, 4)).status, 404);
  await fixtureAdmin.$executeRaw`
    UPDATE public.memberships SET status = 'ACTIVE' WHERE id = ${fixture(7)}::uuid
  `;
  await fixtureAdmin.$executeRaw`
    DELETE FROM public.membership_roles WHERE membership_id = ${fixture(7)}::uuid
  `;
  assert.equal((await readCampus(2, 4)).status, 404);
  await fixtureAdmin.$executeRaw`
    INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
    VALUES (${fixture(2)}::uuid, ${fixture(7)}::uuid, ${fixture(8)}::uuid)
  `;
  assert.equal((await post(sessionPath + "/logout", { cookie })).status, 403);
  assert.equal((await readCampus(2, 4)).status, 200);
  const signedOut = await post(sessionPath + "/logout", { cookie, origin: trustedOrigin });
  assert.equal(signedOut.status, 204);
  assert.match(signedOut.headers.get("set-cookie"), /Max-Age=0/);
  assert.equal((await readCampus(2, 4)).status, 401);
  assert.equal((await post(sessionPath + "/logout", { cookie, origin: trustedOrigin })).status, 204);
  const issuedBeforeMfa = await fixtureAdmin.$queryRaw`
    SELECT action FROM public.browser_session_audit
    WHERE actor_user_id = ${fixture(1)}::uuid ORDER BY action
  `;
  assert.deepEqual(issuedBeforeMfa, [{ action: "issued" }, { action: "revoked" }]);

  const ordinarySession = await callback("valid-code", await start());
  assert.equal(ordinarySession.status, 303);
  const ordinaryCookie = ordinarySession.headers.getSetCookie()
    .find((value) => value.startsWith("__Host-vinclea_session=")).split(";")[0];
  await fixtureAdmin.$executeRaw`
    INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
    VALUES (${fixture(3)}::uuid, ${fixture(12)}::uuid, ${fixture(13)}::uuid)
  `;
  assert.equal((await readCampus(2, 4, ordinaryCookie)).status, 401);

  for (const insufficient of [undefined, ["pwd"], ["otp"], ["pwd", "mfa"], "pwd otp", ["pwd", "otp", 1]]) {
    amr = insufficient;
    const denied = await callback("valid-code", await start());
    assert.equal(denied.status, 401);
    assert.ok(!denied.headers.getSetCookie().some((value) => value.startsWith("__Host-vinclea_session=")));
  }
  amr = ["pwd", "otp"];
  const elevated = await callback("valid-code", await start());
  assert.equal(elevated.status, 303);
  const elevatedCookie = elevated.headers.getSetCookie()
    .find((value) => value.startsWith("__Host-vinclea_session=")).split(";")[0];
  assert.equal((await readCampus(2, 4, elevatedCookie)).status, 200);
  assert.equal((await readCampus(2, 5, elevatedCookie)).status, 404);
  assert.equal((await readCampus(3, 6, elevatedCookie)).status, 404);
  assert.equal((await readCampus(2, 6, elevatedCookie)).status, 404);

  await fixtureAdmin.$executeRaw`
    DELETE FROM public.membership_roles
    WHERE membership_id = ${fixture(12)}::uuid AND role_id = ${fixture(13)}::uuid
  `;
  await fixtureAdmin.$executeRaw`
    UPDATE public.users SET requires_mfa = true WHERE id = ${fixture(1)}::uuid
  `;
  amr = ["pwd"];
  assert.equal((await callback("valid-code", await start())).status, 401);
  assert.equal((await readCampus(2, 4, ordinaryCookie)).status, 401);
  assert.equal((await readCampus(2, 4, elevatedCookie)).status, 200);

  const platform = (path, session) => fetch(base + "/api/v1/platform/" + path, {
    headers: session ? { cookie: session } : {},
  });
  assert.equal((await platform("tenants")).status, 401);
  assert.equal((await platform("tenants", elevatedCookie)).status, 403);
  assert.equal((await platform("plans", elevatedCookie)).status, 403);
  // The authenticated 403s are audited once (deduplicated); the unauthenticated 401 is not.
  assert.deepEqual(
    await fixtureAdmin.$queryRaw`SELECT operation, reason, target_id FROM public.platform_denials WHERE actor_user_id = ${fixture(1)}::uuid`,
    [{ operation: "catalog.read", reason: "permission", target_id: null }],
  );
  await fixtureAdmin.$executeRaw`
    INSERT INTO public.platform_catalog_readers (user_id) VALUES (${fixture(1)}::uuid)
  `;
  try {
    assert.equal((await platform("tenants", ordinaryCookie)).status, 401);
    const first = await platform("tenants?limit=1", elevatedCookie);
    assert.equal(first.status, 200);
    assert.match(first.headers.get("cache-control"), /no-store/);
    const page = await first.json();
    assert.equal(page.items.length, 1);
    assert.equal(page.items[0].id, fixture(2));
    assert.equal(page.nextCursor, fixture(2));
    const second = await platform("tenants?limit=1&cursor=" + page.nextCursor, elevatedCookie);
    assert.equal(second.status, 200);
    assert.deepEqual(await second.json(), {
      items: [{ id: fixture(3), slug: "session-ci-b", name: "Session CI B", timezone: "UTC", status: "ACTIVE" }],
      nextCursor: null,
    });
    assert.equal((await platform("tenants?cursor=invalid", elevatedCookie)).status, 422);
    assert.equal((await platform("plans?limit=101", elevatedCookie)).status, 422);
    const audit = (query = "", session = elevatedCookie) => fetch(base + "/api/v1/platform/audit-events" + query, { headers: { cookie: session } });
    assert.equal((await audit("", ordinaryCookie)).status, 401);
    assert.equal((await audit()).status, 403);
    await fixtureAdmin.$executeRaw`INSERT INTO public.platform_audit_readers (user_id) VALUES (${fixture(1)}::uuid)`;
    try {
      const firstPage = await audit("?limit=1");
      assert.equal(firstPage.status, 200);
      assert.match(firstPage.headers.get("cache-control"), /no-store/);
      const first = await firstPage.json();
      assert.equal(first.items.length, 1);
      assert.ok(first.nextCursor);
      const secondPage = await audit("?limit=1&cursor=" + encodeURIComponent(first.nextCursor));
      assert.equal(secondPage.status, 200);
      assert.notEqual((await secondPage.json()).items[0].id, first.items[0].id);
      for (const query of ["?limit=0", "?limit=101", "?cursor=garbage", "?cursor=2026-12-08T12:00:00.000Z"])
        assert.equal((await audit(query)).status, 422);
      const all = await (await audit("?limit=100")).json();
      // The 403s above were audited: the missing audit grant, the missing catalog reader grant, and so on.
      assert.ok(all.items.some((item) => item.operation === "audit.read" && item.outcome === "denied:permission" && item.actorUserId === fixture(1)));
      assert.ok(all.items.every((item) => !JSON.stringify(item).includes("@")));
    } finally {
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_audit_readers WHERE user_id = ${fixture(1)}::uuid`;
    }
    const publish = (body, key, session = elevatedCookie, origin = trustedOrigin) =>
      fetch(base + "/api/v1/platform/plans", {
        method: "POST", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key },
        body: JSON.stringify(body),
      });
    const draft = { key: "http-race", name: "Race", entitlements: [{ key: "campuses", limit: 2 }, { key: "courses", limit: null }] };
    assert.equal((await publish(draft, "plan-1")).status, 403);
    await fixtureAdmin.$executeRaw`INSERT INTO public.platform_plan_managers (user_id) VALUES (${fixture(1)}::uuid)`;
    try {
      assert.equal((await publish(draft, "plan-1", ordinaryCookie)).status, 401);
      assert.equal((await publish(draft, "plan-1", elevatedCookie, "https://evil.invalid")).status, 403);
      assert.equal((await publish({ ...draft, version: 9 }, "plan-1")).status, 422);
      assert.equal((await publish({ ...draft, entitlements: [{ key: "a", limit: -1 }] }, "plan-1")).status, 422);
      const first = await publish(draft, "plan-1");
      assert.equal(first.status, 201);
      assert.match(first.headers.get("cache-control"), /no-store/);
      const version1 = await first.json();
      assert.equal(version1.version, 1);
      const sameKey = await Promise.all([publish(draft, "plan-1"), publish(draft, "plan-1")]);
      assert.deepEqual(sameKey.map((response) => response.status), [201, 201]);
      for (const response of sameKey) assert.deepEqual(await response.json(), version1);
      assert.equal((await publish({ ...draft, name: "Other" }, "plan-1")).status, 409);
      // Concurrent publications with distinct keys get distinct, gap-free versions.
      const racing = await Promise.all(Array.from({ length: 6 }, (_, index) => publish(draft, "plan-race-" + index)));
      assert.ok(racing.every((response) => response.status === 201));
      const versions = (await Promise.all(racing.map((response) => response.json()))).map((plan) => plan.version);
      assert.deepEqual(versions.sort((left, right) => left - right), [2, 3, 4, 5, 6, 7]);
    } finally {
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_plan_creations`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.plan_entitlements WHERE plan_version_id IN (SELECT id FROM public.plan_versions WHERE key = 'http-race')`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.plan_versions WHERE key = 'http-race'`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_plan_managers WHERE user_id = ${fixture(1)}::uuid`;
    }
    const subscribe = (body, key, session = elevatedCookie, origin = trustedOrigin) =>
      fetch(base + "/api/v1/platform/subscriptions", {
        method: "POST", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key },
        body: JSON.stringify(body),
      });
    const planId = fixture(900);
    await fixtureAdmin.$executeRaw`INSERT INTO public.plan_versions (id, key, name, version) VALUES (${planId}::uuid, 'http-plan', 'HTTP', 1)`;
    const assignment = { institutionId: fixture(3), planVersionId: planId, periodStart: "2027-01-01", periodEnd: "2027-02-01" };
    assert.equal((await subscribe(assignment, "sub-1")).status, 403);
    await fixtureAdmin.$executeRaw`INSERT INTO public.platform_subscription_managers (user_id) VALUES (${fixture(1)}::uuid)`;
    try {
      assert.equal((await subscribe(assignment, "sub-1", ordinaryCookie)).status, 401);
      assert.equal((await subscribe(assignment, "sub-1", elevatedCookie, "https://evil.invalid")).status, 403);
      assert.equal((await subscribe({ ...assignment, status: "active" }, "sub-1")).status, 422);
      assert.equal((await subscribe({ ...assignment, periodEnd: "2026-12-31" }, "sub-1")).status, 422);
      assert.equal((await subscribe({ ...assignment, institutionId: fixture(999) }, "sub-missing")).status, 404);
      const created = await subscribe(assignment, "sub-1");
      assert.equal(created.status, 201);
      assert.match(created.headers.get("cache-control"), /no-store/);
      const subscription = await created.json();
      assert.equal(subscription.status, "pending_activation");
      assert.equal(subscription.institutionId, fixture(3));
      const replay = await subscribe(assignment, "sub-1");
      assert.equal(replay.status, 201);
      assert.deepEqual(await replay.json(), subscription);
      assert.equal((await subscribe({ ...assignment, periodEnd: "2027-03-01" }, "sub-1")).status, 409);
      assert.equal((await subscribe(assignment, "sub-2")).status, 409);
      const listed = await platform("subscriptions", elevatedCookie);
      assert.equal(listed.status, 200);
      assert.deepEqual((await listed.json()).items, [{ ...subscription, graceUntil: null, accepted: false }]);
      assert.equal((await platform("subscriptions", ordinaryCookie)).status, 401);
      // Concurrency: the same key twice replays one result; distinct keys create exactly one current subscription.
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_subscription_creations`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.subscriptions`;
      const repeated = await Promise.all([subscribe(assignment, "race-same"), subscribe(assignment, "race-same")]);
      assert.deepEqual(repeated.map((response) => response.status), [201, 201]);
      const [left, right] = await Promise.all(repeated.map((response) => response.json()));
      assert.deepEqual(left, right);
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_subscription_creations`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.subscriptions`;
      const racing = await Promise.all(Array.from({ length: 6 }, (_, index) => subscribe(assignment, "race-" + index)));
      assert.deepEqual(racing.map((response) => response.status).sort(), [201, 409, 409, 409, 409, 409]);
      assert.equal(Number((await fixtureAdmin.$queryRaw`SELECT count(*) AS n FROM public.subscriptions`)[0].n), 1);
      // F11: explicit transitions, provider-neutral payments, lapse evaluation and history.
      {
        const current = (await (await platform("subscriptions", elevatedCookie)).json()).items[0];
        const post = (path, body, key, session = elevatedCookie, origin = trustedOrigin) => fetch(base + "/api/v1/platform/" + path, {
          method: "POST", headers: { cookie: session, origin, "content-type": "application/json", ...(key ? { "idempotency-key": key } : {}) }, body: JSON.stringify(body) });
        const move = (action, key, extra = {}, session, origin) => post(`subscriptions/${current.id}/transitions`, { action, reason: "prueba http", graceEnd: null, planVersionId: null, ...extra }, key, session, origin);
        const pay = (body, session, origin) => post(`subscriptions/${current.id}/payments`, body, undefined, session, origin);
        assert.equal((await move("accept", "bt-1", {}, ordinaryCookie)).status, 401);
        assert.equal((await move("accept", "bt-1", {}, elevatedCookie, "https://evil.invalid")).status, 403);
        assert.equal((await move("accept", undefined)).status, 422);
        assert.equal((await move("explode", "bt-2")).status, 422);
        assert.equal((await move("start_grace", "bt-3")).status, 422);
        assert.equal((await move("suspend", "bt-4", { graceEnd: "2027-01-01" })).status, 422);
        assert.equal((await post(`subscriptions/${fixture(999)}/transitions`, { action: "suspend", reason: "x", graceEnd: null, planVersionId: null }, "bt-5")).status, 404);
        assert.equal((await post(`subscriptions/not-a-uuid/transitions`, { action: "suspend", reason: "x", graceEnd: null, planVersionId: null }, "bt-6")).status, 422);
        assert.equal((await move("activate", "bt-7")).status, 409);
        const accepted = await move("accept", "bt-8");
        assert.equal(accepted.status, 201);
        assert.equal((await accepted.json()).subscription.accepted, true);
        assert.equal((await move("accept", "bt-8")).status, 201);
        assert.equal((await move("accept", "bt-9")).status, 409);
        const activated = await (await move("activate", "bt-10")).json();
        assert.equal(activated.subscription.status, "active");
        // Payments: the same provider event twice is one payment; a changed repeat is a conflict; no card data fields are accepted.
        const event = { provider: "manual", eventId: "http-paid-1", kind: "paid", amountMinor: 150000, currency: "MXN", occurredAt: new Date(Date.now() - 3600_000).toISOString(), coversTo: "2027-03-01" };
        assert.equal((await pay(event, ordinaryCookie)).status, 401);
        assert.equal((await pay({ ...event, cardNumber: "4111111111111111" })).status, 422);
        assert.equal((await pay({ ...event, currency: "mxn" })).status, 422);
        assert.equal((await pay({ ...event, amountMinor: 1.5 })).status, 422);
        assert.equal((await pay({ ...event, coversTo: null })).status, 422);
        const first = await pay(event);
        assert.equal(first.status, 201);
        assert.equal((await first.json()).duplicate, false);
        const again = await (await pay(event)).json();
        assert.equal(again.duplicate, true);
        assert.equal((await pay({ ...event, amountMinor: 1 })).status, 409);
        assert.equal(Number((await fixtureAdmin.$queryRaw`SELECT count(*) AS n FROM public.subscription_payments`)[0].n), 1);
        // Lapse evaluation is dated and can never look into the future.
        assert.equal((await post("subscriptions/lapse", { asOf: "2199-01-01" }, "bl-1")).status, 422);
        const lapse = await post("subscriptions/lapse", { asOf: new Date().toISOString().slice(0, 10) }, "bl-2");
        assert.equal(lapse.status, 201);
        assert.equal((await lapse.json()).result.suspended, 0);
        // History is for platform readers and carries no idempotency keys.
        const history = await platform(`subscriptions/${current.id}/history`, elevatedCookie);
        assert.equal(history.status, 200);
        const body = await history.json();
        assert.ok(body.events.length >= 3 && body.payments.length === 1);
        assert.doesNotMatch(JSON.stringify(body), /idempot|digest/i);
        assert.equal((await platform(`subscriptions/${current.id}/history`, ordinaryCookie)).status, 401);
        assert.equal((await platform(`subscriptions/${fixture(999)}/history`, elevatedCookie)).status, 404);
      }
    } finally {
      for (const [table, trigger] of [["subscription_events", "subscription_events_append_only"], ["subscription_payments", "subscription_payments_append_only"]]) {
        await fixtureAdmin.$executeRawUnsafe(`ALTER TABLE public.${table} DISABLE TRIGGER ${trigger}`);
        await fixtureAdmin.$executeRawUnsafe(`DELETE FROM public.${table}`);
        await fixtureAdmin.$executeRawUnsafe(`ALTER TABLE public.${table} ENABLE TRIGGER ${trigger}`);
      }
      await fixtureAdmin.$executeRaw`DELETE FROM public.subscription_operations`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_subscription_creations`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.subscriptions`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_subscription_managers WHERE user_id = ${fixture(1)}::uuid`;
      await fixtureAdmin.$executeRaw`DELETE FROM public.plan_versions WHERE id = ${planId}::uuid`;
    }
    const edit = (id, body, key, session = elevatedCookie, origin = trustedOrigin) =>
      fetch(base + "/api/v1/platform/tenants/" + id, {
        method: "PATCH", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key },
        body: JSON.stringify(body),
      });
    assert.equal((await edit(fixture(2), { name: "Renamed" }, "edit-1")).status, 403);
    await fixtureAdmin.$executeRaw`INSERT INTO public.platform_institution_editors (user_id) VALUES (${fixture(1)}::uuid)`;
    try {
      assert.equal((await edit(fixture(2), { name: "Renamed" }, "edit-1", ordinaryCookie)).status, 401);
      assert.equal((await edit(fixture(2), { name: "Renamed" }, "edit-1", elevatedCookie, "https://evil.invalid")).status, 403);
      assert.equal((await edit(fixture(2), { name: "Renamed", timezone: "UTC" }, "edit-1")).status, 422);
      assert.equal((await edit(fixture(999), { name: "Renamed" }, "edit-missing")).status, 404);
      const edits = await Promise.all([
        edit(fixture(2), { name: "Renamed" }, "edit-1"),
        edit(fixture(2), { name: "Renamed" }, "edit-1"),
      ]);
      for (const response of edits) {
        assert.equal(response.status, 200);
        assert.equal((await response.json()).name, "Renamed");
      }
      assert.equal((await edit(fixture(2), { name: "Other" }, "edit-1")).status, 409);
      assert.equal((await edit(fixture(3), { name: "Renamed" }, "edit-1")).status, 409);
      const audit = await fixtureAdmin.$queryRaw`
        SELECT previous_name, requested_name FROM public.platform_institution_edits WHERE actor_user_id = ${fixture(1)}::uuid
      `;
      assert.deepEqual(audit, [{ previous_name: "Session CI A", requested_name: "Renamed" }]);
      assert.equal((await edit(fixture(2), { name: "Second edit" }, "edit-2")).status, 200);
      const replay = await edit(fixture(2), { name: "Renamed" }, "edit-1");
      assert.equal((await replay.json()).name, "Renamed");
      const persisted = await fixtureAdmin.$queryRaw`SELECT name FROM public.tenants WHERE id = ${fixture(2)}::uuid`;
      assert.deepEqual(persisted, [{ name: "Second edit" }]);
    } finally {
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_institution_editors WHERE user_id = ${fixture(1)}::uuid`;
      await fixtureAdmin.$executeRaw`UPDATE public.tenants SET name = 'Session CI A' WHERE id = ${fixture(2)}::uuid`;
    }
    assert.equal((await edit(fixture(2), { name: "Renamed" }, "edit-1")).status, 403);
    const statusChange = (id, status, key, session = elevatedCookie, origin = trustedOrigin) =>
      fetch(base + "/api/v1/platform/tenants/" + id + "/status", {
        method: "PATCH", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key },
        body: JSON.stringify({ status }),
      });
    assert.equal((await statusChange(fixture(2), "SUSPENDED", "suspend-1")).status, 403);
    await fixtureAdmin.$executeRaw`INSERT INTO public.platform_status_managers (user_id) VALUES (${fixture(1)}::uuid)`;
    try {
      assert.equal((await statusChange(fixture(2), "SUSPENDED", "suspend-1", ordinaryCookie)).status, 401);
      assert.equal((await statusChange(fixture(2), "SUSPENDED", "suspend-1", elevatedCookie, "https://evil.invalid")).status, 403);
      assert.deepEqual(
        await fixtureAdmin.$queryRaw`SELECT operation, reason FROM public.platform_denials WHERE actor_user_id = ${fixture(1)}::uuid AND operation = 'institution.status' ORDER BY reason`,
        [{ operation: "institution.status", reason: "origin" }, { operation: "institution.status", reason: "permission" }],
      );
      assert.equal((await statusChange(fixture(2), "INVITED", "invalid-1")).status, 422);
      assert.equal((await statusChange(fixture(999), "SUSPENDED", "missing-1")).status, 404);
      const suspensions = await Promise.all([
        statusChange(fixture(2), "SUSPENDED", "suspend-1"),
        statusChange(fixture(2), "SUSPENDED", "suspend-1"),
      ]);
      for (const response of suspensions) {
        assert.equal(response.status, 200);
        assert.equal((await response.json()).status, "SUSPENDED");
      }
      assert.equal((await readCampus(2, 4, elevatedCookie)).status, 404);
      assert.equal((await statusChange(fixture(2), "SUSPENDED", "suspend-2")).status, 409);
      assert.equal((await statusChange(fixture(2), "ACTIVE", "suspend-1")).status, 409);
      assert.equal((await statusChange(fixture(3), "SUSPENDED", "suspend-1")).status, 409);
      const reactivated = await statusChange(fixture(2), "ACTIVE", "reactivate-1");
      assert.equal(reactivated.status, 200);
      assert.equal((await reactivated.json()).status, "ACTIVE");
      assert.equal((await readCampus(2, 4, elevatedCookie)).status, 200);
      const replay = await statusChange(fixture(2), "SUSPENDED", "suspend-1");
      assert.equal(replay.status, 200);
      assert.equal((await replay.json()).status, "SUSPENDED");
      assert.equal((await readCampus(2, 4, elevatedCookie)).status, 200);
      await fixtureAdmin.$executeRaw`UPDATE public.tenants SET status = 'INVITED' WHERE id = ${fixture(3)}::uuid`;
      assert.equal((await statusChange(fixture(3), "ACTIVE", "activate-invited")).status, 409);
      const audit = await fixtureAdmin.$queryRaw`
        SELECT previous_status::text, requested_status::text FROM public.platform_status_changes
        WHERE actor_user_id = ${fixture(1)}::uuid ORDER BY occurred_at
      `;
      assert.deepEqual(audit, [
        { previous_status: "ACTIVE", requested_status: "SUSPENDED" },
        { previous_status: "SUSPENDED", requested_status: "ACTIVE" },
      ]);
    } finally {
      await fixtureAdmin.$executeRaw`DELETE FROM public.platform_status_managers WHERE user_id = ${fixture(1)}::uuid`;
      await fixtureAdmin.$executeRaw`UPDATE public.tenants SET status = 'ACTIVE' WHERE id IN (${fixture(2)}::uuid, ${fixture(3)}::uuid)`;
    }
    assert.equal((await statusChange(fixture(2), "SUSPENDED", "suspend-1")).status, 403);
    const plans = await platform("plans", elevatedCookie);
    assert.equal(plans.status, 200);
    assert.deepEqual(await plans.json(), { items: [], nextCursor: null });
  } finally {
    await fixtureAdmin.$executeRaw`DELETE FROM public.platform_catalog_readers WHERE user_id = ${fixture(1)}::uuid`;
  }
  assert.equal((await platform("tenants", elevatedCookie)).status, 403);

  const events = await fixtureAdmin.$queryRaw`
    SELECT action FROM public.browser_session_audit
    WHERE actor_user_id = ${fixture(1)}::uuid ORDER BY action
  `;
  assert.deepEqual(events, [{ action: "issued" }, { action: "issued" }, { action: "issued" }, { action: "revoked" }]);
  const registration = { slug: "onboarding-ci", name: "New school", timezone: "UTC", administratorEmail: "new-admin@example.invalid" };
  const register = (body, key, session = elevatedCookie, origin = trustedOrigin) =>
    fetch(base + "/api/v1/platform/tenants", { method: "POST", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key }, body: JSON.stringify(body) });
  const accept = (id, session, origin = trustedOrigin) => post("/api/v1/invitations/" + id + "/accept", { cookie: session, origin });
  assert.equal((await register(registration, "onboard")).status, 403);
  await fixtureAdmin.$executeRaw`INSERT INTO public.platform_onboarding_managers (user_id) VALUES (${fixture(1)}::uuid)`;
  assert.equal((await register(registration, "onboard", elevatedCookie, "https://evil.invalid")).status, 403);
  assert.equal((await register({...registration, status:"ACTIVE"}, "onboard")).status, 422);
  const registrations = await Promise.all([register(registration,"onboard"), register(registration,"onboard")]);
  for (const response of registrations) assert.equal(response.status, 201);
  const [created, replay] = await Promise.all(registrations.map(r => r.json()));
  assert.deepEqual(created, replay);
  assert.equal(created.institution.status, "INVITED");
  assert.equal((await register({...registration, name:"Other"}, "onboard")).status, 409);
  assert.equal((await register(registration, "new-key")).status, 409);
  assert.equal((await accept(created.invitationId, elevatedCookie)).status, 403);
  const manage = (id, action, key, session = elevatedCookie, origin = trustedOrigin, body = {}) =>
    fetch(base + "/api/v1/platform/invitations/" + id + "/" + action, { method: "POST", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key }, body: JSON.stringify(body) });
  assert.equal((await manage(created.invitationId,"revoke","bad-origin",elevatedCookie,"https://evil.invalid")).status,403);
  assert.equal((await manage(created.invitationId,"reissue","bad-body",elevatedCookie,trustedOrigin,{email:"other@example.invalid"})).status,422);
  assert.equal((await manage(created.invitationId,"invalid","bad-action")).status,422);
  assert.equal((await manage(fixture(999),"reissue","missing")).status,404);
  const rotations = await Promise.all([manage(created.invitationId,"reissue","rotate"),manage(created.invitationId,"reissue","rotate")]);
  assert.deepEqual(rotations.map(r=>r.status),[200,200]);
  const [rotated, rotationReplay] = await Promise.all(rotations.map(r=>r.json()));
  assert.deepEqual(rotated,rotationReplay);
  assert.notEqual(rotated.invitationId,created.invitationId);
  assert.equal(rotated.previousInvitationId,created.invitationId);
  assert.equal(rotated.status,"PENDING");
  assert.equal((await manage(created.invitationId,"reissue","another-rotation")).status,409);
  assert.equal((await manage(rotated.invitationId,"revoke","rotate")).status,409);
  const revoked = await manage(rotated.invitationId,"revoke","revoke");
  assert.equal(revoked.status,200);
  const revokedResult = await revoked.json();
  assert.equal(revokedResult.status,"REVOKED");
  assert.deepEqual(await (await manage(rotated.invitationId,"revoke","revoke")).json(),revokedResult);
  assert.equal((await manage(rotated.invitationId,"revoke","different-key")).status,409);
  subject = "new-invited-ci";
  email = registration.administratorEmail;
  emailVerified = true;
  amr = ["pwd","otp"];
  assert.equal((await callback("valid-code", await start())).status,401);
  const reissued = await manage(rotated.invitationId,"reissue","after-revoke");
  assert.equal(reissued.status,200);
  const currentInvitation = (await reissued.json()).invitationId;
  assert.notEqual(currentInvitation,rotated.invitationId);
  assert.deepEqual(await (await register(registration,"onboard")).json(),created);
  await fixtureAdmin.$executeRaw`DELETE FROM public.platform_onboarding_managers WHERE user_id=${fixture(1)}::uuid`;
  assert.equal((await manage(currentInvitation,"revoke","no-permission")).status,403);
  // Denied invitation management is audited: the bad origin earlier and the missing permission just now.
  assert.deepEqual(
    await fixtureAdmin.$queryRaw`SELECT reason FROM public.platform_denials WHERE operation = 'invitation.manage' ORDER BY reason`,
    [{ reason: "origin" }, { reason: "permission" }],
  );
  assert.equal((await register(registration, "onboard")).status, 403);
  subject = "new-invited-ci";
  email = registration.administratorEmail;
  emailVerified = false;
  assert.equal((await callback("valid-code", await start())).status, 401);
  emailVerified = true;
  amr = ["pwd"];
  assert.equal((await callback("valid-code", await start())).status, 401);
  amr = ["pwd","otp"];
  email = "uninvited@example.invalid";
  assert.equal((await callback("valid-code", await start())).status, 401);
  email = "session-ci@example.invalid";
  assert.equal((await callback("valid-code", await start())).status, 401);
  email = registration.administratorEmail;
  const enrolled = await callback("valid-code", await start());
  assert.equal(enrolled.status, 303);
  const invitedCookie = enrolled.headers.getSetCookie().find(v => v.startsWith("__Host-vinclea_session=")).split(";")[0];
  assert.equal((await accept(created.invitationId, invitedCookie, "https://evil.invalid")).status, 403);
  assert.equal((await accept(fixture(999), invitedCookie)).status, 404);
  assert.equal((await readCampus(2,4,invitedCookie)).status,404);
  const before = await fixtureAdmin.$queryRaw`SELECT status::text FROM public.tenants WHERE id=${created.institution.id}::uuid`;
  assert.deepEqual(before,[{status:"INVITED"}]);
  assert.equal((await accept(created.invitationId, invitedCookie)).status,409);
  assert.equal((await accept(rotated.invitationId, invitedCookie)).status,409);
  const accepted = await Promise.all([accept(currentInvitation, invitedCookie), accept(currentInvitation, invitedCookie)]);
  assert.deepEqual(accepted.map(r=>r.status).sort(),[200,409]);
  assert.equal((await accepted.find(r=>r.status===200).json()).status,"ACTIVE");
  const audit = await fixtureAdmin.$queryRaw`
    SELECT i.accepted_at IS NOT NULL AS accepted, m.status::text, r.key, r.requires_mfa AS mfa
    FROM public.institution_invitations i JOIN public.memberships m ON m.tenant_id=i.tenant_id AND m.user_id=i.accepted_by
    JOIN public.membership_roles mr ON mr.tenant_id=m.tenant_id AND mr.membership_id=m.id
    JOIN public.roles r ON r.tenant_id=mr.tenant_id AND r.id=mr.role_id
    WHERE i.id=${currentInvitation}::uuid
  `;
  assert.deepEqual(audit,[{accepted:true,status:"ACTIVE",key:"institution-admin",mfa:true}]);
  // The accepted institution-admin holds the approved F04 permissions and nothing else is implied.
  assert.deepEqual(await fixtureAdmin.$queryRaw`
    SELECT p.key FROM public.role_permissions rp JOIN public.permissions p ON p.id=rp.permission_id
    JOIN public.roles r ON r.tenant_id=rp.tenant_id AND r.id=rp.role_id
    WHERE r.tenant_id=${created.institution.id}::uuid AND r.key='institution-admin' ORDER BY p.key`,
    [{key:"academic-catalog:manage"},{key:"academic-planning:manage"},{key:"campus:manage"},{key:"institution:export"},{key:"portal:manage"},{key:"schedule:view"},{key:"scheduling:manage"},{key:"scheduling:publish"},{key:"spaces:manage"},{key:"structure:audit"},{key:"structure:manage"},{key:"subscription:view"}]);
  await fixtureAdmin.$executeRaw`INSERT INTO public.platform_onboarding_managers (user_id) VALUES (${fixture(1)}::uuid)`;
  assert.equal((await manage(currentInvitation,"reissue","after-accept")).status,409);
  assert.equal((await manage(currentInvitation,"revoke","after-accept")).status,409);
  const actions = await fixtureAdmin.$queryRaw`SELECT action FROM public.institution_invitation_actions WHERE actor_id=${fixture(1)}::uuid ORDER BY action`;
  assert.deepEqual(actions,[{action:"reissue"},{action:"reissue"},{action:"revoke"}]);
  assert.equal((await readCampus(2,4,invitedCookie)).status,404);
  // F04 institutional structure over HTTP: authorization is decided in PostgreSQL.
  {
    const structurePath = (suffix, tenant = 2) => `/api/v1/institutions/${fixture(tenant)}${suffix}`;
    const send = (suffix, body, key, { session = elevatedCookie, origin = trustedOrigin, tenant = 2 } = {}) =>
      fetch(base + structurePath(suffix, tenant), {
        method: "POST", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key },
        body: JSON.stringify(body),
      });
    assert.equal((await send("/campuses/" + fixture(4) + "/buildings", { code: "A", name: "Edificio A" }, "s-1")).status, 403);
    await fixtureAdmin.$executeRaw`
      INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
      SELECT ${fixture(2)}::uuid, ${fixture(8)}::uuid, id FROM public.permissions WHERE key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage', 'spaces:manage', 'scheduling:manage', 'scheduling:publish', 'schedule:view', 'portal:manage', 'subscription:view', 'institution:export')`;
    try {
      const campusPath = "/campuses/" + fixture(4);
      assert.equal((await send(campusPath + "/buildings", { code: "A", name: "Edificio A" }, "s-1", { session: "" })).status, 401);
      assert.equal((await send(campusPath + "/buildings", { code: "A", name: "Edificio A" }, "s-1", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(campusPath + "/buildings", { code: "A", name: "Edificio A", extra: 1 }, "s-1")).status, 422);
      assert.equal((await send(campusPath + "/buildings", { code: "A", name: "Edificio A" }, "")).status, 422);
      const building = await send(campusPath + "/buildings", { code: "A", name: "Edificio A" }, "s-1");
      assert.equal(building.status, 201);
      const created = await building.json();
      assert.deepEqual(await (await send(campusPath + "/buildings", { code: "A", name: "Edificio A" }, "s-1")).json(), created);
      assert.equal((await send(campusPath + "/buildings", { code: "A", name: "Otro" }, "s-1")).status, 409);
      assert.equal((await send(campusPath + "/buildings", { code: "A", name: "Duplicado" }, "s-2")).status, 409);
      assert.equal((await send(`${campusPath}/buildings/${created.id}/floors`, { level: 0, label: "Planta baja", accessible: true }, "s-3")).status, 201);
      assert.equal((await send(`${campusPath}/buildings/${created.id}/floors`, { level: 0, label: "Otra", accessible: false }, "s-4")).status, 409);
      // Campus 5 has no grant for this member; campus 6 belongs to another institution.
      assert.equal((await send("/campuses/" + fixture(5) + "/buildings", { code: "B", name: "Sin concesión" }, "s-5")).status, 403);
      assert.equal((await send("/campuses/" + fixture(6) + "/buildings", { code: "B", name: "Ajeno" }, "s-5")).status, 403);
      assert.equal((await send(campusPath + "/buildings", { code: "B", name: "Otra institución" }, "s-5", { tenant: 3 })).status, 403);
      // Catalog, units and calendar.
      const level = await send("/academic/levels", { code: "PRIM", name: "Primaria", position: 1 }, "s-6");
      assert.equal(level.status, 201);
      const levelId = (await level.json()).id;
      assert.equal((await send(`/academic/levels/${levelId}/grades`, { code: "1", name: "Primero", position: 1, programId: null }, "s-7")).status, 201);
      assert.equal((await send(`/academic/levels/${levelId}/grades`, { code: "2", name: "Segundo", position: 2, programId: fixture(999) }, "s-8")).status, 404);
      assert.equal((await send(campusPath + "/units", { code: "FAC", name: "Facultad", parentId: null }, "s-9")).status, 201);
      const shift = await send(campusPath + "/shifts", { code: "AM", name: "Matutino" }, "s-10");
      assert.equal(shift.status, 201);
      const shiftId = (await shift.json()).id;
      assert.equal((await send(`${campusPath}/shifts/${shiftId}/blocks`, { weekday: 1, start: "07:00", end: "07:50" }, "s-11")).status, 201);
      assert.equal((await send(`${campusPath}/shifts/${shiftId}/blocks`, { weekday: 1, start: "07:30", end: "08:00" }, "s-12")).status, 409);
      assert.equal((await send(`${campusPath}/shifts/${shiftId}/blocks`, { weekday: 1, start: "09:00", end: "08:00" }, "s-13")).status, 422);
      assert.equal((await send(campusPath + "/calendar-exceptions", { date: "2027-01-11", kind: "REPLACE", reason: "Junta", shiftId, blocks: [{ start: "09:00", end: "09:50" }] }, "s-14")).status, 201);
      assert.equal((await send(campusPath + "/calendar-exceptions", { date: "2027-01-11", kind: "NO_CLASSES", reason: "Otra", shiftId, blocks: [] }, "s-15")).status, 409);
      assert.equal((await send(campusPath + "/calendar-exceptions", { date: "2027-02-30", kind: "NO_CLASSES", reason: "Fecha imposible", shiftId: null, blocks: [] }, "s-16")).status, 422);
      assert.equal((await send(campusPath + "/calendar-exceptions", { date: "2027-01-12", kind: "NO_CLASSES", reason: "Festivo", shiftId: null, blocks: [] }, "s-17")).status, 201);
      // Reads use the same server-side authorization as the writes.
      const get = (path, session = elevatedCookie) => fetch(base + "/api/v1" + path, { headers: session ? { cookie: session } : {} });
      assert.equal((await get("/me/structure-scope", "")).status, 401);
      const scope = await (await get("/me/structure-scope")).json();
      assert.equal(scope.institutions.length, 1);
      assert.equal(scope.institutions[0].id, fixture(2));
      assert.deepEqual(scope.institutions[0].campuses.map((c) => c.id), [fixture(4)]);
      assert.equal(scope.institutions[0].canManageCatalog, true);
      const readStructure = await get(`/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`);
      assert.equal(readStructure.status, 200);
      const structure = (await readStructure.json()).structure;
      assert.deepEqual(structure.buildings.map((b) => b.code), ["A"]);
      assert.equal(structure.buildings[0].floors.length, 1);
      assert.equal(structure.shifts[0].blocks.length, 1);
      assert.equal(structure.exceptions.length, 2);
      assert.equal((await get(`/institutions/${fixture(2)}/campuses/${fixture(5)}/structure`)).status, 403);
      assert.equal((await get(`/institutions/${fixture(3)}/campuses/${fixture(6)}/structure`)).status, 403);
      assert.equal((await get(`/institutions/${fixture(2)}/campuses/${fixture(6)}/structure`)).status, 403);
      assert.equal((await get(`/institutions/not-a-uuid/campuses/${fixture(4)}/structure`)).status, 422);
      assert.equal((await get(`/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`, "")).status, 401);
      // Hardening: a quota per institution. Only requests the database authorized are charged, so strangers cannot burn another institution's quota.
      {
        const quotaApp = await main.createApp(runtime, { log: () => undefined }, { API_TENANT_RATE_LIMIT: "3" });
        try {
          await quotaApp.listen(0, "127.0.0.1");
          const quotaRoot = await quotaApp.getUrl();
          const read = (tenant, session = elevatedCookie) => fetch(`${quotaRoot}/api/v1/institutions/${tenant}/campuses/${fixture(4)}/structure`, { headers: session ? { cookie: session } : {} });
          for (let i = 0; i < 4; i++) assert.equal((await read(fixture(2), "")).status, 401); // unauthenticated: not charged
          for (let i = 0; i < 3; i++) assert.equal((await read(fixture(2))).status, 200);
          const over = await read(fixture(2));
          assert.equal(over.status, 429);
          assert.equal((await over.json()).statusCode, 429);
          assert.equal((await read(fixture(3))).status, 403); // another institution is neither limited nor charged by this one
          assert.equal((await read(fixture(3))).status, 403);
        } finally { await quotaApp.close(); }
        // The load-test multiplier scales the institution quota too (a limit of 3 with scale 1000 is 3000): ten authorized reads all pass.
        const scaledApp = await main.createApp(runtime, { scale: 1000, log: () => undefined }, { API_TENANT_RATE_LIMIT: "3" });
        try {
          await scaledApp.listen(0, "127.0.0.1");
          const scaledRoot = await scaledApp.getUrl();
          for (let i = 0; i < 10; i++) assert.equal((await fetch(`${scaledRoot}/api/v1/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`, { headers: { cookie: elevatedCookie } })).status, 200);
        } finally { await scaledApp.close(); }
      }
      const catalog = await get(`/institutions/${fixture(2)}/academic/catalog`);
      assert.equal(catalog.status, 200);
      assert.deepEqual((await catalog.json()).levels.map((l) => l.code), ["PRIM"]);
      assert.equal((await get(`/institutions/${fixture(3)}/academic/catalog`)).status, 403);
      // Deactivation: parents with active children conflict, leaves go first, replays are stable.
      const buildingId = structure.buildings[0].id, floorId = structure.buildings[0].floors[0].id;
      const toggle = (kind, element, active, key, opts) => send(`${campusPath}/${kind}/${element}/activation`, { active }, key, opts);
      assert.equal((await toggle("buildings", buildingId, false, "a-1")).status, 409);
      const off = await toggle("floors", floorId, false, "a-2");
      assert.equal(off.status, 201);
      assert.deepEqual(await off.json(), { kind: "floor", id: floorId, active: false });
      assert.deepEqual(await (await toggle("floors", floorId, false, "a-2")).json(), { kind: "floor", id: floorId, active: false });
      assert.equal((await toggle("floors", floorId, true, "a-2")).status, 409);
      assert.equal((await toggle("buildings", buildingId, false, "a-3")).status, 201);
      assert.equal((await toggle("floors", floorId, true, "a-4")).status, 409);
      assert.equal((await get(`/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`).then((r) => r.json())).structure.buildings[0].active, false);
      assert.equal((await toggle("buildings", buildingId, true, "a-5")).status, 201);
      assert.equal((await toggle("floors", floorId, true, "a-6")).status, 201);
      // Invalid kind, body, ids, origin, session and scope are refused before or by the database.
      assert.equal((await toggle("campuses", buildingId, false, "a-7")).status, 422);
      assert.equal((await toggle("levels", buildingId, false, "a-7")).status, 422);
      assert.equal((await send(`${campusPath}/buildings/${buildingId}/activation`, { active: "no" }, "a-8")).status, 422);
      assert.equal((await send(`${campusPath}/buildings/not-a-uuid/activation`, { active: false }, "a-8")).status, 422);
      assert.equal((await toggle("buildings", buildingId, false, "a-9", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await toggle("buildings", buildingId, false, "a-9", { session: "" })).status, 401);
      assert.equal((await toggle("buildings", buildingId, false, "a-9", { tenant: 3 })).status, 403);
      assert.equal((await send(`/campuses/${fixture(5)}/buildings/${buildingId}/activation`, { active: false }, "a-10")).status, 403);
      assert.equal((await toggle("buildings", fixture(999), false, "a-11")).status, 404);
      // Academic catalog kinds go through the tenant-wide route.
      const catalogLevelId = (await (await get(`/institutions/${fixture(2)}/academic/catalog`)).json()).levels[0].id;
      const academic = (kind, element, active, key, opts) =>
        send(`/academic/${kind}/${element}/activation`, { active }, key, opts);
      const catalogLevel = (await (await get(`/institutions/${fixture(2)}/academic/catalog`)).json()).levels[0];
      assert.equal((await academic("levels", catalogLevelId, false, "a-12")).status, 409);
      assert.ok(catalogLevel.grades.length > 0);
      const gradeId = catalogLevel.grades[0].id;
      assert.equal((await academic("grades", gradeId, false, "a-12b")).status, 201);
      assert.equal((await academic("grades", gradeId, true, "a-13")).status, 201);
      assert.equal((await academic("buildings", catalogLevelId, false, "a-14")).status, 422);
      assert.equal((await academic("levels", catalogLevelId, false, "a-15", { tenant: 3 })).status, 403);
      assert.equal((await academic("levels", fixture(999), false, "a-16")).status, 404);
      assert.equal((await academic("levels", catalogLevelId, false, "a-17", { session: ordinaryCookie })).status, 401);
      // Editing names and codes (PATCH): ids in the path, never in the body; denials as for creation.
      const patch = (suffix, body, key, { session = elevatedCookie, origin = trustedOrigin, tenant = 2 } = {}) =>
        fetch(base + structurePath(suffix, tenant), {
          method: "PATCH", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key }, body: JSON.stringify(body),
        });
      const edited = await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "Edificio renombrado" }, "p-1");
      assert.equal(edited.status, 200);
      assert.deepEqual(await edited.json(), { kind: "building", id: buildingId, code: "A2", name: "Edificio renombrado" });
      assert.deepEqual(await (await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "Edificio renombrado" }, "p-1")).json(), { kind: "building", id: buildingId, code: "A2", name: "Edificio renombrado" });
      assert.equal((await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "Otro nombre" }, "p-1")).status, 409);
      assert.equal((await get(`/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`).then((r) => r.json())).structure.buildings[0].code, "A2");
      assert.equal((await patch(`${campusPath}/floors/${floorId}`, { label: "Planta renombrada", accessible: false }, "p-2")).status, 200);
      assert.equal((await patch(`${campusPath}/floors/${floorId}`, { code: "X", name: "Planta" }, "p-3")).status, 422);
      assert.equal((await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "X", level: 3 }, "p-4")).status, 422);
      assert.equal((await patch(`${campusPath}/campuses/${buildingId}`, { code: "A2", name: "X" }, "p-5")).status, 422);
      assert.equal((await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "X" }, "p-6", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "X" }, "p-6", { session: "" })).status, 401);
      assert.equal((await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "X" }, "p-6", { tenant: 3 })).status, 403);
      assert.equal((await patch(`${campusPath}/buildings/${fixture(999)}`, { code: "Q", name: "X" }, "p-7")).status, 404);
      assert.equal((await patch(`${campusPath}/buildings/${buildingId}`, { code: "A2", name: "X" }, "p-8", { session: ordinaryCookie })).status, 401);
      assert.equal((await patch(`/academic/levels/${catalogLevelId}`, { code: "PRIM2", name: "Primaria renombrada" }, "p-9")).status, 200);
      assert.equal((await patch(`/academic/levels/${catalogLevelId}`, { code: "PRIM2", name: "X" }, "p-10", { tenant: 3 })).status, 403);
      assert.equal((await patch(`/academic/buildings/${catalogLevelId}`, { code: "Q", name: "X" }, "p-11")).status, 422);
      // Audit of structure operations: newest first, paginated, institution-scoped, needs structure:audit.
      const auditPath = `/institutions/${fixture(2)}/structure-audit`;
      assert.equal((await get(auditPath, "")).status, 401);
      const firstPage = await get(auditPath + "?limit=5");
      assert.equal(firstPage.status, 200);
      const auditOne = await firstPage.json();
      assert.equal(auditOne.events.length, 5);
      assert.equal(typeof auditOne.nextCursor, "string");
      assert.ok(auditOne.events.every((event, index, all) => index === 0 || all[index - 1].at >= event.at));
      const secondPage = await (await get(`${auditPath}?limit=100&cursor=${encodeURIComponent(auditOne.nextCursor)}`)).json();
      assert.equal(secondPage.nextCursor, null);
      const ids = [...auditOne.events, ...secondPage.events].map((event) => event.id);
      assert.equal(new Set(ids).size, ids.length);
      const everything = [...auditOne.events, ...secondPage.events];
      assert.ok(everything.some((event) => event.kind === "operation" && event.operation === "structure.update"));
      assert.ok(everything.some((event) => event.kind === "operation" && event.operation === "structure.set_active"));
      // Idempotency keys are never exposed: compare whole JSON string values (a substring could match inside a UUID or hash).
      const usedKeys = ["s-1", "s-2", "s-3", "a-1", "a-2", "a-3", "p-1", "p-2", "p-9", "au-1"];
      assert.ok(everything.every((event) => Object.values(event).every((value) => !usedKeys.includes(value))));
      assert.equal((await get(auditPath + "?limit=0")).status, 422);
      assert.equal((await get(auditPath + "?cursor=garbage")).status, 422);
      assert.equal((await get(`/institutions/not-a-uuid/structure-audit`)).status, 422);
      assert.equal((await get(`/institutions/${fixture(3)}/structure-audit`)).status, 403);
      assert.equal((await get(auditPath, ordinaryCookie)).status, 401);
      // A denial through the API is recorded and shows up for the auditor.
      assert.equal((await send("/campuses/" + fixture(5) + "/buildings", { code: "B", name: "Sin concesión" }, "au-1")).status, 403);
      const afterDenial = await (await get(auditPath + "?limit=5")).json();
      assert.ok(afterDenial.events.some((event) => event.kind === "denial" && event.operation === "building.create" && event.campusId === fixture(5)));
      // F05 slice 1: academic planning catalogs (periods, subjects, teachers) need academic-planning:manage.
      const planPath = "/academic/planning";
      assert.equal((await get(`/institutions/${fixture(2)}/academic/planning`, "")).status, 401);
      assert.equal((await get(`/institutions/${fixture(3)}/academic/planning`)).status, 403);
      const periodBody = { code: "2027-A", name: "Semestre A", startDate: "2027-02-01", endDate: "2027-06-30" };
      const periodCreated = await send(`${planPath}/periods`, periodBody, "pl-1");
      assert.equal(periodCreated.status, 201);
      const period = await periodCreated.json();
      assert.equal(period.status, "DRAFT");
      assert.deepEqual(await (await send(`${planPath}/periods`, periodBody, "pl-1")).json(), period);
      assert.equal((await send(`${planPath}/periods`, { ...periodBody, name: "Otro" }, "pl-2")).status, 409);
      assert.equal((await send(`${planPath}/periods`, { ...periodBody, startDate: "2027-07-01" }, "pl-3")).status, 422);
      assert.equal((await send(`${planPath}/periods`, { code: "X", name: "X" }, "pl-4")).status, 422);
      assert.equal((await send(`${planPath}/periods`, { ...periodBody, startDate: "2027-02-30" }, "pl-5")).status, 422);
      assert.equal((await send(`${planPath}/periods`, { ...periodBody, code: "2027-Z" }, "pl-6", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(`${planPath}/periods`, { ...periodBody, code: "2027-Z" }, "pl-6", { tenant: 3 })).status, 403);
      assert.equal((await send(`${planPath}/groups`, periodBody, "pl-7")).status, 422);
      const subjectCreated = await send(`${planPath}/subjects`, { code: "MAT", name: "Matemática" }, "pl-8");
      assert.equal(subjectCreated.status, 201);
      const subject = await subjectCreated.json();
      assert.equal((await send(`${planPath}/subjects`, { code: "MAT", name: "Dup" }, "pl-9")).status, 409);
      assert.equal((await send(`${planPath}/subjects`, { code: "FIS", name: "Física", startDate: "2027-01-01" }, "pl-10")).status, 422);
      const teacher = await (await send(`${planPath}/teachers`, { code: "D1", name: "Docente Uno" }, "pl-11")).json();
      assert.equal((await patch(`${planPath}/subjects/${subject.id}`, { code: "MAT", name: "Matemáticas" }, "pl-12")).status, 200);
      assert.equal((await patch(`${planPath}/subjects/${teacher.id}`, { code: "Q", name: "Q" }, "pl-13")).status, 404);
      assert.equal((await send(`${planPath}/subjects/${subject.id}/activation`, { active: false }, "pl-14")).status, 201);
      assert.equal((await send(`${planPath}/periods/${period.id}/activation`, { active: false }, "pl-15")).status, 422);
      assert.equal((await send(`${planPath}/periods/${period.id}/status`, { status: "ACTIVE" }, "pl-16")).status, 201);
      assert.equal((await send(`${planPath}/periods/${period.id}/status`, { status: "DRAFT" }, "pl-17")).status, 409);
      assert.equal((await send(`${planPath}/periods/${period.id}/status`, { status: "BOGUS" }, "pl-18")).status, 422);
      assert.equal((await send(`${planPath}/periods/${period.id}/status`, { status: "ARCHIVED" }, "pl-19")).status, 201);
      assert.equal((await patch(`${planPath}/periods/${period.id}`, { ...periodBody, name: "Editado" }, "pl-20")).status, 409);
      const planning = await (await get(`/institutions/${fixture(2)}/academic/planning`)).json();
      assert.equal(planning.planning.periods[0].status, "ARCHIVED");
      assert.equal(planning.planning.periods[0].startDate, "2027-02-01");
      assert.equal(planning.planning.subjects[0].active, false);
      assert.equal(planning.planning.teachers.length, 1);
      assert.equal((await get(`/institutions/${fixture(2)}/academic/planning`, ordinaryCookie)).status, 401);
      assert.equal((await get("/me/structure-scope").then((r) => r.json())).institutions[0].canPlan, true);
      // F05 slice 2: groups (campus-scoped) and curriculum.
      const groupsPath = `${planPath}/campuses/${fixture(4)}/groups`;
      const periodB = await (await send(`${planPath}/periods`, { code: "2027-B", name: "Semestre B", startDate: "2027-08-01", endDate: "2027-12-15" }, "gc-1")).json();
      const gradeForGroups = await (await send("/academic/levels/" + catalogLevelId + "/grades", { code: "GGRP", name: "Grado grupos", position: 1, programId: null }, "gc-2")).json();
      const groupBody = { periodId: periodB.id, gradeId: gradeForGroups.id, code: "1A", size: 30 };
      const groupCreated = await send(groupsPath, groupBody, "gc-3");
      assert.equal(groupCreated.status, 201);
      const group = await groupCreated.json();
      assert.deepEqual(await (await send(groupsPath, groupBody, "gc-3")).json(), group);
      assert.equal((await send(groupsPath, { ...groupBody, size: 31 }, "gc-3")).status, 409);
      assert.equal((await send(groupsPath, groupBody, "gc-4")).status, 409);
      assert.equal((await send(groupsPath, { ...groupBody, size: 0, code: "X" }, "gc-5")).status, 422);
      assert.equal((await send(groupsPath, { ...groupBody, size: 1.5, code: "X" }, "gc-5")).status, 422);
      assert.equal((await send(groupsPath, { ...groupBody, periodId: "nope", code: "X" }, "gc-6")).status, 422);
      assert.equal((await send(groupsPath, { ...groupBody, extra: 1, code: "X" }, "gc-7")).status, 422);
      assert.equal((await send(groupsPath, { ...groupBody, gradeId: fixture(999), code: "X" }, "gc-8")).status, 404);
      assert.equal((await send(groupsPath, { ...groupBody, code: "X" }, "gc-9", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(groupsPath, { ...groupBody, code: "X" }, "gc-9", { session: "" })).status, 401);
      assert.equal((await send(`${planPath}/campuses/${fixture(5)}/groups`, { ...groupBody, code: "X" }, "gc-10")).status, 403);
      assert.equal((await send(groupsPath, { ...groupBody, code: "X" }, "gc-11", { tenant: 3 })).status, 403);
      assert.equal((await patch(`${groupsPath}/${group.id}`, { code: "1B", size: 28 }, "gc-12")).status, 200);
      assert.equal((await patch(`${groupsPath}/${group.id}`, { code: "1B", size: 28, periodId: periodB.id }, "gc-13")).status, 422);
      assert.equal((await send(`${groupsPath}/${group.id}/activation`, { active: false }, "gc-14")).status, 201);
      const groupList = await (await get(`/institutions/${fixture(2)}${groupsPath}`)).json();
      assert.equal(groupList.groups.length, 1);
      assert.equal(groupList.groups[0].code, "1B");
      assert.equal(groupList.groups[0].active, false);
      assert.equal((await get(`/institutions/${fixture(2)}${planPath}/campuses/${fixture(5)}/groups`)).status, 403);
      assert.equal((await get(`/institutions/${fixture(2)}${groupsPath}`, "")).status, 401);
      const curriculumPath = `${planPath}/curriculum`;
      const subjectC = await (await send(`${planPath}/subjects`, { code: "LEN", name: "Lengua" }, "gc-15")).json();
      const curriculumBody = { gradeId: gradeForGroups.id, subjectId: subjectC.id, sessionsPerWeek: 4, sessionMinutes: 50 };
      const entryCreated = await send(curriculumPath, curriculumBody, "gc-16");
      assert.equal(entryCreated.status, 201);
      const entry = await entryCreated.json();
      assert.deepEqual(await (await send(curriculumPath, curriculumBody, "gc-16")).json(), entry);
      const entryUpdated = await (await send(curriculumPath, { ...curriculumBody, sessionsPerWeek: 5 }, "gc-17")).json();
      assert.equal(entryUpdated.id, entry.id);
      assert.equal(entryUpdated.sessionsPerWeek, 5);
      assert.equal((await send(curriculumPath, { ...curriculumBody, sessionsPerWeek: 0 }, "gc-18")).status, 422);
      assert.equal((await send(curriculumPath, { ...curriculumBody, sessionMinutes: 241 }, "gc-18")).status, 422);
      assert.equal((await send(curriculumPath, { ...curriculumBody, subjectId: "x" }, "gc-18")).status, 422);
      assert.equal((await send(curriculumPath, { ...curriculumBody, subjectId: fixture(999) }, "gc-19")).status, 404);
      assert.equal((await send(curriculumPath, { ...curriculumBody, subjectId: subject.id }, "gc-20")).status, 404);
      assert.equal((await send(curriculumPath, curriculumBody, "gc-21", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(curriculumPath, curriculumBody, "gc-21", { tenant: 3 })).status, 403);
      assert.equal((await send(`${curriculumPath}/${entry.id}/activation`, { active: false }, "gc-22")).status, 201);
      assert.equal((await send(`${curriculumPath}/${fixture(999)}/activation`, { active: false }, "gc-23")).status, 404);
      const curriculumRead = await (await get(`/institutions/${fixture(2)}${curriculumPath}`)).json();
      assert.equal(curriculumRead.curriculum.length, 1);
      assert.equal(curriculumRead.curriculum[0].active, false);
      assert.equal((await get(`/institutions/${fixture(2)}${curriculumPath}`, "")).status, 401);
      assert.equal((await get(`/institutions/${fixture(3)}/academic/planning/curriculum`)).status, 403);
      // F05 slice 3: teaching assignments and explicit joint sessions.
      const planBase = `${planPath}/campuses/${fixture(4)}`;
      const readPlan = (session = elevatedCookie) => get(`/institutions/${fixture(2)}${planBase}/teaching-plan`, session);
      assert.equal((await send(curriculumPath, curriculumBody, "ta-0")).status, 201);
      const teacherA = await (await send(`${planPath}/teachers`, { code: "D9", name: "Docente Nueve" }, "ta-1")).json();
      const teacherB = await (await send(`${planPath}/teachers`, { code: "D8", name: "Docente Ocho" }, "ta-2")).json();
      const groupX = await (await send(groupsPath, { ...groupBody, code: "2A", size: 20 }, "ta-3")).json();
      const groupY = await (await send(groupsPath, { ...groupBody, code: "2B", size: 22 }, "ta-4")).json();
      const assign = (groupId, teacherId, key, opts) => send(`${planBase}/assignments`, { groupId, subjectId: subjectC.id, teacherId }, key, opts);
      const assigned = await assign(groupX.id, teacherA.id, "ta-5");
      assert.equal(assigned.status, 201);
      const assignmentX = await assigned.json();
      assert.deepEqual(await (await assign(groupX.id, teacherA.id, "ta-5")).json(), assignmentX);
      assert.equal((await assign(groupX.id, teacherB.id, "ta-5")).status, 409);
      assert.equal((await assign(groupY.id, teacherA.id, "ta-6")).status, 201);
      assert.equal((await assign(fixture(999), teacherA.id, "ta-7")).status, 404);
      assert.equal((await assign(groupX.id, "x", "ta-8")).status, 422);
      assert.equal((await send(`${planBase}/assignments`, { groupId: groupX.id, subjectId: subjectC.id }, "ta-9")).status, 422);
      assert.equal((await assign(groupX.id, teacherA.id, "ta-10", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await assign(groupX.id, teacherA.id, "ta-10", { tenant: 3 })).status, 403);
      assert.equal((await send(`${planPath}/campuses/${fixture(5)}/assignments`, { groupId: groupX.id, subjectId: subjectC.id, teacherId: teacherA.id }, "ta-11")).status, 403);
      const jointBody = { periodId: periodB.id, subjectId: subjectC.id, teacherId: teacherA.id, code: "TC", groupIds: [groupX.id, groupY.id] };
      const jointCreated = await send(`${planBase}/joint-sessions`, jointBody, "ta-12");
      assert.equal(jointCreated.status, 201);
      const joint = await jointCreated.json();
      assert.equal(joint.totalSize, 42);
      assert.deepEqual(await (await send(`${planBase}/joint-sessions`, jointBody, "ta-12")).json(), joint);
      assert.equal((await send(`${planBase}/joint-sessions`, { ...jointBody, code: "TC2" }, "ta-13")).status, 409);
      assert.equal((await send(`${planBase}/joint-sessions`, { ...jointBody, code: "TC3", groupIds: [groupX.id] }, "ta-14")).status, 422);
      assert.equal((await send(`${planBase}/joint-sessions`, { ...jointBody, code: "TC3", groupIds: [groupX.id, groupX.id] }, "ta-14")).status, 422);
      assert.equal((await send(`${planBase}/joint-sessions`, { ...jointBody, code: "TC3", teacherId: teacherB.id }, "ta-15")).status, 404);
      assert.equal((await assign(groupX.id, teacherB.id, "ta-16")).status, 409);
      assert.equal((await send(`${planBase}/assignments/${assignmentX.id}/activation`, { active: false }, "ta-17")).status, 409);
      assert.equal((await send(`${planBase}/joint-sessions/${joint.id}/activation`, { active: false }, "ta-18")).status, 201);
      assert.equal((await send(`${planBase}/assignments/${assignmentX.id}/activation`, { active: false }, "ta-19")).status, 201);
      assert.equal((await send(`${planBase}/joint-sessions/${joint.id}/activation`, { active: true }, "ta-20")).status, 409);
      assert.equal((await send(`${planBase}/assignments/${assignmentX.id}/activation`, { active: true }, "ta-21")).status, 201);
      assert.equal((await send(`${planBase}/joint-sessions/${joint.id}/activation`, { active: true }, "ta-22")).status, 201);
      assert.equal((await send(`${planBase}/joint-sessions/${fixture(999)}/activation`, { active: true }, "ta-23")).status, 404);
      const teachingPlan = await (await readPlan()).json();
      assert.equal(teachingPlan.plan.assignments.length, 2);
      assert.equal(teachingPlan.plan.jointSessions.length, 1);
      assert.equal(teachingPlan.plan.jointSessions[0].totalSize, 42);
      assert.equal((await readPlan("")).status, 401);
      assert.equal((await get(`/institutions/${fixture(2)}${planPath}/campuses/${fixture(5)}/teaching-plan`)).status, 403);
      // F05 slice 5: consecutive blocks and session requirements (readiness report).
      assert.equal((await send(`${curriculumPath}/${entry.id}/blocks`, { blocks: 2 }, "sr-1")).status, 201);
      assert.equal((await send(`${curriculumPath}/${entry.id}/blocks`, { blocks: 4 }, "sr-2")).status, 422);
      assert.equal((await send(`${curriculumPath}/${entry.id}/blocks`, { blocks: 2, x: 1 }, "sr-2")).status, 422);
      assert.equal((await send(`${curriculumPath}/${entry.id}/blocks`, { blocks: 3 }, "sr-1")).status, 409);
      assert.equal((await send(`${curriculumPath}/${fixture(999)}/blocks`, { blocks: 2 }, "sr-3")).status, 404);
      assert.equal((await send(`${curriculumPath}/${entry.id}/blocks`, { blocks: 2 }, "sr-4", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(`${curriculumPath}/${entry.id}/blocks`, { blocks: 2 }, "sr-4", { tenant: 3 })).status, 403);
      const requirementsPath = `/institutions/${fixture(2)}${planBase}/requirements/${periodB.id}`;
      const readiness = await (await get(requirementsPath)).json();
      assert.equal(readiness.readiness.ready, false);
      assert.ok(readiness.readiness.requirements.some((item) => item.kind === "joint" && item.occupants === 42 && item.groupIds.length === 2));
      assert.ok(readiness.readiness.issues.some((item) => item.type === "teacher_without_availability" && item.teacherId === teacherA.id));
      assert.equal((await get(requirementsPath, "")).status, 401);
      assert.equal((await get(`/institutions/${fixture(2)}${planPath}/campuses/${fixture(5)}/requirements/${periodB.id}`)).status, 403);
      assert.equal((await get(`/institutions/${fixture(2)}${planBase}/requirements/${fixture(999)}`)).status, 404);
      assert.equal((await get(`/institutions/${fixture(2)}${planBase}/requirements/x`)).status, 422);
      // F05 slice 6 (RF-03.05 candidate): read-only teacher suggestions.
      const suggestionsPath = `${requirementsPath}/suggestions`;
      const suggested = await (await get(suggestionsPath)).json();
      assert.ok(Array.isArray(suggested.suggestions.proposals) && Array.isArray(suggested.suggestions.unmatched));
      assert.equal((await get(suggestionsPath, "")).status, 401);
      assert.equal((await get(`/institutions/${fixture(2)}${planPath}/campuses/${fixture(5)}/requirements/${periodB.id}/suggestions`)).status, 403);
      assert.equal((await get(`/institutions/${fixture(2)}${planBase}/requirements/${fixture(999)}/suggestions`)).status, 404);
      assert.equal((await get(`/institutions/${fixture(2)}${planBase}/requirements/x/suggestions`)).status, 422);
      // F06: spaces, equipment, windows, reservations, usage rules and manual assignment.
      const spBase = `/spaces/campuses/${fixture(4)}`;
      const put = (suffix, body, key, { session = elevatedCookie, origin = trustedOrigin, tenant = 2 } = {}) =>
        fetch(base + structurePath(suffix, tenant), { method: "PUT", headers: { cookie: session, origin, "content-type": "application/json", "idempotency-key": key }, body: JSON.stringify(body) });
      const spaceBody = { floorId, code: "LAB1", name: "Laboratorio 1", kind: "LABORATORY", capacity: 60, accessible: true };
      const spaceCreated = await send(`${spBase}/spaces`, spaceBody, "sp-1");
      assert.equal(spaceCreated.status, 201);
      const space = await spaceCreated.json();
      assert.equal(space.kind, "LABORATORY");
      assert.deepEqual(await (await send(`${spBase}/spaces`, spaceBody, "sp-1")).json(), space);
      assert.equal((await send(`${spBase}/spaces`, { ...spaceBody, name: "Otro" }, "sp-1")).status, 409);
      assert.equal((await send(`${spBase}/spaces`, spaceBody, "sp-2")).status, 409);
      assert.equal((await send(`${spBase}/spaces`, { ...spaceBody, code: "X", capacity: 0 }, "sp-3")).status, 422);
      assert.equal((await send(`${spBase}/spaces`, { ...spaceBody, code: "X", kind: "GYM" }, "sp-4")).status, 422);
      assert.equal((await send(`${spBase}/spaces`, { ...spaceBody, code: "X", extra: 1 }, "sp-5")).status, 422);
      assert.equal((await send(`${spBase}/spaces`, { ...spaceBody, code: "X", floorId: fixture(999) }, "sp-6")).status, 404);
      assert.equal((await send(`${spBase}/spaces`, spaceBody, "sp-7", { session: "" })).status, 401);
      assert.equal((await send(`${spBase}/spaces`, spaceBody, "sp-7", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(`${spBase}/spaces`, spaceBody, "sp-7", { tenant: 3 })).status, 403);
      assert.equal((await send(`/spaces/campuses/${fixture(5)}/spaces`, { ...spaceBody, code: "Y" }, "sp-8")).status, 403);
      assert.equal((await send(`${spBase}/spaces`, spaceBody, "sp-9", { session: ordinaryCookie })).status, 401);
      assert.equal((await patch(`${spBase}/spaces/${space.id}`, { name: "Lab uno", kind: "LABORATORY", capacity: 60, accessible: true }, "sp-10")).status, 200);
      assert.equal((await patch(`${spBase}/spaces/${space.id}`, { name: "Lab", kind: "LABORATORY", capacity: 60 }, "sp-11")).status, 422);
      const equipment = await (await send("/spaces/equipment", { code: "PC", name: "Computadores" }, "eq-1")).json();
      assert.equal((await send("/spaces/equipment", { code: "PC", name: "Otro" }, "eq-2")).status, 409);
      assert.equal((await put(`${spBase}/spaces/${space.id}/equipment/${equipment.id}`, { quantity: 30 }, "eq-3")).status, 200);
      assert.equal((await put(`${spBase}/spaces/${space.id}/equipment/${equipment.id}`, { quantity: -1 }, "eq-4")).status, 422);
      assert.equal((await put(`${spBase}/spaces/${space.id}/equipment/${fixture(999)}`, { quantity: 1 }, "eq-5")).status, 404);
      assert.equal((await send(`${spBase}/spaces/${space.id}/windows`, { weekday: 1, start: "08:00", end: "12:00" }, "sw-1")).status, 201);
      assert.equal((await send(`${spBase}/spaces/${space.id}/windows`, { weekday: 1, start: "11:00", end: "13:00" }, "sw-2")).status, 409);
      assert.equal((await send(`${spBase}/spaces/${space.id}/windows`, { weekday: 9, start: "08:00", end: "12:00" }, "sw-3")).status, 422);
      const reservationBody = { start: "2027-03-01T08:00:00Z", end: "2027-03-01T10:00:00Z", label: "Informática", kind: "RESERVATION", seats: null };
      const reservation = await (await send(`${spBase}/spaces/${space.id}/reservations`, reservationBody, "rs-1")).json();
      assert.equal((await send(`${spBase}/spaces/${space.id}/reservations`, { ...reservationBody, start: "2027-03-01T09:00:00Z", end: "2027-03-01T11:00:00Z" }, "rs-2")).status, 409);
      assert.equal((await send(`${spBase}/spaces/${space.id}/reservations`, { ...reservationBody, start: "2027-03-01T10:00:00Z", end: "2027-03-01T11:00:00Z", kind: "BLOCK", label: "Mantenimiento" }, "rs-3")).status, 201);
      assert.equal((await send(`${spBase}/spaces/${space.id}/reservations`, { ...reservationBody, end: "2027-03-01T07:00:00Z" }, "rs-4")).status, 422);
      assert.equal((await send(`${spBase}/spaces/${space.id}/reservations`, { ...reservationBody, start: "mañana" }, "rs-5")).status, 422);
      assert.equal((await send(`${spBase}/spaces/${space.id}/reservations`, { ...reservationBody, kind: "BLOCK", seats: 3, start: "2027-04-01T08:00:00Z", end: "2027-04-01T09:00:00Z" }, "rs-6")).status, 422);
      assert.equal((await send(`${spBase}/reservations/${reservation.id}/cancel`, {}, "rs-7")).status, 201);
      assert.equal((await send(`${spBase}/reservations/${reservation.id}/cancel`, {}, "rs-8")).status, 409);
      assert.equal((await send(`${spBase}/spaces/${space.id}/reservations`, reservationBody, "rs-9")).status, 201);
      const spaceRead = await (await get(`/institutions/${fixture(2)}${spBase}`)).json();
      assert.equal(spaceRead.spaces.spaces.length, 1);
      assert.equal(spaceRead.spaces.equipment[0].code, "PC");
      assert.equal((await get(`/institutions/${fixture(2)}${spBase}`, "")).status, 401);
      assert.equal((await get(`/institutions/${fixture(2)}/spaces/campuses/${fixture(5)}`)).status, 403);
      assert.equal((await get(`/institutions/${fixture(2)}/spaces/campuses/${fixture(999)}`)).status, 403);
      // Usage rule and group need: the rule is institution-wide and replaces the previous one.
      const ruleBody = { kind: "LABORATORY", preferredFloor: 1, equipment: [{ equipmentId: equipment.id, quantity: 25 }] };
      assert.equal((await put(`/spaces/rules/${entry.id}`, ruleBody, "ru-1")).status, 200);
      assert.equal((await put(`/spaces/rules/${entry.id}`, { ...ruleBody, kind: "GYM" }, "ru-2")).status, 422);
      assert.equal((await put(`/spaces/rules/${entry.id}`, { ...ruleBody, equipment: [ruleBody.equipment[0], ruleBody.equipment[0]] }, "ru-3")).status, 422);
      assert.equal((await put(`/spaces/rules/${fixture(999)}`, ruleBody, "ru-4")).status, 404);
      assert.equal((await put(`/spaces/rules/${entry.id}`, ruleBody, "ru-5", { session: ordinaryCookie })).status, 401);
      assert.equal((await (await get(`/institutions/${fixture(2)}/spaces/rules`)).json()).rules.length, 1);
      const spaceGroup = await (await send(groupsPath, { periodId: periodB.id, gradeId: gradeForGroups.id, code: "SP1", size: 30 }, "gn-0")).json();
      assert.equal((await put(`${spBase}/groups/${spaceGroup.id}/need`, { requiresAccessible: true }, "gn-1")).status, 200);
      assert.equal((await put(`${spBase}/groups/${spaceGroup.id}/need`, { requiresAccessible: "yes" }, "gn-2")).status, 422);
      // Manual assignment is validated; a locked one cannot be deactivated.
      const classroom = await (await send(`${spBase}/spaces`, { floorId, code: "A101", name: "Aula 101", kind: "CLASSROOM", capacity: 60, accessible: true }, "sp-12")).json();
      const assignBody = { groupId: spaceGroup.id, subjectId: subjectC.id, spaceId: classroom.id };
      assert.equal((await send(`${spBase}/assignments`, assignBody, "sa-1")).status, 422);
      const spaceAssigned = await send(`${spBase}/assignments`, { ...assignBody, spaceId: space.id }, "sa-2");
      assert.equal(spaceAssigned.status, 201);
      const assignment = await spaceAssigned.json();
      assert.equal((await send(`${spBase}/assignments/${assignment.id}/lock`, { locked: true }, "sa-3")).status, 201);
      assert.equal((await send(`${spBase}/assignments/${assignment.id}/activation`, { active: false }, "sa-4")).status, 409);
      assert.equal((await send(`${spBase}/spaces/${space.id}/activation`, { active: false }, "sa-5")).status, 409);
      const plan = await (await get(`/institutions/${fixture(2)}${spBase}/plan/${periodB.id}`)).json();
      assert.equal(plan.plan.assignments[0].valid, true);
      assert.equal(plan.plan.assignments[0].locked, true);
      assert.equal(plan.plan.needs[0].requiresAccessible, true);
      assert.equal((await get(`/institutions/${fixture(2)}${spBase}/plan/${fixture(999)}`)).status, 404);
      assert.equal((await get(`/institutions/${fixture(2)}${spBase}/plan/x`)).status, 422);
      // F07: scheduling snapshots and generation jobs (the solver is a fake service; the real engine is covered by pytest).
      const schedBase = `/scheduling/campuses/${fixture(4)}`;
      const schedRead = (suffix, session = elevatedCookie) => get(`/institutions/${fixture(2)}${schedBase}${suffix}`, session);
      const waitJob = async (id, wanted) => {
        for (let i = 0; i < 100; i++) {
          const job = (await (await schedRead(`/jobs/${id}`)).json()).job;
          if (wanted.includes(job.jobStatus)) return job;
          await sleep(50);
        }
        throw new Error("job did not settle");
      };
      assert.equal((await send(`${schedBase}/periods/${periodB.id}/snapshots`, {}, "ss-0", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(`${schedBase}/periods/${periodB.id}/snapshots`, { extra: 1 }, "ss-0")).status, 422);
      assert.equal((await send(`${schedBase}/periods/${periodB.id}/snapshots`, {}, "ss-0", { session: "" })).status, 401);
      assert.equal((await send(`${schedBase}/periods/${periodB.id}/snapshots`, {}, "ss-0", { tenant: 3 })).status, 403);
      assert.equal((await send(`${schedBase}/periods/${fixture(999)}/snapshots`, {}, "ss-0")).status, 404);
      const snapCreated = await send(`${schedBase}/periods/${periodB.id}/snapshots`, {}, "ss-1");
      assert.equal(snapCreated.status, 201);
      const snap = await snapCreated.json();
      assert.deepEqual(await (await send(`${schedBase}/periods/${periodB.id}/snapshots`, {}, "ss-1")).json(), snap);
      assert.equal((await (await schedRead(`/periods/${periodB.id}/snapshots`)).json()).snapshots.length, 1);
      const snapDoc = (await (await schedRead(`/snapshots/${snap.id}`)).json()).snapshot;
      assert.equal(snapDoc.document.schemaVersion, 1);
      assert.equal((await schedRead(`/snapshots/${fixture(999)}`)).status, 404);
      assert.equal((await schedRead(`/snapshots/x`)).status, 422);
      assert.equal((await schedRead(`/periods/${periodB.id}/snapshots`, "")).status, 401);
      // Jobs: bounded parameters, idempotent creation, honest states and a validator verdict before anything is stored.
      const jobsPath = `${schedBase}/snapshots/${snap.id}/jobs`;
      const jobBody = { timeLimitSeconds: 5, seed: 1, requireComplete: false };
      for (const bad of [{ ...jobBody, timeLimitSeconds: 0 }, { ...jobBody, timeLimitSeconds: 301 }, { ...jobBody, seed: -1 }, { ...jobBody, requireComplete: "no" }, { timeLimitSeconds: 5 }, { ...jobBody, extra: 1 }]) {
        assert.equal((await send(jobsPath, bad, "sj-0")).status, 422);
      }
      assert.equal((await send(jobsPath, jobBody, "sj-0", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(jobsPath, jobBody, "sj-0", { tenant: 3 })).status, 403);
      assert.equal((await send(`${schedBase}/snapshots/${fixture(999)}/jobs`, jobBody, "sj-0")).status, 404);
      const jobCreated = await send(jobsPath, jobBody, "sj-1");
      assert.equal(jobCreated.status, 201);
      const job1 = await jobCreated.json();
      assert.equal((await send(jobsPath, { ...jobBody, seed: 2 }, "sj-1")).status, 409);
      const done = await waitJob(job1.id, ["completed", "failed"]);
      assert.equal(done.jobStatus, "completed");
      assert.equal(done.solverStatus, "feasible");
      assert.equal(done.completeness, "partial");
      assert.equal(scheduler.calls[0].authorization, "Bearer ci-scheduler-token-0123456789");
      assert.equal(scheduler.calls[0].body.params.timeLimitSeconds, 5);
      assert.equal(scheduler.calls[0].body.snapshot.schemaVersion, 1);
      // A validator rejection, an unreachable service and a malformed answer all end `failed`: nothing is stored as a result.
      for (const [mode, reason, n] of [["invalid", "validator_rejected_solution", 2], ["down", "scheduler_unreachable", 3], ["http500", "scheduler_http_500", 4], ["malformed", "scheduler_malformed_response", 5]]) {
        scheduler.mode = mode;
        const failedJob = await (await send(jobsPath, jobBody, `sj-${n}`)).json();
        const settled = await waitJob(failedJob.id, ["completed", "failed"]);
        assert.equal(settled.jobStatus, "failed");
        assert.equal(settled.failure, reason);
        assert.equal(settled.solverStatus, null);
        assert.equal(settled.completeness, null);
      }
      scheduler.mode = "ok";
      // Cancelling a running job: it never receives a result, even when the scheduler answers afterwards.
      let release;
      scheduler.gate = new Promise((resolve) => { release = resolve; });
      const running = await (await send(jobsPath, jobBody, "sj-6")).json();
      await waitJob(running.id, ["running"]);
      assert.equal((await send(`${schedBase}/jobs/${running.id}/cancellation`, { extra: 1 }, "sj-7")).status, 422);
      assert.equal((await send(`${schedBase}/jobs/${running.id}/cancellation`, {}, "sj-7", { tenant: 3 })).status, 403);
      assert.equal((await send(`${schedBase}/jobs/${running.id}/cancellation`, {}, "sj-7")).status, 201);
      release(); scheduler.gate = null;
      await runtime.scheduler.idle();
      const cancelled = (await (await schedRead(`/jobs/${running.id}`)).json()).job;
      assert.equal(cancelled.jobStatus, "cancelled");
      assert.equal(cancelled.solverStatus, null);
      assert.equal((await send(`${schedBase}/jobs/${job1.id}/cancellation`, {}, "sj-8")).status, 409);
      assert.equal((await send(`${schedBase}/jobs/${fixture(999)}/cancellation`, {}, "sj-9")).status, 404);
      const jobList = (await (await schedRead(`/periods/${periodB.id}/jobs`)).json()).jobs;
      assert.equal(jobList.length, 6);
      assert.equal((await schedRead(`/jobs/${fixture(999)}`)).status, 404);
      assert.equal((await schedRead(`/periods/${periodB.id}/jobs`, "")).status, 401);
      // F08: versions, manual edits, publication. A fresh period keeps this scenario self-contained: one group, one subject and its two-block sessions.
      const blocksPath = `${campusPath}/shifts/${shiftId}/blocks`;
      assert.equal((await send(blocksPath, { weekday: 1, start: "07:50", end: "08:40" }, "f8-b0")).status, 201);
      for (let day = 2; day <= 5; day++) {
        assert.equal((await send(blocksPath, { weekday: day, start: "07:00", end: "07:50" }, `f8-b${day}a`)).status, 201);
        assert.equal((await send(blocksPath, { weekday: day, start: "07:50", end: "08:40" }, `f8-b${day}b`)).status, 201);
      }
      const periodC = await (await send(`${planPath}/periods`, { code: "2028-A", name: "Semestre 28A", startDate: "2028-02-01", endDate: "2028-06-30" }, "f8-p")).json();
      const groupZ = await (await send(groupsPath, { periodId: periodC.id, gradeId: gradeForGroups.id, code: "Z1", size: 30 }, "f8-g")).json();
      assert.equal((await send(`${planPath}/campuses/${fixture(4)}/assignments`, { groupId: groupZ.id, subjectId: subjectC.id, teacherId: teacherA.id }, "f8-a")).status, 201);
      const snapC = await (await send(`${schedBase}/periods/${periodC.id}/snapshots`, {}, "f8-s")).json();
      const docC = (await (await schedRead(`/snapshots/${snapC.id}`)).json()).snapshot.document;
      assert.equal(docC.requirements.length, 1);
      assert.equal(docC.unscheduled.length, 0);
      const sessionsC = docC.requirements[0].sessionsPerWeek;
      scheduler.mode = "place";
      const jobC = await (await send(`${schedBase}/snapshots/${snapC.id}/jobs`, jobBody, "f8-j")).json();
      await waitJob(jobC.id, ["completed"]);
      scheduler.mode = "ok";
      const readVersion = async (id) => (await (await schedRead(`/versions/${id}`)).json()).version;
      const sendV = (path, body, key, opts) => send(`${schedBase}/${path}`, body, key, opts);
      // Draft from a completed job.
      for (const bad of [{}, { name: " " }, { name: "A", extra: 1 }]) assert.equal((await sendV(`jobs/${jobC.id}/versions`, bad, "f8-v0")).status, 422);
      assert.equal((await sendV(`jobs/${jobC.id}/versions`, { name: "P1" }, "f8-v0", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await sendV(`jobs/${jobC.id}/versions`, { name: "P1" }, "f8-v0", { tenant: 3 })).status, 403);
      assert.equal((await sendV(`jobs/${jobC.id}/versions`, { name: "P1" }, "f8-v0", { session: "" })).status, 401);
      assert.equal((await sendV(`jobs/${fixture(999)}/versions`, { name: "P1" }, "f8-v0")).status, 404);
      assert.equal((await sendV(`jobs/${running.id}/versions`, { name: "P1" }, "f8-v0")).status, 409);
      const versionCreated = await sendV(`jobs/${jobC.id}/versions`, { name: "Propuesta 1" }, "f8-v1");
      assert.equal(versionCreated.status, 201);
      const draft = await versionCreated.json();
      assert.equal(draft.status, "draft");
      assert.equal(draft.assignments, sessionsC);
      assert.deepEqual(await (await sendV(`jobs/${jobC.id}/versions`, { name: "Propuesta 1" }, "f8-v1")).json(), draft);
      const detail = await readVersion(draft.id);
      assert.equal(detail.assignmentList.length, sessionsC);
      assert.deepEqual({ total: detail.pending.total, items: detail.pending.items.length, unassigned: Array.isArray(detail.pending.unassigned) }, { total: 0, items: 0, unassigned: true }, "a complete draft names nothing pending");
      assert.equal(detail.blocks.length >= 10, true);
      assert.equal((await (await schedRead(`/periods/${periodC.id}/versions`)).json()).versions.length, 1);
      assert.equal((await schedRead(`/versions/${fixture(999)}`)).status, 404);
      assert.equal((await schedRead(`/versions/x`)).status, 422);
      assert.equal((await schedRead(`/periods/${periodC.id}/versions`, "")).status, 401);
      assert.equal((await (await schedRead(`/versions/${draft.id}/validation`)).json()).validation.valid, true);
      // Edits: the validator decides before saving, the revision guards concurrency, locked assignments stay put.
      const first = detail.assignmentList[0];
      const lockEdit = { expectedRevision: 1, edits: [{ op: "lock", requirementId: first.requirementId, occurrence: first.occurrence, locked: true }] };
      for (const bad of [{}, { expectedRevision: 0, edits: lockEdit.edits }, { expectedRevision: 1, edits: [] }, { expectedRevision: 1, edits: [{ op: "explode" }] }, { expectedRevision: 1, edits: [{ ...lockEdit.edits[0], locked: "yes" }] },
        { expectedRevision: 1, edits: [{ ...lockEdit.edits[0], extra: 1 }] }, { expectedRevision: 1, edits: [{ op: "move", requirementId: first.requirementId, occurrence: 0, blockIds: [], spaceId: first.spaceId }] }, { ...lockEdit, extra: 1 }])
        assert.equal((await sendV(`versions/${draft.id}/edits`, bad, "f8-e0")).status, 422);
      assert.equal((await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e0", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e0", { tenant: 3 })).status, 403);
      assert.equal((await sendV(`versions/${fixture(999)}/edits`, lockEdit, "f8-e0")).status, 404);
      scheduler.validate = "reject";
      const rejected = await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e1");
      assert.equal(rejected.status, 422);
      assert.equal((await rejected.json()).violations[0].code, "teacher_overlap");
      assert.equal((await readVersion(draft.id)).revision, 1);
      scheduler.validate = "down";
      assert.equal((await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e2")).status, 503);
      scheduler.validate = "ok";
      assert.equal((await sendV(`versions/${draft.id}/edits`, { ...lockEdit, expectedRevision: 7 }, "f8-e3")).status, 409);
      const locked = await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e4");
      assert.equal(locked.status, 201);
      const afterLock = await locked.json();
      assert.equal(afterLock.revision, 2);
      assert.deepEqual(await (await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e4")).json(), afterLock);
      assert.equal(scheduler.validations.at(-1).requireComplete, false);
      assert.equal((await sendV(`versions/${draft.id}/edits`, lockEdit, "f8-e5")).status, 409);
      const moveLocked = { expectedRevision: 2, edits: [{ op: "move", requirementId: first.requirementId, occurrence: first.occurrence, blockIds: first.blockIds, spaceId: first.spaceId }] };
      assert.equal((await sendV(`versions/${draft.id}/edits`, moveLocked, "f8-e6")).status, 409);
      assert.equal((await sendV(`versions/${draft.id}/edits`, { expectedRevision: 2, edits: [{ op: "remove", requirementId: first.requirementId, occurrence: first.occurrence }] }, "f8-e7")).status, 409);
      assert.equal((await sendV(`versions/${draft.id}/edits`, { expectedRevision: 2, edits: [{ op: "remove", requirementId: first.requirementId, occurrence: 99 }] }, "f8-e8")).status, 404);
      const afterEdits = await readVersion(draft.id);
      assert.equal(afterEdits.changes.length, 1);
      assert.equal(afterEdits.assignmentList.find((item) => item.occurrence === first.occurrence && item.requirementId === first.requirementId).locked, true);
      // Publication: complete, validated, permitted; never partial.
      const publishPath = `versions/${draft.id}/publication`;
      assert.equal((await sendV(publishPath, { expectedRevision: 2, extra: 1 }, "f8-pb0")).status, 422);
      assert.equal((await sendV(publishPath, { expectedRevision: 2 }, "f8-pb0", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await sendV(publishPath, { expectedRevision: 2 }, "f8-pb0", { tenant: 3 })).status, 403);
      assert.equal((await sendV(publishPath, { expectedRevision: 1 }, "f8-pb1")).status, 409);
      scheduler.validate = "incomplete";
      const incomplete = await sendV(publishPath, { expectedRevision: 2 }, "f8-pb2");
      assert.equal(incomplete.status, 422);
      assert.equal((await incomplete.json()).complete, false);
      scheduler.validate = "reject";
      assert.equal((await sendV(publishPath, { expectedRevision: 2 }, "f8-pb3")).status, 422);
      scheduler.validate = "down";
      assert.equal((await sendV(publishPath, { expectedRevision: 2 }, "f8-pb4")).status, 503);
      scheduler.validate = "ok";
      assert.equal((await (await schedRead(`/periods/${periodC.id}/published`)).json()).published, null);
      const published = await sendV(publishPath, { expectedRevision: 2 }, "f8-pb5");
      assert.equal(published.status, 201);
      const publication = await published.json();
      assert.equal(publication.status, "published");
      assert.equal(scheduler.validations.at(-1).requireComplete, true);
      assert.deepEqual(await (await sendV(publishPath, { expectedRevision: 2 }, "f8-pb5")).json(), publication);
      assert.equal((await sendV(publishPath, { expectedRevision: 2 }, "f8-pb6")).status, 409);
      assert.equal((await sendV(`versions/${draft.id}/edits`, { expectedRevision: 2, edits: [{ op: "lock", requirementId: first.requirementId, occurrence: first.occurrence, locked: false }] }, "f8-pb7")).status, 409);
      assert.equal((await sendV(`versions/${draft.id}/discard`, { expectedRevision: 2 }, "f8-pb8")).status, 409);
      // Consultation of the published schedule (drafts are never served) and its filters.
      const publishedRead = async (query = "", session = elevatedCookie) => get(`/institutions/${fixture(2)}${schedBase}/periods/${periodC.id}/published${query}`, session);
      const live = (await (await publishedRead()).json()).published;
      assert.equal(live.id, draft.id);
      assert.equal(live.assignments.length, sessionsC);
      assert.equal((await (await publishedRead(`?groupId=${groupZ.id}`)).json()).published.assignments.length, sessionsC);
      assert.equal((await (await publishedRead(`?groupId=${fixture(999)}`)).json()).published.assignments.length, 0);
      assert.equal((await (await publishedRead(`?teacherId=${teacherA.id}&shiftId=${shiftId}`)).json()).published.assignments.length, sessionsC);
      assert.equal((await publishedRead(`?groupId=x`)).status, 422);
      assert.equal((await publishedRead("", "")).status, 401);
      assert.equal((await get(`/institutions/${fixture(3)}${schedBase}/periods/${periodC.id}/published`)).status, 403);
      // F09: exports render the same authorized query; the format is explicit and nothing leaves without permission.
      {
        const exportOf = (kind, query = "", session = elevatedCookie, tenant = 2, period = periodC.id) => get(`/institutions/${fixture(tenant)}${schedBase}/periods/${period}/${kind}${query}`, session);
        for (const [format, type, magic] of [["csv", "text/csv; charset=utf-8", "\uFEFF"], ["xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "PK"], ["pdf", "application/pdf", "%PDF-"]]) {
          const response = await exportOf("published/export", `?format=${format}`);
          assert.equal(response.status, 200);
          assert.equal(response.headers.get("content-type"), type);
          assert.equal(response.headers.get("content-disposition"), `attachment; filename="horario-publicado.${format}"`);
          assert.equal(response.headers.get("x-content-type-options"), "nosniff");
          assert.equal(response.headers.get("cache-control"), "private, no-store");
          const body = Buffer.from(await response.arrayBuffer());
          assert.ok(body.toString(format === "csv" ? "utf8" : "latin1").startsWith(magic), `${format} signature`);
        }
        const csvAll = await (await exportOf("published/export", "?format=csv")).text();
        assert.ok(csvAll.includes(`Sesiones: ${sessionsC}`) && csvAll.includes("Versión: Propuesta 1") && csvAll.includes("Filtros: ninguno"));
        const csvGroup = await (await exportOf("published/export", `?format=csv&groupId=${groupZ.id}`)).text();
        assert.ok(csvGroup.includes("Filtros: Grupo: Z1") && csvGroup.includes(`Sesiones: ${sessionsC}`));
        assert.ok((await (await exportOf("published/export", `?format=csv&groupId=${fixture(999)}`)).text()).includes("Sesiones: 0"));
        for (const bad of ["", "?format=docx", "?format=csv&groupId=x", "?format=CSV"]) assert.equal((await exportOf("published/export", bad)).status, 422);
        assert.equal((await exportOf("published/export", "?format=csv", "")).status, 401);
        assert.equal((await exportOf("published/export", "?format=csv", elevatedCookie, 3)).status, 403);
        assert.equal((await exportOf("published/export", "?format=csv", elevatedCookie, 2, fixture(998))).status, 404);
        const occupancy = (await (await exportOf("space-occupancy")).json()).occupancy;
        assert.equal(occupancy.totalSessions, sessionsC);
        assert.equal(occupancy.assignmentsInVersion, sessionsC);
        assert.equal(occupancy.spaces.reduce((sum, item) => sum + item.sessions, 0), sessionsC);
        const csvSpaces = await (await exportOf("space-occupancy/export", "?format=csv")).text();
        assert.ok(csvSpaces.includes(`Total de sesiones: ${sessionsC} de ${sessionsC} asignaciones de la versión`));
        assert.equal((await exportOf("space-occupancy/export", "?format=pdf")).status, 200);
        assert.equal((await exportOf("space-occupancy/export", "")).status, 422);
        assert.equal((await exportOf("space-occupancy", "", "")).status, 401);
        assert.equal((await exportOf("space-occupancy", "", elevatedCookie, 3)).status, 403);
        assert.equal((await (await exportOf("space-occupancy", "", elevatedCookie, 2, fixture(998))).json()).occupancy, null);
        assert.equal((await exportOf("space-occupancy/export", "?format=csv", elevatedCookie, 2, fixture(998))).status, 404);
      }
      // RF-10.05 (candidate): the administrator exports the institution's own data; audited, never another institution's.
      {
        const exportData = (key, opts) => send("/export", {}, key, opts);
        assert.equal((await exportData("f16-a", { session: "" })).status, 401);
        assert.equal((await exportData("f16-a", { origin: "https://evil.invalid" })).status, 403);
        assert.equal((await exportData("f16-a", { tenant: 3 })).status, 403);
        assert.equal((await exportData("")).status, 422);
        assert.equal((await send("/export", { extra: 1 }, "f16-a")).status, 422);
        const exported = await exportData("f16-a");
        assert.equal(exported.status, 201);
        assert.match(exported.headers.get("content-disposition"), /attachment; filename="vinclea-institution-export\.json"/);
        assert.match(exported.headers.get("cache-control"), /no-store/);
        const document = await exported.json();
        assert.equal(document.format, "vinclea.institution-export");
        assert.equal(document.version, 1);
        assert.ok(document.structure.campuses.length >= 1 && Array.isArray(document.academics.subjects) && Array.isArray(document.schedules.versions));
        const text = JSON.stringify(document);
        assert.ok(!text.includes("tenant_id") && !text.includes("token_digest") && !text.includes("@example.test"));
        assert.ok(!document.structure.campuses.some((campus) => campus.id === fixture(6)));
        assert.equal((await exportData("f16-a")).status, 201);
      }
      // F10: read-only portal through secret links; the public read is authorized by the secret alone and shows the published version, minimized.
      {
        const sharesPath = `/portal/campuses/${fixture(4)}/periods/${periodC.id}/shares`;
        const portal = (suffix, body, key, opts) => send(`/portal/campuses/${fixture(4)}${suffix}`, body, key, opts);
        const groupBody = { kind: "group", targetId: groupZ.id, showTeacher: false, showSpace: true, days: 30 };
        const createLink = (body, key, opts) => send(sharesPath, body, key, opts);
        for (const bad of [{}, { ...groupBody, kind: "room" }, { ...groupBody, days: 0 }, { ...groupBody, days: 181 }, { ...groupBody, days: 1.5 }, { ...groupBody, showTeacher: "yes" }, { ...groupBody, targetId: "x" }, { ...groupBody, extra: 1 }]) {
          assert.equal((await createLink(bad, "f10-bad")).status, 422);
        }
        assert.equal((await createLink(groupBody, "f10-a", { session: "" })).status, 401);
        assert.equal((await createLink(groupBody, "f10-a", { origin: "https://evil.invalid" })).status, 403);
        assert.equal((await createLink(groupBody, "f10-a", { tenant: 3 })).status, 403);
        assert.equal((await createLink({ ...groupBody, targetId: fixture(999) }, "f10-nf")).status, 404);
        const created = await createLink(groupBody, "f10-g1");
        assert.equal(created.status, 201);
        const groupLink = await created.json();
        assert.match(groupLink.link.token, /^[A-Za-z0-9_-]{43}$/);
        assert.equal(groupLink.link.path, `/portal/${groupLink.link.token}`);
        const replay = await (await createLink(groupBody, "f10-g1")).json();
        assert.equal(replay.id, groupLink.id);
        assert.equal(replay.link, null);
        assert.equal((await createLink({ ...groupBody, showTeacher: true }, "f10-g1")).status, 409);
        const publicOf = (token, headers = {}) => fetch(`${base}/api/v1/public/schedules/${token}`, { headers });
        // Hardening: informal load over routes that reach PostgreSQL (public portal read, authenticated reads). Measures and reports; no SLA; nothing may answer 5xx.
        {
          const campusPath = `/api/v1/institutions/${fixture(2)}/portal/campuses/${fixture(4)}/periods/${periodC.id}/shares`;
          const versionsPath = `/api/v1/institutions/${fixture(2)}/scheduling/campuses/${fixture(4)}/periods/${periodC.id}/versions`;
          const publicReport = await measure({ base, paths: [`/api/v1/public/schedules/${groupLink.link.token}`], concurrency: 8, durationMs: 1500 });
          const sessionReport = await measure({ base, paths: [campusPath, versionsPath], headers: { cookie: elevatedCookie }, concurrency: 8, durationMs: 1500 });
          const report = [...publicReport, ...sessionReport];
          process.stdout.write("# load (informal, no SLA): " + JSON.stringify(report.map(({ path, requests, rps, p50Ms, p95Ms, p99Ms, statuses }) => ({ path, requests, rps, p50Ms, p95Ms, p99Ms, statuses }))) + "\n");
          assert.equal(hasFailures(report), false, "a database-backed route answered 5xx or failed under load: " + JSON.stringify(report));
          assert.ok(report.every((item) => Object.keys(item.statuses).every((status) => status === "200")), "unexpected statuses: " + JSON.stringify(report.map((item) => item.statuses)));
        }
        // Hardening: writes under load. Concurrent creates with unique idempotency keys must all succeed and leave exactly that many rows;
        // concurrent retries of ONE key must create exactly one row and answer identically. Measures and reports; no SLA.
        {
          const buildingsPath = `/api/v1/institutions/${fixture(2)}/campuses/${fixture(4)}/buildings`;
          const writeHeaders = (key) => ({ cookie: elevatedCookie, origin: trustedOrigin, "content-type": "application/json", "idempotency-key": key });
          const code = (prefix, n) => prefix + n.toString(36).toUpperCase();
          const countRows = async (prefix) => Number((await fixtureAdmin.$queryRaw`SELECT count(*)::int AS n FROM public.buildings WHERE tenant_id = ${fixture(2)}::uuid AND code LIKE ${prefix + "%"}`)[0].n);
          try {
            const writeReport = await measure({
              base, paths: [buildingsPath], method: "POST", concurrency: 8, durationMs: 1500,
              headers: (n) => writeHeaders(`load-w-${n}`), body: (n) => JSON.stringify({ code: code("LW", n), name: "Carga " + n }),
            });
            process.stdout.write("# load writes (informal, no SLA): " + JSON.stringify(writeReport.map(({ method, path, requests, rps, p50Ms, p95Ms, p99Ms, statuses }) => ({ method, path, requests, rps, p50Ms, p95Ms, p99Ms, statuses }))) + "\n");
            assert.equal(hasFailures(writeReport), false, "a write answered 5xx or failed under load: " + JSON.stringify(writeReport));
            assert.deepEqual(Object.keys(writeReport[0].statuses), ["201"], "unexpected write statuses: " + JSON.stringify(writeReport[0].statuses));
            assert.equal(await countRows("LW"), writeReport[0].requests, "every accepted write must leave exactly one row");
            // The same discipline over the academic catalog routes (subjects, teachers): every accepted write leaves exactly one row.
            for (const [route, table] of [["subjects", "academic_subjects"], ["teachers", "academic_teachers"]]) {
              const catalogReport = await measure({
                base, paths: [`/api/v1/institutions/${fixture(2)}/academic/planning/${route}`], method: "POST", concurrency: 8, durationMs: 1000,
                headers: (n) => writeHeaders(`load-${route}-${n}`), body: (n) => JSON.stringify({ code: code("LC", n), name: "Carga " + n }),
              });
              process.stdout.write(`# load writes ${route} (informal, no SLA): ` + JSON.stringify(catalogReport.map(({ method, requests, rps, p50Ms, p95Ms, p99Ms, statuses }) => ({ method, requests, rps, p50Ms, p95Ms, p99Ms, statuses }))) + "\n");
              assert.equal(hasFailures(catalogReport), false, `${route}: a write answered 5xx or failed under load: ` + JSON.stringify(catalogReport));
              assert.deepEqual(Object.keys(catalogReport[0].statuses), ["201"], `${route}: unexpected write statuses: ` + JSON.stringify(catalogReport[0].statuses));
              const rows = Number((await fixtureAdmin.$queryRawUnsafe(`SELECT count(*)::int AS n FROM public.${table} WHERE tenant_id = $1::uuid AND code LIKE 'LC%'`, fixture(2)))[0].n);
              assert.equal(rows, catalogReport[0].requests, `${route}: every accepted write must leave exactly one row`);
            }
            const same = await Promise.all(Array.from({ length: 12 }, () => fetch(base + buildingsPath, { method: "POST", headers: writeHeaders("load-same-key"), body: JSON.stringify({ code: "LS1", name: "Misma clave" }) })));
            const bodies = await Promise.all(same.map((response) => response.text()));
            assert.ok(same.every((response) => response.status === 201), "concurrent retries of one key: " + JSON.stringify(same.map((response) => response.status)));
            assert.equal(new Set(bodies).size, 1, "concurrent retries must answer identically");
            assert.equal(await countRows("LS1"), 1, "concurrent retries of one key must create exactly one row");
          } finally {
            await fixtureAdmin.$executeRaw`DELETE FROM public.buildings WHERE tenant_id = ${fixture(2)}::uuid AND (code LIKE 'LW%' OR code = 'LS1')`;
            await fixtureAdmin.$executeRaw`DELETE FROM public.academic_subjects WHERE tenant_id = ${fixture(2)}::uuid AND code LIKE 'LC%'`;
            await fixtureAdmin.$executeRaw`DELETE FROM public.academic_teachers WHERE tenant_id = ${fixture(2)}::uuid AND code LIKE 'LC%'`;
          }
        }
        const opened = await publicOf(groupLink.link.token);
        assert.equal(opened.status, 200);
        for (const [name, value] of [["cache-control", "no-store"], ["referrer-policy", "no-referrer"], ["x-robots-tag", "noindex, nofollow"], ["x-content-type-options", "nosniff"]]) assert.equal(opened.headers.get(name), value);
        const portalText = await opened.text();
        const portalDoc = JSON.parse(portalText).schedule;
        assert.equal(portalDoc.kind, "group");
        assert.equal(portalDoc.title, "Z1");
        assert.equal(portalDoc.sessions.length, sessionsC);
        assert.ok(portalDoc.sessions.every((item) => item.subject && item.space && !("teacher" in item) && !("groups" in item)));
        assert.ok(!portalText.includes(teacherA.id) && !portalText.includes(groupZ.id) && !portalText.includes(fixture(2)) && !/email|digest|tenant/i.test(portalText));
        // Teacher links show the groups and, by default here, neither the space nor other teachers.
        const teacherLink = await (await createLink({ kind: "teacher", targetId: teacherA.id, showTeacher: false, showSpace: false, days: 10 }, "f10-t1")).json();
        const teacherDoc = (await (await publicOf(teacherLink.link.token)).json()).schedule;
        assert.equal(teacherDoc.kind, "teacher");
        assert.equal(teacherDoc.sessions.length, sessionsC);
        assert.ok(teacherDoc.sessions.every((item) => JSON.stringify(item.groups) === JSON.stringify(["Z1"]) && !("space" in item)));
        // Every failure of the public read is the same 404; it needs no session and ignores cookies and origin.
        for (const bad of ["short", "A".repeat(43), "A".repeat(44), "..%2F..%2Fme", "%20".repeat(15), groupLink.id]) assert.equal((await publicOf(bad)).status, 404, bad);
        assert.equal((await publicOf(groupLink.link.token, { cookie: "vinclea_session=garbage" })).status, 200);
        // The list never shows secrets; creating and revoking need the permission, the campus and a trusted origin.
        const list = await get(`/institutions/${fixture(2)}${sharesPath}`);
        assert.equal(list.status, 200);
        const listed = await list.json();
        assert.equal(listed.shares.length, 2);
        assert.ok(listed.shares.every((item) => item.status === "active") && !/token|digest|secret/i.test(JSON.stringify(listed)));
        assert.ok(listed.shares.some((item) => item.kind === "group" && item.label === "Z1"));
        assert.equal((await get(`/institutions/${fixture(2)}${sharesPath}`, "")).status, 401);
        assert.equal((await get(`/institutions/${fixture(3)}${sharesPath}`)).status, 403);
        const revokePath = `/shares/${groupLink.id}/revocation`;
        assert.equal((await portal(revokePath, { x: 1 }, "f10-r1")).status, 422);
        assert.equal((await portal(revokePath, {}, "f10-r1", { origin: "https://evil.invalid" })).status, 403);
        assert.equal((await portal(revokePath, {}, "f10-r1", { session: "" })).status, 401);
        assert.equal((await portal(`/shares/${fixture(999)}/revocation`, {}, "f10-r2")).status, 404);
        assert.equal((await publicOf(groupLink.link.token)).status, 200);
        const revoked = await portal(revokePath, {}, "f10-r3");
        assert.equal(revoked.status, 201);
        assert.equal((await revoked.json()).status, "revoked");
        assert.equal((await portal(revokePath, {}, "f10-r3")).status, 201);
        assert.equal((await portal(revokePath, {}, "f10-r4")).status, 409);
        assert.equal((await publicOf(groupLink.link.token)).status, 404);
        assert.equal((await publicOf(teacherLink.link.token)).status, 200);
        assert.deepEqual((await (await get(`/institutions/${fixture(2)}${sharesPath}`)).json()).shares.map((item) => item.status).sort(), ["active", "revoked"]);
      }
      // F11: the institution sees its own subscription; a suspended institution keeps reading but cannot change data (BR-17).
      {
        const ownPlan = fixture(901), ownSub = fixture(902);
        await fixtureAdmin.$executeRaw`INSERT INTO public.plan_versions (id, key, name, version) VALUES (${ownPlan}::uuid, 'own-plan', 'Propio', 1)`;
        await fixtureAdmin.$executeRaw`INSERT INTO public.plan_entitlements (plan_version_id, key, "limit") VALUES (${ownPlan}::uuid, 'campuses', 3)`;
        const own = (session = elevatedCookie, tenant = 2) => fetch(base + `/api/v1/institutions/${fixture(tenant)}/subscription`, { headers: { cookie: session } });
        const building = (code, key) => send(`/campuses/${fixture(4)}/buildings`, { code, name: "Edificio " + code }, key);
        try {
          assert.deepEqual(await (await own()).json(), { subscription: null });
          assert.equal((await own(ordinaryCookie)).status, 401);
          assert.equal((await own("")).status, 401);
          assert.equal((await own(elevatedCookie, 3)).status, 403);
          await fixtureAdmin.$executeRaw`INSERT INTO public.subscriptions (id, tenant_id, plan_version_id, status, period_start, period_end, operationally_accepted_at)
            VALUES (${ownSub}::uuid, ${fixture(2)}::uuid, ${ownPlan}::uuid, 'active', '2027-01-01', '2027-02-01', now())`;
          const view = await (await own()).json();
          assert.equal(view.subscription.status, "active");
          assert.equal(view.subscription.planKey, "own-plan");
          assert.equal(view.subscription.canChangeData, true);
          assert.deepEqual(view.subscription.entitlements, [{ key: "campuses", limit: 3 }]);
          assert.doesNotMatch(JSON.stringify(view), /provider|amount|payment|idempot|digest/i);
          assert.equal((await building("F11A", "f11-1")).status, 201);
          await fixtureAdmin.$executeRaw`UPDATE public.subscriptions SET status = 'suspended' WHERE id = ${ownSub}::uuid`;
          assert.equal((await building("F11B", "f11-2")).status, 402);
          assert.equal((await building("F11A", "f11-1")).status, 201);
          assert.equal((await fetch(base + `/api/v1/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`, { headers: { cookie: elevatedCookie } })).status, 200);
          assert.equal((await (await own()).json()).subscription.canChangeData, false);
          await fixtureAdmin.$executeRaw`UPDATE public.subscriptions SET status = 'active' WHERE id = ${ownSub}::uuid`;
          assert.equal((await building("F11B", "f11-2")).status, 201);
        } finally {
          await fixtureAdmin.$executeRaw`DELETE FROM public.subscriptions WHERE id = ${ownSub}::uuid`;
          await fixtureAdmin.$executeRaw`DELETE FROM public.plan_entitlements WHERE plan_version_id = ${ownPlan}::uuid`;
          await fixtureAdmin.$executeRaw`DELETE FROM public.plan_versions WHERE id = ${ownPlan}::uuid`;
        }
      }
      // A change creates a new draft (fork); publishing it supersedes the previous publication; the two can be compared.
      const forkCreated = await sendV(`versions/${draft.id}/forks`, { name: "Ajuste" }, "f8-f1");
      assert.equal(forkCreated.status, 201);
      const fork = await forkCreated.json();
      assert.equal(fork.parentId, draft.id);
      const moved = first.blockIds.length === 2 ? { op: "move", requirementId: first.requirementId, occurrence: first.occurrence, blockIds: first.blockIds, spaceId: detail.spaces.find((item) => item.id !== first.spaceId)?.id ?? first.spaceId } : null;
      assert.equal((await sendV(`versions/${fork.id}/edits`, { expectedRevision: 1, edits: [{ ...moved, occurrence: first.occurrence }] }, "f8-f2")).status, 409);
      assert.equal((await sendV(`versions/${fork.id}/edits`, { expectedRevision: 1, edits: [{ op: "lock", requirementId: first.requirementId, occurrence: first.occurrence, locked: false }] }, "f8-f3")).status, 201);
      const compare = (await (await schedRead(`/versions/${draft.id}/comparison/${fork.id}`)).json()).comparison;
      assert.equal(compare.unchanged, sessionsC);
      assert.equal(compare.changed.length + compare.added.length + compare.removed.length, 0);
      assert.equal((await schedRead(`/versions/${draft.id}/comparison/${fixture(999)}`)).status, 404);
      assert.equal((await sendV(`versions/${fork.id}/publication`, { expectedRevision: 2 }, "f8-f4")).status, 201);
      const versionsNow = (await (await schedRead(`/periods/${periodC.id}/versions`)).json()).versions;
      assert.deepEqual(versionsNow.map((item) => item.status).sort(), ["published", "superseded"]);
      assert.equal((await (await publishedRead()).json()).published.id, fork.id);
      const spare = await (await sendV(`versions/${fork.id}/forks`, { name: "Descartable" }, "f8-f5")).json();
      // Hardening: contention. Concurrent edits that all name the same expected revision: exactly one wins, the rest are told to reload (409), and the revision moves by exactly one.
      {
        const contenders = await Promise.all(Array.from({ length: 10 }, (_, n) => sendV(`versions/${spare.id}/edits`, { expectedRevision: 1, edits: [{ op: "lock", requirementId: first.requirementId, occurrence: first.occurrence, locked: true }] }, `f8-race-${n}`)));
        assert.deepEqual(contenders.map((response) => response.status).sort(), [201, 409, 409, 409, 409, 409, 409, 409, 409, 409], "optimistic concurrency under contention");
        const afterRace = await readVersion(spare.id);
        assert.equal(afterRace.revision, 2);
        assert.equal(afterRace.changes.length, 1);
      }
      assert.equal((await sendV(`versions/${spare.id}/discard`, { expectedRevision: 9 }, "f8-d0")).status, 409);
      assert.equal((await sendV(`versions/${spare.id}/discard`, { expectedRevision: 2 }, "f8-d1")).status, 201);
      assert.equal((await sendV(`versions/${spare.id}/forks`, { name: "X" }, "f8-d2")).status, 409);
      // F09: catalog import. Preview first, nothing applied before confirmation, atomic batches, errors with row and field.
      {
        const imp = (suffix, body, key, opts) => send(`/imports${suffix}`, body, key, opts);
        const template = await get("/imports/templates/subjects");
        assert.equal(template.status, 200);
        const templateBody = (await template.json()).template;
        assert.equal(templateBody.filename, "plantilla-materias.csv");
        assert.ok(templateBody.csv.startsWith("codigo,nombre\r\n"));
        assert.equal((await get("/imports/templates/teachers")).status, 200);
        assert.equal((await get("/imports/templates/rooms")).status, 422);
        const workbook = await get("/imports/templates/teachers/xlsx");
        assert.equal(workbook.status, 200);
        assert.equal(workbook.headers.get("content-type"), "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
        assert.equal(workbook.headers.get("content-disposition"), 'attachment; filename="plantilla-docentes.xlsx"');
        assert.equal(Buffer.from(await workbook.arrayBuffer()).subarray(0, 2).toString("latin1"), "PK");
        assert.equal((await get("/imports/templates/rooms/xlsx")).status, 422);
        assert.equal((await get("/imports/templates/subjects/xlsx", "")).status, 401);
        assert.equal((await get("/imports/templates/subjects", "")).status, 401);
        const csv = "Código,Nombre\nIMP-1,Química\nIMP-2,\"Biología, general\"\nIMP-3,Arte\n";
        const previewOf = (text, key, opts) => imp("/subjects/previews", { csv: text }, key, opts);
        // Refusals: shape, file, session, origin, institution.
        for (const bad of [{}, { csv: "" }, { csv: 5 }, { csv, extra: 1 }]) assert.equal((await imp("/subjects/previews", bad, "f9-bad")).status, 422);
        assert.equal((await imp("/rooms/previews", { csv }, "f9-bad")).status, 422);
        assert.equal((await previewOf(csv, "f9-p0", { session: "" })).status, 401);
        assert.equal((await previewOf(csv, "f9-p0", { origin: "https://evil.invalid" })).status, 403);
        assert.equal((await previewOf(csv, "f9-p0", { tenant: 3 })).status, 403);
        const wrongHeader = await previewOf("code,name\nA,B\n", "f9-h");
        assert.equal(wrongHeader.status, 422);
        assert.deepEqual(await wrongHeader.json(), { error: "bad_header", row: 1 });
        const ragged = await previewOf("codigo,nombre\nA,B\nC\n", "f9-r");
        assert.deepEqual(await ragged.json(), { error: "column_count", row: 3 });
        const huge = await previewOf("codigo,nombre\n" + "A,".padEnd(600 * 1024, "x"), "f9-big");
        assert.deepEqual(await huge.json(), { error: "too_large", row: null });
        assert.equal((await previewOf("codigo,nombre\n" + "A,".padEnd(1100 * 1024, "x"), "f9-huge")).status, 413);
        // A valid preview applies nothing.
        const preview = await previewOf(csv, "f9-p1");
        assert.equal(preview.status, 201);
        const batch = await preview.json();
        assert.equal(batch.canConfirm, true);
        assert.equal(batch.totalRows, 3);
        const subjectCodes = async () => (await (await get(`/institutions/${fixture(2)}/academic/planning`)).json()).planning.subjects.map((x) => x.code);
        assert.ok(!(await subjectCodes()).includes("IMP-1"));
        assert.equal((await previewOf(csv, "f9-p1")).status, 201);
        assert.equal((await previewOf(csv + "IMP-4,Otra\n", "f9-p1")).status, 409);
        // A file with errors is stored for reading but cannot be confirmed.
        const broken = await (await previewOf("codigo,nombre\nIMP-9,Bien\n,Sin código\nIMP-9,Repetido\nMAT-X,\n", "f9-p2")).json();
        assert.equal(broken.canConfirm, false);
        assert.deepEqual(broken.errors, [
          { row: 3, field: "code", code: "required" }, { row: 4, field: "code", code: "duplicate_in_file" }, { row: 5, field: "name", code: "required" },
        ]);
        assert.equal((await imp(`/batches/${broken.id}/confirmation`, {}, "f9-c0")).status, 422);
        // Confirmation: protections, atomic application, replay and no second application.
        assert.equal((await imp(`/batches/${batch.id}/confirmation`, {}, "f9-c1", { origin: "https://evil.invalid" })).status, 403);
        assert.equal((await imp(`/batches/${batch.id}/confirmation`, {}, "f9-c1", { tenant: 3 })).status, 403);
        assert.equal((await imp(`/batches/${batch.id}/confirmation`, {}, "f9-c1", { session: "" })).status, 401);
        assert.equal((await imp(`/batches/${batch.id}/confirmation`, { x: 1 }, "f9-c1")).status, 422);
        assert.equal((await imp(`/batches/${fixture(999)}/confirmation`, {}, "f9-c1")).status, 404);
        const confirmed = await imp(`/batches/${batch.id}/confirmation`, {}, "f9-c2");
        assert.equal(confirmed.status, 201);
        assert.equal((await confirmed.json()).createdCount, 3);
        assert.deepEqual((await subjectCodes()).filter((code) => code.startsWith("IMP-")).sort(), ["IMP-1", "IMP-2", "IMP-3"]);
        assert.equal((await imp(`/batches/${batch.id}/confirmation`, {}, "f9-c2")).status, 201);
        assert.equal((await imp(`/batches/${batch.id}/confirmation`, {}, "f9-c3")).status, 409);
        // The same file again is rejected row by row, never duplicated.
        const again = await (await previewOf(csv, "f9-p3")).json();
        assert.equal(again.canConfirm, false);
        assert.equal(again.errors[0].code, "already_exists");
        // A concurrent change invalidates a pending preview (BR-24).
        const pending = await (await previewOf("codigo,nombre\nIMP-5,Cinco\nIMP-6,Seis\n", "f9-p4")).json();
        assert.equal((await send("/academic/planning/subjects", { code: "IMP-LATE", name: "Llegó antes" }, "f9-late")).status, 201);
        assert.equal((await imp(`/batches/${pending.id}/confirmation`, {}, "f9-c4")).status, 409);
        assert.ok(!(await subjectCodes()).includes("IMP-5"));
        // Teachers use the same flow and the history lists totals and errors.
        const teacherPreview = await (await imp("/teachers/previews", { csv: "codigo,nombre\nIMP-D1,Docente Uno\n" }, "f9-t1")).json();
        assert.equal((await imp(`/batches/${teacherPreview.id}/confirmation`, {}, "f9-t2")).status, 201);
        const history = await get(`/institutions/${fixture(2)}/imports/batches`);
        assert.equal(history.status, 200);
        const listed = (await history.json()).batches;
        assert.ok(listed.some((x) => x.id === batch.id && x.status === "applied" && x.createdCount === 3));
        assert.ok(listed.some((x) => x.id === broken.id && x.errorCount === 3 && x.canConfirm === false));
        assert.ok(listed.every((x) => !("rows" in x)));
        assert.equal((await get(`/institutions/${fixture(3)}/imports/batches`)).status, 403);
        assert.equal((await get(`/institutions/${fixture(2)}/imports/batches`, "")).status, 401);
      }
      // F05 slice 4: teacher availability (weekly windows and dated exceptions per period).
      const availBase = `${planPath}/teachers/${teacherA.id}/availability/${periodB.id}`;
      const readAvail = (session = elevatedCookie) => get(`/institutions/${fixture(2)}${availBase}`, session);
      const windowCreated = await send(`${availBase}/windows`, { weekday: 1, start: "08:00", end: "12:00" }, "av-1");
      assert.equal(windowCreated.status, 201);
      const availWindow = await windowCreated.json();
      assert.equal(availWindow.start, "08:00:00");
      assert.deepEqual(await (await send(`${availBase}/windows`, { weekday: 1, start: "08:00", end: "12:00" }, "av-1")).json(), availWindow);
      assert.equal((await send(`${availBase}/windows`, { weekday: 1, start: "09:00", end: "12:00" }, "av-1")).status, 409);
      assert.equal((await send(`${availBase}/windows`, { weekday: 1, start: "11:00", end: "13:00" }, "av-2")).status, 409);
      assert.equal((await send(`${availBase}/windows`, { weekday: 8, start: "08:00", end: "12:00" }, "av-3")).status, 422);
      assert.equal((await send(`${availBase}/windows`, { weekday: 2, start: "12:00", end: "08:00" }, "av-3")).status, 422);
      assert.equal((await send(`${availBase}/windows`, { weekday: 2, start: "8:00", end: "12:00" }, "av-3")).status, 422);
      assert.equal((await send(`${availBase}/windows`, { weekday: 2, start: "08:00", end: "12:00", extra: 1 }, "av-3")).status, 422);
      assert.equal((await send(`${availBase}/windows`, { weekday: 2, start: "08:00", end: "12:00" }, "av-4", { origin: "https://evil.invalid" })).status, 403);
      assert.equal((await send(`${availBase}/windows`, { weekday: 2, start: "08:00", end: "12:00" }, "av-4", { tenant: 3 })).status, 403);
      assert.equal((await send(`${availBase}/windows`, { weekday: 2, start: "08:00", end: "12:00" }, "av-4", { session: "" })).status, 401);
      assert.equal((await send(`${planPath}/teachers/${fixture(999)}/availability/${periodB.id}/windows`, { weekday: 2, start: "08:00", end: "12:00" }, "av-5")).status, 404);
      const exceptionBody = { date: "2027-09-06", kind: "REPLACE", reason: "Medio día", windows: [{ start: "08:00", end: "10:00" }] };
      const exceptionCreated = await send(`${availBase}/exceptions`, exceptionBody, "av-6");
      assert.equal(exceptionCreated.status, 201);
      const availException = await exceptionCreated.json();
      assert.equal(availException.windows.length, 1);
      assert.equal((await send(`${availBase}/exceptions`, { ...exceptionBody, reason: "Otra" }, "av-7")).status, 409);
      assert.equal((await send(`${availBase}/exceptions`, { ...exceptionBody, date: "2028-09-06" }, "av-8")).status, 409);
      assert.equal((await send(`${availBase}/exceptions`, { ...exceptionBody, date: "2027-09-07", windows: [] }, "av-9")).status, 422);
      assert.equal((await send(`${availBase}/exceptions`, { ...exceptionBody, date: "2027-09-07", kind: "UNAVAILABLE" }, "av-9")).status, 422);
      assert.equal((await send(`${availBase}/exceptions`, { ...exceptionBody, date: "2027-09-07", kind: "OTHER" }, "av-9")).status, 422);
      assert.equal((await send(`${availBase}/exceptions`, { ...exceptionBody, date: "2027-09-07", windows: [{ start: "08:00", end: "10:00" }, { start: "09:00", end: "11:00" }] }, "av-10")).status, 409);
      assert.equal((await send(`${availBase}/exceptions`, { date: "2027-09-08", kind: "UNAVAILABLE", reason: "Congreso", windows: [] }, "av-11")).status, 201);
      assert.equal((await send(`${planPath}/availability/windows/${availWindow.id}/activation`, { active: false }, "av-12")).status, 201);
      assert.equal((await send(`${planPath}/availability/exceptions/${availException.id}/activation`, { active: false }, "av-13")).status, 201);
      assert.equal((await send(`${planPath}/availability/groups/${availWindow.id}/activation`, { active: false }, "av-14")).status, 422);
      assert.equal((await send(`${planPath}/availability/windows/${fixture(999)}/activation`, { active: true }, "av-15")).status, 404);
      const availability = await (await readAvail()).json();
      assert.equal(availability.availability.windows.length, 1);
      assert.equal(availability.availability.windows[0].active, false);
      assert.equal(availability.availability.exceptions.length, 2);
      assert.equal((await readAvail("")).status, 401);
      assert.equal((await get(`/institutions/${fixture(3)}${availBase}`)).status, 403);
      // Campus creation: refused without a commercial right, limited by the plan, granted to the creator.
      assert.equal((await send("/campuses", { code: "NUEVO", name: "Campus Nuevo" }, "c-1")).status, 402);
      await fixtureAdmin.$executeRaw`INSERT INTO public.plan_versions (id, key, name, version) VALUES (${fixture(900)}::uuid, 'campus-http', 'Campus HTTP', 1)`;
      await fixtureAdmin.$executeRaw`INSERT INTO public.plan_entitlements (plan_version_id, key, "limit") VALUES (${fixture(900)}::uuid, 'campuses', 3)`;
      await fixtureAdmin.$executeRaw`INSERT INTO public.subscriptions (tenant_id, plan_version_id, status, period_start, period_end) VALUES (${fixture(2)}::uuid, ${fixture(900)}::uuid, 'trial', '2027-01-01', '2028-01-01')`;
      try {
        assert.equal((await send("/campuses", { code: "NUEVO", name: "Campus Nuevo" }, "c-1", { origin: "https://evil.invalid" })).status, 403);
        const campusCreated = await send("/campuses", { code: "NUEVO", name: "Campus Nuevo" }, "c-1");
        assert.equal(campusCreated.status, 201);
        const newCampus = await campusCreated.json();
        assert.deepEqual(await (await send("/campuses", { code: "NUEVO", name: "Campus Nuevo" }, "c-1")).json(), newCampus);
        assert.equal((await send("/campuses", { code: "NUEVO", name: "Duplicado" }, "c-2")).status, 409);
        assert.equal((await send("/campuses", { code: "OTRO", name: "Excede el plan" }, "c-3")).status, 409);
        assert.equal((await send("/campuses", { code: "OTRO", name: "Otra institución" }, "c-3", { tenant: 3 })).status, 403);
        const afterCreate = await (await get("/me/structure-scope")).json();
        assert.ok(afterCreate.institutions[0].campuses.some((c) => c.id === newCampus.id));
        assert.equal((await get(`/institutions/${fixture(2)}/campuses/${newCampus.id}/structure`)).status, 200);
        assert.equal((await send(`/campuses/${newCampus.id}/buildings`, { code: "N1", name: "Edificio nuevo" }, "c-4")).status, 201);
      } finally {
        await fixtureAdmin.$executeRaw`DELETE FROM public.campus_grants WHERE tenant_id = ${fixture(2)}::uuid AND campus_id IN (SELECT id FROM public.campuses WHERE code = 'NUEVO')`;
        await fixtureAdmin.$executeRaw`DELETE FROM public.buildings WHERE tenant_id = ${fixture(2)}::uuid AND campus_id IN (SELECT id FROM public.campuses WHERE code = 'NUEVO')`;
        await fixtureAdmin.$executeRaw`DELETE FROM public.campuses WHERE tenant_id = ${fixture(2)}::uuid AND code = 'NUEVO'`;
        await fixtureAdmin.$executeRaw`DELETE FROM public.subscriptions WHERE tenant_id = ${fixture(2)}::uuid AND plan_version_id = ${fixture(900)}::uuid`;
        await fixtureAdmin.$executeRaw`DELETE FROM public.plan_entitlements WHERE plan_version_id = ${fixture(900)}::uuid`;
        await fixtureAdmin.$executeRaw`DELETE FROM public.plan_versions WHERE id = ${fixture(900)}::uuid`;
      }
      // Without MFA the session is not enough for an MFA-required account.
      assert.equal((await send(campusPath + "/buildings", { code: "C", name: "Sin MFA" }, "s-18", { session: ordinaryCookie })).status, 401);
    } finally {
      await fixtureAdmin.$executeRaw`DELETE FROM public.role_permissions WHERE tenant_id = ${fixture(2)}::uuid AND role_id = ${fixture(8)}::uuid AND permission_id IN (SELECT id FROM public.permissions WHERE key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage', 'spaces:manage', 'scheduling:manage', 'scheduling:publish', 'schedule:view', 'portal:manage', 'subscription:view', 'institution:export'))`;
    }
    assert.equal((await send("/campuses/" + fixture(4) + "/buildings", { code: "Z", name: "Revocado" }, "s-19")).status, 403);
    assert.equal((await fetch(base + `/api/v1/institutions/${fixture(2)}/campuses/${fixture(4)}/structure`, { headers: { cookie: elevatedCookie } })).status, 403);
    assert.deepEqual((await (await fetch(base + "/api/v1/me/structure-scope", { headers: { cookie: elevatedCookie } })).json()).institutions, []);
  }
});
