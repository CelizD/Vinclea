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
    OR has_function_privilege(current_user,'public.manage_institution_invitation(text,uuid,text,text)','EXECUTE')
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
DO $lifecycle$
DECLARE original uuid := current_setting('vinclea.test_invite_id')::uuid; result jsonb; renewed uuid;
BEGIN
  IF has_table_privilege(current_user,'public.institution_invitation_actions','INSERT')
    OR has_column_privilege(current_user,'public.institution_invitations','revoked_at','UPDATE')
  THEN RAISE EXCEPTION 'Auth has direct lifecycle write privileges'; END IF;
  IF public.manage_institution_invitation(repeat('c',64),original,'reissue','rotate')->>'outcome' <> 'forbidden'
    OR public.manage_institution_invitation(repeat('d',64),original,'revoke','revoke')->>'outcome' <> 'forbidden'
  THEN RAISE EXCEPTION 'Lifecycle authorization failed'; END IF;
  result := public.manage_institution_invitation(repeat('b',64),original,'reissue','rotate');
  renewed := (result->>'invitationId')::uuid;
  IF result->>'outcome' IS DISTINCT FROM 'ok' OR renewed IS NULL OR renewed=original THEN
    RAISE EXCEPTION 'Expired invitation not replaced: %',result; END IF;
  IF public.accept_institution_invitation(repeat('d',64),original)->>'outcome' <> 'conflict' THEN
    RAISE EXCEPTION 'Replaced invitation accepted'; END IF;
  IF public.manage_institution_invitation(repeat('b',64),renewed,'revoke','cancel')->>'outcome' <> 'ok' THEN
    RAISE EXCEPTION 'Revocation failed'; END IF;
  IF public.accept_institution_invitation(repeat('d',64),renewed)->>'outcome' <> 'conflict' THEN
    RAISE EXCEPTION 'Revoked invitation accepted'; END IF;
END $lifecycle$;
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
-- Manual plan assignment (F03): independent grant, MFA, one current subscription, idempotency.
UPDATE public.browser_sessions SET revoked_at = NULL WHERE digest = repeat('b',64);
INSERT INTO public.tenants (id, slug, name, status, timezone) VALUES
  ('00000000-0000-4000-8000-000000000041', 'sub-a', 'Sub A', 'ACTIVE', 'UTC'),
  ('00000000-0000-4000-8000-000000000042', 'sub-b', 'Sub B', 'INVITED', 'UTC');
SET LOCAL ROLE vinclea_runtime;
DO $sub_runtime$
BEGIN
  IF has_function_privilege(current_user,'public.create_platform_subscription(text,uuid,uuid,date,date,text)','EXECUTE')
    OR has_function_privilege(current_user,'public.read_platform_subscriptions(text,uuid,integer)','EXECUTE')
    OR has_table_privilege(current_user,'public.subscriptions','SELECT') THEN
    RAISE EXCEPTION 'Runtime can access subscriptions'; END IF;
END $sub_runtime$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $sub_denied$
BEGIN
  IF has_table_privilege(current_user,'public.subscriptions','SELECT') OR has_table_privilege(current_user,'public.subscriptions','INSERT')
    OR has_table_privilege(current_user,'public.subscriptions','UPDATE') OR has_table_privilege(current_user,'public.platform_subscription_managers','INSERT')
    OR has_table_privilege(current_user,'public.platform_subscription_creations','DELETE') THEN
    RAISE EXCEPTION 'Auth role has direct subscription privileges'; END IF;
  -- A catalog reader, a non-MFA session, an outsider and an unknown session are all denied.
  IF public.create_platform_subscription(repeat('b',64),'00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000031','2027-01-01','2027-02-01','s0')->>'outcome' <> 'forbidden'
    OR public.create_platform_subscription(repeat('e',64),'00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000031','2027-01-01','2027-02-01','s0')->>'outcome' <> 'forbidden'
    OR public.create_platform_subscription(repeat('a',64),'00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000031','2027-01-01','2027-02-01','s0')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Subscription created without grant'; END IF;
