import {test,expect} from "@playwright/test";
test("home and health",async({page,request})=>{await page.goto("/");await expect(page.getByRole("heading",{name:"VINCLEA"})).toBeVisible();expect((await request.get("/api/health")).ok()).toBeTruthy();});

test("theme preference persists and supports system mode", async ({ page }) => {
  await page.goto("/");
  const theme = page.getByLabel("Tema");
  await theme.selectOption("dark");
  await expect(page.locator("html")).toHaveClass(/\bdark\b/);
  await page.reload();
  await expect(theme).toHaveValue("dark");
  await theme.selectOption("light");
  await expect(page.locator("html")).not.toHaveClass(/\bdark\b/);
  await page.emulateMedia({ colorScheme: "dark" });
  await theme.selectOption("system");
  await expect(page.locator("html")).toHaveClass(/\bdark\b/);
});

test("foundation fits mobile viewport and exposes keyboard focus", async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await page.goto("/");
  await expect(page.getByRole("heading", { name: "VINCLEA", exact: true })).toBeVisible();
  await page.keyboard.press("Tab");
  await expect(page.getByLabel("Tema")).toBeFocused();
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});
