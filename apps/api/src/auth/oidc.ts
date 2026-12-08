import type { Configuration } from "openid-client" with { "resolution-mode": "import" };
import type { createOidcTransactionStore } from "@vinclea/database";
import { newSessionSecret, sessionDigest } from "./session-policy";

export const OIDC_COOKIE = "__Host-vinclea_oidc";
export const OIDC_CALLBACK_PATH = "/api/v1/auth/session/callback";

type OidcConfig = { issuer: string; origin: string; clientId: string; clientSecret: string };

export function createBrowserOidc(
  options: OidcConfig,
  store: ReturnType<typeof createOidcTransactionStore>,
  request: typeof fetch,
) {
  const issuer = new URL(options.issuer);
  const redirect = new URL(OIDC_CALLBACK_PATH, options.origin);
  if (issuer.protocol !== "https:" || issuer.username || issuer.password || issuer.search || issuer.hash) {
    throw new Error("Invalid OIDC_ISSUER");
  }
  let pending: Promise<Configuration> | undefined;
  function configuration() {
    pending ??= import("openid-client").then((oidc) => oidc.discovery(
      issuer, options.clientId, undefined, oidc.ClientSecretBasic(options.clientSecret),
      {
        [oidc.customFetch]: request,
        timeout: 5,
        execute: [oidc.enableNonRepudiationChecks],
      },
    )).catch((error: unknown) => {
      pending = undefined;
      throw error;
    });
    return pending;
  }
  return {
    async start() {
      const { buildAuthorizationUrl, calculatePKCECodeChallenge, randomNonce, randomPKCECodeVerifier, randomState } =
        await import("openid-client");
      const config = await configuration();
      const verifier = randomPKCECodeVerifier();
      const state = randomState();
      const nonce = randomNonce();
      const secret = newSessionSecret();
      const target = buildAuthorizationUrl(config, {
        redirect_uri: redirect.href,
        scope: "openid email",
        prompt: "login",
        state,
        nonce,
        code_challenge: await calculatePKCECodeChallenge(verifier),
        code_challenge_method: "S256",
      });
      await store.save(sessionDigest(secret), { state, verifier, nonce });
      return { target, secret };
    },
    async complete(secret: string, query: string) {
      const callback = new URL(redirect);
      callback.search = query;
      const states = callback.searchParams.getAll("state");
      if (states.length !== 1 || !/^[A-Za-z0-9_-]{43}$/.test(states[0])) return null;
      const transaction = await store.consume(sessionDigest(secret), states[0]);
      if (!transaction) return null;
      const { authorizationCodeGrant } = await import("openid-client");
      const tokens = await authorizationCodeGrant(await configuration(), callback, {
        expectedState: transaction.state,
        expectedNonce: transaction.nonce,
        pkceCodeVerifier: transaction.verifier,
        idTokenExpected: true,
      });
      const claims = tokens.claims();
      if (!claims) return null;
      // Keycloak marks the executions that actually verified the password and TOTP.
      const methods: unknown = claims.amr;
      const mfaVerified = Array.isArray(methods) && methods.every((method) => typeof method === "string")
        && methods.includes("pwd") && methods.includes("otp");
      const verifiedEmail = claims.email_verified === true && typeof claims.email === "string"
        && claims.email.length <= 254 && ![...claims.email].some(char => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127) && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(claims.email)
        ? claims.email.toLowerCase() : null;
      return { token: tokens.access_token, subject: claims.sub, mfaVerified, verifiedEmail };
    },
  };
}