END $sub_denied$;
RESET ROLE;
INSERT INTO public.platform_subscription_managers(user_id) VALUES ('00000000-0000-4000-8000-000000000033');
SET LOCAL ROLE vinclea_auth;
DO $sub_create$
DECLARE result jsonb; replay jsonb; t_a constant uuid := '00000000-0000-4000-8000-000000000041'; t_b constant uuid := '00000000-0000-4000-8000-000000000042'; plan constant uuid := '00000000-0000-4000-8000-000000000031';
BEGIN
  IF public.create_platform_subscription(repeat('c',64),t_a,plan,'2027-01-01','2027-02-01','s1')->>'outcome' <> 'forbidden' THEN
    RAISE EXCEPTION 'Non-MFA session created a subscription'; END IF;
  IF public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-02-01','2027-02-01','s1')->>'outcome' <> 'invalid'
    OR public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-03-01','2027-02-01','s1')->>'outcome' <> 'invalid'
    OR public.create_platform_subscription(repeat('b',64),t_a,plan,'1999-12-31','2027-02-01','s1')->>'outcome' <> 'invalid'
    OR public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-01-01','2201-01-01','s1')->>'outcome' <> 'invalid'
    OR public.create_platform_subscription(repeat('b',64),NULL,plan,'2027-01-01','2027-02-01','s1')->>'outcome' <> 'invalid'
    OR public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-01-01','2027-02-01',E'bad\nkey')->>'outcome' <> 'invalid' THEN
    RAISE EXCEPTION 'Invalid subscription input accepted'; END IF;
  IF public.create_platform_subscription(repeat('b',64),'00000000-0000-4000-8000-0000000000ff',plan,'2027-01-01','2027-02-01','s1')->>'outcome' <> 'missing'
    OR public.create_platform_subscription(repeat('b',64),t_a,'00000000-0000-4000-8000-0000000000ff','2027-01-01','2027-02-01','s1')->>'outcome' <> 'missing' THEN
    RAISE EXCEPTION 'Unknown institution or plan not rejected'; END IF;
  result := public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-01-01','2027-02-01','s1');
  IF result->>'outcome' <> 'ok' OR result #>> '{subscription,status}' <> 'pending_activation'
    OR result #>> '{subscription,institutionId}' <> t_a::text OR result #>> '{subscription,planVersionId}' <> plan::text
    OR result #>> '{subscription,periodStart}' <> '2027-01-01' OR result #>> '{subscription,periodEnd}' <> '2027-02-01' THEN
    RAISE EXCEPTION 'Subscription wrong: %', result; END IF;
  replay := public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-01-01','2027-02-01','s1');
  IF replay IS DISTINCT FROM result THEN RAISE EXCEPTION 'Replay changed result: %', replay; END IF;
  -- Same key with other data conflicts; another key for an institution that already has one conflicts.
  IF public.create_platform_subscription(repeat('b',64),t_a,plan,'2027-01-01','2027-03-01','s1')->>'outcome' <> 'conflict'
    OR public.create_platform_subscription(repeat('b',64),t_b,plan,'2027-01-01','2027-02-01','s1')->>'outcome' <> 'conflict'
    OR public.create_platform_subscription(repeat('b',64),t_a,'00000000-0000-4000-8000-000000000032','2027-02-01','2027-03-01','s2')->>'outcome' <> 'conflict' THEN
    RAISE EXCEPTION 'Duplicate or reused-key subscription not rejected'; END IF;
  -- Another institution (even if not yet active) can use the same plan version.
  IF public.create_platform_subscription(repeat('b',64),t_b,plan,'2027-01-01','2027-02-01','s3') #>> '{subscription,status}' <> 'pending_activation' THEN
    RAISE EXCEPTION 'Second institution subscription failed'; END IF;
END $sub_create$;
RESET ROLE;
DO $sub_rows$
BEGIN
  IF (SELECT count(*) FROM public.subscriptions) <> 2 OR (SELECT count(*) FROM public.platform_subscription_creations) <> 2 THEN
    RAISE EXCEPTION 'Rejected requests persisted data'; END IF;
  BEGIN
    INSERT INTO public.subscriptions (tenant_id, plan_version_id, status, period_start, period_end)
      VALUES ('00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000032','active','2027-02-01','2027-03-01');
    RAISE EXCEPTION 'Second current subscription accepted by the table';
  EXCEPTION WHEN unique_violation THEN NULL; END;
END $sub_rows$;
-- A cancelled subscription no longer blocks a new one.
UPDATE public.subscriptions SET status = 'cancelled', cancelled_at = now() WHERE tenant_id = '00000000-0000-4000-8000-000000000041';
SET LOCAL ROLE vinclea_auth;
DO $sub_after_cancel$
BEGIN
  IF public.create_platform_subscription(repeat('b',64),'00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000032','2027-02-01','2027-03-01','s2') #>> '{subscription,status}' <> 'pending_activation' THEN
    RAISE EXCEPTION 'Subscription after cancellation failed'; END IF;
