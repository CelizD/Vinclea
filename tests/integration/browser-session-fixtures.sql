BEGIN;
CREATE ROLE vinclea_ci_auth LOGIN PASSWORD 'ci-only-auth' IN ROLE vinclea_auth;
CREATE ROLE vinclea_ci_runtime LOGIN PASSWORD 'ci-only-runtime' IN ROLE vinclea_runtime;
INSERT INTO public.users (id, email_normalized, status)
VALUES ('00000000-0000-4000-9000-000000000001', 'session-ci@example.invalid', 'ACTIVE');
INSERT INTO public.external_identities (issuer, subject, user_id)
VALUES ('https://identity.example.invalid', 'ci-subject', '00000000-0000-4000-9000-000000000001');
INSERT INTO public.tenants (id, slug, name, status, timezone) VALUES
  ('00000000-0000-4000-9000-000000000002', 'session-ci-a', 'Session CI A', 'ACTIVE', 'UTC'),
  ('00000000-0000-4000-9000-000000000003', 'session-ci-b', 'Session CI B', 'ACTIVE', 'UTC');
INSERT INTO public.campuses (id, tenant_id, code, name) VALUES
  ('00000000-0000-4000-9000-000000000004', '00000000-0000-4000-9000-000000000002', 'ONE', 'Campus One'),
  ('00000000-0000-4000-9000-000000000005', '00000000-0000-4000-9000-000000000002', 'TWO', 'Campus Two'),
  ('00000000-0000-4000-9000-000000000006', '00000000-0000-4000-9000-000000000003', 'OTHER', 'Other Campus');
INSERT INTO public.memberships (id, tenant_id, user_id, status)
VALUES ('00000000-0000-4000-9000-000000000007', '00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000001', 'ACTIVE');
INSERT INTO public.roles (id, tenant_id, key)
VALUES ('00000000-0000-4000-9000-000000000008', '00000000-0000-4000-9000-000000000002', 'ci-reader');
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
VALUES ('00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000007', '00000000-0000-4000-9000-000000000008');
INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
SELECT '00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000008', id
FROM public.permissions WHERE key = 'campus:read';
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
VALUES ('00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000007', '00000000-0000-4000-9000-000000000004');
-- The Keycloak administrator is scoped to the same campus as the reader.
INSERT INTO public.users (id, email_normalized, status)
VALUES ('00000000-0000-4000-9000-000000000009', 'admin-ci@example.invalid', 'ACTIVE');
INSERT INTO public.memberships (id, tenant_id, user_id, status)
VALUES ('00000000-0000-4000-9000-000000000010', '00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000009', 'ACTIVE');
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
VALUES ('00000000-0000-4000-9000-000000000011', '00000000-0000-4000-9000-000000000002', 'ci-admin', true);
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
VALUES ('00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000010', '00000000-0000-4000-9000-000000000011');
INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
SELECT '00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000011', id
FROM public.permissions WHERE key = 'campus:read';
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
VALUES ('00000000-0000-4000-9000-000000000002', '00000000-0000-4000-9000-000000000010', '00000000-0000-4000-9000-000000000004');
INSERT INTO public.memberships (id, tenant_id, user_id, status)
VALUES ('00000000-0000-4000-9000-000000000012', '00000000-0000-4000-9000-000000000003', '00000000-0000-4000-9000-000000000001', 'ACTIVE');
INSERT INTO public.roles (id, tenant_id, key)
VALUES ('00000000-0000-4000-9000-000000000013', '00000000-0000-4000-9000-000000000003', 'admin');
COMMIT;
