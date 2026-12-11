/** F13: minimal Prometheus-style registry. Labels are route patterns and status classes only: no identifiers, tenants, users or secrets. */
const BUCKETS_MS = [5, 25, 100, 500, 2000, 10000];

type Series = { count: number; sumMs: number; buckets: number[] };

export class Metrics {
  private readonly requests = new Map<string, number>();
  private readonly durations = new Map<string, Series>();
  private readonly limited = new Map<string, number>();
  private storeFallbacks = 0;
  private readonly started = Date.now();

  record(method: string, route: string, status: number, ms: number) {
    const requestKey = `${method}\u0000${route}\u0000${Math.floor(status / 100)}xx`;
    this.requests.set(requestKey, (this.requests.get(requestKey) ?? 0) + 1);
    const durationKey = `${method}\u0000${route}`;
    const series = this.durations.get(durationKey) ?? { count: 0, sumMs: 0, buckets: BUCKETS_MS.map(() => 0) };
    series.count += 1; series.sumMs += ms;
    BUCKETS_MS.forEach((limit, index) => { if (ms <= limit) series.buckets[index] += 1; });
    this.durations.set(durationKey, series);
  }

  /** The shared limiter store failed and the local limiter judged the request instead. */
  storeFallback() { this.storeFallbacks += 1; }

  rateLimited(policy: string) { this.limited.set(policy, (this.limited.get(policy) ?? 0) + 1); }

  render(now = Date.now()): string {
    const label = (value: string) => value.replace(/[\\"\n]/g, "_");
    const lines: string[] = [
      "# HELP vinclea_http_requests_total HTTP requests by route pattern and status class.", "# TYPE vinclea_http_requests_total counter",
    ];
    for (const [key, value] of [...this.requests].sort()) {
      const [method, route, klass] = key.split("\u0000");
      lines.push(`vinclea_http_requests_total{method="${label(method)}",route="${label(route)}",status="${klass}"} ${value}`);
    }
    lines.push("# HELP vinclea_http_request_duration_ms Request duration in milliseconds.", "# TYPE vinclea_http_request_duration_ms histogram");
    for (const [key, series] of [...this.durations].sort()) {
      const [method, route] = key.split("\u0000");
      const base = `method="${label(method)}",route="${label(route)}"`;
      BUCKETS_MS.forEach((limit, index) => lines.push(`vinclea_http_request_duration_ms_bucket{${base},le="${limit}"} ${series.buckets[index]}`));
      lines.push(`vinclea_http_request_duration_ms_bucket{${base},le="+Inf"} ${series.count}`);
      lines.push(`vinclea_http_request_duration_ms_sum{${base}} ${series.sumMs}`, `vinclea_http_request_duration_ms_count{${base}} ${series.count}`);
    }
    lines.push("# HELP vinclea_rate_limited_total Requests refused by the rate limiter.", "# TYPE vinclea_rate_limited_total counter");
    for (const [policy, value] of [...this.limited].sort()) lines.push(`vinclea_rate_limited_total{policy="${label(policy)}"} ${value}`);
    lines.push("# HELP vinclea_rate_limit_store_fallbacks_total Requests judged locally because the shared limiter store failed.", "# TYPE vinclea_rate_limit_store_fallbacks_total counter",
      `vinclea_rate_limit_store_fallbacks_total ${this.storeFallbacks}`);
    lines.push("# HELP vinclea_process_uptime_seconds Seconds since the API process started.", "# TYPE vinclea_process_uptime_seconds gauge",
      `vinclea_process_uptime_seconds ${Math.floor((now - this.started) / 1000)}`);
    return lines.join("\n") + "\n";
  }
}