END $sub_after_cancel$;
-- Listing: reader grant + MFA required, paginated, never exposes unauthenticated callers.
DO $sub_read$
DECLARE page jsonb; nxt jsonb;
BEGIN
  IF public.read_platform_subscriptions(repeat('e',64),NULL,10) IS NOT NULL
    OR public.read_platform_subscriptions(repeat('c',64),NULL,10) IS NOT NULL
    OR public.read_platform_subscriptions(repeat('a',64),NULL,10) IS NOT NULL THEN
    RAISE EXCEPTION 'Subscriptions listed without reader permission or MFA'; END IF;
  page := public.read_platform_subscriptions(repeat('b',64),NULL,3);
  IF jsonb_array_length(page->'items') <> 3 OR page->>'nextCursor' IS NOT NULL THEN RAISE EXCEPTION 'Unexpected page %', page; END IF;
  page := public.read_platform_subscriptions(repeat('b',64),NULL,1);
  nxt := public.read_platform_subscriptions(repeat('b',64),(page->>'nextCursor')::uuid,1);
  IF jsonb_array_length(page->'items') <> 1 OR page->>'nextCursor' IS NULL OR jsonb_array_length(nxt->'items') <> 1
    OR nxt->'items'->0->>'id' = page->'items'->0->>'id' THEN RAISE EXCEPTION 'Pagination failed % %', page, nxt; END IF;
  BEGIN
    PERFORM public.read_platform_subscriptions(repeat('b',64),NULL,101);
    RAISE EXCEPTION 'Oversized page accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- Denial audit accepts the new operations.
  IF NOT public.record_platform_denial(repeat('e',64),'subscription.create',NULL,'permission')
    OR NOT public.record_platform_denial(repeat('e',64),'subscription.read',NULL,'permission') THEN
    RAISE EXCEPTION 'Subscription denials not auditable'; END IF;
END $sub_read$;
RESET ROLE;
UPDATE public.browser_sessions SET revoked_at = now() WHERE digest = repeat('b',64);
SET LOCAL ROLE vinclea_auth;
DO $sub_revoked$
BEGIN
  IF public.create_platform_subscription(repeat('b',64),'00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000031','2027-01-01','2027-02-01','s1')->>'outcome' <> 'forbidden'
    OR public.read_platform_subscriptions(repeat('b',64),NULL,10) IS NOT NULL THEN
    RAISE EXCEPTION 'Revoked session used subscriptions'; END IF;
END $sub_revoked$;
RESET ROLE;
-- Audit read (F03): independent grant, MFA, no sensitive data, complete keyset pagination.
UPDATE public.browser_sessions SET revoked_at = NULL WHERE digest = repeat('b',64);
SET LOCAL ROLE vinclea_runtime;
DO $audit_runtime$
BEGIN
  IF has_function_privilege(current_user,'public.read_platform_audit(text,timestamptz,text,integer)','EXECUTE')
    OR has_table_privilege(current_user,'public.platform_audit_readers','SELECT') THEN
    RAISE EXCEPTION 'Runtime can read the platform audit'; END IF;
END $audit_runtime$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $audit_denied$
BEGIN
  IF has_table_privilege(current_user,'public.platform_audit_readers','INSERT')
    OR has_table_privilege(current_user,'public.platform_plan_creations','SELECT')
    OR has_table_privilege(current_user,'public.platform_denials','SELECT') THEN
    RAISE EXCEPTION 'Auth role can read audit sources directly'; END IF;
  -- A catalog reader or subscription manager is not an audit reader; neither is a non-MFA or unknown session.
  IF public.read_platform_audit(repeat('b',64),NULL,NULL,10) IS NOT NULL
    OR public.read_platform_audit(repeat('c',64),NULL,NULL,10) IS NOT NULL
    OR public.read_platform_audit(repeat('e',64),NULL,NULL,10) IS NOT NULL
    OR public.read_platform_audit(repeat('a',64),NULL,NULL,10) IS NOT NULL THEN
    RAISE EXCEPTION 'Audit readable without grant'; END IF;
  IF NOT public.record_platform_denial(repeat('e',64),'audit.read',NULL,'permission') THEN
    RAISE EXCEPTION 'Audit read denial not recorded'; END IF;
