import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { createHmac } from "node:crypto";
import { readFileSync } from "node:fs";
import { request } from "node:http";
import { createServer } from "node:https";
import process from "node:process";
import test from "node:test";
import { URL } from "node:url";
import { chromium } from "@playwright/test";
import api from "../../../apps/api/dist/main.js";
import auth from "../../../apps/api/dist/auth/http.js";
import database from "../../../packages/database/dist/index.js";

const origin = "https://127.0.0.1:19443";
const issuer = "https://localhost:18443/realms/vinclea-ci";
const sessionPath = "/api/v1/auth/session";
const fixture = (id) => `00000000-0000-4000-9000-${String(id).padStart(12, "0")}`;
const campus = (tenant, id) => `${origin}/api/v1/institutions/${fixture(tenant)}/campuses/${fixture(id)}`;

function totp(secret, periodOffset = 0) {
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30_000) + periodOffset));
  const digest = createHmac("sha1", secret).update(counter).digest();
  const offset = digest.at(-1) & 0x0f;
  return String((digest.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, "0");
}

async function startLogin(page, user, password = "test-keycloak-browser-only") {
  await page.goto(origin);
  await page.getByRole("button", { name: "Start" }).click();
  await passwordForm(page, user, password);
}

async function passwordForm(page, user, password = "test-keycloak-browser-only") {
  await page.locator("#username").fill(user);
  await page.locator("#password").fill(password);
  await page.locator("#kc-login").click();
}

const callbackResponse = (page) =>
  page.waitForResponse((response) => response.url().startsWith(origin + sessionPath + "/callback?"));
const home = '<!DOCTYPE html><html lang="en"><title>Vinclea test</title>' +
  '<form method="post" action="/api/v1/auth/session/start"><button>Start</button></form></html>';

function fixtureDatabaseUrl(user, password) {
  const url = new URL(process.env.DATABASE_URL);
  url.username = user;
  url.password = password;
  return url.href;
}

test("Keycloak enforces privileged TOTP through the browser authorization code flow", async (t) => {
  const admin = new database.PrismaClient();
  t.after(() => admin.$disconnect());
  await admin.$executeRaw`
    INSERT INTO public.external_identities (issuer, subject, user_id)
    VALUES
      (${issuer}, '5ccc0242-b92b-4ecc-9697-bc7548d1a341', ${fixture(1)}::uuid),
      (${issuer}, 'ab244b42-db91-4949-bcc5-ebeaef39b154', ${fixture(9)}::uuid)
    ON CONFLICT (issuer, subject) DO NOTHING
  `;
  const runtime = auth.createAuthRuntime({
    VINCLEA_AUTH_ENABLED: "true",
    VINCLEA_BROWSER_ORIGIN: origin,
    OIDC_ISSUER: issuer,
    OIDC_AUDIENCE: "vinclea-ci",
    OIDC_INTROSPECTION_URL: issuer + "/protocol/openid-connect/token/introspect",
    OIDC_BROWSER_CLIENT_ID: "vinclea-ci",
    OIDC_BROWSER_CLIENT_SECRET: "test-keycloak-client-only",
    OIDC_INTROSPECTION_CLIENT_ID: "vinclea-ci",
    OIDC_INTROSPECTION_CLIENT_SECRET: "test-keycloak-client-only",
    AUTH_DATABASE_URL: fixtureDatabaseUrl("vinclea_ci_auth", "ci-only-auth"),
    RUNTIME_DATABASE_URL: fixtureDatabaseUrl("vinclea_ci_runtime", "ci-only-runtime"),
  });
  const app = await api.createApp(runtime);
  t.after(() => app.close());
  await app.listen(0, "127.0.0.1");
  const backend = await app.getUrl();
  const proxy = createServer({
    cert: readFileSync(process.env.CI_TLS_CERT),
    key: readFileSync(process.env.CI_TLS_KEY),
  }, (incoming, response) => {
    if (incoming.url === "/") {
      response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
      response.end(home);
      return;
    }
    const outgoing = request(backend + incoming.url, { method: incoming.method, headers: incoming.headers }, (upstream) => {
      response.writeHead(upstream.statusCode, upstream.headers);
      upstream.pipe(response);
    });
    outgoing.on("error", () => {
      response.statusCode = 502;
      response.end();
    });
    incoming.pipe(outgoing);
  });
  await new Promise((resolve, reject) => {
    proxy.once("error", reject);
    proxy.listen(19443, "127.0.0.1", resolve);
  });
  t.after(() => new Promise((resolve) => proxy.close(resolve)));
  const browser = await chromium.launch();
  t.after(() => browser.close());
  const newContext = () => browser.newContext({ ignoreHTTPSErrors: true });
  const logout = (context) => context.request.post(origin + sessionPath + "/logout", { headers: { origin } });

  await t.test("ordinary account needs valid credentials and can revoke its session", async () => {
    const context = await newContext();
    try {
      const page = await context.newPage();
      await startLogin(page, "fixture-user", "incorrect-fixture-password");
      await page.locator("#password").waitFor({ state: "visible" });
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);
      const callback = callbackResponse(page);
      await passwordForm(page, "fixture-user");
      assert.equal((await callback).status(), 303);
      await page.waitForURL(origin + "/");
      assert.equal((await context.request.get(campus(2, 4))).status(), 200);
      assert.equal((await logout(context)).status(), 204);
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);
    } finally {
      await context.close();
    }
  });

  await t.test("administrator enrolls and proves TOTP before obtaining a scoped session", async () => {
    const context = await newContext();
    try {
      const page = await context.newPage();
      await startLogin(page, "fixture-admin");
      await page.locator("#totp").waitFor({ state: "visible" });
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);
      const secret = await page.locator("#totpSecret").inputValue();
      const enrollmentCode = totp(secret);
      await page.locator("#totp").fill(enrollmentCode);
      await page.locator("#userLabel").fill("Test authenticator");
      const enrollment = callbackResponse(page);
      await page.locator("#saveTOTPBtn").click();
      assert.equal((await enrollment).status(), 401);
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);

      await startLogin(page, "fixture-admin");
      await page.locator("#otp").waitFor({ state: "visible" });
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);
      await page.locator("#otp").fill("invalid");
      await page.locator("#kc-login").click();
      await page.locator('#otp[aria-invalid="true"]').waitFor({ state: "visible" });
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);

      const code = totp(secret);
      await page.locator("#otp").fill(code === enrollmentCode ? totp(secret, 1) : code);
      const callback = callbackResponse(page);
      await page.locator("#kc-login").click();
      assert.equal((await callback).status(), 303);
      await page.waitForURL(origin + "/");
      assert.equal((await context.request.get(campus(2, 4))).status(), 200);
      assert.equal((await context.request.get(campus(2, 5))).status(), 404);
      assert.equal((await context.request.get(campus(3, 6))).status(), 404);
      assert.equal((await context.request.get(campus(2, 6))).status(), 404);
      assert.equal((await logout(context)).status(), 204);
      assert.equal((await context.request.get(campus(2, 4))).status(), 401);
    } finally {
      await context.close();
    }
  });
});
