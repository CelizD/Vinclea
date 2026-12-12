import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page, type Route } from "@playwright/test";

type Recorded = { method: string; path: string; key: string | undefined; body: unknown };
const failureBox = (page: Page) => page.locator('[data-slot="alert"][role="alert"]');
const successBox = (page: Page) => page.locator('[data-slot="alert"][role="status"]');
const json = (route: Route, status: number, body: unknown) => route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const scope = {
  institutions: [{ id: id(1), name: "Colegio Uno", timezone: "America/Tijuana", canManageCatalog: true, canCreateCampus: true, canAudit: true, canPlan: true, canSpaces: true, canSchedule: true, canPublish: true, canViewSchedule: true, canPortal: true, canSubscription: true, canExport: true, campuses: [{ id: id(2), code: "MAIN", name: "Campus Principal" }] }],
};
const emptyStructure = { campus: { id: id(2), code: "MAIN", name: "Campus Principal" }, buildings: [], units: [], shifts: [], exceptions: [] };

/** Replaces the API with a scripted one and records every request. */
async function mockApi(page: Page, handler: (request: Recorded, route: Route) => Promise<void> | void) {
  const calls: Recorded[] = [];
  await page.route("**/api/v1/**", async (route) => {
    const request = route.request();
    const recorded = {
      method: request.method(), path: (({ pathname, search }) => pathname.replace("/api/v1/", "") + search)(new URL(request.url())),
      key: request.headers()["idempotency-key"], body: request.method() === "POST" || request.method() === "PATCH" || request.method() === "PUT" ? (request.postDataJSON() as unknown) : undefined,
    };
    calls.push(recorded);
    await handler(recorded, route);
  });
  return calls;
}

test("a signed-out visitor is sent to sign in", async ({ page }) => {
  await mockApi(page, (_, route) => json(route, 401, {}));
  await page.goto("/configuracion/campus");
  await expect(failureBox(page)).toContainText("Tu sesión no está activa");
  await expect(page.getByRole("link", { name: "Ir a iniciar sesión" })).toHaveAttribute("href", "/login");
});

test("a member without structure permission sees no forms", async ({ page }) => {
  await mockApi(page, (_, route) => json(route, 200, { institutions: [] }));
  await page.goto("/configuracion/campus");
  await expect(page.getByText("No tienes campus configurables")).toBeVisible();
  await expect(page.getByRole("button", { name: "Crear" })).toHaveCount(0);
  await page.goto("/configuracion/catalogo");
  await expect(page.getByText("No tienes permiso para administrar el catálogo académico")).toBeVisible();
});

test("the server's denial of a campus is announced and no form is offered", async ({ page }) => {
  await mockApi(page, (request, route) => (request.path === "me/structure-scope" ? json(route, 200, scope) : json(route, 403, {})));
  await page.goto("/configuracion/campus");
  await expect(failureBox(page)).toContainText("Acceso denegado");
  // Campus data forms are withheld; only the institution-level campus form (granted by scope) remains.
  for (const name of ["Crear edificio", "Crear piso", "Crear turno", "Crear unidad académica"]) {
    await expect(page.getByRole("form", { name })).toHaveCount(0);
  }
});

test("creating a building and a floor sends idempotent requests scoped by path", async ({ page }) => {
  let buildings: unknown[] = [];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { structure: { ...emptyStructure, buildings } });
    if (request.path.endsWith("/buildings")) { buildings = [{ id: id(3), code: "A", name: "Edificio A", active: true, floors: [] }]; return json(route, 201, { id: id(3) }); }
    return json(route, 201, { id: id(4) });
  });
  await page.goto("/configuracion/campus");
  await expect(page.getByText("Zona horaria de la institución: America/Tijuana")).toBeVisible();
  const form = page.getByRole("form", { name: "Crear edificio" });
  await form.getByLabel("Código").fill("A");
  await form.getByLabel("Nombre").fill("Edificio A");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(successBox(page)).toContainText("Guardado");
  await expect(page.getByRole("listitem").filter({ hasText: "Edificio A" })).toBeVisible();
  const created = calls.find((call) => call.method === "POST");
  expect(created).toMatchObject({ path: `institutions/${id(1)}/campuses/${id(2)}/buildings`, body: { code: "A", name: "Edificio A" } });
  expect(created?.key).toBeTruthy();
  const floor = page.getByRole("form", { name: "Crear piso" });
  await floor.getByLabel("Edificio").selectOption(id(3));
  await floor.getByLabel("Nivel (−10 a 200)").fill("0");
  await floor.getByLabel("Etiqueta").fill("Planta baja");
  await floor.getByLabel("Accesible").check();
  await floor.getByRole("button", { name: "Crear" }).click();
  await expect(successBox(page).last()).toContainText("Guardado");
  const posts = calls.filter((call) => call.method === "POST");
  expect(posts[1]).toMatchObject({ path: `institutions/${id(1)}/campuses/${id(2)}/buildings/${id(3)}/floors`, body: { level: 0, label: "Planta baja", accessible: true } });
  expect(posts[1].key).not.toBe(posts[0].key);
});

test("a retry after a conflict-free failure reuses the key; a duplicate is explained", async ({ page }) => {
  let attempts = 0;
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { structure: emptyStructure });
    attempts += 1;
    return attempts === 1 ? json(route, 503, {}) : json(route, 409, {});
  });
  await page.goto("/configuracion/campus");
  const form = page.getByRole("form", { name: "Crear turno" });
  await form.getByLabel("Código").fill("AM");
  await form.getByLabel("Nombre").fill("Matutino");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(failureBox(page)).toContainText("El servicio no está disponible");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(failureBox(page)).toContainText("código o fecha repetidos");
  const posts = calls.filter((call) => call.method === "POST");
  expect(posts).toHaveLength(2);
  expect(posts[1].key).toBe(posts[0].key);
});

test("invalid local values are not sent; exception blocks are parsed and sent", async ({ page }) => {
  const shifts = [{ id: id(5), code: "AM", name: "Matutino", active: true, blocks: [] }];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { structure: { ...emptyStructure, shifts } });
    return json(route, 201, {});
  });
  await page.goto("/configuracion/campus");
  const block = page.getByRole("form", { name: "Crear bloque semanal" });
  await block.getByLabel("Turno").selectOption(id(5));
  await block.getByLabel("Día").selectOption("1");
  await block.getByLabel("Inicio").fill("07:00");
  await block.getByLabel("Fin").fill("07:50");
  await block.getByRole("button", { name: "Crear" }).click();
  await expect(successBox(page)).toContainText("Guardado");
  expect(calls.find((call) => call.method === "POST")).toMatchObject({ path: `institutions/${id(1)}/campuses/${id(2)}/shifts/${id(5)}/blocks`, body: { weekday: 1, start: "07:00", end: "07:50" } });
  const exception = page.getByRole("form", { name: "Crear excepción fechada" });
  await exception.getByLabel("Fecha").fill("2027-01-11");
  await exception.getByLabel("Tipo").selectOption("REPLACE");
  await exception.getByLabel("Turno").selectOption(id(5));
  await exception.getByLabel("Motivo").fill("Junta");
  await exception.getByLabel("Bloques (solo horario sustituto)").fill("9am-10am");
  await exception.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("note")).toContainText("no es válido");
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(1);
  await exception.getByLabel("Bloques (solo horario sustituto)").fill("09:00-09:50, 10:00-10:50");
  await exception.getByRole("button", { name: "Crear" }).click();
  const posts = calls.filter((call) => call.method === "POST");
  expect(posts).toHaveLength(2);
  expect(posts[1].body).toEqual({ date: "2027-01-11", kind: "REPLACE", reason: "Junta", shiftId: id(5), blocks: [{ start: "09:00", end: "09:50" }, { start: "10:00", end: "10:50" }] });
});

test("the academic catalog lists levels and creates a grade without a program", async ({ page }) => {
  const levels = [{ id: id(6), code: "PRIM", name: "Primaria", position: 1, active: true, programs: [], grades: [] }];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { levels });
    return json(route, 201, {});
  });
  await page.goto("/configuracion/catalogo");
  await expect(page.getByText("PRIM", { exact: true })).toBeVisible();
  const grade = page.getByRole("form", { name: "Crear grado o semestre" });
  await grade.getByLabel("Nivel").selectOption(id(6));
  await grade.getByLabel("Código").fill("1");
  await grade.getByLabel("Nombre").fill("Primero");
  await grade.getByLabel("Posición (0 a 1000)").fill("1");
  await grade.getByRole("button", { name: "Crear" }).click();
  await expect(successBox(page)).toContainText("Guardado");
  expect(calls.find((call) => call.method === "POST")).toMatchObject({
    path: `institutions/${id(1)}/academic/levels/${id(6)}/grades`, body: { code: "1", name: "Primero", position: 1, programId: null },
  });
});

test("an administrator without campuses can create the first one and sees plan refusals", async ({ page }) => {
  let created = false;
  const empty = { institutions: [{ id: id(1), name: "Colegio Uno", timezone: "UTC", canManageCatalog: true, canCreateCampus: true, campuses: [] }] };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, created ? scope : empty);
    if (request.method === "GET") return json(route, 200, { structure: emptyStructure });
    if (request.body && (request.body as { code: string }).code === "SIN-PLAN") return json(route, 402, {});
    created = true;
    return json(route, 201, { id: id(2), code: "MAIN", name: "Campus Principal" });
  });
  await page.goto("/configuracion/campus");
  await expect(page.getByLabel("Campus", { exact: true })).toHaveCount(0);
  await expect(page.getByRole("form", { name: "Crear edificio" })).toHaveCount(0);
  const form = page.getByRole("form", { name: "Crear campus" });
  await form.getByLabel("Código").fill("SIN-PLAN");
  await form.getByLabel("Nombre").fill("Sin plan");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(failureBox(page)).toContainText("El plan de la institución no incluye más campus");
  await form.getByLabel("Código").fill("MAIN");
  await form.getByLabel("Nombre").fill("Campus Principal");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("form", { name: "Crear edificio" })).toBeVisible();
  const posts = calls.filter((call) => call.method === "POST");
  expect(posts[1]).toMatchObject({ path: `institutions/${id(1)}/campuses`, body: { code: "MAIN", name: "Campus Principal" } });
});