END $audit_denied$;
RESET ROLE;
INSERT INTO public.platform_audit_readers(user_id) VALUES ('00000000-0000-4000-8000-000000000033');
-- A reissue: the first invitation of a tenant is revoked and superseded by a new one, with its action record.
DO $audit_reissue_setup$
DECLARE first_invitation uuid; second_invitation uuid := gen_random_uuid();
BEGIN
  -- Earlier lifecycle tests may already have reissued an invitation; create one only if none exists.
  IF EXISTS (SELECT 1 FROM public.institution_invitation_actions WHERE action = 'reissue') THEN
    PERFORM set_config('vinclea.test_reissued', (SELECT invitation_id::text FROM public.institution_invitation_actions WHERE action = 'reissue' ORDER BY created_at LIMIT 1), true);
    RETURN;
  END IF;
  SELECT id INTO first_invitation FROM public.institution_invitations WHERE administrator_email = 'invite@example.invalid' AND supersedes_id IS NULL;
  IF first_invitation IS NULL THEN RAISE EXCEPTION 'Fixture invitation missing'; END IF;
  UPDATE public.institution_invitations SET revoked_at = now(), revoked_by = '00000000-0000-4000-8000-000000000033' WHERE id = first_invitation;
  INSERT INTO public.institution_invitations (id, tenant_id, created_by, administrator_email, idempotency_key, requested, result, expires_at, supersedes_id)
    SELECT second_invitation, tenant_id, '00000000-0000-4000-8000-000000000033', administrator_email, 'reissue-secret-key', requested, result, now() + interval '7 days', first_invitation
    FROM public.institution_invitations WHERE id = first_invitation;
  INSERT INTO public.institution_invitation_actions (actor_id, request_key, invitation_id, action, result)
    VALUES ('00000000-0000-4000-8000-000000000033', 'reissue-secret-key', second_invitation, 'reissue', '{}'::jsonb);
  PERFORM set_config('vinclea.test_reissued', second_invitation::text, true);
END $audit_reissue_setup$;
SELECT set_config('vinclea.test_onboard_count', (SELECT count(*) FROM public.institution_invitations WHERE supersedes_id IS NULL)::text, true);
SET LOCAL ROLE vinclea_auth;
DO $audit_read$
DECLARE everything jsonb; page jsonb; seen text[] := '{}'; whole text[]; cursor_text text; at_value timestamptz; id_value text; total integer;
BEGIN
  IF public.read_platform_audit(repeat('c',64),NULL,NULL,10) IS NOT NULL THEN
    RAISE EXCEPTION 'Non-MFA session read the audit'; END IF;
  BEGIN PERFORM public.read_platform_audit(repeat('b',64),NULL,NULL,101); RAISE EXCEPTION 'Oversized page accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM public.read_platform_audit(repeat('b',64),now(),NULL,10); RAISE EXCEPTION 'Half cursor accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  everything := public.read_platform_audit(repeat('b',64),NULL,NULL,100);
  total := jsonb_array_length(everything->'items');
  IF total < 6 OR everything->>'nextCursor' IS NOT NULL THEN RAISE EXCEPTION 'Unexpected audit %', everything; END IF;
  -- A reissue is its own action, targets the new invitation, and is not counted as another onboarding.
  IF (SELECT count(*) FROM jsonb_array_elements(everything->'items') i WHERE i->>'operation' = 'institution.onboard') <>
     current_setting('vinclea.test_onboard_count')::bigint THEN
    RAISE EXCEPTION 'Reissued invitation counted as onboarding: %', everything; END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(everything->'items') i WHERE i->>'operation' = 'invitation.reissue'
      AND i->>'outcome' = 'applied' AND i->>'targetId' = current_setting('vinclea.test_reissued')) THEN
    RAISE EXCEPTION 'Reissue missing from audit: %', everything; END IF;
  IF position('reissue-secret-key' in everything::text) > 0 OR everything::text ~ 'invitation\.(reissue|revoke):[0-9a-f-]{36}:[^0-9a-f"]' THEN
    RAISE EXCEPTION 'Audit leaks an invitation request key'; END IF;
  -- Applied actions and denials both appear; sensitive values never do.
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(everything->'items') i WHERE i->>'operation' = 'plan.publish' AND i->>'outcome' = 'applied')
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(everything->'items') i WHERE i->>'operation' = 'subscription.create' AND i->>'outcome' = 'applied')
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(everything->'items') i WHERE i->>'operation' = 'institution.onboard' AND i->>'outcome' = 'applied')
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(everything->'items') i WHERE i->>'outcome' = 'denied:permission')
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(everything->'items') i WHERE i->>'operation' = 'audit.read') THEN
    RAISE EXCEPTION 'Audit is missing expected events: %', everything; END IF;
  IF everything::text LIKE '%invite@example.invalid%' OR everything::text ~ '"id": "[a-z.]+:[0-9a-f-]{36}:(k1|s1|k2|s2|s3)"' THEN
    RAISE EXCEPTION 'Audit leaks e-mail or idempotency keys'; END IF;
  SELECT array_agg(i->>'id' ORDER BY ord) INTO whole FROM jsonb_array_elements(everything->'items') WITH ORDINALITY AS t(i, ord);
  IF (SELECT count(DISTINCT x) FROM unnest(whole) x) <> total THEN RAISE EXCEPTION 'Duplicate event ids'; END IF;
  IF EXISTS (SELECT 1 FROM (SELECT i->>'occurredAt' AS at, lag(i->>'occurredAt') OVER (ORDER BY ord) AS previous
      FROM jsonb_array_elements(everything->'items') WITH ORDINALITY AS t(i, ord)) x WHERE previous IS NOT NULL AND at > previous) THEN
    RAISE EXCEPTION 'Audit is not newest first'; END IF;
  -- Walk the whole log two events at a time: same events, same order, no duplicates or gaps.
  at_value := NULL; id_value := NULL;
  LOOP
    page := public.read_platform_audit(repeat('b',64),at_value,id_value,2);
    seen := seen || ARRAY(SELECT i->>'id' FROM jsonb_array_elements(page->'items') WITH ORDINALITY AS t(i, ord) ORDER BY ord);
    cursor_text := page->>'nextCursor';
    EXIT WHEN cursor_text IS NULL;
    at_value := split_part(cursor_text, '|', 1)::timestamptz;
    id_value := substr(cursor_text, position('|' in cursor_text) + 1);
  END LOOP;
  IF seen IS DISTINCT FROM whole THEN RAISE EXCEPTION 'Paginated audit differs: % vs %', seen, whole; END IF;
