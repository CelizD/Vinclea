import { describe, expect, it } from "vitest";
import { assertProductionConfig, productionConfigProblems } from "../../apps/api/src/config";
import { Metrics } from "../../apps/api/src/security/metrics";

const good = {
  APP_ENV: "production", VINCLEA_AUTH_ENABLED: "true", VINCLEA_BROWSER_ORIGIN: "https://app.example.test", OIDC_INTROSPECTION_URL: "https://id.example.test/introspect",
  OIDC_ISSUER: "https://id.example.test", OIDC_AUDIENCE: "vinclea", OIDC_BROWSER_CLIENT_ID: "c", OIDC_BROWSER_CLIENT_SECRET: "s", OIDC_INTROSPECTION_CLIENT_ID: "i",
  OIDC_INTROSPECTION_CLIENT_SECRET: "s", AUTH_DATABASE_URL: "postgresql://auth:p@db.internal:5432/v", RUNTIME_DATABASE_URL: "postgresql://rt:p@db.internal:5432/v",
  SCHEDULER_URL: "http://scheduler.internal:8000", SCHEDULER_TOKEN: "t".repeat(40),
};

describe("F13 production configuration", () => {
  it("is not enforced outside production", () => {
    expect(productionConfigProblems({})).toEqual([]);
    expect(productionConfigProblems({ APP_ENV: "development" })).toEqual([]);
  });
  it("accepts a complete, safe production configuration", () => {
    expect(productionConfigProblems(good)).toEqual([]);
    expect(() => assertProductionConfig(good)).not.toThrow();
  });
  it("names what is wrong without printing any value", () => {
    const secretLike = "SUPERSECRETVALUE-1234567890-ABCDEFGHIJKLMNOP";
    const bad = { ...good, VINCLEA_AUTH_ENABLED: "false", VINCLEA_BROWSER_ORIGIN: "http://app.example.test", SCHEDULER_TOKEN: secretLike.slice(0, 10), METRICS_TOKEN: "short",
      RUNTIME_DATABASE_URL: good.AUTH_DATABASE_URL, API_RATE_LIMIT_SCALE: "1000", OIDC_ISSUER: "" };
    const problems = productionConfigProblems(bad);
    for (const expected of ["VINCLEA_AUTH_ENABLED must be true", "VINCLEA_BROWSER_ORIGIN must use https", "SCHEDULER_TOKEN must be at least 32 characters",
      "METRICS_TOKEN must be at least 32 characters", "AUTH_DATABASE_URL and RUNTIME_DATABASE_URL must use different database roles",
      "API_RATE_LIMIT_SCALE is for load tests and must not be set in production", "OIDC_ISSUER is missing"]) expect(problems).toContain(expected);
    expect(() => assertProductionConfig(bad)).toThrow(/Unsafe production configuration/);
    try { assertProductionConfig({ ...bad, SCHEDULER_TOKEN: secretLike.slice(0, 10) }); } catch (error) { expect(String(error)).not.toContain(secretLike.slice(0, 10)); expect(String(error)).not.toContain("p@db"); }
  });
  it("refuses local database hosts and unparseable URLs in production", () => {
    expect(productionConfigProblems({ ...good, AUTH_DATABASE_URL: "postgresql://a:p@127.0.0.1:5432/v" })).toContain("AUTH_DATABASE_URL points at the local machine");
    expect(productionConfigProblems({ ...good, OIDC_INTROSPECTION_URL: "not a url" })).toContain("OIDC_INTROSPECTION_URL is not a URL");
  });
});

describe("F13 metrics", () => {
  it("renders counters, histograms and the limiter without identifiers", () => {
    const metrics = new Metrics();
    metrics.record("GET", "/api/v1/public/schedules/:token", 404, 12);
    metrics.record("GET", "/api/v1/public/schedules/:token", 200, 700);
    metrics.record("POST", 'unmatched"\n', 500, 3);
    metrics.rateLimited("public");
    metrics.storeFallback();
    metrics.storeFallback();
    const text = metrics.render(Date.now() + 5000);
    expect(text).toContain('vinclea_http_requests_total{method="GET",route="/api/v1/public/schedules/:token",status="4xx"} 1');
    expect(text).toContain('vinclea_http_requests_total{method="GET",route="/api/v1/public/schedules/:token",status="2xx"} 1');
    expect(text).toContain('vinclea_http_request_duration_ms_bucket{method="GET",route="/api/v1/public/schedules/:token",le="25"} 1');
    expect(text).toContain('vinclea_http_request_duration_ms_bucket{method="GET",route="/api/v1/public/schedules/:token",le="+Inf"} 2');
    expect(text).toContain('vinclea_rate_limited_total{policy="public"} 1');
    expect(text).toContain("vinclea_rate_limit_store_fallbacks_total 2");
    expect(text).toMatch(/vinclea_process_uptime_seconds [0-9]+/);
    // A hostile label cannot break the exposition format.
    expect(text).not.toContain('unmatched"');
    expect(text.split("\n").every((line) => line === "" || line.startsWith("#") || line.startsWith("vinclea_"))).toBe(true);
  });
});