test("deactivating and reactivating a building sends scoped idempotent requests and explains a conflict", async ({ page }) => {
  let active = true;
  let refuse = true;
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") {
      return json(route, 200, { structure: { ...emptyStructure, buildings: [{ id: id(3), code: "A", name: "Edificio A", active, floors: [{ id: id(4), level: 0, label: "Planta baja", accessible: true, active: true }] }] } });
    }
    if (refuse) { refuse = false; return json(route, 409, {}); }
    active = (request.body as { active: boolean }).active;
    return json(route, 201, { kind: "building", id: id(3), active });
  });
  await page.goto("/configuracion/campus");
  await page.getByRole("button", { name: "Desactivar edificio A" }).click();
  await expect(page.getByRole("alert").filter({ hasText: "elementos activos debajo" })).toBeVisible();
  // The retry reuses the key; the server accepts it this time.
  await page.getByRole("button", { name: "Desactivar edificio A" }).click();
  await expect(page.getByRole("button", { name: "Reactivar edificio A" })).toBeVisible();
  await expect(page.getByText("(inactivo)")).toBeVisible();
  // An inactive building is no longer offered when creating a floor.
  await expect(page.getByRole("form", { name: "Crear piso" }).getByLabel("Edificio").locator("option")).toHaveCount(1);
  await page.getByRole("button", { name: "Reactivar edificio A" }).click();
  await expect(page.getByRole("button", { name: "Desactivar edificio A" })).toBeVisible();
  const posts = calls.filter((call) => call.method === "POST");
  expect(posts).toHaveLength(3);
  expect(posts[0]).toMatchObject({ path: `institutions/${id(1)}/campuses/${id(2)}/buildings/${id(3)}/activation`, body: { active: false } });
  expect(posts[1].key).toBe(posts[0].key);
  expect(posts[2].body).toEqual({ active: true });
  expect(posts[2].key).not.toBe(posts[0].key);
});

test("catalog elements use the tenant-wide activation route", async ({ page }) => {
  const levels = [{ id: id(6), code: "PRIM", name: "Primaria", position: 1, active: true, programs: [], grades: [{ id: id(7), code: "1", name: "Primero", position: 1, programId: null, active: true }] }];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { levels });
    return json(route, 201, { kind: "grade", id: id(7), active: false });
  });
  await page.goto("/configuracion/catalogo");
  await page.getByRole("button", { name: "Desactivar grado 1" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(1);
  expect(calls.find((call) => call.method === "POST")).toMatchObject({ path: `institutions/${id(1)}/academic/grades/${id(7)}/activation`, body: { active: false } });
});

test("editing a building and a floor sends scoped PATCH requests; a duplicate is explained and the retry reuses the key", async ({ page }) => {
  let building = { id: id(3), code: "A", name: "Edificio A", active: true, floors: [{ id: id(4), level: 0, label: "Planta baja", accessible: false, active: true }] };
  let attempts = 0;
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { structure: { ...emptyStructure, buildings: [building] } });
    attempts += 1;
    if (attempts === 1) return json(route, 409, {});
    const body = request.body as { code?: string; name?: string; label?: string; accessible?: boolean };
    if (request.path.includes("/floors/")) building = { ...building, floors: [{ ...building.floors[0], label: body.label ?? "", accessible: Boolean(body.accessible) }] };
    else building = { ...building, code: body.code ?? "", name: body.name ?? "" };
    return json(route, 200, {});
  });
  await page.goto("/configuracion/campus");
  await page.getByRole("button", { name: "Editar edificio A", exact: true }).click();
  const form = page.getByRole("form", { name: "Editar edificio A" });
  await form.getByLabel("Código").fill("A2");
  await form.getByLabel("Nombre").fill("Edificio renombrado");
  await form.getByRole("button", { name: "Guardar cambios" }).click();
  await expect(form.getByRole("alert")).toContainText("choca con lo existente");
  await form.getByRole("button", { name: "Guardar cambios" }).click();
  await expect(page.getByText("A2", { exact: false }).first()).toBeVisible();
  await page.getByRole("button", { name: "Editar piso Planta baja de A2" }).click();
  const floor = page.getByRole("form", { name: "Editar piso Planta baja de A2" });
  await floor.getByLabel("Etiqueta").fill("Planta uno");
  await floor.getByLabel("Accesible").check();
  await floor.getByRole("button", { name: "Guardar cambios" }).click();
  await expect(page.getByText("Planta uno")).toBeVisible();
  const patches = calls.filter((call) => call.method === "PATCH");
  expect(patches).toHaveLength(3);
  expect(patches[0]).toMatchObject({ path: `institutions/${id(1)}/campuses/${id(2)}/buildings/${id(3)}`, body: { code: "A2", name: "Edificio renombrado" } });
  expect(patches[1].key).toBe(patches[0].key);
  expect(patches[2]).toMatchObject({ path: `institutions/${id(1)}/campuses/${id(2)}/floors/${id(4)}`, body: { label: "Planta uno", accessible: true } });
  expect(patches[2].key).not.toBe(patches[0].key);
});

test("invalid edits are not sent", async ({ page }) => {
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    return json(route, 200, { structure: { ...emptyStructure, buildings: [{ id: id(3), code: "A", name: "Edificio A", active: true, floors: [] }] } });
  });
  await page.goto("/configuracion/campus");
  await page.getByRole("button", { name: "Editar edificio A", exact: true }).click();
  const form = page.getByRole("form", { name: "Editar edificio A" });
  await form.getByLabel("Código").fill("  ");
  await form.getByRole("button", { name: "Guardar cambios" }).click();
  await expect(form.getByRole("alert")).toContainText("no son válidos");
  expect(calls.filter((call) => call.method !== "GET")).toHaveLength(0);
});

test("the structure audit lists operations and denials and loads more with the server's cursor", async ({ page }) => {
  const event = (n: number, kind: "operation" | "denial", operation: string) => ({ id: `${kind === "denial" ? "den" : "op"}:${n}`, at: `2026-12-09T04:0${n}:00.000Z`, kind, operation, actorUserId: id(50 + n), campusId: id(2), elementId: kind === "operation" ? id(60 + n) : null });
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.includes("cursor=")) return json(route, 200, { events: [event(1, "operation", "building.create")], nextCursor: null });
    return json(route, 200, { events: [event(3, "denial", "structure.update"), event(2, "operation", "structure.set_active")], nextCursor: "2026-12-09T04:02:00.000Z|op:2" });
  });
  await page.goto("/configuracion/auditoria");
  await expect(page.getByText("Denegado")).toBeVisible();
  await expect(page.getByText("Realizado")).toHaveCount(1);
  await expect(page.getByText("Activar o desactivar")).toBeVisible();
  await page.getByRole("button", { name: "Cargar más" }).click();
  await expect(page.getByText("Crear edificio")).toBeVisible();
  await expect(page.getByRole("button", { name: "Cargar más" })).toHaveCount(0);
  const requested = calls.filter((call) => call.path.startsWith("institutions/")).map((call) => call.path);
  expect(requested[0]).toBe(`institutions/${id(1)}/structure-audit?limit=25`);
  expect(requested[1]).toContain(`cursor=${encodeURIComponent("2026-12-09T04:02:00.000Z|op:2")}`);
});

test("a member without audit permission sees no audit and a server denial is announced", async ({ page }) => {
  await mockApi(page, (request, route) => (request.path === "me/structure-scope"
    ? json(route, 200, { institutions: [{ ...scope.institutions[0], canAudit: false }] }) : json(route, 403, {})));
  await page.goto("/configuracion/auditoria");
  await expect(page.getByText("No tienes permiso para consultar la auditoría")).toBeVisible();
  await page.unroute("**/api/v1/**");
  await mockApi(page, (request, route) => (request.path === "me/structure-scope" ? json(route, 200, scope) : json(route, 403, {})));
  await page.goto("/configuracion/auditoria");
  await expect(failureBox(page)).toContainText("Acceso denegado");
});


test("academic planning: periods advance only forward, subjects and teachers are deactivated, never deleted", async ({ page }) => {
  let planning = {
    periods: [{ id: id(70), code: "2027-A", name: "Semestre A", startDate: "2027-02-01", endDate: "2027-06-30", status: "DRAFT" }],
    subjects: [{ id: id(71), code: "MAT", name: "Matemática", active: true }],
    teachers: [{ id: id(72), code: "D1", name: "Docente Uno", active: true }],
  };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { planning });
    if (request.path.endsWith("/status")) { planning = { ...planning, periods: [{ ...planning.periods[0], status: (request.body as { status: string }).status }] }; return json(route, 201, {}); }
    if (request.path.endsWith("/activation")) { planning = { ...planning, subjects: [{ ...planning.subjects[0], active: false }] }; return json(route, 201, {}); }
    return json(route, 201, { id: id(73) });
  });
  await page.goto("/configuracion/planificacion");
  const periodItem = page.getByRole("listitem").filter({ hasText: "2027-A — Semestre A" });
  await expect(periodItem).toContainText("Borrador");
  await expect(page.getByRole("button", { name: "Archivar periodo 2027-A" })).toBeVisible();
  await page.getByRole("button", { name: "Activar periodo 2027-A" }).click();
  await expect(periodItem).toContainText("Activo");
  await expect(page.getByRole("button", { name: "Activar periodo 2027-A" })).toHaveCount(0);
  const status = calls.filter((call) => call.path.endsWith("/status"));
  expect(status).toHaveLength(1);
  expect(status[0].path).toBe(`institutions/${id(1)}/academic/planning/periods/${id(70)}/status`);
  expect(status[0].body).toEqual({ status: "ACTIVE" });
  expect(status[0].key).toBeTruthy();
  await page.getByRole("button", { name: "Archivar periodo 2027-A" }).click();
  await expect(periodItem).toContainText("Archivado");
  await expect(page.getByRole("button", { name: "Editar periodo 2027-A" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: /Archivar periodo|Activar periodo/ })).toHaveCount(0);
  await page.getByRole("button", { name: "Desactivar materia MAT" }).click();
  await expect(page.getByText("Matemática").first()).toBeVisible();
  await expect(page.getByRole("button", { name: "Reactivar materia MAT" })).toBeVisible();
  // Creating a period sends dates, a subject only code and name.
  await page.getByRole("form", { name: "Crear periodo" }).getByLabel("Código").fill("2027-B");
  await page.getByRole("form", { name: "Crear periodo" }).getByLabel("Nombre").fill("Semestre B");
  await page.getByRole("form", { name: "Crear periodo" }).getByLabel("Inicio").fill("2027-08-01");
  await page.getByRole("form", { name: "Crear periodo" }).getByLabel("Fin").fill("2027-01-01");
  await page.getByRole("form", { name: "Crear periodo" }).getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Revisa los valores")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST" && call.path.endsWith("/periods"))).toHaveLength(0);
  await page.getByRole("form", { name: "Crear periodo" }).getByLabel("Fin").fill("2027-12-15");
  await page.getByRole("form", { name: "Crear periodo" }).getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/periods")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/periods"))?.body).toEqual({ code: "2027-B", name: "Semestre B", startDate: "2027-08-01", endDate: "2027-12-15" });
  await page.getByRole("form", { name: "Crear docente" }).getByLabel("Código").fill("D2");
  await page.getByRole("form", { name: "Crear docente" }).getByLabel("Nombre").fill("Docente Dos");
  await page.getByRole("form", { name: "Crear docente" }).getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/teachers")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/teachers"))?.body).toEqual({ code: "D2", name: "Docente Dos" });
});

