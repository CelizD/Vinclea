-- Read-only post-migration check for a managed PostgreSQL such as Supabase (candidate, never run against a real Supabase project).
-- Run with the migration role:  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f scripts/supabase-check.sql
-- Every row must say ok = true. It changes nothing and prints no data from application tables.
WITH app_tables AS (
  SELECT c.oid, c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relname NOT LIKE '\_prisma%'
), api_roles AS (
  SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated', 'service_role')
)
SELECT 'every table with a tenant_id column forces RLS, except the platform tables read only through SECURITY DEFINER functions (F03 design)' AS check,
       count(*) FILTER (WHERE NOT (c.relrowsecurity AND c.relforcerowsecurity) AND c.relname <> ALL (ARRAY['platform_institution_edits','platform_status_changes','subscriptions','institution_invitations','subscription_events','subscription_payments'])) AS offenders,
       count(*) FILTER (WHERE NOT (c.relrowsecurity AND c.relforcerowsecurity) AND c.relname <> ALL (ARRAY['platform_institution_edits','platform_status_changes','subscriptions','institution_invitations','subscription_events','subscription_payments'])) = 0 AS ok
FROM app_tables t JOIN pg_class c ON c.oid = t.oid
WHERE EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = t.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
UNION ALL
SELECT 'Data API roles (anon, authenticated, service_role) hold no table privilege',
       count(*), count(*) = 0
FROM app_tables t CROSS JOIN api_roles r
WHERE has_table_privilege(r.rolname, t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
UNION ALL
SELECT 'Data API roles cannot execute application functions',
       count(*), count(*) = 0
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace CROSS JOIN api_roles r
WHERE n.nspname = 'public' AND p.prokind = 'f'
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
  AND has_function_privilege(r.rolname, p.oid, 'EXECUTE')
UNION ALL
SELECT 'application roles exist without superuser, bypassrls or login',
       count(*) FILTER (WHERE r.rolsuper OR r.rolbypassrls),
       count(*) >= 2 AND count(*) FILTER (WHERE r.rolsuper OR r.rolbypassrls) = 0
FROM pg_roles r WHERE r.rolname LIKE 'vinclea\_%'
UNION ALL
SELECT 'btree_gist extension is installed',
       0, EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'btree_gist');
