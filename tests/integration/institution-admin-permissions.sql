\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE t uuid := gen_random_uuid(); admin_role uuid := gen_random_uuid(); other_role uuid := gen_random_uuid(); n integer; keys text;
BEGIN
  INSERT INTO public.tenants (id, slug, name, timezone) VALUES (t, 'admin-defaults', 'Defaults', 'UTC');
  INSERT INTO public.roles (id, tenant_id, key, requires_mfa) VALUES (admin_role, t, 'institution-admin', true);
  INSERT INTO public.roles (id, tenant_id, key) VALUES (other_role, t, 'teacher');
  SELECT string_agg(p.key, ',' ORDER BY p.key) INTO keys FROM public.role_permissions rp
    JOIN public.permissions p ON p.id = rp.permission_id WHERE rp.tenant_id = t AND rp.role_id = admin_role;
  IF keys <> 'academic-catalog:manage,academic-planning:manage,campus:manage,institution:export,portal:manage,schedule:view,scheduling:manage,scheduling:publish,spaces:manage,structure:audit,structure:manage,subscription:view' THEN RAISE EXCEPTION 'institution-admin permissions: %', keys; END IF;
  SELECT count(*) INTO n FROM public.role_permissions WHERE tenant_id = t AND role_id = other_role;
  IF n <> 0 THEN RAISE EXCEPTION 'other roles must not receive structure permissions'; END IF;
  -- Only these eleven rights; nothing else (for example campus:read) is granted implicitly.
  SELECT count(*) INTO n FROM public.role_permissions WHERE tenant_id = t AND role_id = admin_role;
  IF n <> 12 THEN RAISE EXCEPTION 'unexpected permission count %', n; END IF;
END $$;
-- The runtime and auth roles cannot run the trigger function directly.
SET LOCAL ROLE vinclea_auth;
DO $$ BEGIN
  BEGIN PERFORM public.grant_institution_admin_permissions(); RAISE EXCEPTION 'auth ran trigger function';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;
