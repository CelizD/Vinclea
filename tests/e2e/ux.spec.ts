import { expect, test, type Page, type Route } from "@playwright/test";

// UX polish (candidate): keyboard paths, current-page marking and double-submit protection.
const json = (route: Route, status: number, body: unknown) => route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const institution = {
  id: id(1), name: "Colegio Uno", timezone: "America/Tijuana", canManageCatalog: true, canCreateCampus: true, canAudit: true, canPlan: true, canSpaces: true, canSchedule: true,
  canPublish: true, canViewSchedule: true, canPortal: true, canSubscription: true, canExport: true, campuses: [{ id: id(2), code: "MAIN", name: "Campus Principal" }],
};

async function scripted(page: Page, exportDelayMs = 0) {
  const exports: Array<string | undefined> = [];
  await page.route("**/api/v1/**", async (route) => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace("/api/v1/", "");
    if (path === "me/structure-scope") return json(route, 200, { institutions: [institution] });
    if (path.endsWith("/export")) {
      exports.push(request.headers()["idempotency-key"]);
      await new Promise((resolve) => setTimeout(resolve, exportDelayMs));
      return json(route, 201, { format: "vinclea.institution-export", version: 1 });
    }
    return json(route, 404, {});
  });
  return exports;
}

for (const route of ["/configuracion/exportacion", "/plataforma/planes"]) {
  test(`${route}: the first Tab stop skips the navigation and lands on the main content`, async ({ page }) => {
    await scripted(page);
    await page.goto(route);
    await page.keyboard.press("Tab");
    const skip = page.getByRole("link", { name: "Saltar al contenido" });
    await expect(skip).toBeFocused();
    const box = await skip.boundingBox();
    expect(box && box.x >= 0 && box.y >= 0 && box.width > 20 && box.height > 10, "the skip link is visible while focused").toBe(true);
    await page.keyboard.press("Enter");
    await expect(page.locator("main#contenido")).toBeFocused();
    await page.keyboard.press("Tab");
    expect(await page.evaluate(() => document.activeElement?.closest("nav") ?? null), "next Tab must not land back in the navigation").toBeNull();
  });
}

test("the navigation marks the current page for assistive technology and with more than color", async ({ page }) => {
  await scripted(page);
  await page.goto("/configuracion/exportacion");
  const current = page.locator('nav[aria-label="Secciones de configuración"] a[aria-current="page"]');
  await expect(current).toHaveCount(1);
  await expect(current).toHaveText("Exportación de datos");
  // The current page differs from the others by more than color: a heavier weight and a filled background (plus a bar).
  const look = (element: Element) => { const style = getComputedStyle(element); return { weight: Number(style.fontWeight), background: style.backgroundColor }; };
  const others = page.locator('nav[aria-label="Secciones de configuración"] a:not([aria-current])');
  expect(await others.count()).toBeGreaterThan(10);
  const [now, other] = [await current.evaluate(look), await others.first().evaluate(look)];
  expect(now.weight).toBeGreaterThan(other.weight);
  expect(now.background).not.toBe(other.background);
});

test("the export works with the keyboard alone and cannot be submitted twice while it runs", async ({ page }) => {
  const exports = await scripted(page, 400);
  await page.goto("/configuracion/exportacion");
  const button = page.getByRole("button", { name: "Descargar exportación" });
  await button.focus();
  const downloading = page.waitForEvent("download");
  await page.keyboard.press("Enter");
  await page.keyboard.press("Enter");
  await page.keyboard.press("Space");
  await expect(page.getByRole("button", { name: "Generando…" })).toBeDisabled();
  await downloading;
  await expect(page.getByRole("status")).toContainText("Exportación descargada");
  expect(exports, "a second Enter or Space while the first export runs must not start another").toHaveLength(1);
  expect(exports[0]).toMatch(/^[0-9a-f-]{36}$/);
});

test("a signed-out visitor reaches the sign-in page from the error message using the keyboard", async ({ page }) => {
  await page.route("**/api/v1/**", (route) => json(route, 401, {}));
  await page.goto("/configuracion/campus");
  const link = page.getByRole("link", { name: "Ir a iniciar sesión" });
  await expect(link).toBeVisible();
  await link.focus();
  await page.keyboard.press("Enter");
  await expect(page).toHaveURL(/\/login$/);
  await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
});
