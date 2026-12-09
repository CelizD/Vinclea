-- Real browser-to-API end-to-end fixtures (F04 screens). Fictional data only.
-- The institution has no campus and no subscription: the first-campus grace is exercised too.
-- The browser session secret (43 characters) is a CI-only constant; only its SHA-256 is stored.
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vinclea_ci_auth') THEN
    CREATE ROLE vinclea_ci_auth LOGIN PASSWORD 'ci-only-auth' IN ROLE vinclea_auth;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vinclea_ci_runtime') THEN
    CREATE ROLE vinclea_ci_runtime LOGIN PASSWORD 'ci-only-runtime' IN ROLE vinclea_runtime;
  END IF;
END $$;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
VALUES ('00000000-0000-4000-a000-000000000001', 'real-e2e-admin@example.invalid', 'ACTIVE', false);
INSERT INTO public.tenants (id, slug, name, status, timezone)
VALUES ('00000000-0000-4000-a000-000000000002', 'real-e2e', 'Colegio E2E Real', 'ACTIVE', 'UTC');
INSERT INTO public.memberships (id, tenant_id, user_id, status)
VALUES ('00000000-0000-4000-a000-000000000003', '00000000-0000-4000-a000-000000000002', '00000000-0000-4000-a000-000000000001', 'ACTIVE');
-- The trigger on roles grants institution-admin its approved F04 permissions.
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
VALUES ('00000000-0000-4000-a000-000000000004', '00000000-0000-4000-a000-000000000002', 'institution-admin', false);
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
VALUES ('00000000-0000-4000-a000-000000000002', '00000000-0000-4000-a000-000000000003', '00000000-0000-4000-a000-000000000004');
-- The session secret is the 43-character CI constant used by the spec; only its SHA-256 digest is stored.
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
VALUES (encode(sha256(convert_to('real-e2e-session-secret-0123456789abcdefABC', 'UTF8')), 'hex'),
        '00000000-0000-4000-a000-000000000001', now() + interval '2 hours', true);
COMMIT;
