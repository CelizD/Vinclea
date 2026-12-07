# ADR 020 — Authentication integration candidate
Status: proposed, provider not selected.
Use a mature external OAuth/OIDC identity provider supporting RFC 7662 introspection with issuer, subject, audience and expiration claims. No custom password storage or token issuance. Introspection on each protected request supports revocation subject to provider guarantees; no positive cache initially. HTTPS only, timeout, fail closed. Provider must support authorization code + PKCE, recovery, MFA for privileged users, session revocation and verified identity linking by issuer+subject, never email alone.
Implemented: standalone introspection adapter and mocked negative tests.
Pending: provider selection and approval, real provider integration tests, identity mapping migration, browser session/BFF with secure cookies and CSRF, logout/revocation, privileged MFA, guards and authorization. No production authentication claim. The health endpoint remains public.
