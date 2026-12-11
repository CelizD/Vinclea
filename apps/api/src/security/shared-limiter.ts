import { createHash } from "node:crypto";
import { SlidingWindowLimiter, type Policy, type Verdict } from "./rate-limit";

/**
 * Hardening (candidate): a rate-limit store shared by every API instance. The algorithm is the same weighted two-window estimate as the
 * in-process limiter. Redis only ever sees a SHA-256 digest of the caller key (never a session cookie, nor a client address).
 * If Redis is slow or down the request is judged by the local limiter instead: limiting degrades to per-instance, it never turns off
 * and a Redis outage never takes the API down.
 */
export interface RateLimitStore { hit(key: string, policy: Policy, now: number): Promise<Verdict>; peek(key: string, policy: Policy, now: number): Promise<Verdict> }

export class LocalStore implements RateLimitStore {
  constructor(private readonly limiter = new SlidingWindowLimiter()) {}
  async hit(key: string, policy: Policy, now: number) { return this.limiter.hit(key, policy, now); }
  async peek(key: string, policy: Policy, now: number) { return this.limiter.peek(key, policy, now); }
}

/** The part of an ioredis client this store needs (so tests can supply a fake). */
export type RedisLike = { eval(script: string, numKeys: number, ...args: Array<string | number>): Promise<unknown> };

const SCRIPT = `
local prev = tonumber(redis.call('GET', KEYS[1]) or '0')
local cur = tonumber(redis.call('GET', KEYS[2]) or '0')
local limit = tonumber(ARGV[1])
local elapsed = tonumber(ARGV[2])
local ttl = tonumber(ARGV[3])
if prev * (1 - elapsed) + cur >= limit then return 0 end
if ARGV[4] == '1' then return 1 end
redis.call('INCR', KEYS[2])
redis.call('PEXPIRE', KEYS[2], ttl)
return 1
`;

export class RedisStore implements RateLimitStore {
  constructor(
    private readonly client: RedisLike,
    private readonly fallback: RateLimitStore = new LocalStore(),
    private readonly onFallback: () => void = () => undefined,
    private readonly prefix = "vinclea:rl",
  ) {}

  async hit(key: string, policy: Policy, now: number): Promise<Verdict> { return this.run(key, policy, now, false); }
  /** Same judgement without counting. */
  async peek(key: string, policy: Policy, now: number): Promise<Verdict> { return this.run(key, policy, now, true); }

  private async run(key: string, policy: Policy, now: number, peek: boolean): Promise<Verdict> {
    const windowStart = now - (now % policy.windowMs);
    const digest = createHash("sha256").update(key).digest("hex").slice(0, 32);
    // The hash tag keeps both windows of one caller in the same cluster slot.
    const name = (start: number) => `${this.prefix}:{${digest}}:${start}`;
    try {
      const allowed = await this.client.eval(SCRIPT, 2, name(windowStart - policy.windowMs), name(windowStart), policy.limit, (now - windowStart) / policy.windowMs, policy.windowMs * 2, peek ? 1 : 0);
      if (allowed === 1) return { allowed: true, retryAfterSeconds: 0 };
      if (allowed === 0) return { allowed: false, retryAfterSeconds: Math.max(1, Math.ceil((windowStart + policy.windowMs - now) / 1000)) };
      throw new Error("unexpected script result");
    } catch {
      this.onFallback();
      return peek ? this.fallback.peek(key, policy, now) : this.fallback.hit(key, policy, now);
    }
  }
}

/** Builds the Redis-backed store from a URL; the URL (which may hold a password) is never logged. Fails fast instead of queueing when Redis is down. */
export async function createRedisStore(url: string, onFallback: () => void): Promise<{ store: RedisStore; close: () => Promise<void> }> {
  const { Redis } = await import("ioredis");
  const client = new Redis(url, { lazyConnect: false, enableOfflineQueue: false, maxRetriesPerRequest: 0, commandTimeout: 250, connectTimeout: 1000, retryStrategy: (attempt) => Math.min(attempt * 200, 2000) });
  client.on("error", () => undefined);
  // Wait briefly for the first connection so the first requests are already shared; if Redis is not there, start anyway (local limiting, reported by the fallback counter).
  await new Promise<void>((resolve) => { const timer = setTimeout(resolve, 1000); client.once("ready", () => { clearTimeout(timer); resolve(); }); });
  return { store: new RedisStore(client, new LocalStore(), onFallback), close: async () => { client.disconnect(); } };
}
