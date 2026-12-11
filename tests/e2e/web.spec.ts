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

for (const theme of ["light", "dark"] as const) {
  test(`semantic contrast in ${theme} theme`, async ({ page }) => {
    await page.goto("/");
    await page.getByLabel("Tema").selectOption(theme);
    const ratios = await page.evaluate(() => {
      const style = getComputedStyle(document.documentElement);
      const ctx = document.createElement("canvas").getContext("2d")!;
      const luminance = (token: string) => {
        ctx.clearRect(0, 0, 1, 1);
        ctx.fillStyle = style.getPropertyValue(token).trim();
        ctx.fillRect(0, 0, 1, 1);
        const rgb = Array.from(ctx.getImageData(0, 0, 1, 1).data).slice(0, 3).map(v => {
          const s = v / 255;
          return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
        });
        return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
      };
      return [
        ["--foreground", "--background", 4.5],
        ["--muted-foreground", "--background", 4.5],
        ["--muted-foreground", "--card", 4.5],
        ["--primary-foreground", "--primary", 4.5],
        ["--primary", "--background", 4.5],
        ["--card-foreground", "--card", 4.5],
        ["--success", "--background", 4.5],
        ["--warning", "--background", 4.5],
        ["--ring", "--background", 3],
      ].map(([fg, bg, minimum]) => {
        const a = luminance(String(fg)), b = luminance(String(bg));
        return { pair: fg + "/" + bg, ratio: (Math.max(a,b)+0.05)/(Math.min(a,b)+0.05), minimum: Number(minimum) };
      });
    });
    for (const r of ratios) expect(r.ratio, r.pair).toBeGreaterThanOrEqual(r.minimum);
  });
}

test("pages are served with hardening headers and the portal never leaks its URL in a Referer", async ({ request }) => {
  const page = await request.get("/login");
  const headers = page.headers();
  expect(headers["content-security-policy"]).toContain("frame-ancestors 'none'");
  expect(headers["content-security-policy"]).toContain("object-src 'none'");
  expect(headers["content-security-policy"]).not.toMatch(/script-src[^;]*\*|unsafe-eval|script-src[^;]*unsafe-inline/);
  const nonce = /script-src[^;]*'nonce-([A-Za-z0-9+/=]+)'/.exec(headers["content-security-policy"])?.[1];
  expect(nonce).toBeTruthy();
  const html = await page.text();
  expect(html).toContain(`nonce="${nonce}"`);
  const again = (await request.get("/login")).headers()["content-security-policy"];
  expect(again).not.toContain(`'nonce-${nonce}'`);
  expect(headers["x-frame-options"]).toBe("DENY");
  expect(headers["x-content-type-options"]).toBe("nosniff");
  expect(headers["referrer-policy"]).toBe("strict-origin-when-cross-origin");
  expect(headers["x-powered-by"]).toBeUndefined();
  const portal = (await request.get("/portal/" + "A".repeat(43))).headers();
  expect(portal["referrer-policy"]).toBe("no-referrer");
  expect(portal["cache-control"]).toContain("no-store");
  expect(portal["x-robots-tag"]).toContain("noindex");
});
