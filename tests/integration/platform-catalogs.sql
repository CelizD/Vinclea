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
RESET ROLE;
INSERT INTO public.platform_onboarding_managers(user_id) VALUES ('00000000-0000-4000-8000-000000000033');
UPDATE public.browser_sessions SET revoked_at=NULL WHERE digest=repeat('b',64);
SET LOCAL ROLE vinclea_runtime;
DO $onboarding_privileges$
BEGIN
  IF has_function_privilege(current_user,'public.onboard_institution(text,text,text,text,text,text)','EXECUTE')
    OR has_function_privilege(current_user,'public.accept_institution_invitation(text,uuid)','EXECUTE')
    OR has_table_privilege(current_user,'public.institution_invitations','SELECT') THEN
    RAISE EXCEPTION 'Runtime can access onboarding';
  END IF;
END $onboarding_privileges$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $onboarding_test$
DECLARE result jsonb; invite_id uuid;
BEGIN
  IF has_table_privilege(current_user,'public.institution_invitations','INSERT')
    OR has_table_privilege(current_user,'public.platform_onboarding_managers','INSERT') THEN
    RAISE EXCEPTION 'Auth has direct onboarding write privilege'; END IF;
  IF public.onboard_institution(repeat('c',64),'onboard-test','Test','UTC','invite@example.invalid','key')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Non-MFA registration accepted'; END IF;
  result := public.onboard_institution(repeat('b',64),'onboard-test','Test','UTC','invite@example.invalid','key');
  IF result #>> '{institution,status}' IS DISTINCT FROM 'INVITED' THEN RAISE EXCEPTION 'Registration failed %', result; END IF;
  invite_id := (result->>'invitationId')::uuid;
  IF public.accept_institution_invitation(repeat('b',64),invite_id)->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Unverified email accepted'; END IF;
  IF public.enroll_invited_identity('https://id.example.invalid','unknown','other@example.invalid') IS NOT NULL THEN
    RAISE EXCEPTION 'Uninvited user enrolled'; END IF;
END $onboarding_test$;
RESET ROLE;
UPDATE public.institution_invitations SET created_at=now()-interval '8 days',expires_at=now()-interval '1 day' WHERE administrator_email='invite@example.invalid';
INSERT INTO public.users(id,email_normalized,status) VALUES ('00000000-0000-4000-8000-000000000034','invite@example.invalid','ACTIVE');
INSERT INTO public.browser_sessions(digest,user_id,expires_at,mfa_verified,verified_email) VALUES
  (repeat('d',64),'00000000-0000-4000-8000-000000000034',now()+interval '1 hour',true,'invite@example.invalid');
SELECT set_config('vinclea.test_invite_id',(SELECT id::text FROM public.institution_invitations WHERE administrator_email='invite@example.invalid'),true);
SET LOCAL ROLE vinclea_auth;
DO $expired$
BEGIN
  IF public.accept_institution_invitation(repeat('d',64),current_setting('vinclea.test_invite_id')::uuid)->>'outcome' <> 'conflict' THEN
    RAISE EXCEPTION 'Expired invitation accepted'; END IF;
  IF public.enroll_invited_identity('https://id.example.invalid','attacker','invite@example.invalid') IS NOT NULL THEN
    RAISE EXCEPTION 'Existing account linked by email'; END IF;
END $expired$;
RESET ROLE;
-- Plan version publication (F03): permission, MFA, validation, versioning, idempotency.
INSERT INTO public.users(id,email_normalized,status) VALUES ('00000000-0000-4000-8000-000000000035','plan-outsider@example.invalid','ACTIVE');
INSERT INTO public.browser_sessions(digest,user_id,expires_at,mfa_verified) VALUES
  (repeat('e',64),'00000000-0000-4000-8000-000000000035',now()+interval '1 hour',true);
SET LOCAL ROLE vinclea_runtime;
DO $plan_runtime$
BEGIN
  IF has_function_privilege(current_user,'public.create_platform_plan_version(text,text,text,jsonb,text)','EXECUTE')
    OR has_table_privilege(current_user,'public.platform_plan_managers','SELECT') THEN
    RAISE EXCEPTION 'Runtime can access plan publication'; END IF;
