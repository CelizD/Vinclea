import "reflect-metadata";
import { Controller, Get, Module } from "@nestjs/common";
import { NestFactory } from "@nestjs/core";
@Controller("health")
class HealthController {
  @Get() health() { return {status:"ok",service:"api"}; }
}
@Module({controllers:[HealthController]})
class AppModule {}
async function bootstrap() {
  const app = await NestFactory.create(AppModule);
  app.enableShutdownHooks();
  await app.listen(3001, "0.0.0.0");
}
bootstrap().catch((error:unknown)=>{console.error(error);process.exitCode=1;});

