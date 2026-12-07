import assert from "node:assert/strict";
import test from "node:test";
import { checkProvider, coordinatedRevocation, keycloakIssuer, requestPasswordRecovery } from "../../../scripts/keycloak-operations.mjs";

const issuer = "https://keycloak.example.invalid/realms/vinclea";
const subject = "11111111-1111-4111-8111-111111111111";
const metadata = {
  issuer, response_types_supported: ["code"], code_challenge_methods_supported: ["S256"],
  id_token_signing_alg_values_supported: ["RS256"],
  authorization_endpoint: issuer + "/auth", token_endpoint: issuer + "/token",
  jwks_uri: issuer + "/certs", introspection_endpoint: issuer + "/introspect",
  backchannel_logout_supported: true,
};
const ok = (body) => ({ ok: true, json: async () => body });

test("provider discovery and signing key are verified", async () => {
  const result = await checkProvider(issuer, async (url) => url.endsWith("/certs")
    ? ok({ keys: [{ kty: "RSA", kid: "test", n: "test", e: "AQAB", use: "sig" }] })
    : ok(metadata));
  assert.equal(result.jwks, true);
  assert.equal(result.pkceS256, true);
  assert.equal(result.backchannelAdvertised, true);
});

test("reject insecure issuer, mismatched issuer, missing PKCE and foreign JWKS", async () => {
  assert.throws(() => keycloakIssuer("http://keycloak.example.invalid/realms/vinclea"));
  for (const value of [
    { ...metadata, issuer: issuer + "-other" },
    { ...metadata, code_challenge_methods_supported: ["plain"] },
    { ...metadata, jwks_uri: "https://other.example.invalid/certs" },
  ]) await assert.rejects(() => checkProvider(issuer, async () => ok(value)));
  await assert.rejects(() => checkProvider(issuer, async (url) =>
    url.endsWith("/certs") ? ok({ keys: [] }) : ok(metadata)));
});

test("coordinates exact identity with provider and local revocation", async () => {
  let local = 0;
  const result = await coordinatedRevocation({
    issuer, subject, token: "fixture-token",
    lookup: async (iss, sub) => iss === issuer && sub === subject,
    revokeLocal: async (iss, sub) => { assert.equal(iss, issuer); assert.equal(sub, subject); local++; },
    request: async (url, options) => {
      assert.equal(url, "https://keycloak.example.invalid/admin/realms/vinclea/users/" + subject + "/logout");
      assert.equal(options.method, "POST");
      assert.equal(options.redirect, "error");
      return { status: 204 };
    },
  });
  assert.deepEqual(result, { provider: true, local: true, complete: true });
  assert.equal(local, 1);
});

test("unknown identity makes no changes; partial failure is not success", async () => {
  const base = { issuer, subject, token: "fixture-token" };
  await assert.rejects(() => coordinatedRevocation({
    ...base, lookup: async () => null,
    revokeLocal: async () => assert.fail("unexpected local mutation"),
    request: async () => assert.fail("unexpected provider call"),
  }));
  assert.deepEqual(await coordinatedRevocation({
    ...base, lookup: async () => true, request: async () => ({ status: 403 }), revokeLocal: async () => {},
  }), { provider: false, local: true, complete: false });
  assert.deepEqual(await coordinatedRevocation({
    ...base, lookup: async () => true, request: async () => ({ status: 204 }),
    revokeLocal: async () => { throw new Error("unavailable"); },
  }), { provider: true, local: false, complete: false });
});

test("recovery sends only a short-lived password update to a verified active account", async () => {
  let sent = 0;
  const result = await requestPasswordRecovery({
    issuer, subject, token: "fixture-token", lookup: async () => ({ status: "ACTIVE" }),
    request: async (url, options) => {
      if (url.endsWith(subject)) return ok({ id: subject, enabled: true, emailVerified: true, email: "fixture@example.invalid" });
      assert.ok(url.endsWith("/execute-actions-email?lifespan=900"));
      assert.equal(options.method, "PUT");
      assert.deepEqual(JSON.parse(options.body), ["UPDATE_PASSWORD"]);
      sent++;
      return { status: 204 };
    },
  });
  assert.deepEqual(result, { requested: true });
  assert.equal(sent, 1);
});

test("recovery rejects unverified, disabled, mismatched and suspended accounts", async () => {
  const base = { issuer, subject, token: "fixture-token", lookup: async () => ({ status: "ACTIVE" }) };
  for (const account of [
    { id: subject, enabled: true, emailVerified: false, email: "fixture@example.invalid" },
    { id: subject, enabled: false, emailVerified: true, email: "fixture@example.invalid" },
    { id: "other", enabled: true, emailVerified: true, email: "fixture@example.invalid" },
  ]) await assert.rejects(() => requestPasswordRecovery({
    ...base, request: async (url) => {
      assert.ok(url.endsWith(subject));
      return ok(account);
    },
  }));
  await assert.rejects(() => requestPasswordRecovery({
    ...base, lookup: async () => ({ status: "SUSPENDED" }),
    request: async () => assert.fail("unexpected provider request"),
  }));
});
