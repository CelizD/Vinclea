BEGIN;

ALTER TABLE public.users ADD COLUMN requires_mfa boolean NOT NULL DEFAULT false;
ALTER TABLE public.roles ADD COLUMN requires_mfa boolean NOT NULL DEFAULT false;
ALTER TABLE public.browser_sessions ADD COLUMN mfa_verified boolean NOT NULL DEFAULT false;

-- Only the function owner can read across institutions for this check.
CREATE ROLE vinclea_mfa_policy NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_mfa_policy;
GRANT SELECT (id, requires_mfa) ON public.users TO vinclea_mfa_policy;
GRANT SELECT (id, status) ON public.tenants TO vinclea_mfa_policy;
GRANT SELECT (id, tenant_id, user_id, status) ON public.memberships TO vinclea_mfa_policy;
GRANT SELECT (tenant_id, membership_id, role_id) ON public.membership_roles TO vinclea_mfa_policy;
GRANT SELECT (id, tenant_id, key, requires_mfa) ON public.roles TO vinclea_mfa_policy;

CREATE POLICY mfa_policy_read ON public.tenants FOR SELECT TO vinclea_mfa_policy USING (true);
CREATE POLICY mfa_policy_read ON public.memberships FOR SELECT TO vinclea_mfa_policy USING (true);
CREATE POLICY mfa_policy_read ON public.membership_roles FOR SELECT TO vinclea_mfa_policy USING (true);
CREATE POLICY mfa_policy_read ON public.roles FOR SELECT TO vinclea_mfa_policy USING (true);

CREATE FUNCTION public.user_requires_mfa(actor_id uuid) RETURNS boolean
LANGUAGE sql STABLE STRICT SECURITY DEFINER SET search_path = pg_catalog
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.users u WHERE u.id = actor_id AND u.requires_mfa
  ) OR EXISTS (
    SELECT 1
    FROM public.memberships m
    JOIN public.tenants t ON t.id = m.tenant_id AND t.status = 'ACTIVE'
    JOIN public.membership_roles mr ON mr.tenant_id = m.tenant_id AND mr.membership_id = m.id
    JOIN public.roles r ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
    WHERE m.user_id = actor_id AND m.status = 'ACTIVE'
      AND (r.requires_mfa OR r.key = 'admin')
  )
$$;
ALTER FUNCTION public.user_requires_mfa(uuid) OWNER TO vinclea_mfa_policy;
REVOKE ALL ON FUNCTION public.user_requires_mfa(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.user_requires_mfa(uuid) TO vinclea_auth;

COMMIT;
