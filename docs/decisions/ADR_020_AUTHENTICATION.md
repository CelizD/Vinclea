# ADR 020 — Authentication integration candidate

Status: proposed, provider not selected.

Use an external OAuth/OIDC identity provider supporting RFC 7662 introspection with issuer, subject, audience and expiration claims. Configure authorization code with PKCE, account recovery and MFA for privileged users. Link user records by issuer and subject. The application stores digests for opaque local browser sessions and does not store user passwords.

The API introspects the provider access token at browser session issuance. Each protected request verifies the local session's expiry, revocation and user status in PostgreSQL. Local expiry is at most eight hours and never exceeds the provider token's expiry at issuance. Revocation or account changes at the provider require a dedicated integration to affect already issued sessions before expiry. The final revocation policy is pending provider selection.

Keycloak is the candidate exercised by F02.01. Its browser flow challenges the provider-side privileged role with TOTP and publishes the password and OTP authentication method references (`amr`) in the ID token. The API validates the token signature and OIDC claims, matches the subject to the introspected access token, and records the verified authentication level in PostgreSQL. Local privilege assignments decide whether that level is sufficient at session issuance and on protected requests. Session issuance and revocation produce database audit events.

See [session and campus access](../phases/F02_SESSION_CAMPUS.md) for configuration and test evidence. Formal provider selection, account recovery, provider revocation integration, and operational verification remain pending.
