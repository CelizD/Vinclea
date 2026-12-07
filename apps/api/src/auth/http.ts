import {
  Controller, ForbiddenException, Get, Header, Headers, HttpCode, Inject, NotFoundException,
  Param, Post, Res, ServiceUnavailableException, UnauthorizedException,
} from "@nestjs/common";
import { createIdentityLookup, createSessionStore, findAuthorizedCampus, PrismaClient } from "@vinclea/database";
import { allowsBrowserMutation } from "./csrf";
import { resolveIdentity } from "./resolve-identity";
import { SESSION_COOKIE, clearSessionCookie } from "./session-policy";
import { createSessionService } from "./session-service";

type HeaderWriter = { setHeader(name: string, value: string): void };
const AUTH = Symbol("auth");
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SECRET = /^[A-Za-z0-9_-]{43}$/;

function readSessionCookie(cookie: string | undefined): string | undefined {
  const prefix = SESSION_COOKIE + "=";
  const matches = cookie?.split(";").map((part) => part.trim()).filter((part) => part.startsWith(prefix));
  const secret = matches?.length === 1 ? matches[0].slice(prefix.length) : undefined;
  return secret && SECRET.test(secret) ? secret : undefined;
}

export function createAuthRuntime(env = process.env, request: typeof fetch = fetch) {
  if (env.VINCLEA_AUTH_ENABLED !== "true") return null;
  const required = (name: string) => {
    const value = env[name];
    if (!value?.trim()) throw new Error(`Missing configuration: ${name}`);
    return value;
  };
  const origin = required("VINCLEA_BROWSER_ORIGIN");
  if (!allowsBrowserMutation(origin, origin)) throw new Error("Invalid VINCLEA_BROWSER_ORIGIN");
  const config = {
    endpoint: required("OIDC_INTROSPECTION_URL"),
    issuer: required("OIDC_ISSUER"),
    audience: required("OIDC_AUDIENCE"),
    clientId: required("OIDC_INTROSPECTION_CLIENT_ID"),
    clientSecret: required("OIDC_INTROSPECTION_CLIENT_SECRET"),
  };
  const authClient = new PrismaClient({ datasourceUrl: required("AUTH_DATABASE_URL") });
  const runtimeClient = new PrismaClient({ datasourceUrl: required("RUNTIME_DATABASE_URL") });
  const lookup = createIdentityLookup(authClient);
  return {
    origin,
    sessions: createSessionService(createSessionStore(authClient)),
    identify: (token: string) => resolveIdentity(token, config, lookup, request),
    findCampus: (userId: string, tenantId: string, campusId: string) =>
      findAuthorizedCampus(runtimeClient, userId, tenantId, campusId),
    async onModuleDestroy() {
      await Promise.all([authClient.$disconnect(), runtimeClient.$disconnect()]);
    },
  };
}

type Runtime = NonNullable<ReturnType<typeof createAuthRuntime>>;

@Controller("api/v1/auth/session")
export class BrowserSessionsController {
  constructor(@Inject(AUTH) private readonly auth: Runtime) {}

  @Post()
  @HttpCode(204)
  @Header("Cache-Control", "no-store")
  async login(
    @Headers("authorization") authorization: string | undefined,
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Res({ passthrough: true }) response: HeaderWriter,
  ) {
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) throw new ForbiddenException();
    const bearer = authorization?.match(/^Bearer (\S{1,8192})$/i)?.[1];
    const identity = bearer ? await this.auth.identify(bearer) : null;
    if (!identity) throw new UnauthorizedException();
    const previous = readSessionCookie(cookie);
    try {
      if (previous) await this.auth.sessions.logout(previous);
      response.setHeader("Set-Cookie", await this.auth.sessions.issue(identity));
    } catch {
      throw new ServiceUnavailableException();
    }
  }

  @Post("logout")
  @HttpCode(204)
  @Header("Cache-Control", "no-store")
  async logout(
    @Headers("cookie") cookie: string | undefined,
    @Headers("origin") origin: string | undefined,
    @Headers("sec-fetch-site") site: string | undefined,
    @Res({ passthrough: true }) response: HeaderWriter,
  ) {
    if (!allowsBrowserMutation(origin, this.auth.origin, site)) throw new ForbiddenException();
    const secret = readSessionCookie(cookie);
    try {
      response.setHeader("Set-Cookie", secret ? await this.auth.sessions.logout(secret) : clearSessionCookie());
    } catch {
      throw new ServiceUnavailableException();
    }
  }
}

@Controller("api/v1/institutions/:tenantId/campuses")
export class CampusController {
  constructor(@Inject(AUTH) private readonly auth: Runtime) {}

  @Get(":campusId")
  @Header("Cache-Control", "private, no-store")
  async read(
    @Headers("cookie") cookie: string | undefined,
    @Param("tenantId") tenantId: string,
    @Param("campusId") campusId: string,
  ) {
    const secret = readSessionCookie(cookie);
    const session = secret ? await this.auth.sessions.validate(secret) : null;
    if (!session) throw new UnauthorizedException();
    if (!UUID.test(tenantId) || !UUID.test(campusId)) throw new NotFoundException();
    const campus = await this.auth.findCampus(session.userId, tenantId, campusId).catch(() => {
      throw new ServiceUnavailableException();
    });
    if (!campus) throw new NotFoundException();
    return campus;
  }
}

export function authModuleOptions(runtime: ReturnType<typeof createAuthRuntime>) {
  if (!runtime) return { controllers: [], providers: [] };
  return {
    controllers: [BrowserSessionsController, CampusController],
    providers: [{ provide: AUTH, useValue: runtime }],
  };
}
