import { describe, expect, it } from "vitest";
// @ts-expect-error plain ESM script without types
import { scanText } from "../../scripts/scan-secrets.mjs";

// Samples are assembled at runtime so this file itself carries no literal secret.
const join = (...parts: string[]) => parts.join("");

describe("F12 secret scan", () => {
  it("flags high-confidence credentials and reports only line and rule", () => {
    const samples: Array<[string, string]> = [
      [join("-----BEGIN RSA PRIV", "ATE KEY-----"), "private key block"],
      [join("AKIA", "ABCDEFGHIJKLMNOP"), "AWS access key id"],
      [join("ghp_", "a".repeat(36)), "GitHub token"],
      [join("xoxb-", "1234567890-abcdef"), "Slack token"],
      [join("sk-ant-", "a".repeat(24)), "Anthropic API key"],
      [join("eyJhbGciOiJIUzI1NiJ9", ".", "eyJzdWIiOiIxMjM0NTY3ODkwIn0", ".", "a".repeat(30)), "JWT with signature"],
    ];
    for (const [text, rule] of samples) {
      const findings = scanText(`const x = "${text}";`);
      expect(findings).toEqual([{ line: 1, rule }]);
      expect(JSON.stringify(findings)).not.toContain(text);
    }
  });
  it("accepts ordinary text, placeholders and documented fixtures", () => {
    for (const text of ["password: ci-only-auth", "OIDC_BROWSER_CLIENT_SECRET: ci-browser-only", "https://identity.example.invalid", "AKIA-short", "Bearer fixture-access"])
      expect(scanText(text)).toEqual([]);
  });
});
