import { expect, test, type Page, type Route } from "@playwright/test";

type Recorded = { method: string; path: string; key: string | undefined; body: unknown };
// Next.js also renders its own role="alert" route announcer, so target the panel's notices explicitly.
const failureBox = (page: Page) => page.locator('[data-slot="alert"][role="alert"]');
const successBox = (page: Page) => page.locator('[data-slot="alert"][role="status"]');
const json = (route: Route, status: number, body: unknown) => route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) });
const ids = { a: "00000000-0000-4000-8000-000000000001", b: "00000000-0000-4000-8000-000000000002", plan: "00000000-0000-4000-8000-000000000003" };

/** Replaces the platform API with a scripted one; every request is recorded for assertions. */
async function mockApi(page: Page, handler: (request: Recorded, route: Route) => Promise<void> | void) {
  const calls: Recorded[] = [];
  await page.route("**/api/v1/platform/**", async (route) => {
    const request = route.request();
    const url = new URL(request.url());
    const recorded = {
      method: request.method(), path: url.pathname.replace("/api/v1/platform/", "") + url.search,
      key: request.headers()["idempotency-key"], body: request.postDataJSON() as unknown,
    };
    calls.push(recorded);
    await handler(recorded, route);
  });
  return calls;
}

const institution = (id: string, name: string, status: string) => ({ id, slug: name.toLowerCase().replace(/\W+/g, "-"), name, timezone: "UTC", status });

test("a signed-out visitor is sent to sign in", async ({ page }) => {
  await mockApi(page, (_, route) => json(route, 401, {}));
  await page.goto("/plataforma/instituciones");
  await expect(failureBox(page)).toContainText("Tu sesión no está activa");
  await expect(page.getByRole("link", { name: "Ir a iniciar sesión" })).toHaveAttribute("href", "/login");
  await expect(page.getByRole("form", { name: "Alta de institución" })).toHaveCount(0);
});

for (const section of ["instituciones", "planes", "suscripciones", "auditoria"]) {
  test(`an institutional administrator is denied in ${section}`, async ({ page }) => {
    await mockApi(page, (_, route) => json(route, 403, {}));
    await page.goto("/plataforma/" + section);
    await expect(failureBox(page)).toContainText("Acceso denegado");
    await expect(failureBox(page)).toContainText("distintos de los de tu institución");
    // No privileged form or data is offered once the server denies access.
    await expect(page.getByRole("button", { name: /Crear|Publicar|Asignar|Suspender/ })).toHaveCount(0);
  });
}

test("suspending an institution asks for confirmation and sends an idempotent request", async ({ page }) => {
  let suspended = false;
  const calls = await mockApi(page, (request, route) => {
    if (request.method === "PATCH") { suspended = true; return json(route, 200, institution(ids.a, "Colegio Uno", "SUSPENDED")); }
    return json(route, 200, { items: [institution(ids.a, "Colegio Uno", suspended ? "SUSPENDED" : "ACTIVE"), institution(ids.b, "Colegio Dos", "INVITED")], nextCursor: null });
  });
  await page.goto("/plataforma/instituciones");
  await expect(page.getByRole("cell", { name: "Colegio Uno", exact: true })).toBeVisible();
  // An invited institution cannot be suspended from here.
  await expect(page.getByRole("button", { name: "Suspender Colegio Dos" })).toHaveCount(0);
  await page.getByRole("button", { name: "Suspender Colegio Uno" }).click();
  expect(calls.filter((call) => call.method === "PATCH")).toHaveLength(0);
  await expect(page.getByText("los datos no se borran")).toBeVisible();
  await page.getByRole("button", { name: "Confirmar suspensión" }).click();
  await expect(page.getByText("Suspendida", { exact: true })).toBeVisible();
  const patch = calls.find((call) => call.method === "PATCH")!;
  expect(patch.path).toBe(`tenants/${ids.a}/status`);
  expect(patch.body).toEqual({ status: "SUSPENDED" });
  expect(patch.key).toMatch(/^[0-9a-f-]{36}$/);
  await expect(page.getByRole("button", { name: "Reactivar Colegio Uno" })).toBeVisible();
});

test("onboarding reuses its idempotency key on retry and issues a new one for edited data", async ({ page }) => {
  let attempts = 0;
  const calls = await mockApi(page, (request, route) => {
    if (request.method === "GET") return json(route, 200, { items: [], nextCursor: null });
    attempts += 1;
    if (attempts === 1) return json(route, 503, {});
    if (attempts === 2) return json(route, 409, {});
    return json(route, 201, { institution: institution(ids.a, "Colegio Tres", "INVITED"), invitationId: ids.plan });
  });
  await page.goto("/plataforma/instituciones");
  await page.getByLabel("Identificador (slug)").fill("colegio-tres");
  await page.getByLabel("Nombre", { exact: true }).fill("Colegio Tres");
  await page.getByLabel("Zona horaria (IANA)").fill("America/Tijuana");
  await page.getByLabel("Correo del administrador invitado").fill("admin@example.test");
  const submit = page.getByRole("button", { name: "Crear institución" });
  await submit.click();
  await expect(failureBox(page)).toContainText("El servicio no está disponible");
  await submit.click();
  await expect(failureBox(page)).toContainText("choca con el estado actual");
  await page.getByLabel("Nombre", { exact: true }).fill("Colegio Tres B");
  await submit.click();
  await expect(successBox(page)).toContainText("Institución creada");
  await expect(successBox(page)).toContainText(ids.plan);
  const posts = calls.filter((call) => call.method === "POST");
  expect(posts).toHaveLength(3);
  expect(posts[0].key).toBe(posts[1].key);
  expect(posts[2].key).not.toBe(posts[1].key);
  expect(posts[2].body).toEqual({ slug: "colegio-tres", name: "Colegio Tres B", timezone: "America/Tijuana", administratorEmail: "admin@example.test" });
});

