import {test,expect} from "@playwright/test";
test("home and health",async({page,request})=>{await page.goto("/");await expect(page.getByRole("heading",{name:"VINCLEA"})).toBeVisible();expect((await request.get("/api/health")).ok()).toBeTruthy();});
