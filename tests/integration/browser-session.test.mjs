import assert from "node:assert/strict";
import process from "node:process";
import test from "node:test";
import { URL, URLSearchParams } from "node:url";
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

test("browser session and tenant and campus authorization over HTTP", async (t) => {
  const runtime = auth.createAuthRuntime({
    VINCLEA_AUTH_ENABLED: "true",
    VINCLEA_BROWSER_ORIGIN: trustedOrigin,
    OIDC_INTROSPECTION_URL: issuer + "/introspect",
    OIDC_ISSUER: issuer,
    OIDC_AUDIENCE: "vinclea-ci",
    OIDC_INTROSPECTION_CLIENT_ID: "ci-user",
    OIDC_INTROSPECTION_CLIENT_SECRET: "ci-integration-only",
    AUTH_DATABASE_URL: fixtureDatabaseUrl("vinclea_ci_auth", "ci-only-auth"),
    RUNTIME_DATABASE_URL: fixtureDatabaseUrl("vinclea_ci_runtime", "ci-only-runtime"),
  }, async (_url, init) => {
    const token = new URLSearchParams(init.body).get("token");
    return Response.json({
      active: token === "fixture-access",
      iss: issuer,
      aud: "vinclea-ci",
      sub: "ci-subject",
      exp: Math.floor(Date.now() / 1000) + 120,
    });
  });
  const app = await main.createApp(runtime);
  t.after(() => app.close());
  const fixtureAdmin = new database.PrismaClient();
  t.after(() => fixtureAdmin.$disconnect());
  await app.listen(0, "127.0.0.1");
  const base = await app.getUrl();
  const get = (path, cookie) => fetch(base + path, { headers: cookie ? { cookie } : {} });
  const post = (path, headers) => fetch(base + path, { method: "POST", headers });
  const login = { authorization: "Bearer fixture-access", origin: trustedOrigin };
  assert.equal((await get(campus(2, 4))).status, 401);
  assert.equal((await post(sessionPath, { ...login, origin: "https://other.example.invalid" })).status, 403);
  assert.equal((await post(sessionPath, { ...login, authorization: "Bearer unknown" })).status, 401);
  const signedIn = await post(sessionPath, login);
  assert.equal(signedIn.status, 204);
  const issued = signedIn.headers.get("set-cookie");
  assert.match(issued, /^__Host-vinclea_session=/);
  assert.match(issued, /; Secure; HttpOnly; SameSite=Lax; Max-Age=/);
  const cookie = issued.split(";")[0];
  assert.deepEqual(await (await get(campus(2, 4), cookie)).json(), {
    id: fixture(4), code: "ONE", name: "Campus One",
  });
  assert.equal((await get(campus(2, 5), cookie)).status, 404);
  assert.equal((await get(campus(3, 6), cookie)).status, 404);
  assert.equal((await get(campus(2, 6), cookie)).status, 404);
  await fixtureAdmin.$executeRaw`
    DELETE FROM public.membership_roles WHERE membership_id = ${fixture(7)}::uuid
  `;
  assert.equal((await get(campus(2, 4), cookie)).status, 404);
  await fixtureAdmin.$executeRaw`
    INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
    VALUES (${fixture(2)}::uuid, ${fixture(7)}::uuid, ${fixture(8)}::uuid)
  `;
  assert.equal((await post(sessionPath + "/logout", { cookie })).status, 403);
  assert.equal((await get(campus(2, 4), cookie)).status, 200);
  const signedOut = await post(sessionPath + "/logout", { cookie, origin: trustedOrigin });
  assert.equal(signedOut.status, 204);
  assert.match(signedOut.headers.get("set-cookie"), /Max-Age=0/);
  assert.equal((await get(campus(2, 4), cookie)).status, 401);
  assert.equal((await post(sessionPath + "/logout", { cookie, origin: trustedOrigin })).status, 204);
  const events = await fixtureAdmin.$queryRaw`
    SELECT action FROM public.browser_session_audit
    WHERE actor_user_id = ${fixture(1)}::uuid ORDER BY action
  `;
  assert.deepEqual(events, [{ action: "issued" }, { action: "revoked" }]);
});