test("plan publication validates limits locally and sends null for rights without a cap", async ({ page }) => {
  const calls = await mockApi(page, (request, route) => {
    if (request.method === "GET") return json(route, 200, { items: [{ id: ids.plan, key: "piloto", name: "Piloto", version: 1, entitlements: [{ key: "campuses", limit: 2 }, { key: "courses", limit: null }] }], nextCursor: null });
    return json(route, 201, { id: ids.b, key: "piloto", name: "Piloto", version: 2, entitlements: [] });
  });
  await page.goto("/plataforma/planes");
  await expect(page.getByRole("cell", { name: "campuses: 2, courses: sin tope" })).toBeVisible();
  await page.getByLabel("Clave del plan").fill("piloto");
  await page.getByLabel("Nombre", { exact: true }).fill("Piloto");
  await page.getByLabel("Derecho 1").fill("campuses");
  await page.getByLabel("Límite (vacío = sin tope)").fill("-3");
  await page.getByRole("button", { name: "Publicar versión" }).click();
  await expect(page.getByText("entero mayor o igual a 0")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(0);
  await page.getByLabel("Límite (vacío = sin tope)").fill("");
  await page.getByRole("button", { name: "Publicar versión" }).click();
  await expect(successBox(page)).toContainText("piloto v2");
  expect(calls.find((call) => call.method === "POST")!.body).toEqual({ key: "piloto", name: "Piloto", entitlements: [{ key: "campuses", limit: null }] });
});

test("assigning a plan shows the one-current-subscription conflict", async ({ page }) => {
  const calls = await mockApi(page, (request, route) => {
    if (request.method === "POST") return json(route, 409, {});
    if (request.path.startsWith("tenants")) return json(route, 200, { items: [institution(ids.a, "Colegio Uno", "ACTIVE")], nextCursor: null });
    if (request.path.startsWith("plans")) return json(route, 200, { items: [{ id: ids.plan, key: "piloto", name: "Piloto", version: 1, entitlements: [] }], nextCursor: null });
    return json(route, 200, { items: [{ id: ids.b, institutionId: ids.a, planVersionId: ids.plan, status: "pending_activation", periodStart: "2027-01-01", periodEnd: "2027-02-01" }], nextCursor: null });
  });
  await page.goto("/plataforma/suscripciones");
  await expect(page.getByRole("cell", { name: "Pendiente de activación" })).toBeVisible();
  await expect(page.getByRole("cell", { name: "Colegio Uno", exact: true })).toBeVisible();
  await page.getByLabel("Institución").selectOption(ids.a);
  await page.getByLabel("Versión de plan").selectOption(ids.plan);
  await page.getByLabel("Inicio del periodo").fill("2027-03-01");
  await page.getByLabel("Fin del periodo").fill("2027-04-01");
  await page.getByRole("button", { name: "Asignar plan" }).click();
  await expect(failureBox(page)).toContainText("ya tiene una suscripción vigente");
  expect(calls.find((call) => call.method === "POST")!.body).toEqual({ institutionId: ids.a, planVersionId: ids.plan, periodStart: "2027-03-01", periodEnd: "2027-04-01" });
});

test("audit events page through the opaque cursor", async ({ page }) => {
  const event = (n: number, outcome: string) => ({ id: `plan.publish:${n}`, occurredAt: `2026-12-08T10:0${n}:00.000Z`, actorUserId: ids.a, operation: "plan.publish", outcome, targetId: null });
  const calls = await mockApi(page, (request, route) => request.path.includes("cursor=")
    ? json(route, 200, { items: [event(1, "denied:permission")], nextCursor: null })
    : json(route, 200, { items: [event(2, "applied")], nextCursor: "2026-12-08T10:02:00.000Z|plan.publish:2" }));
  await page.goto("/plataforma/auditoria");
  await expect(page.getByText("Aplicada", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Cargar más" }).click();
  await expect(page.getByText("Denegada: sin permiso")).toBeVisible();
  await expect(page.getByRole("button", { name: "Cargar más" })).toHaveCount(0);
  expect(calls[1].path).toContain("cursor=" + encodeURIComponent("2026-12-08T10:02:00.000Z|plan.publish:2"));
});

test("the panel fits a mobile viewport", async ({ page }) => {
  await mockApi(page, (_, route) => json(route, 200, { items: [institution(ids.a, "Colegio con un nombre bastante largo", "ACTIVE")], nextCursor: null }));
  await page.setViewportSize({ width: 360, height: 800 });
  await page.goto("/plataforma/instituciones");
  await expect(page.getByRole("heading", { name: "Administración de plataforma" })).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});
