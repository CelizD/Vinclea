import { createHash } from "node:crypto";

/**
 * F12: in-process sliding-window limiter (RNF abuse protection, SECURITY_SPECIFICATION "rate limits por actor/tenant/IP").
 * It is per API instance: a shared store (Redis) belongs to the deployment phase (F13). Memory is bounded, so a flood of
 * distinct keys cannot grow the process without limit.
 */
export type Policy = { limit: number; windowMs: number };
export type PolicyName = "public" | "auth" | "write" | "read";
/** Per-institution quota (candidate value, adjustable with API_TENANT_RATE_LIMIT; not one of the per-caller policies). */
export const DEFAULT_TENANT_POLICY: Policy = { limit: 6000, windowMs: 60_000 };
export const DEFAULT_POLICIES: Record<PolicyName, Policy> = {
  public: { limit: 60, windowMs: 60_000 },
  auth: { limit: 60, windowMs: 60_000 },
  write: { limit: 300, windowMs: 60_000 },
  read: { limit: 1200, windowMs: 60_000 },
};

type Entry = { windowStart: number; count: number; previous: number };
export type Verdict = { allowed: boolean; retryAfterSeconds: number };

export class SlidingWindowLimiter {
  private readonly entries = new Map<string, Entry>();
  constructor(private readonly maxKeys = 50_000) {}

  get size() { return this.entries.size; }

  hit(key: string, policy: Policy, now: number): Verdict {
    let entry = this.entries.get(key);
    if (!entry) {
      this.makeRoom(now, policy.windowMs);
      entry = { windowStart: now - (now % policy.windowMs), count: 0, previous: 0 };
      this.entries.set(key, entry);
    }
    const windowStart = now - (now % policy.windowMs);
    if (windowStart !== entry.windowStart) {
      entry.previous = windowStart - entry.windowStart === policy.windowMs ? entry.count : 0;
      entry.count = 0;
      entry.windowStart = windowStart;
    }
    // Weighted estimate over the last full window plus the current one.
    const elapsed = (now - windowStart) / policy.windowMs;
    const estimate = entry.previous * (1 - elapsed) + entry.count;
    if (estimate >= policy.limit) {
      const wait = Math.max(1, Math.ceil(((windowStart + policy.windowMs) - now) / 1000));
      return { allowed: false, retryAfterSeconds: wait };
    }
    entry.count += 1;
    return { allowed: true, retryAfterSeconds: 0 };
  }

  /** Judges a key without counting the request (used where the count is charged later, after authorization). */
  peek(key: string, policy: Policy, now: number): Verdict {
    const entry = this.entries.get(key);
    if (!entry) return { allowed: true, retryAfterSeconds: 0 };
    const windowStart = now - (now % policy.windowMs);
    const previous = windowStart === entry.windowStart ? entry.previous : windowStart - entry.windowStart === policy.windowMs ? entry.count : 0;
    const count = windowStart === entry.windowStart ? entry.count : 0;
    if (previous * (1 - (now - windowStart) / policy.windowMs) + count >= policy.limit) return { allowed: false, retryAfterSeconds: Math.max(1, Math.ceil((windowStart + policy.windowMs - now) / 1000)) };
    return { allowed: true, retryAfterSeconds: 0 };
  }

  private makeRoom(now: number, windowMs: number) {
    if (this.entries.size < this.maxKeys) return;
    for (const [key, entry] of this.entries) if (now - entry.windowStart >= 2 * windowMs) this.entries.delete(key);
    // Still full: drop the oldest insertions (a flood of new keys evicts old ones, never grows memory).
    for (const key of this.entries.keys()) {
      if (this.entries.size < this.maxKeys) break;
      this.entries.delete(key);
    }
  }
}

/** Which policy governs a request; `health` is never limited. Query strings and secrets never take part in the decision. */
export function classify(method: string, path: string): PolicyName | null {
  if (path === "/health" || path === "/ready" || path === "/api/health") return null;
  if (path.startsWith("/api/v1/public/")) return "public";
  if (path.startsWith("/api/v1/auth/session")) return "auth";
  return method === "GET" || method === "HEAD" ? "read" : "write";
}

/** The caller key: a digest of the session cookie when present (never the cookie itself), otherwise the client address. */
export function callerKey(policy: PolicyName, address: string, cookie: string | undefined): string {
  if ((policy === "write" || policy === "read") && cookie) {
    return policy + ":s:" + createHash("sha256").update(cookie).digest("hex").slice(0, 32);
  }
  return policy + ":ip:" + address;
}

/**
 * The client address as seen by the API. `hops` is how many trusted proxies sit in front (the Next.js rewrite adds one):
 * only the entry appended by the nearest trusted hop is believed, so a client-supplied X-Forwarded-For cannot choose its own key.
 */
export function clientAddress(forwardedFor: string | undefined, socketAddress: string | undefined, hops: number): string {
  if (hops > 0 && forwardedFor) {
    const parts = forwardedFor.split(",").map((part) => part.trim()).filter(Boolean);
    const pick = parts[parts.length - hops];
    if (pick && pick.length <= 64 && /^[0-9a-fA-F:.]+$/.test(pick)) return pick;
  }
  return socketAddress ?? "unknown";
}