END $audit_read$;
RESET ROLE;
UPDATE public.browser_sessions SET revoked_at = now() WHERE digest = repeat('b',64);
SET LOCAL ROLE vinclea_auth;
DO $audit_revoked$
BEGIN
  IF public.read_platform_audit(repeat('b',64),NULL,NULL,10) IS NOT NULL THEN RAISE EXCEPTION 'Revoked session read the audit'; END IF;
END $audit_revoked$;
RESET ROLE;
-- Entitlement verification (BR-18): only trial/active grant, only for the session's own institution.
SET LOCAL ROLE vinclea_auth;
DO $entitlement_auth$
BEGIN
  IF has_function_privilege(current_user,'public.resolve_tenant_entitlement(uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'Auth role can resolve entitlements'; END IF;
END $entitlement_auth$;
RESET ROLE;
SET LOCAL ROLE vinclea_runtime;
DO $entitlement_runtime$
BEGIN
  IF has_table_privilege(current_user,'public.subscriptions','SELECT') OR has_table_privilege(current_user,'public.plan_entitlements','SELECT') THEN
    RAISE EXCEPTION 'Runtime can read commercial tables directly'; END IF;
  PERFORM set_config('vinclea.tenant_id','00000000-0000-4000-8000-000000000041',true);
  -- pending_activation (set by manual assignment) grants nothing.
  IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041','campuses') <>
     '{"granted": false, "reason": "status_not_entitled", "limit": null}'::jsonb THEN
    RAISE EXCEPTION 'pending_activation granted rights'; END IF;
END $entitlement_runtime$;
RESET ROLE;
UPDATE public.subscriptions SET status = 'active' WHERE tenant_id = '00000000-0000-4000-8000-000000000041' AND status = 'pending_activation';
UPDATE public.subscriptions SET status = 'trial' WHERE tenant_id = '00000000-0000-4000-8000-000000000042';
SET LOCAL ROLE vinclea_runtime;
DO $entitlement_granted$
DECLARE st text;
BEGIN
  PERFORM set_config('vinclea.tenant_id','00000000-0000-4000-8000-000000000041',true);
  IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041','campuses') <> '{"granted": true, "reason": "ok", "limit": null}'::jsonb
    OR public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041','missing-right') <> '{"granted": false, "reason": "no_entitlement", "limit": null}'::jsonb THEN
    RAISE EXCEPTION 'Active subscription entitlement wrong'; END IF;
  -- Another institution, a missing scope and malformed keys are refused, never answered.
  IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000042','campuses')->>'reason' <> 'out_of_scope'
    OR public.resolve_tenant_entitlement(NULL,'campuses')->>'reason' <> 'invalid'
    OR public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041','')->>'reason' <> 'invalid'
    OR public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041',repeat('x',101))->>'reason' <> 'invalid'
    OR public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041',E'a\nb')->>'reason' <> 'invalid' THEN
    RAISE EXCEPTION 'Scope or key validation failed'; END IF;
  PERFORM set_config('vinclea.tenant_id','',true);
  IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000041','campuses')->>'reason' <> 'out_of_scope' THEN
    RAISE EXCEPTION 'Answered without a tenant scope'; END IF;
  -- A trial grants the numeric limit of its plan version.
  PERFORM set_config('vinclea.tenant_id','00000000-0000-4000-8000-000000000042',true);
  IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000042','campuses') <> '{"granted": true, "reason": "ok", "limit": 1}'::jsonb THEN
    RAISE EXCEPTION 'Trial limit wrong'; END IF;
END $entitlement_granted$;
RESET ROLE;
DO $entitlement_statuses$
DECLARE st text;
BEGIN
  -- F11 candidate policy: past_due and grace keep granting rights until suspension (see subscription-billing.sql).
  FOREACH st IN ARRAY ARRAY['pending_activation','suspended'] LOOP
    UPDATE public.subscriptions SET status = st WHERE tenant_id = '00000000-0000-4000-8000-000000000042' AND status <> 'cancelled';
    PERFORM set_config('vinclea.tenant_id','00000000-0000-4000-8000-000000000042',true);
    SET LOCAL ROLE vinclea_runtime;
    IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000042','campuses')->>'reason' <> 'status_not_entitled' THEN
      RESET ROLE; RAISE EXCEPTION 'Status % granted rights', st; END IF;
    RESET ROLE;
  END LOOP;
  UPDATE public.subscriptions SET status = 'cancelled', cancelled_at = now() WHERE tenant_id = '00000000-0000-4000-8000-000000000042';
  SET LOCAL ROLE vinclea_runtime;
  IF public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000042','campuses')->>'reason' <> 'no_subscription' THEN
    RESET ROLE; RAISE EXCEPTION 'Cancelled subscription still granted: %', public.resolve_tenant_entitlement('00000000-0000-4000-8000-000000000042','campuses'); END IF;
  RESET ROLE;
END $entitlement_statuses$;
-- BR-19: platform support has no academic data access by default. No platform, audit, onboarding,
-- subscription or authentication role holds any privilege on academic tables; only the tenant
-- runtime role (bound to an authorized institution by RLS) and vinclea_structure(_discovery), the tenant-side
-- owner of F04 operations (every function authorizes session, membership, permission and campus first), do.
DO $br19$
DECLARE r text; t text; leaked text := '';
BEGIN
  FOR r IN SELECT rolname FROM pg_roles WHERE rolname LIKE 'vinclea\_%' AND rolname NOT IN ('vinclea_runtime', 'vinclea_structure', 'vinclea_structure_discovery') AND rolname NOT LIKE 'vinclea\_ci\_%' LOOP
    FOREACH t IN ARRAY ARRAY['academic_groups','academic_periods','academic_subjects','academic_teachers','buildings','floors','campuses','campus_grants','spaces','space_reservations','academic_levels','academic_programs','academic_grades','academic_units','shifts','schedule_blocks','calendar_exceptions','calendar_exception_blocks'] LOOP
      IF has_any_column_privilege(r, 'public.' || t, 'SELECT,INSERT,UPDATE,REFERENCES')
        OR has_table_privilege(r, 'public.' || t, 'DELETE,TRUNCATE') THEN
        leaked := leaked || r || ' -> ' || t || '; ';
      END IF;
    END LOOP;
  END LOOP;
  IF leaked <> '' THEN RAISE EXCEPTION 'Platform roles can reach academic data: %', leaked; END IF;
  -- Control: the test discriminates, because the tenant runtime role does hold academic privileges.
  IF NOT has_table_privilege('vinclea_runtime', 'public.campuses', 'SELECT') THEN
    RAISE EXCEPTION 'BR-19 test cannot detect academic privileges'; END IF;
  -- Platform permission tables are not readable by the tenant runtime role either.
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name LIKE 'platform\_%'
      AND has_table_privilege('vinclea_runtime', 'public.' || table_name, 'SELECT,INSERT,UPDATE,DELETE')) THEN
    RAISE EXCEPTION 'Tenant runtime can reach platform tables'; END IF;
END $br19$;
ROLLBACK;
