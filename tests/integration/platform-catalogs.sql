\set ON_ERROR_STOP on
BEGIN;
INSERT INTO public.plan_versions (id, key, name, version) VALUES
  ('00000000-0000-4000-8000-000000000031', 'fixture-plan', 'Fixture', 1),
  ('00000000-0000-4000-8000-000000000032', 'fixture-plan', 'Fixture', 2);
INSERT INTO public.plan_entitlements (plan_version_id, key, "limit") VALUES
  ('00000000-0000-4000-8000-000000000031', 'campuses', 1),
  ('00000000-0000-4000-8000-000000000032', 'campuses', NULL);
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.plan_entitlements WHERE plan_version_id = '00000000-0000-4000-8000-000000000031'
      AND key = 'campuses' AND "limit" = 1
  ) THEN
    RAISE EXCEPTION 'Plan upgrade discarded previous entitlements';
  END IF;
  BEGIN
    INSERT INTO public.plan_entitlements (plan_version_id, key, "limit")
    VALUES ('00000000-0000-4000-8000-000000000032', 'invalid', -1);
    RAISE EXCEPTION 'Negative limit accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    INSERT INTO public.plan_versions (key, name, version) VALUES ('fixture-plan', 'Duplicate', 2);
    RAISE EXCEPTION 'Duplicate version accepted';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
END $$;
SET LOCAL ROLE vinclea_runtime;
DO $$
BEGIN
  IF has_table_privilege(current_user, 'public.plan_versions', 'SELECT')
    OR has_table_privilege(current_user, 'public.plan_entitlements', 'INSERT')
  THEN
    RAISE EXCEPTION 'Institution runtime has platform catalog privileges';
  END IF;
END $$;
  RESET ROLE;
  SET LOCAL ROLE vinclea_auth;
  DO $platform_test$
  BEGIN
    IF has_table_privilege(current_user, 'public.platform_catalog_readers', 'INSERT')
      OR has_table_privilege(current_user, 'public.plan_versions', 'SELECT')
    THEN RAISE EXCEPTION 'Auth role has direct platform privileges'; END IF;
    IF public.read_platform_catalog(repeat('a', 64), 'plans', NULL, 25) IS NOT NULL THEN
      RAISE EXCEPTION 'Invalid session received platform data';
    END IF;
  END $platform_test$;
RESET ROLE;
INSERT INTO public.users (id, email_normalized, status)
VALUES ('00000000-0000-4000-8000-000000000033', 'platform-test@example.invalid', 'ACTIVE');
INSERT INTO public.platform_catalog_readers (user_id)
VALUES ('00000000-0000-4000-8000-000000000033');
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
VALUES
  (repeat('b', 64), '00000000-0000-4000-8000-000000000033', now() + interval '1 hour', true),
  (repeat('c', 64), '00000000-0000-4000-8000-000000000033', now() + interval '1 hour', false);
SET LOCAL ROLE vinclea_auth;
DO $platform_positive$
DECLARE page jsonb;
BEGIN
  IF public.read_platform_catalog(repeat('c', 64), 'plans', NULL, 1) IS NOT NULL THEN
    RAISE EXCEPTION 'Session without MFA received platform data';
  END IF;
  page := public.read_platform_catalog(repeat('b', 64), 'plans', NULL, 1);
  IF page IS NULL OR page #>> '{items,0,version}' IS DISTINCT FROM '1'
    OR page #>> '{items,0,entitlements,0,limit}' IS DISTINCT FROM '1'
    OR page->>'nextCursor' IS DISTINCT FROM '00000000-0000-4000-8000-000000000031'
  THEN RAISE EXCEPTION 'Plan page did not match fixture: %', page; END IF;
  page := public.read_platform_catalog(repeat('b', 64), 'plans', '00000000-0000-4000-8000-000000000031', 1);
  IF page IS NULL OR page #>> '{items,0,version}' IS DISTINCT FROM '2'
    OR page #> '{items,0,entitlements,0,limit}' IS DISTINCT FROM 'null'::jsonb
    OR page->>'nextCursor' IS NOT NULL
  THEN RAISE EXCEPTION 'Unlimited entitlement or last page incorrect: %', page; END IF;
END $platform_positive$;
UPDATE public.browser_sessions SET revoked_at = now() WHERE digest = repeat('b', 64);
DO $platform_revocation$
BEGIN
  IF public.read_platform_catalog(repeat('b', 64), 'plans', NULL, 1) IS NOT NULL THEN
    RAISE EXCEPTION 'Revoked session received platform data';
  END IF;
END $platform_revocation$;
RESET ROLE;
SET LOCAL ROLE vinclea_runtime;
DO $editor_privileges$
BEGIN
  IF has_function_privilege(current_user, 'public.edit_platform_institution(text,uuid,text,text)', 'EXECUTE')
    OR has_table_privilege(current_user, 'public.platform_institution_editors', 'INSERT') THEN
    RAISE EXCEPTION 'Runtime can access platform edit capability';
  END IF;
END $editor_privileges$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $editor_auth_privileges$
BEGIN
  IF has_table_privilege(current_user, 'public.platform_institution_editors', 'INSERT')
    OR has_table_privilege(current_user, 'public.platform_institution_edits', 'DELETE')
    OR has_column_privilege(current_user, 'public.tenants', 'name', 'UPDATE') THEN
    RAISE EXCEPTION 'Auth role has direct platform write privileges';
  END IF;
  IF public.edit_platform_institution(repeat('a',64), '00000000-0000-4000-8000-000000000031', 'Test', 'key')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Invalid session was not denied';
  END IF;
END $editor_auth_privileges$;
RESET ROLE;
SET LOCAL ROLE vinclea_runtime;
DO $status_privileges$
BEGIN
  IF has_function_privilege(current_user, 'public.change_platform_institution_status(text,uuid,text,text)', 'EXECUTE')
    OR has_table_privilege(current_user, 'public.platform_status_managers', 'INSERT') THEN
    RAISE EXCEPTION 'Runtime can access platform status capability';
  END IF;
END $status_privileges$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $status_auth_privileges$
BEGIN
  IF has_table_privilege(current_user, 'public.platform_status_managers', 'INSERT')
    OR has_table_privilege(current_user, 'public.platform_status_changes', 'DELETE')
    OR has_column_privilege(current_user, 'public.tenants', 'status', 'UPDATE') THEN
    RAISE EXCEPTION 'Auth role has direct platform status privileges';
  END IF;
  IF public.change_platform_institution_status(repeat('a',64), '00000000-0000-4000-8000-000000000031', 'SUSPENDED', 'key')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Invalid session was not denied';
  END IF;
END $status_auth_privileges$;
ROLLBACK;