END $plan_runtime$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $plan_denied$
BEGIN
  IF has_table_privilege(current_user,'public.platform_plan_managers','INSERT')
    OR has_table_privilege(current_user,'public.plan_versions','INSERT')
    OR has_table_privilege(current_user,'public.plan_entitlements','INSERT')
    OR has_table_privilege(current_user,'public.platform_plan_creations','DELETE') THEN
    RAISE EXCEPTION 'Auth role has direct plan write privileges'; END IF;
  -- Catalog readers and unrelated users without the independent grant are denied.
  IF public.create_platform_plan_version(repeat('b',64),'p-denied','Denied','[]'::jsonb,'k0')->>'outcome' <> 'forbidden'
    OR public.create_platform_plan_version(repeat('e',64),'p-denied','Denied','[]'::jsonb,'k0')->>'outcome' <> 'forbidden'
    OR public.create_platform_plan_version(repeat('a',64),'p-denied','Denied','[]'::jsonb,'k0')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Plan publication allowed without grant'; END IF;
END $plan_denied$;
RESET ROLE;
INSERT INTO public.platform_plan_managers(user_id) VALUES ('00000000-0000-4000-8000-000000000033');
SET LOCAL ROLE vinclea_auth;
DO $plan_publish$
DECLARE result jsonb; replay jsonb; second jsonb;
BEGIN
  IF public.create_platform_plan_version(repeat('c',64),'p-new','New','[]'::jsonb,'k1')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Non-MFA session published a plan'; END IF;
  IF public.create_platform_plan_version(repeat('b',64),'p-new','New','{}'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'  ','New','[]'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[]'::jsonb,E'bad\nkey')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":-1}]'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":1.5}]'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":"3"}]'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":2147483648}]'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":1,"x":1}]'::jsonb,'k1')->>'outcome' <> 'invalid'
    OR public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":1},{"key":"a","limit":2}]'::jsonb,'k1')->>'outcome' <> 'invalid' THEN
    RAISE EXCEPTION 'Invalid plan input accepted'; END IF;
  result := public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"b","limit":null},{"key":"a","limit":2}]'::jsonb,'k1');
  IF result->>'outcome' <> 'ok' OR result #>> '{plan,version}' <> '1'
    OR result #>> '{plan,entitlements,0,key}' <> 'a' OR result #>> '{plan,entitlements,1,limit}' IS NOT NULL THEN
    RAISE EXCEPTION 'First version wrong: %', result; END IF;
  replay := public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":2},{"key":"b","limit":null}]'::jsonb,'k1');
  IF replay IS DISTINCT FROM result THEN
    RAISE EXCEPTION 'Idempotent replay changed result: %', replay; END IF;
  IF public.create_platform_plan_version(repeat('b',64),'p-new','Other name','[]'::jsonb,'k1')->>'outcome' <> 'conflict'
    OR public.create_platform_plan_version(repeat('b',64),'p-other','New','[{"key":"a","limit":2},{"key":"b","limit":null}]'::jsonb,'k1')->>'outcome' <> 'conflict' THEN
    RAISE EXCEPTION 'Key reuse with different data not rejected'; END IF;
  second := public.create_platform_plan_version(repeat('b',64),'p-new','New v2','[{"key":"a","limit":5}]'::jsonb,'k2');
  IF second #>> '{plan,version}' <> '2' OR second #>> '{plan,id}' = result #>> '{plan,id}' THEN
    RAISE EXCEPTION 'Second version wrong: %', second; END IF;
END $plan_publish$;
RESET ROLE;
DO $plan_immutable$
BEGIN
  -- Rejected and replayed requests persisted nothing: exactly versions 1 and 2 exist.
  IF (SELECT count(*) FROM public.plan_versions WHERE key = 'p-new') <> 2
    OR (SELECT name FROM public.plan_versions WHERE key = 'p-new' AND version = 1) <> 'New'
    OR (SELECT count(*) FROM public.plan_entitlements e JOIN public.plan_versions v ON v.id = e.plan_version_id
        WHERE v.key = 'p-new' AND v.version = 1) <> 2
    OR (SELECT count(*) FROM public.platform_plan_creations) <> 2 THEN
    RAISE EXCEPTION 'Earlier version changed or history missing'; END IF;
END $plan_immutable$;
UPDATE public.browser_sessions SET revoked_at = now() WHERE digest = repeat('b',64);
SET LOCAL ROLE vinclea_auth;
DO $plan_revoked$
BEGIN
  IF public.create_platform_plan_version(repeat('b',64),'p-new','New','[{"key":"a","limit":2},{"key":"b","limit":null}]'::jsonb,'k1')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Revoked session replayed plan publication'; END IF;
