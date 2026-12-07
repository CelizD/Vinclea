import { randomBytes, createHash } from "node:crypto";
export const SESSION_COOKIE = "__Host-vinclea_session";
export const SESSION_MAX_SECONDS = 8 * 60 * 60;
export function newSessionSecret(): string { return randomBytes(32).toString("base64url"); }
export function sessionDigest(secret: string): string {
  if (!/^[A-Za-z0-9_-]{43}$/.test(secret)) throw new Error("Invalid session secret");
  return createHash("sha256").update(secret).digest("hex");
}
export function sessionCookie(secret: string, expiresAt: number, now = Math.floor(Date.now()/1000)): string {
  sessionDigest(secret);
  const age = Math.min(SESSION_MAX_SECONDS, expiresAt-now);
  if (!Number.isSafeInteger(age) || age <= 0) throw new Error("Invalid session expiry");
  return `${SESSION_COOKIE}=${secret}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${age}`;
}
export function clearSessionCookie(): string {
  return `${SESSION_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0`;
}
