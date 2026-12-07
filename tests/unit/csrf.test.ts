import { describe,it,expect } from "vitest";
import { allowsBrowserMutation } from "../../apps/api/src/auth/csrf";
const trusted="https://app.example.invalid";
describe("browser mutation origin policy",()=>{
 it("allows exact trusted origin",()=>expect(allowsBrowserMutation(trusted,trusted,"same-origin")).toBe(true));
 it.each([undefined,"null","https://evil.example.invalid","https://app.example.invalid.evil.invalid","http://app.example.invalid"] )("rejects origin %s",origin=>expect(allowsBrowserMutation(origin,trusted)).toBe(false));
 it("rejects cross-site and same-site requests",()=>{expect(allowsBrowserMutation(trusted,trusted,"cross-site")).toBe(false);expect(allowsBrowserMutation(trusted,trusted,"same-site")).toBe(false);});
 it("rejects invalid configuration",()=>{expect(allowsBrowserMutation(trusted,"invalid")).toBe(false);expect(allowsBrowserMutation(trusted,trusted+"/")).toBe(false);});
});
