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
ROLLBACK;