test("academic planning is hidden without the permission and a conflict is explained", async ({ page }) => {
  await mockApi(page, (request, route) => (request.path === "me/structure-scope"
    ? json(route, 200, { institutions: [{ ...scope.institutions[0], canPlan: false }] }) : json(route, 403, {})));
  await page.goto("/configuracion/planificacion");
  await expect(page.getByText("No tienes permiso para administrar la planificación académica")).toBeVisible();
  await page.unroute("**/api/v1/**");
  await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.method === "GET") return json(route, 200, { planning: { periods: [{ id: id(70), code: "P", name: "P", startDate: "2027-02-01", endDate: "2027-06-30", status: "ACTIVE" }], subjects: [], teachers: [] } });
    return json(route, 409, {});
  });
  await page.goto("/configuracion/planificacion");
  await page.getByRole("button", { name: "Archivar periodo P" }).click();
  await expect(page.getByRole("alert").filter({ hasText: "choca con lo existente" })).toBeVisible();
});

test("groups belong to a campus and an open period; archived periods freeze them", async ({ page }) => {
  const planning = {
    periods: [{ id: id(80), code: "2027-A", name: "Semestre A", status: "ACTIVE" }, { id: id(81), code: "2026-A", name: "Viejo", status: "ARCHIVED" }],
    grades: [{ id: id(82), code: "G1", name: "Grado 1", active: true }, { id: id(83), code: "G2", name: "Grado 2", active: false }],
    subjects: [], teachers: [],
  };
  const groups = [
    { id: id(84), periodId: id(80), gradeId: id(82), code: "1A", size: 30, active: true },
    { id: id(85), periodId: id(81), gradeId: id(82), code: "OLD", size: 20, active: true },
  ];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning });
    if (request.method === "GET") return json(route, 200, { groups });
    return json(route, 201, { id: id(86) });
  });
  await page.goto("/configuracion/grupos");
  const base = `institutions/${id(1)}/academic/planning/campuses/${id(2)}/groups`;
  await expect(page.getByRole("listitem").filter({ hasText: "1A" })).toContainText("30 alumnos");
  await expect(page.getByRole("listitem").filter({ hasText: "OLD" })).toContainText("Periodo archivado: no se edita.");
  await expect(page.getByRole("button", { name: "Editar grupo OLD" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Editar grupo 1A" })).toBeVisible();
  const form = page.getByRole("form", { name: "Crear grupo" });
  // Archived periods and inactive grades are not offered.
  await expect(form.getByLabel("Periodo").locator("option")).toHaveText(["Selecciona…", "2027-A — Semestre A"]);
  await expect(form.getByLabel("Grado").locator("option")).toHaveText(["Selecciona…", "G1 — Grado 1"]);
  await form.getByLabel("Periodo").selectOption(id(80));
  await form.getByLabel("Grado").selectOption(id(82));
  await form.getByLabel("Código").fill("1B");
  await form.getByLabel("Tamaño (1 a 1000)").fill("0");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Revisa los valores")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(0);
  await form.getByLabel("Tamaño (1 a 1000)").fill("25");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(1);
  const created = calls.find((call) => call.method === "POST");
  expect(created?.path).toBe(base);
  expect(created?.body).toEqual({ periodId: id(80), gradeId: id(82), code: "1B", size: 25 });
  expect(created?.key).toBeTruthy();
  await page.getByRole("button", { name: "Editar grupo 1A" }).click();
  await page.getByRole("form", { name: "Editar grupo 1A" }).getByLabel("Tamaño").fill("28");
  await page.getByRole("button", { name: "Guardar cambios" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "PATCH").length).toBe(1);
  expect(calls.find((call) => call.method === "PATCH")?.path).toBe(`${base}/${id(84)}`);
  expect(calls.find((call) => call.method === "PATCH")?.body).toEqual({ code: "1A", size: 28 });
});

test("curriculum sets sessions per week and minutes per grade and subject", async ({ page }) => {
  const planning = { periods: [], grades: [{ id: id(82), code: "G1", name: "Grado 1", active: true }], subjects: [{ id: id(90), code: "MAT", name: "Mate", active: true }, { id: id(91), code: "OLD", name: "Vieja", active: false }], teachers: [] };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning });
    if (request.method === "GET") return json(route, 200, { curriculum: [{ id: id(92), gradeId: id(82), subjectId: id(90), sessionsPerWeek: 4, sessionMinutes: 50, consecutiveBlocks: 1, active: true }] });
    return json(route, 201, {});
  });
  await page.goto("/configuracion/curriculo");
  await expect(page.getByRole("listitem")).toContainText("4 sesiones por semana de 50 min");
  const form = page.getByRole("form", { name: "Definir materia de un grado" });
  await expect(form.getByLabel("Materia").locator("option")).toHaveText(["Selecciona…", "MAT — Mate"]);
  await form.getByLabel("Grado").selectOption(id(82));
  await form.getByLabel("Materia").selectOption(id(90));
  await form.getByLabel("Sesiones por semana (1 a 20)").fill("21");
  await form.getByLabel("Minutos por sesión (15 a 240)").fill("45");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Revisa los valores")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(0);
  await form.getByLabel("Sesiones por semana (1 a 20)").fill("5");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(1);
  expect(calls.find((call) => call.method === "POST")?.body).toEqual({ gradeId: id(82), subjectId: id(90), sessionsPerWeek: 5, sessionMinutes: 45 });
  await page.getByLabel("Bloques consecutivos de G1 MAT").selectOption("3");
  await page.getByRole("button", { name: "Guardar bloques de G1 MAT" }).click();
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/blocks")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/blocks"))?.path).toBe(`institutions/${id(1)}/academic/planning/curriculum/${id(92)}/blocks`);
  expect(calls.find((call) => call.path.endsWith("/blocks"))?.body).toEqual({ blocks: 3 });
  await page.getByRole("button", { name: /Desactivar currículo/ }).click();
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/activation")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/activation"))?.path).toBe(`institutions/${id(1)}/academic/planning/curriculum/${id(92)}/activation`);
});

test("assignments tie a teacher to a group; a joint session needs explicit groups with the same subject and teacher", async ({ page }) => {
  const planning = {
    periods: [{ id: id(100), code: "2027-A", name: "A", status: "ACTIVE" }],
    subjects: [{ id: id(101), code: "MAT", name: "Mate", active: true }],
    teachers: [{ id: id(102), code: "D1", name: "Docente 1", active: true }, { id: id(103), code: "D2", name: "Docente 2", active: true }],
    grades: [],
  };
  const groups = [1, 2, 3].map((n) => ({ id: id(110 + n), periodId: id(100), code: `1${"ABC"[n - 1]}`, size: 10 * n, active: true }));
  const assignment = (n: number, teacher: number) => ({ id: id(120 + n), periodId: id(100), groupId: id(110 + n), subjectId: id(101), teacherId: id(teacher), active: true });
  const plan = { assignments: [assignment(1, 102), assignment(2, 102), assignment(3, 103)], jointSessions: [] as unknown[] };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning });
    if (request.path.endsWith("/groups")) return json(route, 200, { groups });
    if (request.path.endsWith("/teaching-plan")) return json(route, 200, { plan });
    return json(route, 201, {});
  });
  await page.goto("/configuracion/asignaciones");
  const base = `institutions/${id(1)}/academic/planning/campuses/${id(2)}`;
  await expect(page.getByRole("listitem").filter({ hasText: "Grupo 1C" })).toContainText("docente D2");
  const joint = page.getByRole("form", { name: "Crear sesión conjunta" });
  await joint.getByLabel("Periodo").selectOption(id(100));
  await joint.getByLabel("Materia").selectOption(id(101));
  await joint.getByLabel("Docente").selectOption(id(102));
  // Only the groups assigned to that teacher are offered; group 1C (other teacher) is not.
  await expect(joint.getByRole("checkbox")).toHaveCount(2);
  await expect(joint.getByText("1C")).toHaveCount(0);
  await joint.getByLabel("Código").fill("TC");
  await joint.getByRole("checkbox").first().check();
  await joint.getByRole("button", { name: "Crear sesión conjunta" }).click();
  await expect(page.getByText("al menos dos grupos")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(0);
  await joint.getByRole("checkbox").nth(1).check();
  await joint.getByRole("button", { name: "Crear sesión conjunta" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(1);
  const posted = calls.find((call) => call.method === "POST");
  expect(posted?.path).toBe(`${base}/joint-sessions`);
  expect(posted?.body).toEqual({ periodId: id(100), subjectId: id(101), teacherId: id(102), code: "TC", groupIds: [id(111), id(112)] });
  expect(posted?.key).toBeTruthy();
  // Assigning posts group, subject and teacher; deactivating an assignment uses its own route.
  const form = page.getByRole("form", { name: "Asignar docente a un grupo" });
  await form.getByLabel("Grupo").selectOption(id(113));
  await form.getByLabel("Materia").selectOption(id(101));
  await form.getByLabel("Docente").selectOption(id(102));
  await form.getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(2);
  expect(calls.filter((call) => call.method === "POST")[1].body).toEqual({ groupId: id(113), subjectId: id(101), teacherId: id(102) });
  await page.getByRole("button", { name: "Desactivar asignación 1A MAT" }).click();
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/activation")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/activation"))?.path).toBe(`${base}/assignments/${id(121)}/activation`);
});

test("planning screens offer nothing without the planning permission", async ({ page }) => {
  await mockApi(page, (request, route) => (request.path === "me/structure-scope"
    ? json(route, 200, { institutions: [{ ...scope.institutions[0], canPlan: false }] }) : json(route, 403, {})));
  await page.goto("/configuracion/asignaciones");
  await expect(page.getByText("No tienes permiso para administrar asignaciones")).toBeVisible();
  await page.goto("/configuracion/grupos");
  await expect(page.getByText("No tienes permiso para administrar grupos")).toBeVisible();
  await page.goto("/configuracion/curriculo");
  await expect(page.getByText("No tienes permiso para administrar el currículo")).toBeVisible();
});

