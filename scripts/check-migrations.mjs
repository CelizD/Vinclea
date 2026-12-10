// F13: migration safety lint. Destructive statements in a migration need an explicit, reviewed approval marker.
import { readdirSync, readFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import process from "node:process";
import { fileURLToPath } from "node:url";

export const MARKER = /^--\s*vinclea:destructive-approved\s+\S.{8,}$/m;
const RULES = [
  ["DROP TABLE", /\bdrop\s+table\b(?!\s+if\s+exists\s+pg_temp)/i],
  ["DROP COLUMN", /\bdrop\s+column\b/i],
  ["DROP SCHEMA", /\bdrop\s+schema\b/i],
  ["TRUNCATE", /\btruncate\b/i],
  ["ALTER COLUMN TYPE", /\balter\s+column\s+\S+\s+(set\s+data\s+)?type\b/i],
  ["DELETE without WHERE", /\bdelete\s+from\s+[\w."]+\s*;/i],
  ["DROP ROLE", /\bdrop\s+role\b/i],
];

function stripComments(sql) {
  return sql.replace(/\/\*[\s\S]*?\*\//g, "").split("\n").map((line) => line.replace(/--.*$/, "")).join("\n");
}

export function findings(sql) {
  const code = stripComments(sql);
  return RULES.filter(([, re]) => re.test(code)).map(([name]) => name);
}

export function checkMigrations(root, baselineNames) {
  const problems = [];
  const dirs = readdirSync(root, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name).sort();
  dirs.forEach((name, i) => {
    if (!/^\d{14}_[a-z0-9_]+$/.test(name)) problems.push(`${name}: name must be <14-digit timestamp>_<snake_case>`);
    const file = join(root, name, "migration.sql");
    if (!existsSync(file)) { problems.push(`${name}: migration.sql is missing`); return; }
    if (i > 0 && name.slice(0, 14) === dirs[i - 1].slice(0, 14)) problems.push(`${name}: duplicate timestamp`);
    if (baselineNames.has(name)) return;
    const sql = readFileSync(file, "utf8");
    const found = findings(sql);
    if (found.length > 0 && !MARKER.test(sql)) problems.push(`${name}: destructive statement(s) (${found.join(", ")}) need "-- vinclea:destructive-approved <reason>"`);
  });
  for (const name of baselineNames) if (!dirs.includes(name)) problems.push(`${name}: listed in the baseline but missing (migrations are immutable once merged)`);
  return problems;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const root = "packages/database/prisma/migrations";
  const baseline = new Set(readFileSync("scripts/migrations-baseline.txt", "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")));
  const problems = checkMigrations(root, baseline);
  if (problems.length > 0) { process.stderr.write(problems.join("\n") + "\n"); process.exit(1); }
  process.stdout.write(`Migration lint passed (${readdirSync(root).filter((n) => /^\d/.test(n)).length} migrations, ${baseline.size} grandfathered).\n`);
}
