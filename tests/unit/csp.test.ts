import { describe, expect, it } from "vitest";
import { buildCsp, newNonce } from "../../apps/web/lib/csp";

describe("nonce-based CSP", () => {
  it("allows scripts only with this request's nonce and never unsafe-inline or eval in production", () => {
    const csp = buildCsp("abc123==");
    const script = csp.split("; ").find((part) => part.startsWith("script-src")) ?? "";
    expect(script).toContain("'nonce-abc123=='");
    expect(script).toContain("'strict-dynamic'");
    expect(script).not.toMatch(/unsafe-inline|unsafe-eval|\*/);
    for (const directive of ["default-src 'self'", "object-src 'none'", "frame-ancestors 'none'", "base-uri 'self'", "form-action 'self'", "connect-src 'self'"]) expect(csp).toContain(directive);
  });
  it("limits style elements to self and the nonce; only style attributes keep unsafe-inline", () => {
    const parts = buildCsp("abc123==").split("; ");
    const style = parts.find((part) => part.startsWith("style-src ")) ?? "";
    expect(style).toBe("style-src 'self' 'nonce-abc123=='");
    expect(parts).toContain("style-src-attr 'unsafe-inline'");
    expect(parts.filter((part) => /unsafe-inline/.test(part))).toEqual(["style-src-attr 'unsafe-inline'"]);
  });
  it("permits eval only in development", () => {
    expect(buildCsp("n", true)).toContain("'unsafe-eval'");
    expect(buildCsp("n", false)).not.toContain("'unsafe-eval'");
  });
  it("generates a different unpredictable nonce each time", () => {
    const seen = new Set(Array.from({ length: 50 }, () => newNonce()));
    expect(seen.size).toBe(50);
    for (const nonce of seen) expect(nonce).toMatch(/^[A-Za-z0-9+/]{22}==$/);
  });
});
