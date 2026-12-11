import { describe, expect, it } from "vitest";
import { LocalStore, RedisStore, type RedisLike } from "../../apps/api/src/security/shared-limiter";
import { TenantQuota } from "../../apps/api/src/security/tenant-quota";

const A = "11111111-1111-4111-8111-111111111111", B = "22222222-2222-4222-8222-222222222222";

describe("per-institution quota", () => {
  it("only charged requests count: looking does not consume, and an institution over its quota is told to wait", async () => {
    let now = 1_000_000;
    let limited = 0;
    const quota = new TenantQuota(new LocalStore(), { limit: 3, windowMs: 60_000 }, () => now, () => { limited += 1; });
    for (let i = 0; i < 10; i++) expect(await quota.exceeded(A)).toBe(0); // peeking is free
    await quota.record(A); await quota.record(A);
    expect(await quota.exceeded(A)).toBe(0);
    await quota.record(A);
    expect(await quota.exceeded(A)).toBeGreaterThan(0);
    expect(limited).toBe(1);
    now += 120_000; // two windows later the institution is served again
    expect(await quota.exceeded(A)).toBe(0);
  });

  it("is isolated per institution: one institution's load never limits another", async () => {
    const quota = new TenantQuota(new LocalStore(), { limit: 2, windowMs: 60_000 }, () => 5_000_000);
    await quota.record(A); await quota.record(A);
    expect(await quota.exceeded(A)).toBeGreaterThan(0);
    expect(await quota.exceeded(B)).toBe(0);
  });

  it("a failing shared store never blocks the work", async () => {
    const broken: RedisLike = { eval: () => Promise.reject(new Error("down")) };
    let fallbacks = 0;
    const quota = new TenantQuota(new RedisStore(broken, new LocalStore(), () => { fallbacks += 1; }), { limit: 1, windowMs: 60_000 }, () => 7_000_000);
    expect(await quota.exceeded(A)).toBe(0);
    await quota.record(A);
    expect(fallbacks).toBeGreaterThan(0);
    expect(await quota.exceeded(A)).toBeGreaterThan(0); // degraded to the local limiter, not switched off
  });

  it("the Redis store asks the script to look without counting when peeking", async () => {
    const calls: unknown[][] = [];
    const client: RedisLike = { eval: async (...args) => { calls.push(args); return 1; } };
    const store = new RedisStore(client);
    await store.peek("k", { limit: 5, windowMs: 1000 }, 10_000);
    await store.hit("k", { limit: 5, windowMs: 1000 }, 10_000);
    expect(calls[0].at(-1)).toBe(1);
    expect(calls[1].at(-1)).toBe(0);
  });
});
