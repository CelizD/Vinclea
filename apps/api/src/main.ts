import "reflect-metadata";
import { Controller, Get, Module } from "@nestjs/common";
import { NestFactory } from "@nestjs/core";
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

  const app = await NestFactory.create(AppModule, { abortOnError: false });
  app.enableShutdownHooks();
  return app;
}

if (require.main === module) {
  createApp().then((app) => app.listen(3001, "0.0.0.0")).catch((error: unknown) => {
    console.error(error);
    process.exitCode = 1;
  });
}
