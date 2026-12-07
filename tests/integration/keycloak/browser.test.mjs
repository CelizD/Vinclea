import assert from "node:assert/strict";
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
const home = '<!DOCTYPE html><html lang="en"><title>Vinclea test</title>' +
  '<form method="post" action="/api/v1/auth/session/start"><button>Start</button></form></html>';

function fixtureDatabaseUrl(user, password) {
  const url = new URL(process.env.DATABASE_URL);
  url.username = user;
  url.password = password;
  return url.href;
}

test("Keycloak authenticates through a browser authorization code flow", async (t) => {
  const admin = new database.PrismaClient();
  t.after(() => admin.$disconnect());
  await admin.$executeRaw`
    INSERT INTO public.external_identities (issuer, subject, user_id)
    VALUES (${issuer}, '5ccc0242-b92b-4ecc-9697-bc7548d1a341', '00000000-0000-4000-9000-000000000001')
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
  const context = await browser.newContext({ ignoreHTTPSErrors: true });
  t.after(() => context.close());
  const page = await context.newPage();
  await page.goto(origin);
  await page.getByRole("button", { name: "Start" }).click();
  await page.locator("#username").fill("fixture-user");
  await page.locator("#password").fill("incorrect-fixture-password");
  await page.locator("#kc-login").click();
  await page.locator("#password").waitFor({ state: "visible" });
  assert.equal((await context.request.get(origin + "/api/v1/institutions/00000000-0000-4000-9000-000000000002/campuses/00000000-0000-4000-9000-000000000004")).status(), 401);
  await page.locator("#username").fill("fixture-user");
  await page.locator("#password").fill("test-keycloak-browser-only");
  const callback = page.waitForResponse((response) => response.url().startsWith(origin + sessionPath + "/callback?"));
  await page.locator("#kc-login").click();
  assert.equal((await callback).status(), 303);
  await page.waitForURL(origin + "/");

  const campus = origin + "/api/v1/institutions/00000000-0000-4000-9000-000000000002/" +
    "campuses/00000000-0000-4000-9000-000000000004";
  assert.equal((await context.request.get(campus)).status(), 200);
  assert.equal((await context.request.post(origin + sessionPath + "/logout", { headers: { origin } })).status(), 204);
  assert.equal((await context.request.get(campus)).status(), 401);
});
