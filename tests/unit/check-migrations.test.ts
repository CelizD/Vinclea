import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
// @ts-expect-error plain ESM script
import { checkMigrations, findings } from "../../scripts/check-migrations.mjs";

function repo(files: Record<string, string>) {
  const root = mkdtempSync(join(tmpdir(), "mig-"));
  for (const [name, sql] of Object.entries(files)) { mkdirSync(join(root, name)); writeFileSync(join(root, name, "migration.sql"), sql); }
  return root;
}

describe("F13 migration safety lint", () => {
  it("detects destructive statements and ignores comments", () => {
    expect(findings("DROP TABLE x;")).toContain("DROP TABLE");
    expect(findings("alter table t drop column c;")).toContain("DROP COLUMN");
    expect(findings("ALTER TABLE t ALTER COLUMN c TYPE text;")).toContain("ALTER COLUMN TYPE");
    expect(findings("DELETE FROM t;")).toContain("DELETE without WHERE");
    expect(findings("TRUNCATE t;")).toContain("TRUNCATE");
    expect(findings("-- DROP TABLE x;\n/* TRUNCATE t */ DELETE FROM t WHERE id = 1;")).toEqual([]);
  });
  it("passes safe new migrations and grandfathered ones", () => {
    const root = repo({ "20260101000000_old": "DROP TABLE x;", "20260102000000_safe": "CREATE TABLE y(id int);" });
    expect(checkMigrations(root, new Set(["20260101000000_old"]))).toEqual([]);
  });
  it("rejects unapproved destructive migrations and accepts a reasoned marker", () => {
    const bad = repo({ "20260103000000_drop": "ALTER TABLE t DROP COLUMN c;" });
    expect(checkMigrations(bad, new Set())[0]).toContain("destructive");
    const noReason = repo({ "20260103000000_drop": "-- vinclea:destructive-approved ok\nALTER TABLE t DROP COLUMN c;" });
    expect(checkMigrations(noReason, new Set())).toHaveLength(1);
    const ok = repo({ "20260103000000_drop": "-- vinclea:destructive-approved issue 99 approved by owner\nALTER TABLE t DROP COLUMN c;" });
    expect(checkMigrations(ok, new Set())).toEqual([]);
  });
  it("rejects bad names, duplicate timestamps and removed baseline migrations", () => {
    const root = repo({ "bad-name": "select 1;", "20260104000000_a": "select 1;", "20260104000000_b": "select 1;" });
    const problems = checkMigrations(root, new Set(["20250101000000_gone"])).join("\n");
    expect(problems).toContain("bad-name");
    expect(problems).toContain("duplicate timestamp");
    expect(problems).toContain("20250101000000_gone");
  });
});