END $plan_revoked$;
RESET ROLE;
-- Denial audit (F03): only authenticated actors are recorded, with closed vocabularies.
SET LOCAL ROLE vinclea_runtime;
DO $denial_runtime$
BEGIN
  IF has_function_privilege(current_user,'public.record_platform_denial(text,text,uuid,text)','EXECUTE')
    OR has_table_privilege(current_user,'public.platform_denials','SELECT') THEN
    RAISE EXCEPTION 'Runtime can access the denial audit'; END IF;
END $denial_runtime$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $denial_auth$
BEGIN
  IF has_table_privilege(current_user,'public.platform_denials','SELECT')
    OR has_table_privilege(current_user,'public.platform_denials','INSERT')
    OR has_table_privilege(current_user,'public.platform_denials','DELETE')
    OR has_table_privilege(current_user,'public.platform_denials','UPDATE') THEN
    RAISE EXCEPTION 'Auth role has direct denial table access'; END IF;
  -- Unknown session: nothing recorded. Invalid vocabulary: nothing recorded.
  IF public.record_platform_denial(repeat('a',64),'plan.publish',NULL,'permission')
    OR public.record_platform_denial(repeat('e',64),'plan.delete',NULL,'permission')
    OR public.record_platform_denial(repeat('e',64),'plan.publish',NULL,'mfa_required')
    OR public.record_platform_denial(repeat('e',64),'plan.publish',NULL,E'x\ny')
    OR public.record_platform_denial(NULL,'plan.publish',NULL,'permission') THEN
    RAISE EXCEPTION 'Unauthenticated or invalid denial was recorded'; END IF;
  -- Authenticated actor without the grant: recorded once, repeats within a minute collapse.
  IF NOT public.record_platform_denial(repeat('e',64),'plan.publish',NULL,'permission')
    OR public.record_platform_denial(repeat('e',64),'plan.publish',NULL,'permission') THEN
    RAISE EXCEPTION 'Denial not recorded once'; END IF;
  -- A different target, operation or reason is a separate event.
  IF NOT public.record_platform_denial(repeat('e',64),'institution.edit','00000000-0000-4000-8000-000000000031','permission')
    OR NOT public.record_platform_denial(repeat('e',64),'plan.publish',NULL,'origin')
    OR NOT public.record_platform_denial(repeat('c',64),'plan.publish',NULL,'permission') THEN
    RAISE EXCEPTION 'Distinct denials not recorded'; END IF;
END $denial_auth$;
RESET ROLE;
UPDATE public.browser_sessions SET revoked_at = now() WHERE digest = repeat('e',64);
UPDATE public.platform_denials SET occurred_at = now() - interval '2 minutes'
  WHERE operation = 'plan.publish' AND reason = 'permission' AND actor_user_id = '00000000-0000-4000-8000-000000000035';
SET LOCAL ROLE vinclea_auth;
DO $denial_revoked$
BEGIN
  -- Revoked session is treated as unauthenticated even after the dedupe window passes.
  IF public.record_platform_denial(repeat('e',64),'plan.publish',NULL,'permission') THEN
    RAISE EXCEPTION 'Revoked session denial recorded'; END IF;
END $denial_revoked$;
RESET ROLE;
UPDATE public.browser_sessions SET revoked_at = NULL WHERE digest = repeat('e',64);
SET LOCAL ROLE vinclea_auth;
DO $denial_window$
BEGIN
  -- Once the window passes, the same denial is recorded again.
  IF NOT public.record_platform_denial(repeat('e',64),'plan.publish',NULL,'permission') THEN
    RAISE EXCEPTION 'Denial after window not recorded'; END IF;
END $denial_window$;
RESET ROLE;
DO $denial_rows$
BEGIN
  IF (SELECT count(*) FROM public.platform_denials) <> 5
    OR (SELECT reason FROM public.platform_denials WHERE actor_user_id = '00000000-0000-4000-8000-000000000033') <> 'mfa_required'
    OR NOT EXISTS (SELECT 1 FROM public.platform_denials WHERE operation = 'institution.edit'
        AND target_id = '00000000-0000-4000-8000-000000000031' AND reason = 'permission')
    OR NOT EXISTS (SELECT 1 FROM public.platform_denials WHERE reason = 'origin') THEN
    RAISE EXCEPTION 'Denial rows do not match: %', (SELECT jsonb_agg(to_jsonb(d)) FROM public.platform_denials d); END IF;
END $denial_rows$;
ROLLBACK;
