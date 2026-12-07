import process from "node:process";
import console from "node:console";
import { URL, pathToFileURL } from "node:url";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function keycloakIssuer(value) {
  const url = new URL(value);
  if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash ||
      !/\/realms\/[A-Za-z0-9._-]+$/.test(url.pathname) || url.href !== value) {
    throw new Error("Invalid canonical HTTPS Keycloak issuer");
  }
  return url;
}

export async function checkProvider(issuer, request = globalThis.fetch) {
  const expected = keycloakIssuer(issuer);
  const response = await request(issuer + "/.well-known/openid-configuration", {
    redirect: "error", signal: globalThis.AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error("OIDC discovery failed");
  const metadata = await response.json();
  if (metadata.issuer !== issuer ||
      !Array.isArray(metadata.response_types_supported) || !metadata.response_types_supported.includes("code") ||
      !Array.isArray(metadata.code_challenge_methods_supported) || !metadata.code_challenge_methods_supported.includes("S256") ||
      !Array.isArray(metadata.id_token_signing_alg_values_supported) || !metadata.id_token_signing_alg_values_supported.includes("RS256")) {
    throw new Error("OIDC issuer or capabilities mismatch");
  }
  for (const name of ["authorization_endpoint", "token_endpoint", "jwks_uri", "introspection_endpoint"]) {
    const endpoint = new URL(metadata[name]);
    if (endpoint.origin !== expected.origin || endpoint.username || endpoint.password ||
        endpoint.search || endpoint.hash || !endpoint.pathname.startsWith(expected.pathname + "/")) {
      throw new Error("Unexpected OIDC endpoint: " + name);
    }
  }
  const keys = await request(metadata.jwks_uri, {
    redirect: "error", signal: globalThis.AbortSignal.timeout(5000),
  });
  if (!keys.ok) throw new Error("OIDC JWKS unavailable");
  const jwks = await keys.json();
  if (!Array.isArray(jwks.keys) || !jwks.keys.some((key) =>
    key.kty === "RSA" && typeof key.kid === "string" && typeof key.n === "string" &&
    typeof key.e === "string" && (!key.use || key.use === "sig"))) {
    throw new Error("No RSA signing key in OIDC JWKS");
  }
  return { discovery: true, issuer: true, pkceS256: true, jwks: true,
    backchannelAdvertised: metadata.backchannel_logout_supported === true };
}

function userAdminUrl(issuer, subject, token) {
  const url = keycloakIssuer(issuer);
  if (!UUID.test(subject) || typeof token !== "string" || !token.trim() || /\s/.test(token)) {
    throw new Error("Invalid subject or missing operator access token");
  }
  const index = url.pathname.lastIndexOf("/realms/");
  const realm = url.pathname.slice(index + "/realms/".length);
  url.pathname = url.pathname.slice(0, index) + "/admin/realms/" + realm + "/users/" + subject;
  return url.href;
}

export async function revokeAtKeycloak(issuer, subject, token, request = globalThis.fetch) {
  const response = await request(userAdminUrl(issuer, subject, token) + "/logout", {
    method: "POST", redirect: "error", signal: globalThis.AbortSignal.timeout(10000),
    headers: { Authorization: "Bearer " + token },
  });
  if (response.status !== 204) throw new Error("Keycloak logout was not confirmed");
}

// Keycloak owns the single-use action link. Never reset or remove the MFA factor here.
export async function requestPasswordRecovery({ issuer, subject, token, lookup, request = globalThis.fetch }) {
  const url = userAdminUrl(issuer, subject, token);
  const identity = await lookup(issuer, subject);
  if (!identity || identity.status !== "ACTIVE") throw new Error("Recovery not available");
  const headers = { Authorization: "Bearer " + token };
  const account = await request(url, { headers, redirect: "error", signal: globalThis.AbortSignal.timeout(5000) });
  if (!account.ok) throw new Error("Recovery not available");
  const user = await account.json();
  if (user.id !== subject || user.enabled !== true || user.emailVerified !== true ||
      typeof user.email !== "string" || !user.email.trim()) throw new Error("Recovery not available");
  const response = await request(url + "/execute-actions-email?lifespan=900", {
    method: "PUT", redirect: "error", signal: globalThis.AbortSignal.timeout(10000),
    headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify(["UPDATE_PASSWORD"]),
  });
  if (response.status !== 204) throw new Error("Recovery email not confirmed");
  return { requested: true };
}

// The caller must be an authorized operator. No new database roles or grants.
export async function coordinatedRevocation({ issuer, subject, token, lookup, revokeLocal, request = globalThis.fetch }) {
  keycloakIssuer(issuer);
  if (!UUID.test(subject)) throw new Error("Invalid subject");
  if (!await lookup(issuer, subject)) throw new Error("No matching local identity");
  let provider = false;
  let local = false;
  // Attempt local containment even when the provider is unavailable.
  try { await revokeAtKeycloak(issuer, subject, token, request); provider = true; } catch { /* report partial failure */ }
  try { await revokeLocal(issuer, subject); local = true; } catch { /* report partial failure */ }
  return { provider, local, complete: provider && local };
}

async function main() {
  const [command, subject, confirmation] = process.argv.slice(2);
  const issuer = process.env.OIDC_ISSUER;
  if (!issuer) throw new Error("OIDC_ISSUER required");
  if (command === "check" && !subject) {
    console.log(JSON.stringify(await checkProvider(issuer)));
    return;
  }
  if (!["revoke", "recover"].includes(command) || !UUID.test(subject ?? "") || confirmation !== "--apply") {
    throw new Error("Usage: check | revoke|recover <Keycloak subject UUID> --apply");
  }
  const token = process.env.KEYCLOAK_OPERATOR_TOKEN;
  const databaseUrl = process.env.AUTH_DATABASE_URL;
  if (!token || !databaseUrl) throw new Error("Operator token and AUTH_DATABASE_URL required");
  const { default: database } = await import("../packages/database/dist/index.js");
  const client = new database.PrismaClient({ datasourceUrl: databaseUrl });
  try {
    const result = await coordinatedRevocation({
      issuer, subject, token,
      lookup: database.createIdentityLookup(client),
      revokeLocal: async (issuer, subject) => {
        // Exact issuer + subject; existing session audit uses the affected user.
        await client.$executeRaw`
          WITH revoked AS (
            UPDATE public.browser_sessions s SET revoked_at = now()
            FROM public.external_identities e
            WHERE e.issuer = ${issuer} AND e.subject = ${subject}
              AND s.user_id = e.user_id AND s.revoked_at IS NULL
            RETURNING s.user_id
          )
          INSERT INTO public.browser_session_audit (actor_user_id, action)
          SELECT user_id, 'revoked' FROM revoked
        `;
      },
    });
    console.log(JSON.stringify(result));
    if (!result.complete) {
      process.exitCode = 1;
      return;
    }
    if (command === "recover") {
      console.log(JSON.stringify(await requestPasswordRecovery({
        issuer, subject, token, lookup: database.createIdentityLookup(client),
      })));
    }
  } finally {
    await client.$disconnect();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(() => {
    // Never print provider response bodies, connection strings or credentials.
    console.error("Keycloak operation failed; check authorized configuration and retry if appropriate.");
    process.exitCode = 1;
  });
}
