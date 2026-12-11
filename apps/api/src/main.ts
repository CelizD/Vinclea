import "reflect-metadata";
import { timingSafeEqual } from "node:crypto";
import { Controller, Get, Header, Headers, Injectable, Module, NotFoundException, ServiceUnavailableException, UnauthorizedException } from "@nestjs/common";
import { NestFactory } from "@nestjs/core";
import type { NestExpressApplication } from "@nestjs/platform-express";
import { authModuleOptions, createAuthRuntime } from "./auth/http";
import { assertProductionConfig } from "./config";
import { Metrics } from "./security/metrics";
import { createRedisStore } from "./security/shared-limiter";
import { securityMiddleware, type SecurityOptions } from "./security/middleware";

@Controller("health")
class HealthController {
  /** Liveness: the process answers. It touches nothing else. */
  @Get()
  health() {
    return { status: "ok", service: "api" };
  }
}

export async function createApp(runtime = createAuthRuntime(), security: SecurityOptions = {}, env: Record<string, string | undefined> = process.env) {
  assertProductionConfig(env);
  const auth = authModuleOptions(runtime);
  const metrics = new Metrics();
  const metricsToken = env.METRICS_TOKEN?.trim() ?? "";

  // Hardening (candidate): with RATE_LIMIT_REDIS_URL every instance shares its counters; without it (or if Redis fails) each instance limits on its own.
  let closeStore: (() => Promise<void>) | undefined;
  let store = security.store;
  const redisUrl = env.RATE_LIMIT_REDIS_URL?.trim();
  if (!store && redisUrl) {
    const created = await createRedisStore(redisUrl, () => metrics.storeFallback());
    store = created.store; closeStore = created.close;
  }
  /** Releases the shared-limiter connection when the application closes. */
  @Injectable()
  class LimiterLifecycle { async onModuleDestroy() { await closeStore?.(); } }

  /** Readiness: 200 only when the database roles answer; the body carries booleans, never error text. */
  @Controller("ready")
  class ReadyController {
    @Get()
    async ready() {
      if (!runtime) return { status: "ready", checks: { database: "not_configured", scheduler: "not_configured" } };
      const checks = await runtime.ready().catch(() => ({ database: false, scheduler: "unknown" }));
      if (!checks.database) throw new ServiceUnavailableException({ status: "unavailable", checks });
      return { status: "ready", checks };
    }
  }

  /** Metrics are internal: without a configured token the route does not exist; with one, a bearer token is required. */
  @Controller("internal/metrics")
  class MetricsController {
    @Get()
    @Header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
    @Header("Cache-Control", "no-store")
    scrape(@Headers("authorization") authorization: string | undefined) {
      if (metricsToken.length < 32) throw new NotFoundException();
      const expected = Buffer.from(`Bearer ${metricsToken}`);
      const given = Buffer.from(authorization ?? "");
      if (given.length !== expected.length || !timingSafeEqual(given, expected)) throw new UnauthorizedException();
      return metrics.render();
    }
  }
  @Module({ ...auth, providers: [...(auth.providers ?? []), LimiterLifecycle], controllers: [HealthController, ReadyController, MetricsController, ...auth.controllers] })
  class AppModule {}

  const app = await NestFactory.create<NestExpressApplication>(AppModule, { abortOnError: false, bodyParser: false });
  // F09: a catalog CSV of up to 512 KiB travels as JSON text; the default 100 kB would refuse it.
  // F12: request id, bounded access log, security headers and rate limits run before any route.
  app.use(securityMiddleware({ scale: Number(env.API_RATE_LIMIT_SCALE) || undefined, trustedProxyHops: env.API_TRUSTED_PROXY_HOPS === undefined ? undefined : Number(env.API_TRUSTED_PROXY_HOPS), metrics, ...security, store }));
  app.useBodyParser("json", { limit: "1mb" });
  app.enableShutdownHooks();
  return app;
}

if (require.main === module) {
  createApp().then((app) => app.listen(3001, "0.0.0.0")).catch((error: unknown) => {
    console.error(error);
    process.exitCode = 1;
  });
}