test("teacher availability: weekly windows, a day off and replacement hours; missing data is not availability", async ({ page }) => {
  const planning = {
    periods: [{ id: id(130), code: "2027-A", name: "A", status: "ACTIVE" }, { id: id(131), code: "2026-A", name: "Viejo", status: "ARCHIVED" }],
    teachers: [{ id: id(132), code: "D1", name: "Docente 1", active: true }], subjects: [], grades: [],
  };
  let availability = { windows: [] as unknown[], exceptions: [] as unknown[] };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning });
    if (request.method === "GET") return json(route, 200, { availability });
    return json(route, 201, {});
  });
  await page.goto("/configuracion/disponibilidad");
  await expect(page.getByText("el docente no se considera disponible en ningún horario")).toBeVisible();
  const base = `institutions/${id(1)}/academic/planning/teachers/${id(132)}/availability/${id(130)}`;
  const weekly = page.getByRole("form", { name: "Agregar horario semanal" });
  await weekly.getByLabel("Día").selectOption("3");
  await weekly.getByLabel("Inicio").fill("10:00");
  await weekly.getByLabel("Fin").fill("09:00");
  await weekly.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Revisa los valores")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(0);
  await weekly.getByLabel("Fin").fill("12:00");
  await weekly.getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(1);
  expect(calls.find((call) => call.method === "POST")?.path).toBe(`${base}/windows`);
  expect(calls.find((call) => call.method === "POST")?.body).toEqual({ weekday: 3, start: "10:00", end: "12:00" });
  const exception = page.getByRole("form", { name: "Agregar excepción por fecha" });
  await exception.getByLabel("Fecha").fill("2027-03-01");
  await exception.getByLabel("Motivo").fill("Congreso");
  await exception.getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(2);
  expect(calls.filter((call) => call.method === "POST")[1].body).toEqual({ date: "2027-03-01", kind: "UNAVAILABLE", reason: "Congreso", windows: [] });
  await expect(exception.getByLabel("Motivo")).toHaveValue("");
  await exception.getByLabel("Fecha").fill("2027-03-08");
  await exception.getByLabel("Motivo").fill("Medio día");
  await exception.getByLabel("Horarios disponibles (opcional)").fill("08:00-10:00, 11:00-12:00");
  await exception.getByRole("button", { name: "Crear" }).click();
  await expect.poll(() => calls.filter((call) => call.method === "POST").length).toBe(3);
  expect(calls.filter((call) => call.method === "POST")[2].body).toEqual({ date: "2027-03-08", kind: "REPLACE", reason: "Medio día", windows: [{ start: "08:00", end: "10:00" }, { start: "11:00", end: "12:00" }] });
  await expect(exception.getByLabel("Motivo")).toHaveValue("");
  await exception.getByLabel("Motivo").fill("Prueba");
  await exception.getByLabel("Fecha").fill("2027-03-09");
  await exception.getByLabel("Horarios disponibles (opcional)").fill("10:00-09:00");
  await exception.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Revisa los valores")).toBeVisible();
  expect(calls.filter((call) => call.method === "POST")).toHaveLength(3);
  // Listing and deactivation use the availability routes; an archived period offers no edits.
  availability = { windows: [{ id: id(140), weekday: 3, start: "10:00:00", end: "12:00:00", active: true }], exceptions: [{ id: id(141), date: "2027-03-01", kind: "UNAVAILABLE", reason: "Congreso", active: true, windows: [] }] };
  await page.reload();
  await expect(page.getByText("Miércoles 10:00–12:00")).toBeVisible();
  await expect(page.getByText("No disponible todo el día")).toBeVisible();
  await page.getByRole("button", { name: "Desactivar disponibilidad Miércoles 10:00" }).click();
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/activation")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/activation"))?.path).toBe(`institutions/${id(1)}/academic/planning/availability/windows/${id(140)}/activation`);
  await page.getByLabel("Periodo", { exact: true }).selectOption(id(131));
  await expect(page.getByText("Periodo archivado: la disponibilidad no se edita.")).toBeVisible();
  await expect(page.getByRole("form", { name: "Agregar horario semanal" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: /Desactivar/ })).toHaveCount(0);
});

test("the readiness report lists what is missing instead of hiding it", async ({ page }) => {
  const planning = {
    periods: [{ id: id(150), code: "2027-A", name: "A", status: "ACTIVE" }],
    subjects: [{ id: id(151), code: "MAT", name: "Mate", active: true }],
    teachers: [{ id: id(152), code: "D1", name: "Docente 1", active: true }], grades: [],
  };
  const groups = [{ id: id(153), periodId: id(150), code: "1A", size: 20, active: true }, { id: id(154), periodId: id(150), code: "1B", size: 25, active: true }];
  let ready = false;
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning });
    if (request.path.endsWith("/groups")) return json(route, 200, { groups });
    if (request.path.endsWith("/suggestions")) {
      return json(route, 200, { suggestions: { proposals: [{ groupId: id(154), subjectId: id(151), teacherId: id(152), requiredMinutes: 180, remainingMinutesAfter: 60 }], unmatched: [] } });
    }
    if (request.path.includes("/requirements/")) {
      const requirement = { kind: "joint", subjectId: id(151), teacherId: id(152), groupIds: [id(153), id(154)], occupants: 45, sessionsPerWeek: 2, minutesPerBlock: 45, consecutiveBlocks: 2, minutesPerSession: 90, weeklyMinutes: 180 };
      const issues = ready ? [] : [{ type: "unassigned", groupId: id(154), subjectId: id(151) }, { type: "teacher_without_availability", teacherId: id(152) }, { type: "insufficient_availability", teacherId: id(152), requiredMinutes: 460, availableMinutes: 240 }];
      return json(route, 200, { readiness: { ready, requirements: [requirement], issues } });
    }
    return json(route, 404, {});
  });
  await page.goto("/configuracion/preparacion");
  await expect(page.getByText("No está lista: hay pendientes.")).toBeVisible();
  const issues = page.getByRole("list", { name: "Pendientes" });
  await expect(issues).toContainText("El grupo 1B no tiene docente asignado para MAT.");
  await expect(issues).toContainText("El docente D1 no tiene disponibilidad declarada en este periodo.");
  await expect(issues).toContainText("tiene 240 min semanales disponibles y necesita 460");
  await expect(page.getByRole("list", { name: "Sesiones requeridas" })).toContainText("Conjunta · MAT · docente D1 · grupos 1A, 1B · 45 ocupantes · 2 sesiones de 90 min (2 bloques seguidos de 45) = 180 min por semana");
  await expect(page.getByRole("list", { name: "Sugerencias" })).toContainText("Grupo 1B · MAT: sugerido D1 (180 min por semana; le quedarían 60).");
  expect(calls.find((call) => call.path.includes("/requirements/"))?.path).toBe(`institutions/${id(1)}/academic/planning/campuses/${id(2)}/requirements/${id(150)}`);
  ready = true;
  await page.reload();
  await expect(page.getByText("Lista para generar horarios: no hay pendientes.")).toBeVisible();
  await expect(page.getByRole("list", { name: "Pendientes" })).toHaveCount(0);
});

test("spaces are created and equipped with idempotent requests and the server decides", async ({ page }) => {
  const space = { id: id(160), floorId: id(161), code: "LAB1", name: "Laboratorio 1", kind: "LABORATORY", capacity: 30, accessible: true, active: true, equipment: [], windows: [] };
  const equipment = [{ id: id(162), code: "PC", name: "Computadores", active: true }];
  let spaces = [space];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/structure")) return json(route, 200, { structure: { ...emptyStructure, buildings: [{ id: id(163), code: "B1", name: "Edificio", active: true, floors: [{ id: id(161), level: 1, label: "Piso 1", accessible: true, active: true }] }] } });
    if (request.method === "POST" && request.path.endsWith("/spaces")) { spaces = [...spaces, { ...space, id: id(164), code: "A1", name: "Aula 1", kind: "CLASSROOM" }]; return json(route, 201, spaces[1]); }
    if (request.method === "PUT") return json(route, 200, { spaceId: id(160), equipmentId: id(162), quantity: 20 });
    if (request.path.endsWith("/activation")) return json(route, 409, {});
    if (request.path.includes("/spaces/campuses/")) return json(route, 200, { spaces: { equipment, spaces, reservations: [] } });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/espacios");
  const list = page.getByRole("list", { name: "Espacios" });
  await expect(list).toContainText("LAB1 · Laboratorio 1 · Laboratorio · capacidad 30 · accesible");
  await expect(list).toContainText("Disponibilidad semanal: sin declarar (el espacio no se considera disponible)");
  const form = page.getByRole("form", { name: "Crear espacio" });
  await form.getByLabel("Piso").selectOption(id(161));
  await form.getByLabel("Código").fill("A1");
  await form.getByLabel("Nombre").fill("Aula 1");
  await form.getByLabel("Tipo").selectOption("CLASSROOM");
  await form.getByLabel("Capacidad").fill("0");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("note")).toContainText("Revisa los valores");
  await form.getByLabel("Capacidad").fill("25");
  await form.getByRole("button", { name: "Crear" }).click();
  await expect(list).toContainText("A1 · Aula 1 · Salón · capacidad 30");
  const created = calls.find((call) => call.method === "POST" && call.path.endsWith("/spaces"));
  expect(created?.path).toBe(`institutions/${id(1)}/spaces/campuses/${id(2)}/spaces`);
  expect(created?.body).toEqual({ floorId: id(161), code: "A1", name: "Aula 1", kind: "CLASSROOM", capacity: 25, accessible: false });
  expect(created?.key).toMatch(/^[0-9a-f-]{36}$/);
  const equip = page.getByRole("form", { name: "Equipar espacio" });
  await equip.getByLabel("Espacio").selectOption(id(160));
  await equip.getByLabel("Equipamiento").selectOption(id(162));
  await equip.getByLabel("Cantidad").fill("20");
  await equip.getByRole("button", { name: "Guardar" }).click();
  await expect.poll(() => calls.some((call) => call.method === "PUT")).toBe(true);
  const put = calls.find((call) => call.method === "PUT");
  expect(put?.path).toBe(`institutions/${id(1)}/spaces/campuses/${id(2)}/spaces/${id(160)}/equipment/${id(162)}`);
  expect(put?.body).toEqual({ quantity: 20 });
  await page.getByRole("button", { name: "Desactivar espacio LAB1" }).click();
  await expect(page.getByRole("alert").first()).toContainText("No se puede");
});

