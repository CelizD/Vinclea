-- Runtime group: provision a separate LOGIN externally; never use migration credentials.
CREATE ROLE vinclea_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_runtime;
-- Global identities and permission catalog are not exposed to tenant runtime.
CREATE FUNCTION public.current_tenant_id() RETURNS uuid
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog
AS $$ SELECT NULLIF(current_setting('vinclea.tenant_id', true), '')::uuid $$;
REVOKE ALL ON FUNCTION public.current_tenant_id() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.current_tenant_id() TO vinclea_runtime;
ALTER TABLE tenants ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenants FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_scope ON tenants FOR SELECT TO vinclea_runtime USING (id = public.current_tenant_id());
GRANT SELECT ON tenants TO vinclea_runtime;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['memberships','roles','role_permissions','membership_roles','campuses','campus_grants'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY tenant_scope ON public.%I FOR SELECT TO vinclea_runtime USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('GRANT SELECT ON public.%I TO vinclea_runtime', t);
  END LOOP;
END $$;
-- Write access is deliberately withheld until operation-level authorization is implemented.
