/**
 * F13: production configuration is checked before the API listens. It never prints a value: only the names of what is wrong.
 * A failure stops the process, so an unsafe deployment cannot start by accident.
 */
export function productionConfigProblems(env: Record<string, string | undefined>): string[] {
  if (env.APP_ENV !== "production") return [];
  const problems: string[] = [];
  const present = (name: string) => Boolean(env[name]?.trim());
  if (env.VINCLEA_AUTH_ENABLED !== "true") problems.push("VINCLEA_AUTH_ENABLED must be true");
  for (const name of ["VINCLEA_BROWSER_ORIGIN", "OIDC_INTROSPECTION_URL", "OIDC_ISSUER", "OIDC_AUDIENCE", "OIDC_BROWSER_CLIENT_ID", "OIDC_BROWSER_CLIENT_SECRET",
    "OIDC_INTROSPECTION_CLIENT_ID", "OIDC_INTROSPECTION_CLIENT_SECRET", "AUTH_DATABASE_URL", "RUNTIME_DATABASE_URL", "SCHEDULER_URL", "SCHEDULER_TOKEN"]) {
    if (!present(name)) problems.push(`${name} is missing`);
  }
  for (const name of ["VINCLEA_BROWSER_ORIGIN", "OIDC_INTROSPECTION_URL", "OIDC_ISSUER"]) {
    const value = env[name]?.trim();
    if (value) {
      try { if (new URL(value).protocol !== "https:") problems.push(`${name} must use https`); }
      catch { problems.push(`${name} is not a URL`); }
    }
  }
  if (present("SCHEDULER_TOKEN") && (env.SCHEDULER_TOKEN as string).trim().length < 32) problems.push("SCHEDULER_TOKEN must be at least 32 characters");
  if (present("METRICS_TOKEN") && (env.METRICS_TOKEN as string).trim().length < 32) problems.push("METRICS_TOKEN must be at least 32 characters");
  if (present("AUTH_DATABASE_URL") && env.AUTH_DATABASE_URL === env.RUNTIME_DATABASE_URL) problems.push("AUTH_DATABASE_URL and RUNTIME_DATABASE_URL must use different database roles");
  if (present("API_RATE_LIMIT_SCALE")) problems.push("API_RATE_LIMIT_SCALE is for load tests and must not be set in production");
  for (const name of ["AUTH_DATABASE_URL", "RUNTIME_DATABASE_URL"]) {
    const value = env[name]?.trim();
    if (value && /@(localhost|127\.0\.0\.1)[:/]/.test(value)) problems.push(`${name} points at the local machine`);
  }
  return problems;
}

export function assertProductionConfig(env: Record<string, string | undefined> = process.env) {
  const problems = productionConfigProblems(env);
  if (problems.length > 0) throw new Error("Unsafe production configuration: " + problems.join("; "));
}