test("the space usage report keeps an invalid locked assignment visible and lists what is missing", async ({ page }) => {
  const planning = {
    periods: [{ id: id(170), code: "2027-A", name: "A", status: "ACTIVE" }], subjects: [{ id: id(171), code: "INF", name: "Informática", active: true }],
    teachers: [], grades: [{ id: id(172), code: "G1", name: "Grado 1", active: true }],
  };
  const groups = [{ id: id(173), periodId: id(170), code: "1A", size: 25, active: true }, { id: id(174), periodId: id(170), code: "1B", size: 20, active: true }];
  const plan = {
    assignments: [{ id: id(175), groupId: id(173), subjectId: id(171), spaceId: id(176), locked: true, active: true, valid: false, issues: ["capacity", "equipment"] }],
    needs: [{ groupId: id(173), requiresAccessible: true }], missing: [{ groupId: id(174), subjectId: id(171), requiredKind: "LABORATORY" }],
  };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning });
    if (request.path.endsWith("/groups")) return json(route, 200, { groups });
    if (request.path.endsWith("/curriculum")) return json(route, 200, { curriculum: [{ id: id(177), gradeId: id(172), subjectId: id(171), active: true }] });
    if (request.path.endsWith("/spaces/rules")) return json(route, 200, { rules: [{ id: id(178), entryId: id(177), kind: "LABORATORY", preferredFloor: 1, equipment: [{ equipmentId: id(179), quantity: 25 }] }] });
    if (request.path.endsWith("/lock")) return json(route, 201, { id: id(175), locked: false });
    if (request.path.includes("/plan/")) return json(route, 200, { plan });
    if (request.path.includes("/spaces/campuses/")) return json(route, 200, { spaces: { equipment: [{ id: id(179), code: "PC", name: "PC", active: true }], spaces: [{ id: id(176), code: "LAB1", name: "Lab", kind: "LABORATORY", active: true }] } });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/uso-espacios");
  const assignments = page.getByRole("list", { name: "Asignaciones de espacio" });
  await expect(assignments).toContainText("Grupo 1A · INF → LAB1 · bloqueada · inválida: el espacio es más pequeño que el grupo; falta equipamiento exigido");
  await expect(page.getByRole("list", { name: "Sin espacio asignado" })).toContainText("El grupo 1B necesita un espacio de tipo laboratorio para INF.");
  await expect(page.getByRole("list", { name: "Reglas de uso" })).toContainText("G1 · INF · Laboratorio · piso preferido 1 · requiere PC × 25");
  await expect(page.getByRole("list", { name: "Grupos con necesidad de accesibilidad" })).toContainText("El grupo 1A requiere un espacio accesible.");
  await page.getByRole("button", { name: "Desbloquear asignación de 1A" }).click();
  await expect.poll(() => calls.some((call) => call.path.endsWith("/lock"))).toBe(true);
  expect(calls.find((call) => call.path.endsWith("/lock"))?.body).toEqual({ locked: false });
  expect(calls.find((call) => call.path.includes("/plan/"))?.path).toBe(`institutions/${id(1)}/spaces/campuses/${id(2)}/plan/${id(170)}`);
});

test("the schedule generation screen separates job, solver and completeness states and never claims publication", async ({ page }) => {
  const periodId = id(180), snapshotId = id(181), failedId = id(182), doneId = id(183), runningId = id(184);
  const params = { timeLimitSeconds: 30, seed: 0, requireComplete: false };
  let jobs: unknown[] = [
    { id: doneId, snapshotId, jobStatus: "completed", solverStatus: "feasible", completeness: "partial", params, failure: null, stale: true, createdAt: "2027-01-02T10:00:00Z" },
    { id: failedId, snapshotId, jobStatus: "failed", solverStatus: null, completeness: null, params, failure: "validator_rejected_solution", stale: false, createdAt: "2027-01-02T09:00:00Z" },
    { id: runningId, snapshotId, jobStatus: "running", solverStatus: null, completeness: null, params, failure: null, stale: false, createdAt: "2027-01-02T11:00:00Z" },
  ];
  const detail = { ...(jobs[0] as object), result: { placements: [], unplaced: [{ requirementId: "g1:s1", occurrence: 1, reason: "no_candidates" }], score: 0 }, validation: { valid: true, placed: 7, expected: 8, violations: [], warnings: [{ code: "unsupported_exceptions" }] } };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: periodId, code: "2027-A", name: "A", status: "ACTIVE" }], subjects: [], teachers: [], grades: [] } });
    if (request.path.endsWith("/snapshots") && request.method === "GET") return json(route, 200, { snapshots: [{ id: snapshotId, contentHash: "abcdef0123456789", schemaVersion: 1, createdAt: "2027-01-02T08:00:00Z" }] });
    if (request.path.endsWith("/snapshots/" + snapshotId + "/jobs")) return json(route, 201, { id: id(185) });
    if (request.path.endsWith("/cancellation")) { jobs = jobs.filter((job) => (job as { id: string }).id !== runningId); return json(route, 201, { id: runningId }); }
    if (request.path.endsWith("/jobs/" + doneId)) return json(route, 200, { job: detail });
    if (request.path.endsWith("/jobs")) return json(route, 200, { jobs });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/horarios");
  const list = page.getByRole("list", { name: "Trabajos" });
  await expect(list).toContainText("terminado");
  await expect(list).toContainText("Solver: factible (no se demostró que sea el mejor) · Completitud: parcial");
  await expect(list).toContainText("obsoleto: hay una instantánea más nueva");
  await expect(list).toContainText("El validador independiente rechazó la propuesta; se descartó.");
  await expect(list).toContainText("en ejecución");
  await page.getByRole("button", { name: `Ver resultado ${doneId}` }).click();
  const result = page.getByLabel(`Resultado del trabajo ${doneId}`);
  await expect(result).toContainText("Sesiones colocadas: 7 de 8");
  await expect(result).toContainText("g1:s1 · sesión 2: ninguna opción cumple las reglas duras");
  await expect(result).toContainText("no se publica ni se aplica");
  await page.getByLabel("Tiempo máximo (segundos, 1–300)").fill("0");
  await expect(page.getByRole("button", { name: /Generar horario con la instantánea/ })).toBeDisabled();
  await page.getByLabel("Tiempo máximo (segundos, 1–300)").fill("45");
  await page.getByLabel("Exigir horario completo").check();
  await page.getByRole("button", { name: /Generar horario con la instantánea abcdef01/ }).click();
  await expect.poll(() => calls.some((call) => call.method === "POST" && call.path.endsWith("/jobs"))).toBe(true);
  const created = calls.find((call) => call.method === "POST" && call.path.endsWith("/jobs"));
  expect(created?.path).toBe(`institutions/${id(1)}/scheduling/campuses/${id(2)}/snapshots/${snapshotId}/jobs`);
  expect(created?.body).toEqual({ timeLimitSeconds: 45, seed: 0, requireComplete: true });
  expect(created?.key).toMatch(/^[0-9a-f-]{36}$/);
  await page.getByRole("button", { name: `Cancelar trabajo ${runningId}` }).click();
  await expect.poll(() => calls.some((call) => call.path.endsWith("/cancellation"))).toBe(true);
  await expect(list).not.toContainText("en ejecución");
});

