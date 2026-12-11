import { DEFAULT_TENANT_POLICY, type Policy } from "./rate-limit";
import type { RateLimitStore } from "./shared-limiter";

/**
 * Hardening (candidate): a quota per institution, so one tenant cannot starve the others (SECURITY_SPECIFICATION "rate limits por actor/tenant/IP").
 * The tenant id in a URL is chosen by the client, so requests are NOT counted before authorization: a stranger naming another
 * institution could otherwise burn its quota. Only requests the database authorized for that institution are charged (`record`),
 * and `exceeded` merely looks at the counter before running the work. Concurrent in-flight requests may overshoot the limit slightly.
 */
export class TenantQuota {
  constructor(
    private readonly store: RateLimitStore,
    private readonly policy: Policy = DEFAULT_TENANT_POLICY,
    private readonly now: () => number = Date.now,
    private readonly onLimited: () => void = () => undefined,
  ) {}

  private key(tenantId: string) { return `tenant:${tenantId}`; }

  /** Seconds to wait when the institution is over its quota, otherwise 0. A failing store never blocks work. */
  async exceeded(tenantId: string): Promise<number> {
    const verdict = await this.store.peek(this.key(tenantId), this.policy, this.now()).catch(() => ({ allowed: true, retryAfterSeconds: 0 }));
    if (verdict.allowed) return 0;
    this.onLimited();
    return verdict.retryAfterSeconds;
  }

  async record(tenantId: string): Promise<void> {
    await this.store.hit(this.key(tenantId), this.policy, this.now()).catch(() => undefined);
  }
}
