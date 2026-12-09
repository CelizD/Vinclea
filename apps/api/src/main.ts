import "reflect-metadata";
import { Controller, Get, Module } from "@nestjs/common";
import { NestFactory } from "@nestjs/core";
import type { NestExpressApplication } from "@nestjs/platform-express";
import { authModuleOptions, createAuthRuntime } from "./auth/http";

@Controller("health")
class HealthController {
  @Get()
  health() {
    return { status: "ok", service: "api" };
  }
}

export async function createApp(runtime = createAuthRuntime()) {
  const auth = authModuleOptions(runtime);
  @Module({ ...auth, controllers: [HealthController, ...auth.controllers] })
  class AppModule {}

  const app = await NestFactory.create<NestExpressApplication>(AppModule, { abortOnError: false, bodyParser: false });
  // F09: a catalog CSV of up to 512 KiB travels as JSON text; the default 100 kB would refuse it.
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
