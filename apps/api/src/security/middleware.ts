import { randomUUID } from "node:crypto";

// Structural types for the Express objects used here (express itself is not a direct dependency of the API).
type Request = {
  method: string; path: string; baseUrl?: string; route?: { path?: unknown };
  headers: Record<string, string | string[] | undefined>; socket: { remoteAddress?: string };
};
type Response = {
  statusCode: number; setHeader(name: string, value: string): unknown; on(event: "finish", listener: () => void): unknown;
  status(code: number): { json(body: unknown): unknown };
};
type NextFunction = () => void;
import type { Metrics } from "./metrics";
import { callerKey, classify, clientAddress, DEFAULT_POLICIES, type Policy, type PolicyName } from "./rate-limit";
import { LocalStore, type RateLimitStore } from "./shared-limiter";

export type SecurityOptions = {
  policies?: Partial<Record<PolicyName, Policy>>;
  /** Multiplies every limit (load tests); never disables limiting. */
  scale?: number;
  trustedProxyHops?: number;
  log?: (line: string) => void;
  now?: () => number;
  metrics?: Metrics;
  /** Where counters live: in this process (default) or shared by every instance. */
  store?: RateLimitStore;
};

const REQUEST_ID = /^[A-Za-z0-9_-]{8,64}$/;

/**
 * F12: request id, bounded access log, API security headers and rate limiting, in that order.
 * The log never contains query strings, cookies, authorization data or path parameters: it records the matched route pattern,
 * so a portal secret or an identifier in a URL cannot reach the logs.
 */
export function securityMiddleware(options: SecurityOptions = {}) {
  const store = options.store ?? new LocalStore();
  const scale = options.scale && options.scale > 0 ? options.scale : 1;
  const policies = Object.fromEntries((Object.keys(DEFAULT_POLICIES) as PolicyName[]).map((name) => {
    const base = options.policies?.[name] ?? DEFAULT_POLICIES[name];
    return [name, { limit: Math.max(1, Math.floor(base.limit * scale)), windowMs: base.windowMs }];
  })) as Record<PolicyName, Policy>;
  const hops = options.trustedProxyHops ?? 1;
  const log = options.log ?? ((line: string) => process.stdout.write(line + "\n"));
  const now = options.now ?? Date.now;

  return async (req: Request, res: Response, next: NextFunction) => {
    const supplied = req.headers["x-request-id"];
    const id = typeof supplied === "string" && REQUEST_ID.test(supplied) ? supplied : randomUUID();
    res.setHeader("X-Request-Id", id);
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("Cross-Origin-Resource-Policy", "same-origin");
    res.setHeader("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'");
    const started = now();
    res.on("finish", () => {
      const route = typeof req.route?.path === "string" ? (req.baseUrl ?? "") + req.route.path : "unmatched";
      options.metrics?.record(req.method, route, res.statusCode, now() - started);
      log(JSON.stringify({ at: new Date(started).toISOString(), requestId: id, method: req.method, route, status: res.statusCode, ms: now() - started }));
    });
    const policy = classify(req.method, req.path);
    if (policy) {
      const address = clientAddress(req.headers["x-forwarded-for"] as string | undefined, req.socket.remoteAddress, hops);
      const verdict = await store.hit(callerKey(policy, address, typeof req.headers.cookie === "string" ? req.headers.cookie : undefined), policies[policy], now());
      if (!verdict.allowed) {
        options.metrics?.rateLimited(policy);
        res.setHeader("Retry-After", String(verdict.retryAfterSeconds));
        res.setHeader("Cache-Control", "no-store");
        res.status(429).json({ statusCode: 429, message: "Too Many Requests" });
        return;
      }
    }
    next();
  };
}
