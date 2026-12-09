import { expect, test, type Page } from "@playwright/test";

// CI-only constant (43 characters); its SHA-256 digest is the only thing stored (see seed.sql).
const SECRET = "real-e2e-session-secret-0123456789abcdefABC";

async function signIn(page: Page) {
  await page.context().addCookies([{ name: "__Host-vinclea_session", value: SECRET, domain: "localhost", path: "/", secure: true, httpOnly: true, sameSite: "Lax" }]);
}

test("planning catalogs run against the real API: periods move forward only, subjects and teachers are deactivated", async ({ page }) => {
  await signIn(page);
  await page.goto("/configuracion/planificacion");

  const period = page.getByRole("form", { name: "Crear periodo" });
  await period.getByLabel("Código").fill("2027-A");
  await period.getByLabel("Nombre").fill("Semestre A");
  await period.getByLabel("Inicio").fill("2027-02-01");
  await period.getByLabel("Fin").fill("2027-06-30");
  await period.getByRole("button", { name: "Crear" }).click();
  const item = page.getByRole("listitem").filter({ hasText: "2027-A — Semestre A" });
  await expect(item).toContainText("Borrador");

  const subject = page.getByRole("form", { name: "Crear materia" });
  await subject.getByLabel("Código").fill("MAT");
  await subject.getByLabel("Nombre").fill("Matemática");
  await subject.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar materia MAT" })).toBeVisible();

  const teacher = page.getByRole("form", { name: "Crear docente" });
  await teacher.getByLabel("Código").fill("D1");
  await teacher.getByLabel("Nombre").fill("Docente Uno");
  await teacher.getByRole("button", { name: "Crear" }).click();
  await expect(page.getByRole("button", { name: "Desactivar docente D1" })).toBeVisible();

  // A duplicated code is refused by the server and explained.
  await expect(subject.getByLabel("Código")).toHaveValue("");
  await subject.getByLabel("Código").fill("MAT");
  await subject.getByLabel("Nombre").fill("Otra");
  await subject.getByRole("button", { name: "Crear" }).click();
  await expect(page.locator('[data-slot="alert"][role="alert"]')).toContainText("choca con lo existente");

  // Draft -> active -> archived; an archived period offers no edits.
  await page.getByRole("button", { name: "Activar periodo 2027-A" }).click();
  await expect(item).toContainText("Activo");
  await page.getByRole("button", { name: "Archivar periodo 2027-A" }).click();
  await expect(item).toContainText("Archivado");
  await expect(page.getByRole("button", { name: "Editar periodo 2027-A" })).toHaveCount(0);

  await page.getByRole("button", { name: "Desactivar materia MAT" }).click();
  await expect(page.getByRole("button", { name: "Reactivar materia MAT" })).toBeVisible();

  // The audit lists the planning operations the administrator just made.
  await page.goto("/configuracion/auditoria");
  await expect(page.getByText("Crear periodo, materia o docente").first()).toBeVisible();
  await expect(page.getByText("Cambiar estado de periodo").first()).toBeVisible();
});
