import { describe,it,expect } from "vitest";
import { newSessionSecret,sessionDigest,sessionCookie,clearSessionCookie,SESSION_MAX_SECONDS } from "../../apps/api/src/auth/session-policy";
describe("session policy",()=>{
 it("generates distinct opaque secrets and stable digests",()=>{const a=newSessionSecret();expect(a).toHaveLength(43);expect(a).not.toBe(newSessionSecret());expect(sessionDigest(a)).toMatch(/^[a-f0-9]{64}$/);expect(sessionDigest(a)).toBe(sessionDigest(a));});
 it("uses secure host-only cookies with bounded lifetime",()=>{const c=sessionCookie(newSessionSecret(),100000,100);expect(c).toContain("Secure; HttpOnly; SameSite=Lax");expect(c).toContain("Path=/");expect(c).not.toContain("Domain=");expect(c).toContain("Max-Age="+SESSION_MAX_SECONDS);});
 it("honors earlier expiry",()=>{expect(sessionCookie(newSessionSecret(),150,100)).toContain("Max-Age=50");});
 it("rejects expired or malformed credentials",()=>{expect(()=>sessionCookie(newSessionSecret(),100,100)).toThrow();expect(()=>sessionDigest("bad")).toThrow();});
 it("clears the cookie",()=>{expect(clearSessionCookie()).toContain("Max-Age=0");});
});
