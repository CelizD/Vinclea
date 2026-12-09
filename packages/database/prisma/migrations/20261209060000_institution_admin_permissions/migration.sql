BEGIN;
-- Owner decision (2026-12-09): the `institution-admin` role holds structure:manage and
-- academic-catalog:manage. New institution-admin roles (created at onboarding or invitation
-- acceptance) receive them through a trigger; existing ones are backfilled once.
-- Other roles are unchanged and custom roles stay explicit.
CREATE ROLE vinclea_role_defaults NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_role_defaults;
GRANT SELECT (id, key) ON public.permissions TO vinclea_role_defaults;
GRANT SELECT (id, tenant_id, key) ON public.roles TO vinclea_role_defaults;
GRANT SELECT, INSERT ON public.role_permissions TO vinclea_role_defaults;
CREATE POLICY role_defaults_read ON public.roles FOR SELECT TO vinclea_role_defaults USING (true);
CREATE POLICY role_defaults_read ON public.role_permissions FOR SELECT TO vinclea_role_defaults USING (true);
CREATE POLICY role_defaults_insert ON public.role_permissions FOR INSERT TO vinclea_role_defaults WITH CHECK (true);

CREATE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
ALTER FUNCTION public.grant_institution_admin_permissions() OWNER TO vinclea_role_defaults;
REVOKE ALL ON FUNCTION public.grant_institution_admin_permissions() FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE TRIGGER roles_institution_admin_permissions
AFTER INSERT ON public.roles FOR EACH ROW WHEN (NEW.key = 'institution-admin')
EXECUTE FUNCTION public.grant_institution_admin_permissions();

CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r
  JOIN public.permissions p ON p.key IN ('structure:manage', 'academic-catalog:manage')
  WHERE r.key = 'institution-admin'
  ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();
COMMIT;
