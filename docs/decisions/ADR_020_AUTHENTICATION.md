# ADR 020 — Authentication integration candidate

Status: proposed, provider not selected.

Use an external OAuth/OIDC identity provider supporting RFC 7662 introspection with issuer, subject, audience and expiration claims. Configure authorization code with PKCE, account recovery and MFA for privileged users. Link user records by issuer and subject. The application stores digests for opaque local browser sessions and does not store user passwords.

The API introspects the provider access token at browser session issuance. Each protected request verifies the local session's expiry, revocation and user status in PostgreSQL. Local expiry is at most eight hours and never exceeds the provider token's expiry at issuance. Revocation or account changes at the provider require a dedicated integration to affect already issued sessions before expiry. The final revocation policy is pending provider selection.

Available for integration testing: browser authorization code flow with PKCE, browser session endpoints, trusted-origin policy, separate database credentials and a protected campus read. See [session and campus access](../phases/F02_SESSION_CAMPUS.md). Pending: provider selection, real-provider sign-in and privileged MFA, provider revocation integration, and operational verification. Successful issuance and revocation produce database audit events.