test("schedule versions: drafts come from a valid job, edits are validated, publication is never partial and viewers only see the published one", async ({ page }) => {
  const periodId = id(190), jobId = id(191), draftId = id(192), pubId = id(193), b1 = "b1", b2 = "b2";
  const row = { requirementId: "g1:s1", occurrence: 0, blockIds: [b1], spaceId: id(194), locked: false, weekday: 1, start: 420, end: 470, subject: "Matemáticas", teacher: "Ana", space: "A-101", groups: ["1A"], teacherId: id(195), groupIds: [id(196)] };
  const detail = { id: draftId, name: "Borrador 1", status: "draft", revision: 3, parentId: null, assignments: 1, stale: false, validation: null, createdAt: "2027-01-02T10:00:00Z", publishedAt: null, assignmentList: [row],
    blocks: [{ id: b1, shiftId: id(197), weekday: 1, start: 420, end: 470 }, { id: b2, shiftId: id(197), weekday: 1, start: 470, end: 520 }], spaces: [{ id: id(194), code: "A-101", kind: "classroom" }], changes: [] };
  const list = [{ ...detail, assignmentList: undefined }, { id: pubId, name: "Oficial", status: "published", revision: 1, parentId: null, assignments: 1, stale: false, validation: null, createdAt: "2027-01-01T10:00:00Z", publishedAt: "2027-01-01T11:00:00Z" }];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: periodId, code: "2027-A", name: "A" }] } });
    if (request.path.endsWith("/versions") && request.method === "GET") return json(route, 200, { versions: list });
    if (request.path.endsWith("/jobs") && request.method === "GET") return json(route, 200, { jobs: [{ id: jobId, jobStatus: "completed", stale: false, createdAt: "2027-01-02T09:00:00Z", completeness: "complete" }] });
    if (request.path.endsWith(`/jobs/${jobId}/versions`)) return json(route, 201, { id: draftId });
    if (request.path.endsWith(`/versions/${draftId}`)) return json(route, 200, { version: detail });
    if (request.path.endsWith(`/versions/${draftId}/edits`)) {
      const edit = (request.body as { edits: Array<{ op: string }> }).edits[0];
      return edit.op === "move" ? json(route, 422, { valid: false, violations: [{ code: "teacher_unavailable" }] }) : json(route, 201, { id: draftId });
    }
    if (request.path.endsWith(`/versions/${draftId}/publication`)) return json(route, 422, { valid: true, complete: false, placed: 1, expected: 2, violations: [] });
    if (request.path.includes("/published")) return json(route, 200, { published: { id: pubId, name: "Oficial", publishedAt: "2027-01-01T11:00:00Z", assignments: [row] } });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/versiones");
  await expect(page.getByRole("list", { name: "Versiones" })).toContainText("Borrador 1 · borrador · revisión 3");
  await page.getByRole("combobox", { name: "Trabajo" }).selectOption(jobId);
  await page.getByRole("textbox", { name: "Nombre" }).fill("Borrador 1");
  await page.getByRole("button", { name: "Crear borrador" }).click();
  await expect.poll(() => calls.some((call) => call.method === "POST" && call.path.endsWith(`/jobs/${jobId}/versions`))).toBe(true);
  expect(calls.find((call) => call.path.endsWith(`/jobs/${jobId}/versions`))?.body).toEqual({ name: "Borrador 1" });
  await page.getByRole("button", { name: "Abrir Borrador 1" }).click();
  await expect(page.getByRole("list", { name: "Sesiones colocadas" })).toContainText("Lun 07:00–07:50 · Matemáticas");
  await page.getByRole("button", { name: /^Mover Matemáticas/ }).click();
  await page.getByRole("button", { name: "Aplicar movimiento" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("el docente no está disponible");
  await page.getByRole("button", { name: "Publicar" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("incompleto");
  await page.getByRole("button", { name: /^Bloquear Matemáticas/ }).click();
  await expect.poll(() => calls.some((call) => (call.body as { edits?: Array<{ op: string }> } | undefined)?.edits?.[0]?.op === "lock")).toBe(true);
  const lock = calls.find((call) => (call.body as { edits?: Array<{ op: string }> } | undefined)?.edits?.[0]?.op === "lock");
  expect(lock?.body).toMatchObject({ expectedRevision: 3 });
  expect(lock?.key).toMatch(/^[0-9a-f-]{36}$/);
  await expect(page.getByRole("list", { name: "Horario publicado" })).toContainText("Matemáticas");
});

test("weekly calendar: a session can be moved with the keyboard alone or by dragging, Escape cancels, locked sessions stay put and the validator's refusal keeps the context", async ({ page }) => {
  const periodId = id(220), draftId = id(221), shift = id(222);
  const row = { requirementId: "g1:s1", occurrence: 0, blockIds: ["b1"], spaceId: id(223), locked: false, weekday: 1, start: 420, end: 470, subject: "Matemáticas", teacher: "Ana", space: "A-101", groups: ["1A"], teacherId: id(224), groupIds: [id(225)] };
  const locked = { ...row, requirementId: "g1:s2", blockIds: ["b2"], locked: true, start: 470, end: 520, subject: "Historia" };
  const detail = { id: draftId, name: "Borrador K", status: "draft", revision: 5, parentId: null, assignments: 2, stale: false, validation: null, createdAt: "2027-01-02T10:00:00Z", publishedAt: null, assignmentList: [row, locked],
    pending: { total: 1, items: [{ requirementId: "g1:s3", occurrence: 1, blocksPerSession: 2, subject: "Física", teacher: "Marta", groups: ["1A"] }], unassigned: [{ group: "1B", subject: "Química", reason: "unassigned" }] },
    blocks: [{ id: "b1", shiftId: shift, weekday: 1, start: 420, end: 470 }, { id: "b2", shiftId: shift, weekday: 1, start: 470, end: 520 }, { id: "b3", shiftId: shift, weekday: 2, start: 420, end: 470 }, { id: "b4", shiftId: shift, weekday: 2, start: 470, end: 520 }], spaces: [{ id: id(223), code: "A-101", kind: "classroom" }], changes: [] };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: periodId, code: "2027-A", name: "A" }] } });
    if (request.path.endsWith("/versions") && request.method === "GET") return json(route, 200, { versions: [{ ...detail, assignmentList: undefined }] });
    if (request.path.endsWith("/jobs") && request.method === "GET") return json(route, 200, { jobs: [] });
    if (request.path.endsWith(`/versions/${draftId}/validation`)) return json(route, 200, { validation: { valid: false, complete: false, placed: 2, expected: 3, warnings: [], violations: [{ code: "teacher_overlap", entity: id(224), first: "g1:s1#0", second: "g1:s2#0" }, { code: "space_capacity", entity: "g1:s1#0" }, { code: "incomplete", placed: 2, expected: 3 }] } });
    if (request.path.endsWith(`/versions/${draftId}`)) return json(route, 200, { version: detail });
    if (request.path.endsWith(`/versions/${draftId}/edits`)) {
      const edit = (request.body as { edits: Array<{ blockIds: string[] }> }).edits[0];
      return edit.blockIds[0] === "b4" ? json(route, 422, { valid: false, violations: [{ code: "teacher_unavailable" }] }) : json(route, 201, { id: draftId });
    }
    if (request.path.includes("/published")) return json(route, 200, { published: null });
    return json(route, 404, {});
  });
  await page.addInitScript(() => {
    (window as unknown as { __csp: string[] }).__csp = [];
    document.addEventListener("securitypolicyviolation", (event) => (window as unknown as { __csp: string[] }).__csp.push(`${event.violatedDirective} ${event.blockedURI}`));
  });
  await page.goto("/configuracion/versiones");
  await page.getByRole("button", { name: "Abrir Borrador K" }).click();
  const grid = page.getByRole("grid", { name: "Calendario semanal de sesiones" });
  await expect(grid).toBeVisible();
  // The validator's verdict is drawn on the grid: both overlapping sessions are marked with the reason, and pending sessions are counted.
  await expect(page.getByTestId("calendar-summary")).toContainText("2 sesión(es) con conflicto");
  await expect(page.getByTestId("calendar-summary")).toContainText("Faltan 1 sesión(es) por colocar");
  // The pending sessions are named (subject, group, teacher, number and length) and so are the subjects that have no teacher.
  await expect(page.getByRole("list", { name: "Sesiones por colocar" })).toContainText("Física · 1A · Marta · sesión 2 · 2 bloque(s)");
  await expect(page.getByRole("list", { name: "Sin asignación" })).toContainText("Química · 1B · sin docente asignado");
  await expect(page.getByTestId("calendar-summary")).toContainText("1 materia(s) de grupos no tienen docente asignado");
  await expect(grid.getByRole("gridcell", { name: /Lunes 07:00: .*conflicto: el docente ya tiene otra sesión a esa hora; el espacio es más pequeño que el grupo/ })).toBeVisible();
  await expect(grid.getByRole("gridcell", { name: /Lunes 07:50: .*bloqueada, conflicto: el docente ya tiene otra sesión a esa hora/ })).toBeVisible();
  await expect(grid.getByRole("gridcell", { name: /Martes 07:00: libre/ })).toBeVisible();
  // Only one cell is in the tab order (roving tabindex).
  await expect(grid.locator("[tabindex='0']")).toHaveCount(1);
  const axe = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa", "wcag22aa"]).analyze();
  expect(axe.violations.map((item) => `${item.id}: ${item.nodes.map((node) => node.target.join(" ")).join(", ")}`)).toEqual([]);
  const first = grid.getByRole("gridcell", { name: /Lunes 07:00: Matemáticas/ });
  await first.focus();
  await page.keyboard.press("Enter");
  await expect(page.getByRole("status").filter({ hasText: "Tomaste Matemáticas 1A sesión 1" })).toBeVisible();
  // Escape cancels without sending anything.
  await page.keyboard.press("Escape");
  await expect(page.getByText("Cancelaste el movimiento; nada cambió.")).toBeVisible();
  expect(calls.some((call) => call.path.endsWith("/edits"))).toBe(false);
  // A locked session cannot be picked up.
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("Enter");
  await expect(page.getByText("Historia 1A sesión 1 está bloqueada: desbloquéala para moverla.")).toBeVisible();
  // Pick up, go to Tuesday 07:00 (arrows) and drop: one move edit with the optimistic revision.
  await page.keyboard.press("ArrowUp");
  await page.keyboard.press("Enter");
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("Enter");
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/edits")).length).toBe(1);
  expect(calls.find((call) => call.path.endsWith("/edits"))?.body).toMatchObject({ expectedRevision: 5, edits: [{ op: "move", requirementId: "g1:s1", occurrence: 0, blockIds: ["b3"], spaceId: id(223) }] });
  // Pointer: a free session is draggable, a locked one is not; dropping on another cell sends one move.
  await expect(grid.locator('[data-session="g1:s2#0"]')).toHaveAttribute("draggable", "false");
  const source = grid.locator('[data-session="g1:s1#0"]');
  await expect(source).toHaveAttribute("draggable", "true");
  expect(calls.filter((call) => call.path.endsWith("/edits")).length).toBe(1);
  await source.dragTo(grid.getByRole("gridcell", { name: /Martes 07:00: libre/ }));
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/edits")).length).toBe(2);
  expect(calls.filter((call) => call.path.endsWith("/edits"))[1].body).toMatchObject({ expectedRevision: 5, edits: [{ op: "move", requirementId: "g1:s1", blockIds: ["b3"], spaceId: id(223) }] });
  // Pending sessions: "Colocar" picks one up with the keyboard (focus returns to the grid), the destination is chosen with the arrows and one `place` edit is sent with the chosen space.
  await grid.getByRole("gridcell", { name: /Lunes 07:00: Matemáticas/ }).focus();
  await page.getByRole("button", { name: /^Colocar Física · 1A · Marta · sesión 2 · 2 bloque\(s\)/ }).click();
  await expect(page.getByText("Tomaste Física 1A sesión 2")).toBeVisible();
  await expect(grid.getByRole("gridcell", { name: /Lunes 07:00/ })).toBeFocused();
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("Enter");
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/edits")).length).toBe(3);
  expect(calls.filter((call) => call.path.endsWith("/edits"))[2].body).toMatchObject({ expectedRevision: 5, edits: [{ op: "place", requirementId: "g1:s3", occurrence: 1, blockIds: ["b3", "b4"], spaceId: id(223) }] });
  // Pointer: dragging the pending item onto a cell where its two blocks do not fit is not accepted (no drop, nothing sent); onto a cell where they fit it sends the place edit.
  const pendingItem = page.locator('[data-pending="pending:g1:s3#1"]');
  await pendingItem.dragTo(grid.getByRole("gridcell", { name: /Martes 07:50/ }), { sourcePosition: { x: 10, y: 8 } });
  await page.waitForTimeout(300);
  expect(calls.filter((call) => call.path.endsWith("/edits")).length).toBe(3);
  await pendingItem.dragTo(grid.getByRole("gridcell", { name: /Martes 07:00/ }), { sourcePosition: { x: 10, y: 8 } });
  await expect.poll(() => calls.filter((call) => call.path.endsWith("/edits")).length).toBe(4);
  expect(calls.filter((call) => call.path.endsWith("/edits"))[3].body).toMatchObject({ edits: [{ op: "place", requirementId: "g1:s3", occurrence: 1, blockIds: ["b3", "b4"] }] });
  // The validator's refusal is explained and the calendar stays on screen.
  await grid.getByRole("gridcell", { name: /Lunes 07:00: Matemáticas/ }).focus();
  await page.keyboard.press("Enter");
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("Enter");
  await expect(page.locator("p[role=alert]")).toContainText("el docente no está disponible");
  await expect(grid).toBeVisible();
  // The data-filled calendar (drag, pending list, conflicts) breaks no Content-Security-Policy directive.
  expect(await page.evaluate(() => (window as unknown as { __csp: string[] }).__csp)).toEqual([]);
});

