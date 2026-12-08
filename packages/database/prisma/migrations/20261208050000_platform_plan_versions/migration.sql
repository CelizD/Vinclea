BEGIN;
-- Plan versions are immutable: a change publishes a new version and never edits an old one.
CREATE TABLE public.platform_plan_managers (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.platform_plan_creations (
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 1 AND 128),
  plan_version_id uuid NOT NULL REFERENCES public.plan_versions(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  request jsonb NOT NULL,
  result jsonb NOT NULL,
  occurred_at timestamptz(3) NOT NULL DEFAULT now(),
  PRIMARY KEY (actor_user_id, idempotency_key)
);
REVOKE ALL ON public.platform_plan_managers, public.platform_plan_creations FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_platform_plans NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_platform_plans;
GRANT SELECT ON public.platform_plan_managers TO vinclea_platform_plans;
GRANT SELECT, INSERT ON public.platform_plan_creations, public.plan_versions, public.plan_entitlements TO vinclea_platform_plans;
GRANT SELECT (id, status) ON public.users TO vinclea_platform_plans;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_platform_plans;

CREATE FUNCTION public.create_platform_plan_version(session_digest text, plan_key text, plan_name text, entitlement_list jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $plan$
DECLARE
  actor uuid; prior public.platform_plan_creations%ROWTYPE; normalized jsonb; request_doc jsonb;
  next_version integer; new_id uuid; payload jsonb; item jsonb;
BEGIN
  IF plan_key IS NULL OR plan_name IS NULL OR entitlement_list IS NULL OR request_key IS NULL
    OR length(btrim(plan_key)) NOT BETWEEN 1 AND 100 OR length(btrim(plan_name)) NOT BETWEEN 1 AND 200
    OR plan_key ~ '[[:cntrl:]]' OR plan_name ~ '[[:cntrl:]]'
    OR length(request_key) NOT BETWEEN 1 AND 128 OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]'
    OR jsonb_typeof(entitlement_list) <> 'array' OR jsonb_array_length(entitlement_list) > 100 THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(entitlement_list) LOOP
    IF jsonb_typeof(item) <> 'object' OR (SELECT count(*) FROM jsonb_object_keys(item)) <> 2
      OR NOT (item ? 'key' AND item ? 'limit')
      OR jsonb_typeof(item->'key') <> 'string' OR length(btrim(item->>'key')) NOT BETWEEN 1 AND 100
      OR (item->>'key') ~ '[[:cntrl:]]'
      OR jsonb_typeof(item->'limit') NOT IN ('null', 'number')
      OR (jsonb_typeof(item->'limit') = 'number' AND (
            (item->>'limit') !~ '^[0-9]{1,10}$' OR (item->>'limit')::bigint > 2147483647)) THEN
      RETURN jsonb_build_object('outcome', 'invalid');
    END IF;
  END LOOP;
  IF (SELECT count(DISTINCT e->>'key') FROM jsonb_array_elements(entitlement_list) e) <> jsonb_array_length(entitlement_list) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  SELECT s.user_id INTO actor FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_plan_managers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp() AND s.mfa_verified;
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  -- Serialize per actor/key (replay) and per plan key (version numbering).
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || ':' || request_key, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('plan:' || plan_key, 0));
  -- Re-check after waiting so a revoked session or grant cannot replay or publish a plan.
  IF NOT EXISTS (
    SELECT 1 FROM public.browser_sessions s JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_plan_managers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.user_id = actor AND s.revoked_at IS NULL
      AND s.expires_at > clock_timestamp() AND s.mfa_verified
  ) THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('key', e->>'key', 'limit', e->'limit') ORDER BY e->>'key'), '[]'::jsonb)
    INTO normalized FROM jsonb_array_elements(entitlement_list) e;
  request_doc := jsonb_build_object('key', plan_key, 'name', plan_name, 'entitlements', normalized);
  SELECT * INTO prior FROM public.platform_plan_creations c
    WHERE c.actor_user_id = actor AND c.idempotency_key = request_key;
  IF FOUND THEN
    IF prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'plan', prior.result);
  END IF;
  SELECT coalesce(max(v.version), 0) + 1 INTO next_version FROM public.plan_versions v WHERE v.key = plan_key;
  INSERT INTO public.plan_versions (key, name, version) VALUES (plan_key, plan_name, next_version) RETURNING id INTO new_id;
  INSERT INTO public.plan_entitlements (plan_version_id, key, "limit")
    SELECT new_id, e->>'key', (e->>'limit')::integer FROM jsonb_array_elements(normalized) e;
  payload := jsonb_build_object('id', new_id, 'key', plan_key, 'name', plan_name, 'version', next_version, 'entitlements', normalized);
  INSERT INTO public.platform_plan_creations (actor_user_id, idempotency_key, plan_version_id, request, result)
    VALUES (actor, request_key, new_id, request_doc, payload);
  RETURN jsonb_build_object('outcome', 'ok', 'plan', payload);
END $plan$;
ALTER FUNCTION public.create_platform_plan_version(text, text, text, jsonb, text) OWNER TO vinclea_platform_plans;
REVOKE ALL ON FUNCTION public.create_platform_plan_version(text, text, text, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_platform_plan_version(text, text, text, jsonb, text) TO vinclea_auth;
COMMIT;
