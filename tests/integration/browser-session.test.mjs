import assert from "node:assert/strict";
import process from "node:process";
import { Buffer } from "node:buffer";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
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

test("browser sign-in uses the provider code, PKCE, state and nonce", async (t) => {
  const browserClientId = "vinclea-browser-ci";
  const encoded = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const jwk = { ...publicKey.export({ format: "jwk" }), kid: "fixture-rsa", alg: "RS256" };
  let authorization;
  let exchanges = 0;
  const runtime = auth.createAuthRuntime({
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
          iss: issuer, aud: browserClientId, sub: "ci-subject", iat: now, exp: now + 120, nonce,
        });
        const signature = sign("sha256", Buffer.from(unsigned), privateKey).toString("base64url");
        return Response.json({
          access_token: "fixture-access", token_type: "Bearer", id_token: unsigned + "." + signature,
        });
      }
      case "/introspect":
        return Response.json({
          active: new URLSearchParams(init.body).get("token") === "fixture-access",
          iss: issuer, aud: "vinclea-ci", sub: "ci-subject", exp: now + 120,
        });
      default:
        return new Response(null, { status: 404 });
    }
  });

  const app = await main.createApp(runtime);
  t.after(() => app.close());
  const fixtureAdmin = new database.PrismaClient();
  t.after(() => fixtureAdmin.$disconnect());
  await app.listen(0, "127.0.0.1");
  const base = await app.getUrl();
  const post = (path, headers) => fetch(base + path, { method: "POST", headers, redirect: "manual" });
  assert.equal((await post(sessionPath, { origin: trustedOrigin, authorization: "Bearer fixture-access" })).status, 404);
  assert.equal((await post(sessionPath + "/start", {})).status, 403);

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
  const events = await fixtureAdmin.$queryRaw`
    SELECT action FROM public.browser_session_audit
    WHERE actor_user_id = ${fixture(1)}::uuid ORDER BY action
  `;
  assert.deepEqual(events, [{ action: "issued" }, { action: "revoked" }]);
});