test("weekly calendar: sessions that start in the same cell are all shown and each conflict is marked", async ({ page }) => {
  const periodId = id(230), draftId = id(231), shift = id(232);
  const one = { requirementId: "g1:s1", occurrence: 0, blockIds: ["b1"], spaceId: id(233), locked: false, weekday: 1, start: 420, end: 470, subject: "Matemáticas", teacher: "Ana", space: "A-101", groups: ["1A"], teacherId: id(234), groupIds: [id(235)] };
  const two = { ...one, requirementId: "g1:s2", subject: "Historia", space: "A-102" };
  const detail = { id: draftId, name: "Borrador S", status: "draft", revision: 1, parentId: null, assignments: 2, stale: false, validation: null, createdAt: "2027-01-02T10:00:00Z", publishedAt: null, assignmentList: [one, two], blocks: [{ id: "b1", shiftId: shift, weekday: 1, start: 420, end: 470 }, { id: "b2", shiftId: shift, weekday: 1, start: 470, end: 520 }], spaces: [{ id: id(233), code: "A-101", kind: "classroom" }], changes: [] };
  await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: periodId, code: "2027-A", name: "A" }] } });
    if (request.path.endsWith("/versions") && request.method === "GET") return json(route, 200, { versions: [{ ...detail, assignmentList: undefined }] });
    if (request.path.endsWith("/jobs") && request.method === "GET") return json(route, 200, { jobs: [] });
    if (request.path.endsWith("/validation")) return json(route, 200, { validation: { valid: false, complete: true, placed: 2, expected: 2, warnings: [], violations: [{ code: "group_overlap", entity: id(235), first: "g1:s1#0", second: "g1:s2#0" }] } });
    if (request.path.endsWith(`/versions/${draftId}`)) return json(route, 200, { version: detail });
    if (request.path.includes("/published")) return json(route, 200, { published: null });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/versiones");
  await page.getByRole("button", { name: "Abrir Borrador S" }).click();
  const cell = page.getByRole("grid").getByRole("gridcell", { name: /Lunes 07:00/ });
  await expect(cell).toContainText("Matemáticas");
  await expect(cell).toContainText("Historia");
  await expect(cell).toHaveAccessibleName(/Matemáticas 1A sesión 1.*conflicto: el grupo ya tiene otra sesión a esa hora \| Historia 1A sesión 1.*conflicto: el grupo ya tiene otra sesión a esa hora/);
  await expect(page.getByTestId("calendar-summary")).toContainText("2 sesión(es) con conflicto");
});

test("a viewer without edit permission is shown only the published schedule", async ({ page }) => {
  const viewer = { institutions: [{ ...scope.institutions[0], canSchedule: false, canPublish: false }] };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, viewer);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: id(200), code: "2027-A", name: "A" }] } });
    if (request.path.includes("/published")) return json(route, 200, { published: null });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/versiones");
  await expect(page.getByText("Este periodo aún no tiene un horario publicado")).toBeVisible();
  await expect(page.getByRole("button", { name: "Crear borrador" })).toHaveCount(0);
  expect(calls.some((call) => call.path.endsWith("/versions") || call.path.endsWith("/jobs"))).toBe(false);
});

test("catalog import: a preview applies nothing, errors name row and field, a retry reuses the key and a stale preview is explained", async ({ page }) => {
  const batchId = id(210), okId = id(211);
  const batch = (over: object) => ({ id: batchId, kind: "subject", status: "previewed", totalRows: 3, errorCount: 2, createdCount: 0, canConfirm: false, errors: [{ row: 3, field: "code", code: "required" }, { row: 4, field: "code", code: "already_exists" }], ...over });
  let previews = 0, confirmations = 0;
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/imports/batches") && request.method === "GET") return json(route, 200, { batches: [{ ...batch({ id: id(212), status: "applied", errorCount: 0, errors: [], createdCount: 3 }), createdAt: "2027-01-02T10:00:00Z" }] });
    if (request.path === "imports/templates/subjects") return json(route, 200, { template: { kind: "subject", filename: "plantilla-materias.csv", csv: "codigo,nombre\r\nMAT,Matemáticas\r\n" } });
    if (request.path.endsWith("/subjects/previews")) {
      previews++;
      const csv = (request.body as { csv: string }).csv;
      if (csv.startsWith("bad")) return json(route, 422, { error: "bad_header", row: 1 });
      if (previews === 3) return json(route, 503, {});
      return json(route, 201, csv.includes("OK-ONLY") ? batch({ id: okId, errorCount: 0, errors: [], canConfirm: true }) : batch({}));
    }
    if (request.path.endsWith(`/batches/${okId}/confirmation`)) { confirmations++; return confirmations === 1 ? json(route, 409, {}) : json(route, 201, { id: okId, kind: "subject", status: "applied", totalRows: 3, createdCount: 3 }); }
    return json(route, 404, {});
  });
  await page.goto("/configuracion/importacion");
  await expect(page.getByRole("list", { name: "Historial" })).toContainText("Materias · aplicado · 3 filas · 0 errores · 3 creados");
  await expect(page.getByRole("button", { name: "Previsualizar" })).toBeDisabled();
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Descargar plantilla" }).click();
  expect((await download).suggestedFilename()).toBe("plantilla-materias.csv");
  // A refused file is explained without exposing technical codes.
  await page.getByLabel("Archivo CSV").setInputFiles({ name: "malo.csv", mimeType: "text/csv", buffer: Buffer.from("bad,header\nA,B\n") });
  await page.getByRole("button", { name: "Previsualizar" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("El encabezado debe ser exactamente: codigo,nombre");
  // A file with errors lists them by row and field and cannot be confirmed.
  const text = "codigo,nombre\nMAT,Mate\n,Sin código\nHIS,Historia\n";
  await page.getByLabel("Archivo CSV").setInputFiles({ name: "materias.csv", mimeType: "text/csv", buffer: Buffer.from(text) });
  await page.getByRole("button", { name: "Previsualizar" }).click();
  const errors = page.getByRole("list", { name: "Errores del archivo" });
  await expect(errors).toContainText("Fila 3, campo código: es obligatorio.");
  await expect(errors).toContainText("Fila 4, campo código: ya existe en el catálogo.");
  await expect(page.getByRole("button", { name: "Confirmar importación" })).toBeDisabled();
  // A network failure followed by a retry of the same file reuses the idempotency key.
  await page.getByRole("button", { name: "Previsualizar" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("El servicio no está disponible");
  await page.getByRole("button", { name: "Previsualizar" }).click();
  await expect(errors).toBeVisible();
  const sent = calls.filter((call) => call.path.endsWith("/subjects/previews"));
  expect(sent[0].body).toEqual({ csv: "bad,header\nA,B\n" });
  expect(sent.slice(1, 4).map((call) => call.body)).toEqual([{ csv: text }, { csv: text }, { csv: text }]);
  expect(sent[1].key).toMatch(/^[0-9a-f-]{36}$/);
  expect(new Set(sent.slice(1, 4).map((call) => call.key)).size).toBe(1);
  expect(sent[0].key).not.toBe(sent[1].key);
  // A clean file confirms; a stale preview is explained and nothing is claimed as applied.
  await page.getByLabel("Archivo CSV").setInputFiles({ name: "ok.csv", mimeType: "text/csv", buffer: Buffer.from("codigo,nombre\nOK-ONLY,Uno\n") });
  await page.getByRole("button", { name: "Previsualizar" }).click();
  await expect(page.getByRole("button", { name: "Confirmar importación" })).toBeEnabled();
  await page.getByRole("button", { name: "Confirmar importación" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("La previsualización ya no es válida");
  await expect(page.getByText("Importación aplicada")).toHaveCount(0);
  await page.getByRole("button", { name: "Previsualizar" }).click();
  await page.getByRole("button", { name: "Confirmar importación" }).click();
  await expect(page.getByText("Importación aplicada: 3 materias creados.")).toBeVisible();
  const confirmed = calls.filter((call) => call.path.endsWith("/confirmation"));
  expect(confirmed).toHaveLength(2);
  expect(confirmed[0].key).not.toBe(confirmed[1].key);
  expect(confirmed[0].body).toEqual({});
});

test("a member without planning permission is offered no import", async ({ page }) => {
  await mockApi(page, (request, route) => request.path === "me/structure-scope" ? json(route, 200, { institutions: [{ ...scope.institutions[0], canPlan: false }] }) : json(route, 404, {}));
  await page.goto("/configuracion/importacion");
  await expect(page.getByText("No tienes permiso de planificación académica")).toBeVisible();
  await expect(page.getByRole("button", { name: "Previsualizar" })).toHaveCount(0);
});

test("published schedule and space occupancy offer exports of the same authorized query and printing", async ({ page }) => {
  const periodId = id(220), row = { requirementId: "g1:s1", occurrence: 0, blockIds: ["b1"], spaceId: id(221), locked: false, weekday: 1, start: 420, end: 470, subject: "Matemáticas", teacher: "Ana", space: "A-101", groups: ["1A"], teacherId: id(222), groupIds: [id(223)] };
  await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, { institutions: [{ ...scope.institutions[0], canSchedule: false, canPublish: false }] });
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: periodId, code: "2027-A", name: "A" }] } });
    if (request.path.includes("/space-occupancy")) return json(route, 200, { occupancy: { versionName: "Oficial", publishedAt: "2027-01-01T11:00:00Z", totalSessions: 1, assignmentsInVersion: 1, totalMinutes: 50, spacesWithoutUse: 1,
      spaces: [{ spaceId: id(221), code: "A-101", name: "Aula 1", kind: "CLASSROOM", capacity: 30, buildingCode: "B1", buildingName: "Uno", floorLevel: 1, sessions: 1, minutes: 50 }] } });
    if (request.path.includes("/published")) return json(route, 200, { published: { id: id(224), name: "Oficial", publishedAt: "2027-01-01T11:00:00Z", assignments: [row] } });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/versiones");
  const links = page.getByRole("group", { name: "Exportar horario" });
  const base = `/api/v1/institutions/${id(1)}/scheduling/campuses/${id(2)}/periods/${periodId}`;
  await expect(links.getByRole("link", { name: "CSV" })).toHaveAttribute("href", `${base}/published/export?format=csv`);
  await expect(links.getByRole("link", { name: "Excel" })).toHaveAttribute("href", `${base}/published/export?format=xlsx`);
  await expect(links.getByRole("link", { name: "PDF" })).toHaveAttribute("href", `${base}/published/export?format=pdf`);
  await page.getByLabel("Ver por").selectOption("teacherId");
  await page.getByLabel("Elemento").selectOption(id(222));
  await expect(links.getByRole("link", { name: "PDF" })).toHaveAttribute("href", `${base}/published/export?format=pdf&teacherId=${id(222)}`);
  await expect(page.getByRole("list", { name: "Ocupación por espacio" })).toContainText("B1 · piso 1 · A-101 (Aula 1) · 1 sesiones · 0.83 h");
  await expect(page.getByText("1 de 1 sesiones de la versión están en espacios")).toBeVisible();
  await expect(page.getByRole("group", { name: "Exportar ocupación" }).getByRole("link", { name: "Excel" })).toHaveAttribute("href", `${base}/space-occupancy/export?format=xlsx`);
  await page.emulateMedia({ media: "print" });
  await expect(page.getByRole("navigation", { name: "Secciones de configuración" })).toBeHidden();
  await expect(links).toBeHidden();
  await expect(page.getByRole("list", { name: "Horario publicado" })).toBeVisible();
});

