import { expect, test, type Page } from "@playwright/test";

// CI-only constant (43 characters); its SHA-256 digest is the only thing stored (see seed.sql).
const SECRET = "real-e2e-session-secret-0123456789abcdefABC";
const failureBox = (page: Page) => page.locator('[data-slot="alert"][role="alert"]');

async function signIn(page: Page) {
  await page.context().addCookies([{ name: "__Host-vinclea_session", value: SECRET, domain: "localhost", path: "/", secure: true, httpOnly: true, sameSite: "Lax" }]);
}

test("without a session the screens announce it", async ({ page }) => {
  await page.goto("/configuracion/campus");
  await expect(failureBox(page)).toContainText("Tu sesión no está activa");
});

test("an institution administrator builds and maintains the structure against the real API", async ({ page }) => {
  await signIn(page);

  // First campus: no subscription is needed (grace); the creator is granted it.
  await page.goto("/configuracion/campus");
  const createCampus = page.getByRole("form", { name: "Crear campus" });
  await createCampus.getByLabel("Código").fill("NORTE");
  await createCampus.getByLabel("Nombre").fill("Campus Norte");
  await createCampus.getByRole("button", { name: "Crear" }).click();
  await expect(page.locator("#campus")).toContainText("NORTE — Campus Norte");

  // Building, floor, unit, shift, weekly block and dated exception.
  const building = page.getByRole("form", { name: "Crear edificio" });
  await building.getByLabel("Código").fill("A");
  await building.getByLabel("Nombre").fill("Edificio A");
  await building.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar edificio A", exact: true })).toBeVisible();

  const floor = page.getByRole("form", { name: "Crear piso" });
  await floor.getByLabel("Edificio").selectOption({ label: "A — Edificio A" });
  await floor.getByLabel("Nivel (−10 a 200)").fill("0");
  await floor.getByLabel("Etiqueta").fill("Planta baja");
  await floor.getByLabel("Accesible").check();
  await floor.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Nivel 0: Planta baja (accesible)")).toBeVisible();

  const unit = page.getByRole("form", { name: "Crear unidad académica" });
  await unit.getByLabel("Código").fill("PRIM");
  await unit.getByLabel("Nombre").fill("Primaria");
  await unit.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar unidad PRIM" })).toBeVisible();

  const shift = page.getByRole("form", { name: "Crear turno" });
  await shift.getByLabel("Código").fill("AM");
  await shift.getByLabel("Nombre").fill("Matutino");
  await shift.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar turno AM" })).toBeVisible();

  const block = page.getByRole("form", { name: "Crear bloque semanal" });
  await block.getByLabel("Turno").selectOption({ label: "AM — Matutino" });
  await block.getByLabel("Día").selectOption("1");
  await block.getByLabel("Inicio").fill("07:00");
  await block.getByLabel("Fin").fill("07:50");
  await block.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("Lunes 07:00–07:50")).toBeVisible();
  // An overlapping block is refused by the database and explained.
  await block.getByLabel("Turno").selectOption({ label: "AM — Matutino" });
  await block.getByLabel("Día").selectOption("1");
  await block.getByLabel("Inicio").fill("07:30");
  await block.getByLabel("Fin").fill("08:00");
  await block.getByRole("button", { name: "Crear" }).click();
  await expect(failureBox(page)).toContainText("choca con lo existente");

  const exception = page.getByRole("form", { name: "Crear excepción fechada" });
  await exception.getByLabel("Fecha").fill("2027-01-12");
  await exception.getByLabel("Tipo").selectOption("NO_CLASSES");
  await exception.getByLabel("Motivo").fill("Festivo");
  await exception.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByText("2027-01-12: sin clases")).toBeVisible();

  // Deactivation honours dependencies; editing renames without losing relations.
  await page.getByRole("button", { name: "Desactivar edificio A", exact: true }).click();
  await expect(page.getByRole("alert").filter({ hasText: "elementos activos debajo" })).toBeVisible();
  await page.getByRole("button", { name: "Desactivar piso Planta baja de A" }).click();
  await expect(page.getByRole("button", { name: "Reactivar piso Planta baja de A" })).toBeVisible();
  await page.getByRole("button", { name: "Desactivar edificio A", exact: true }).click();
  await expect(page.getByRole("button", { name: "Reactivar edificio A" })).toBeVisible();
  await page.getByRole("button", { name: "Reactivar edificio A" }).click();
  await expect(page.getByRole("button", { name: "Desactivar edificio A", exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Editar edificio A", exact: true }).click();
  const edit = page.getByRole("form", { name: "Editar edificio A" });
  await edit.getByLabel("Código").fill("A2");
  await edit.getByLabel("Nombre").fill("Edificio renombrado");
  await edit.getByRole("button", { name: "Guardar cambios" }).click();
  await expect(page.getByRole("listitem").filter({ hasText: "A2 — Edificio renombrado" }).first()).toBeVisible();
  await page.reload();
  await expect(page.getByRole("listitem").filter({ hasText: "A2 — Edificio renombrado" }).first()).toBeVisible();
  await expect(page.getByText("Nivel 0: Planta baja")).toBeVisible();

  // Academic catalog.
  await page.goto("/configuracion/catalogo");
  const level = page.getByRole("form", { name: "Crear nivel" });
  await level.getByLabel("Código").fill("PRIM");
  await level.getByLabel("Nombre").fill("Primaria");
  await level.getByLabel("Posición (0 a 1000)").fill("1");
  await level.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar nivel PRIM" })).toBeVisible();
  const grade = page.getByRole("form", { name: "Crear grado o semestre" });
  await grade.getByLabel("Nivel").selectOption({ label: "PRIM — Primaria" });
  await grade.getByLabel("Código").fill("1");
  await grade.getByLabel("Nombre").fill("Primero");
  await grade.getByLabel("Posición (0 a 1000)").fill("1");
  await grade.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar grado 1" })).toBeVisible();
  await page.getByRole("button", { name: "Desactivar nivel PRIM" }).click();
  await expect(page.getByRole("alert").filter({ hasText: "elementos activos debajo" })).toBeVisible();
  await page.getByRole("button", { name: "Desactivar grado 1" }).click();
  await expect(page.getByRole("button", { name: "Reactivar grado 1" })).toBeVisible();

  // The audit shows what was done, newest first, without captured data.
  await page.goto("/configuracion/auditoria");
  const more = page.getByRole("button", { name: "Cargar más" });
  await expect(page.getByRole("listitem").first()).toBeVisible();
  // More than one page of events: keep loading until the oldest (campus creation) is listed.
  for (let pages = 0; pages < 5 && await more.count() > 0; pages += 1) { await more.click(); await page.waitForTimeout(300); }
  const events = page.getByRole("listitem");
  await expect(events.filter({ hasText: "Crear campus" })).toHaveCount(1);
  await expect(events.filter({ hasText: "Realizado · Editar" })).toHaveCount(1);
  await expect(events.filter({ hasText: "Activar o desactivar" }).first()).toBeVisible();
  await expect(events.filter({ hasText: "Crear edificio" })).toHaveCount(1);
  await expect(page.getByText("Denegado")).toHaveCount(0);
  await expect(page.getByText("Edificio renombrado")).toHaveCount(0);
});
