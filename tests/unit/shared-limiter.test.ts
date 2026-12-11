import { describe, expect, it } from "vitest";
import { LocalStore, RedisStore, type RedisLike } from "../../apps/api/src/security/shared-limiter";

const policy = { limit: 3, windowMs: 1000 };

/** Minimal in-memory stand-in for the Lua script: same arithmetic, so the wrapper's contract can be tested without a server. */
function fakeRedis(log: Array<{ keys: string[]; args: Array<string | number> }> = []): RedisLike {
  const store = new Map<string, number>();
  return {
    async eval(_script, _n, ...args) {
      const [prevKey, curKey, limit, elapsed] = args as [string, string, number, number, number];
      log.push({ keys: [prevKey, curKey], args });
      const estimate = (store.get(prevKey) ?? 0) * (1 - elapsed) + (store.get(curKey) ?? 0);
      if (estimate >= limit) return 0;
      store.set(curKey, (store.get(curKey) ?? 0) + 1);
      return 1;
    },
  };
}

describe("shared limiter store", () => {
  it("shares one budget between instances using the same client", async () => {
    const client = fakeRedis();
    const a = new RedisStore(client), b = new RedisStore(client);
    expect((await a.hit("public:ip:1.2.3.4", policy, 10)).allowed).toBe(true);
    expect((await b.hit("public:ip:1.2.3.4", policy, 20)).allowed).toBe(true);
    expect((await a.hit("public:ip:1.2.3.4", policy, 30)).allowed).toBe(true);
    const denied = await b.hit("public:ip:1.2.3.4", policy, 40);
    expect(denied.allowed).toBe(false);
    expect(denied.retryAfterSeconds).toBeGreaterThanOrEqual(1);
    expect((await a.hit("public:ip:9.9.9.9", policy, 50)).allowed).toBe(true);
  });

  it("never sends the raw caller key (session digest or address) to Redis", async () => {
    const log: Array<{ keys: string[]; args: Array<string | number> }> = [];
    await new RedisStore(fakeRedis(log)).hit("write:s:abcdef0123456789", policy, 5);
    const sent = JSON.stringify(log);
    expect(sent).not.toContain("abcdef0123456789");
    expect(sent).not.toContain("write:s:");
    expect(log[0].keys[0]).toMatch(/^vinclea:rl:\{[0-9a-f]{32}\}:-1000$/);
    expect(log[0].keys[1]).toMatch(/^vinclea:rl:\{[0-9a-f]{32}\}:0$/);
  });

  it("keeps limiting locally when Redis fails, errors, or answers nonsense, and reports each fallback", async () => {
    let fallbacks = 0;
    for (const broken of [async () => { throw new Error("down"); }, async () => "garbage", async () => undefined] as Array<RedisLike["eval"]>) {
      const store = new RedisStore({ eval: broken }, new LocalStore(), () => { fallbacks += 1; });
      const verdicts = [];
      for (let i = 0; i < 5; i += 1) verdicts.push((await store.hit("auth:ip:5.5.5.5", policy, 100 + i)).allowed);
      expect(verdicts).toEqual([true, true, true, false, false]);
    }
    expect(fallbacks).toBe(15);
  });

  it("rolls the window like the in-process limiter", async () => {
    const store = new RedisStore(fakeRedis());
    for (let i = 0; i < 3; i += 1) await store.hit("k", policy, 100);
    expect((await store.hit("k", policy, 200)).allowed).toBe(false);
    expect((await store.hit("k", policy, 2500)).allowed).toBe(true);
  });
});
