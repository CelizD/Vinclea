// Hardening (candidate): the rate limiter shared through a real Redis. Needs REDIS_URL (CI: the compose redis; locally any disposable instance).
import assert from "node:assert/strict";
import test from "node:test";
import { createRequire } from "node:module";
import process from "node:process";

const { fetch } = globalThis;
const require = createRequire(import.meta.url);
const redisUrl = process.env.REDIS_URL ?? "redis://127.0.0.1:6379/0";
const { RedisStore, LocalStore, createRedisStore } = require("../../apps/api/dist/security/shared-limiter.js");
const main = require("../../apps/api/dist/main.js");
const { Redis } = require("../../apps/api/node_modules/ioredis");

test("two API instances share one budget, Redis holds no raw caller keys, and an outage degrades to local limiting", async () => {
  const admin = new Redis(redisUrl);
  try {
    for (const key of await admin.keys("vinclea:rl:*")) await admin.del(key);
    const fallbacks = { a: 0, b: 0 };
    const a = await createRedisStore(redisUrl, () => { fallbacks.a += 1; });
    const b = await createRedisStore(redisUrl, () => { fallbacks.b += 1; });
    try {
      const policy = { limit: 5, windowMs: 60_000 };
      const now = Date.now();
      const verdicts = [];
      for (let i = 0; i < 8; i += 1) verdicts.push((i % 2 === 0 ? a : b).store.hit("public:ip:203.0.113.9", policy, now).then((v) => v.allowed));
      const results = await Promise.all(verdicts);
      assert.equal(results.filter(Boolean).length, 5, "exactly the limit is allowed across both instances, even concurrently");
      const denied = await a.store.hit("public:ip:203.0.113.9", policy, now);
      assert.equal(denied.allowed, false);
      assert.ok(denied.retryAfterSeconds >= 1 && denied.retryAfterSeconds <= 60);
      assert.equal((await b.store.hit("public:ip:203.0.113.10", policy, now)).allowed, true, "another caller has its own budget");
      assert.deepEqual(fallbacks, { a: 0, b: 0 });
      const keys = await admin.keys("vinclea:rl:*");
      assert.ok(keys.length >= 2);
      assert.ok(keys.every((key) => /^vinclea:rl:\{[0-9a-f]{32}\}:\d+$/.test(key) && !key.includes("203.0.113")), "keys carry a digest, never the address");
      const ttl = await admin.pttl(keys[0]);
      assert.ok(ttl > 0 && ttl <= 120_000, "counters expire by themselves");
    } finally { await a.close(); await b.close(); }

    // Redis unreachable: the store keeps limiting locally and says so.
    let fell = 0;
    const dead = await createRedisStore("redis://127.0.0.1:1/0", () => { fell += 1; });
    try {
      const policy = { limit: 2, windowMs: 60_000 };
      const outcome = [];
      for (let i = 0; i < 4; i += 1) outcome.push((await dead.store.hit("auth:ip:198.51.100.1", policy, Date.now())).allowed);
      assert.deepEqual(outcome, [true, true, false, false]);
      assert.equal(fell, 4);
    } finally { await dead.close(); }
  } finally { admin.disconnect(); }
});

test("two createApp instances configured with RATE_LIMIT_REDIS_URL answer 429 from one shared budget", async () => {
  const admin = new Redis(redisUrl);
  for (const key of await admin.keys("vinclea:rl:*")) await admin.del(key);
  admin.disconnect();
  const options = { policies: { public: { limit: 4, windowMs: 60_000 } }, log: () => undefined, trustedProxyHops: 0 };
  const env = { RATE_LIMIT_REDIS_URL: redisUrl };
  const one = await main.createApp(null, options, env);
  const two = await main.createApp(null, options, env);
  try {
    await one.listen(0, "127.0.0.1"); await two.listen(0, "127.0.0.1");
    const urls = [await one.getUrl(), await two.getUrl()];
    const statuses = [];
    for (let i = 0; i < 7; i += 1) statuses.push((await fetch(urls[i % 2] + "/api/v1/public/schedules/" + "A".repeat(43))).status);
    assert.equal(statuses.filter((status) => status === 429).length, 3, "7 requests against a limit of 4 across two instances: " + statuses);
    assert.ok(statuses.slice(0, 4).every((status) => status !== 429));
    const scrape = await main.createApp(null, { log: () => undefined }, { METRICS_TOKEN: "m".repeat(40) });
    await scrape.close();
  } finally { await one.close(); await two.close(); }
  assert.ok(RedisStore && LocalStore);
});