test("portal links: created once with explicit options, listed without secrets and revoked", async ({ page }) => {
  const periodId = id(230), groupId = id(231), teacherId = id(232), shareId = id(233);
  let shares = [{ id: id(234), kind: "group", label: "1A", showTeacher: false, showSpace: true, createdAt: "2027-01-01T10:00:00Z", expiresAt: "2027-04-01T10:00:00Z", status: "active" }];
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path.endsWith("/academic/planning")) return json(route, 200, { planning: { periods: [{ id: periodId, code: "2027-A", name: "A" }], teachers: [{ id: teacherId, code: "D1", name: "Ana", active: true }] } });
    if (request.path.endsWith("/groups")) return json(route, 200, { groups: [{ id: groupId, periodId, code: "1A", active: true }, { id: id(235), periodId: id(999), code: "OTRO", active: true }] });
    if (request.path.endsWith("/shares") && request.method === "GET") return json(route, 200, { shares });
    if (request.path.endsWith("/shares") && request.method === "POST") {
      const body = request.body as { kind: string };
      if (body.kind === "teacher") return json(route, 409, {});
      shares = [{ id: shareId, kind: "group", label: "1A", showTeacher: true, showSpace: true, createdAt: "2027-01-02T10:00:00Z", expiresAt: "2027-02-01T10:00:00Z", status: "active" }, ...shares];
      return json(route, 201, { id: shareId, link: { token: "T".repeat(43), path: `/portal/${"T".repeat(43)}` } });
    }
    if (request.path.endsWith("/revocation")) { shares = shares.map((item) => ({ ...item, status: "revoked" })); return json(route, 201, { id: shareId, status: "revoked" }); }
    return json(route, 404, {});
  });
  await page.goto("/configuracion/portal");
  await expect(page.getByRole("list", { name: "Enlaces" })).toContainText("Grupo 1A · vigente");
  const target = page.getByRole("form", { name: "Crear enlace" }).locator("label").nth(1).locator("select");
  await expect(target).toContainText("1A");
  await expect(target).not.toContainText("OTRO");
  await expect(page.getByRole("button", { name: "Crear enlace" })).toBeEnabled();
  await page.getByLabel("Vigencia (días, 1–180)").fill("0");
  await expect(page.getByRole("button", { name: "Crear enlace" })).toBeDisabled();
  await page.getByLabel("Vigencia (días, 1–180)").fill("30");
  await page.getByLabel("Mostrar el nombre del docente").check();
  await page.getByRole("button", { name: "Crear enlace" }).click();
  await expect(page.getByLabel("Enlace del portal")).toContainText(`/portal/${"T".repeat(43)}`);
  await expect(page.getByText("no se volverá a mostrar")).toBeVisible();
  const create = calls.find((call) => call.method === "POST" && call.path.endsWith("/shares"));
  expect(create?.path).toBe(`institutions/${id(1)}/portal/campuses/${id(2)}/periods/${periodId}/shares`);
  expect(create?.body).toEqual({ kind: "group", targetId: groupId, showTeacher: true, showSpace: true, days: 30 });
  expect(create?.key).toMatch(/^[0-9a-f-]{36}$/);
  await expect(page.getByRole("list", { name: "Enlaces" })).toContainText("con docente");
  // The limit is explained; the list never shows a secret.
  await page.getByLabel("Tipo").selectOption("teacher");
  await page.getByRole("button", { name: "Crear enlace" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("Ya hay 10 enlaces vigentes");
  expect(await page.getByRole("list", { name: "Enlaces" }).innerText()).not.toMatch(/TTTT/);
  await page.getByRole("button", { name: "Revocar enlace de 1A" }).first().click();
  await expect.poll(() => calls.some((call) => call.path.endsWith(`/shares/${shareId}/revocation`))).toBe(true);
  await expect(page.getByRole("list", { name: "Enlaces" })).toContainText("revocado");
});

test("the public portal is read-only, minimized, readable on a phone and gives one answer for every bad link", async ({ page }) => {
  const token = "A".repeat(43);
  const schedule = { kind: "group", title: "1A", institution: "Colegio Uno", campus: "Campus Principal", period: "Semestre A", published: true, publishedAt: "2027-01-01T11:00:00Z", expiresAt: "2027-04-01T00:00:00Z",
    sessions: [{ weekday: 1, start: 420, end: 470, subject: "Matemáticas", space: "Aula 1" }, { weekday: 1, start: 470, end: 520, subject: "Español", space: "Aula 1", teacher: "Ana" }, { weekday: 3, start: 420, end: 470, subject: "Historia" }] };
  let answer = 200;
  const calls = await mockApi(page, (request, route) => {
    if (request.path === `public/schedules/${token}`) return answer === 200 ? json(route, 200, { schedule }) : json(route, answer, {});
    return json(route, 404, {});
  });
  await page.setViewportSize({ width: 375, height: 700 });
  await page.goto(`/portal/${token}`);
  await expect(page.getByRole("heading", { name: "Horario del grupo 1A" })).toBeVisible();
  await expect(page.getByText("Colegio Uno · Campus Principal · Semestre A")).toBeVisible();
  const monday = page.getByRole("region", { name: "Lunes" });
  await expect(monday).toContainText("07:00–07:50");
  await expect(monday).toContainText("Matemáticas");
  await expect(monday).toContainText("Espacio: Aula 1");
  await expect(monday).toContainText("Docente: Ana");
  await expect(page.getByRole("region", { name: "Miércoles" })).toContainText("Historia");
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
  expect(await page.locator('meta[name="robots"]').getAttribute("content")).toContain("noindex");
  await expect(page.getByRole("button")).toHaveCount(0);
  await expect(page.locator("form, input, textarea")).toHaveCount(0);
  expect(calls.every((call) => call.method === "GET")).toBe(true);
  expect(calls).toHaveLength(1);
  // Unknown, expired and revoked links look the same; a server failure is a different, retryable message.
  answer = 404;
  await page.reload();
  await expect(page.locator("p[role=alert]")).toContainText("Este enlace no es válido, ya venció o fue revocado");
  answer = 503;
  await page.reload();
  await expect(page.locator("p[role=alert]")).toContainText("no está disponible por ahora");
  await page.goto(`/portal/${"short"}`);
  await expect(page.locator("p[role=alert]")).toContainText("Este enlace no es válido");
});

test("the institution sees its own subscription and is told plainly when changes are blocked", async ({ page }) => {
  let view: unknown = { subscription: { status: "active", planKey: "piloto", planName: "Plan Piloto", planVersion: 2, periodStart: "2027-01-01", periodEnd: "2027-02-01", graceUntil: null, canChangeData: true, entitlements: [{ key: "campuses", limit: 3 }, { key: "spaces", limit: null }] } };
  await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path === `institutions/${id(1)}/subscription`) return json(route, 200, view);
    return json(route, 404, {});
  });
  await page.goto("/configuracion/suscripcion");
  await expect(page.getByText(/Plan Plan Piloto/)).toBeVisible();
  await expect(page.getByText("Activa", { exact: true })).toBeVisible();
  await expect(page.getByRole("list", { name: "Derechos del plan" })).toContainText("campuses: hasta 3");
  await expect(page.getByRole("list", { name: "Derechos del plan" })).toContainText("spaces: sin tope");
  await expect(page.locator("p[role=alert]")).toHaveCount(0);
  await expect(page.getByText(/provider|pago|importe/i)).toHaveCount(0);
  (view as { subscription: { status: string; canChangeData: boolean } }).subscription.status = "suspended";
  (view as { subscription: { canChangeData: boolean } }).subscription.canChangeData = false;
  await page.reload();
  await expect(page.locator("p[role=alert]")).toContainText("puedes consultar tus datos, pero no modificarlos");
  await expect(page.locator("p[role=alert]")).toContainText("no se han borrado");
  view = { subscription: null };
  await page.reload();
  await expect(page.getByText("aún no tiene una suscripción asignada")).toBeVisible();
});

test("a member without subscription permission is shown nothing about the plan", async ({ page }) => {
  await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, { institutions: [{ ...scope.institutions[0], canSubscription: false }] });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/suscripcion");
  await expect(page.getByText("no tiene permiso para ver la suscripción")).toBeVisible();
});

test("the administrator downloads the institution's data as one audited JSON file", async ({ page }) => {
  let failing = false;
  const document = { format: "vinclea.institution-export", version: 1, institution: { name: "Colegio Uno" }, structure: { campuses: [] }, academics: { subjects: [] }, schedules: { versions: [] } };
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, scope);
    if (request.path === `institutions/${id(1)}/export`) return failing ? json(route, 503, {}) : json(route, 201, document);
    return json(route, 404, {});
  });
  await page.goto("/configuracion/exportacion");
  await expect(page.getByText("No incluye cuentas ni correos de usuarios")).toBeVisible();
  const downloading = page.waitForEvent("download");
  await page.getByRole("button", { name: "Descargar exportación" }).click();
  const file = await downloading;
  expect(file.suggestedFilename()).toBe("vinclea-institution-export.json");
  expect(JSON.parse(await (await import("node:fs/promises")).readFile((await file.path()) as string, "utf8"))).toEqual(document);
  await expect(page.getByRole("status")).toContainText("Queda registrada en la auditoría");
  const exportCalls = calls.filter((call) => call.path.endsWith("/export"));
  expect(exportCalls).toHaveLength(1);
  expect(exportCalls[0].key).toMatch(/^[0-9a-f-]{36}$/);
  failing = true;
  await page.getByRole("button", { name: "Descargar exportación" }).click();
  await expect(page.locator("p[role=alert]")).toContainText("No se pudo generar la exportación");
});

test("a member without export permission is offered nothing to download", async ({ page }) => {
  const calls = await mockApi(page, (request, route) => {
    if (request.path === "me/structure-scope") return json(route, 200, { institutions: [{ ...scope.institutions[0], canExport: false }] });
    return json(route, 404, {});
  });
  await page.goto("/configuracion/exportacion");
  await expect(page.getByText("no tiene permiso para exportar los datos")).toBeVisible();
  await expect(page.getByRole("button", { name: "Descargar exportación" })).toHaveCount(0);
  expect(calls.some((call) => call.path.endsWith("/export"))).toBe(false);
});
