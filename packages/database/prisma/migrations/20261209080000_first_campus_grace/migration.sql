BEGIN;
-- F04: owner decision (2026-12-09) — an institution with no campus may create its first one
-- without a commercial right (grace), so a new institution can start configuring while its
-- subscription is still pending_activation (activation belongs to F11). From the second campus on,
-- the right (trial/active subscription whose plan includes `campuses`) and its limit apply.
-- CANDIDATE: the grace covers every reason the right is not granted (no subscription, pending_activation,
-- past_due, ...) and applies only while the institution has zero campuses.
CREATE OR REPLACE FUNCTION public.create_institution_campus(session_digest text, target_tenant uuid, campus_code text, campus_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid := gen_random_uuid(); payload jsonb; right_state jsonb; campus_count integer; member uuid;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL
    OR NOT public.structure_text_ok(campus_code, 40) OR NOT public.structure_text_ok(campus_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('code', btrim(campus_code), 'name', btrim(campus_name));
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'campus:manage', request_key, 'campus.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'campus', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  -- Serialize creation per institution so the limit cannot be exceeded by concurrent requests.
  PERFORM pg_advisory_xact_lock(hashtextextended('campuses:' || target_tenant::text, 0));
  right_state := public.resolve_tenant_entitlement(target_tenant, 'campuses');
  SELECT count(*) INTO campus_count FROM public.campuses c WHERE c.tenant_id = target_tenant;
  IF (right_state->>'granted')::boolean THEN
    -- A granted right applies its numerical limit (null = no cap; a limit of 0 refuses even the first).
    IF right_state->'limit' <> 'null'::jsonb AND campus_count >= (right_state->>'limit')::integer THEN
      PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'limit_reached');
    END IF;
  ELSIF campus_count > 0 THEN
    -- Grace (owner decision 2026-12-09): an institution with no campus may create its first one
    -- even without a commercial right, so it can start configuring before subscription activation.
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_entitled');
  END IF;
  IF EXISTS (SELECT 1 FROM public.campuses c WHERE c.tenant_id = target_tenant AND c.code = btrim(campus_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  SELECT m.id INTO member FROM public.memberships m
    WHERE m.tenant_id = target_tenant AND m.user_id = (begun->>'actor')::uuid AND m.status = 'ACTIVE';
  IF member IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  INSERT INTO public.campuses (id, tenant_id, code, name) VALUES (new_id, target_tenant, btrim(campus_code), btrim(campus_name));
  -- The creator is granted the campus they create (owner decision); other members are not.
  INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) VALUES (target_tenant, member, new_id);
  payload := jsonb_build_object('id', new_id, 'code', btrim(campus_code), 'name', btrim(campus_name));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'campus.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'campus', payload);
END $fn$;
ALTER FUNCTION public.create_institution_campus(text, uuid, text, text, text) OWNER TO vinclea_structure;
COMMIT;
