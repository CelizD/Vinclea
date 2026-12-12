import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page, type Route } from "@playwright/test";

// UX hardening (candidate): every screen is checked against WCAG 2.2 AA with axe, in both themes and on a phone-sized viewport,
// while the API answers with an institution and nothing else (so each screen shows its empty/error state, which is what a new institution sees first).
const json = (route: Route, status: number, body: unknown) => route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const institution = {
  id: id(1), name: "Colegio Uno", timezone: "America/Tijuana", canManageCatalog: true, canCreateCampus: true, canAudit: true, canPlan: true, canSpaces: true, canSchedule: true,
  canPublish: true, canViewSchedule: true, canPortal: true, canSubscription: true, canExport: true, campuses: [{ id: id(2), code: "MAIN", name: "Campus Principal" }],
};
const ROUTES = [
  "/", "/login", "/configuracion", "/configuracion/campus", "/configuracion/catalogo", "/configuracion/planificacion", "/configuracion/grupos", "/configuracion/asignaciones",
  "/configuracion/disponibilidad", "/configuracion/curriculo", "/configuracion/preparacion", "/configuracion/espacios", "/configuracion/uso-espacios", "/configuracion/horarios",
  "/configuracion/versiones", "/configuracion/importacion", "/configuracion/portal", "/configuracion/suscripcion", "/configuracion/exportacion", "/configuracion/auditoria",
  "/plataforma", "/plataforma/instituciones", "/plataforma/planes", "/plataforma/suscripciones", "/plataforma/auditoria", `/portal/${"A".repeat(43)}`,
];
const TAGS = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"];

async function scripted(page: Page, state: "empty" | "signed-out" | "unavailable") {
  await page.route("**/api/v1/**", (route) => {
    const path = new URL(route.request().url()).pathname.replace("/api/v1/", "");
    if (state === "signed-out") return json(route, 401, {});
    if (state === "unavailable") return json(route, 503, {});
    if (path === "me/structure-scope") return json(route, 200, { institutions: [institution] });
    return json(route, 404, {});
  });
}

async function violations(page: Page) {
  const result = await new AxeBuilder({ page }).withTags(TAGS).analyze();
  return result.violations.map((item) => `${item.id} (${item.impact}): ${item.nodes.slice(0, 3).map((node) => node.target.join(" ")).join(" | ")}`);
}

for (const theme of ["light", "dark"] as const) {
  for (const route of ROUTES) {
    test(`${route.replace(/[A-Za-z0-9_-]{40,}/, ":token")} has no WCAG 2.2 AA violations (${theme}, empty state)`, async ({ page }) => {
      await scripted(page, "empty");
      await page.emulateMedia({ colorScheme: theme });
      await page.addInitScript((value) => localStorage.setItem("theme", value), theme);
      await page.goto(route);
      await page.waitForLoadState("networkidle");
      expect(await violations(page)).toEqual([]);
    });
  }
}

for (const state of ["signed-out", "unavailable"] as const) {
  test(`error screens (${state}) have no WCAG 2.2 AA violations and say what to do`, async ({ page }) => {
    await scripted(page, state);
    for (const route of ["/configuracion/campus", "/configuracion/suscripcion", "/plataforma/instituciones"]) {
      await page.goto(route);
      await page.waitForLoadState("networkidle");
      expect(await violations(page), route).toEqual([]);
      await expect(page.locator('[data-slot="alert"][role="alert"], p[role=alert]').first()).toBeVisible();
    }
  });
}

test("no screen scrolls sideways on a phone and every page has a title and one main heading", async ({ page }) => {
  await scripted(page, "empty");
  await page.setViewportSize({ width: 360, height: 800 });
  const problems: string[] = [];
  for (const route of ROUTES) {
    await page.goto(route);
    await page.waitForLoadState("networkidle");
    const facts = await page.evaluate(() => ({ overflow: document.documentElement.scrollWidth - innerWidth, title: document.title.trim(), headings: document.querySelectorAll("h1").length, lang: document.documentElement.lang }));
    if (facts.overflow > 1) problems.push(`${route}: overflows by ${facts.overflow}px`);
    if (!facts.title) problems.push(`${route}: empty <title>`);
    if (facts.headings > 1) problems.push(`${route}: ${facts.headings} h1`);
    if (facts.lang !== "es") problems.push(`${route}: lang=${facts.lang}`);
  }
  expect(problems).toEqual([]);
});

test("headings give every screen a navigable outline: one h1 and no skipped levels (card titles are h2)", async ({ page }) => {
  await scripted(page, "empty");
  const problems: string[] = [];
  for (const route of ROUTES) {
    await page.goto(route);
    await page.waitForLoadState("networkidle");
    const levels = await page.evaluate(() => [...document.querySelectorAll("h1,h2,h3,h4,h5,h6")].map((item) => Number(item.tagName.slice(1))));
    if (levels.filter((level) => level === 1).length !== 1) problems.push(`${route}: expected one h1, found ${levels.filter((level) => level === 1).length}`);
    levels.forEach((level, index) => { if (index > 0 && level - levels[index - 1] > 1) problems.push(`${route}: h${levels[index - 1]} is followed by h${level}`); });
  }
  expect(problems).toEqual([]);
});

test("no screen breaks the Content-Security-Policy: no violation with nonce-only style elements and scripts", async ({ page }) => {
  await scripted(page, "empty");
  await page.addInitScript(() => {
    (window as unknown as { __csp: string[] }).__csp = [];
    document.addEventListener("securitypolicyviolation", (event) => (window as unknown as { __csp: string[] }).__csp.push(`${event.violatedDirective} ${event.blockedURI}`));
  });
  const problems: string[] = [];
  for (const route of ROUTES) {
    await page.goto(route);
    await page.waitForLoadState("networkidle");
    const seen = await page.evaluate(() => (window as unknown as { __csp: string[] }).__csp);
    if (seen.length > 0) problems.push(`${route}: ${seen.join(" | ")}`);
  }
  expect(problems).toEqual([]);
});
