import "reflect-metadata";
import { Controller, Get, Module } from "@nestjs/common";
import { NestFactory } from "@nestjs/core";
import type { NestExpressApplication } from "@nestjs/platform-express";
import { authModuleOptions, createAuthRuntime } from "./auth/http";
import { securityMiddleware, type SecurityOptions } from "./security/middleware";

@Controller("health")
class HealthController {
  @Get()
  health() {
    return { status: "ok", service: "api" };
  }
}

export async function createApp(runtime = createAuthRuntime(), security: SecurityOptions = {}) {
  const auth = authModuleOptions(runtime);
  @Module({ ...auth, controllers: [HealthController, ...auth.controllers] })
  class AppModule {}

  const app = await NestFactory.create<NestExpressApplication>(AppModule, { abortOnError: false, bodyParser: false });
  // F09: a catalog CSV of up to 512 KiB travels as JSON text; the default 100 kB would refuse it.
  // F12: request id, bounded access log, security headers and rate limits run before any route.
  app.use(securityMiddleware({ scale: Number(process.env.API_RATE_LIMIT_SCALE) || undefined, trustedProxyHops: process.env.API_TRUSTED_PROXY_HOPS === undefined ? undefined : Number(process.env.API_TRUSTED_PROXY_HOPS), ...security }));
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
