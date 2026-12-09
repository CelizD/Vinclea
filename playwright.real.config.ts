import { defineConfig } from "@playwright/test";

/**
 * Real browser-to-API end-to-end tests: the web app, the API and PostgreSQL are real, only the
 * identity provider is absent (a seeded browser session replaces sign-in; sign-in itself is covered by
 * tests/integration/keycloak). Requires migrations and tests/e2e-real/seed.sql applied, and the
 * AUTH/RUNTIME roles of the seed available through DATABASE_URL's host. The API only trusts an https
 * browser origin, so a throwaway TLS proxy fronts the web app (tests/e2e-real/tls-proxy.mjs).
 */
const database = new URL(process.env.DATABASE_URL ?? "postgresql://vinclea:x@127.0.0.1:5432/vinclea");
const roleUrl = (user: string, password: string) => { const url = new URL(database.href); url.username = user; url.password = password; return url.href; };
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_PATH;

export default defineConfig({
  testDir: "./tests/e2e-real",
  workers: 1,
  use: { baseURL: "https://localhost:3443", ignoreHTTPSErrors: true, ...(executablePath ? { launchOptions: { executablePath, args: ["--no-sandbox"] } } : {}) },
  webServer: [
    {
      command: "node apps/api/dist/main.js",
      url: "http://127.0.0.1:3001/health",
      reuseExistingServer: false,
      env: {
        VINCLEA_AUTH_ENABLED: "true",
        VINCLEA_BROWSER_ORIGIN: "https://localhost:3443",
        OIDC_INTROSPECTION_URL: "https://identity.example.invalid/introspect",
        OIDC_ISSUER: "https://identity.example.invalid",
        OIDC_AUDIENCE: "vinclea-ci",
        OIDC_BROWSER_CLIENT_ID: "vinclea-browser-ci",
        OIDC_BROWSER_CLIENT_SECRET: "ci-browser-only",
        OIDC_INTROSPECTION_CLIENT_ID: "ci-user",
        OIDC_INTROSPECTION_CLIENT_SECRET: "ci-integration-only",
        AUTH_DATABASE_URL: roleUrl("vinclea_ci_auth", "ci-only-auth"),
        RUNTIME_DATABASE_URL: roleUrl("vinclea_ci_runtime", "ci-only-runtime"),
      },
    },
    { command: "pnpm --filter @vinclea/web start", url: "http://localhost:3000/api/health", reuseExistingServer: false },
    { command: "node tests/e2e-real/tls-proxy.mjs", url: "https://localhost:3443/api/health", ignoreHTTPSErrors: true, reuseExistingServer: false },
  ],
});
