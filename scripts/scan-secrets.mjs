// F12: high-confidence secret scan over tracked files. It prints file:line and the rule name, never the matched text.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import process from "node:process";
import { URL } from "node:url";

export const RULES = [
  ["private key block", /-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY(?: BLOCK)?-----/],
  ["AWS access key id", /\bAKIA[0-9A-Z]{16}\b/],
  ["GitHub token", /\bgh[pousr]_[A-Za-z0-9]{36,}\b/],
  ["GitHub fine-grained token", /\bgithub_pat_[A-Za-z0-9_]{50,}\b/],
  ["Slack token", /\bxox[abprs]-[A-Za-z0-9-]{10,}\b/],
  ["Anthropic API key", /\bsk-ant-[A-Za-z0-9_-]{20,}\b/],
  ["Google API key", /\bAIza[0-9A-Za-z_-]{35}\b/],
  ["JWT with signature", /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{20,}\b/],
];

export function scanText(text) {
  const findings = [];
  text.split("\n").forEach((line, index) => {
    if (line.length > 2000) return;
    for (const [name, pattern] of RULES) if (pattern.test(line)) findings.push({ line: index + 1, rule: name });
  });
  return findings;
}

if (process.argv[1] && import.meta.url === new URL(process.argv[1], "file:").href) {
  const files = execFileSync("git", ["ls-files", "-z"], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }).split("\0").filter(Boolean);
  const binary = /\.(png|jpe?g|gif|ico|webp|woff2?|ttf|pdf|xlsx|zip|lock)$/i;
  let total = 0;
  for (const file of files) {
    if (binary.test(file) || file === "pnpm-lock.yaml") continue;
    let text;
    try { text = readFileSync(file, "utf8"); } catch { continue; }
    for (const finding of scanText(text)) { process.stderr.write(`${file}:${finding.line}: ${finding.rule}\n`); total += 1; }
  }
  if (total > 0) { process.stderr.write(`${total} possible secret(s) found. Remove them and rotate the credential.\n`); process.exit(1); }
  process.stdout.write(`secret scan: ${files.length} tracked files, no findings\n`);
}
