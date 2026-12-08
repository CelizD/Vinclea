BEGIN;
-- Manual assignment of a plan version to an institution (F03). Payment, renewal, grace, proration
-- and provider events belong to F11 and are intentionally not modelled here. The status list is the
-- candidate list from SUBSCRIPTION_ENGINE.md; this migration only ever creates pending_activation.
CREATE TABLE public.subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  plan_version_id uuid NOT NULL REFERENCES public.plan_versions(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  status text NOT NULL CHECK (status IN ('trial', 'pending_activation', 'active', 'past_due', 'grace', 'suspended', 'cancelled')),
  period_start date NOT NULL,
  period_end date NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  CHECK (period_end > period_start)
);
-- At most one current (not cancelled) subscription per institution.
CREATE UNIQUE INDEX subscriptions_one_current_per_tenant ON public.subscriptions (tenant_id) WHERE status <> 'cancelled';
CREATE INDEX subscriptions_plan_version ON public.subscriptions (plan_version_id);

CREATE TABLE public.platform_subscription_managers (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.platform_subscription_creations (
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 1 AND 128),
  subscription_id uuid NOT NULL REFERENCES public.subscriptions(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  request jsonb NOT NULL,
  result jsonb NOT NULL,
  occurred_at timestamptz(3) NOT NULL DEFAULT now(),
  PRIMARY KEY (actor_user_id, idempotency_key)
);
REVOKE ALL ON public.subscriptions, public.platform_subscription_managers, public.platform_subscription_creations
  FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_platform_subscriptions NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_platform_subscriptions;
GRANT SELECT ON public.platform_subscription_managers, public.platform_catalog_readers TO vinclea_platform_subscriptions;
GRANT SELECT, INSERT ON public.subscriptions, public.platform_subscription_creations TO vinclea_platform_subscriptions;
GRANT SELECT (id) ON public.plan_versions TO vinclea_platform_subscriptions;
GRANT SELECT (id) ON public.tenants TO vinclea_platform_subscriptions;
GRANT SELECT (id, status) ON public.users TO vinclea_platform_subscriptions;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_platform_subscriptions;
CREATE POLICY platform_subscription_tenant_read ON public.tenants FOR SELECT TO vinclea_platform_subscriptions USING (true);

CREATE FUNCTION public.create_platform_subscription(session_digest text, institution_id uuid, plan_id uuid, starts date, ends date, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $sub$
DECLARE actor uuid; prior public.platform_subscription_creations%ROWTYPE; request_doc jsonb; payload jsonb; new_id uuid;
BEGIN
  IF institution_id IS NULL OR plan_id IS NULL OR starts IS NULL OR ends IS NULL OR ends <= starts
    OR starts NOT BETWEEN date '2000-01-01' AND date '2200-12-31' OR ends NOT BETWEEN date '2000-01-01' AND date '2200-12-31'
    OR request_key IS NULL OR length(request_key) NOT BETWEEN 1 AND 128
    OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  SELECT s.user_id INTO actor FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_subscription_managers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp() AND s.mfa_verified;
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || ':' || request_key, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('subscription:' || institution_id::text, 0));
  -- Re-check after waiting so a revoked session or grant cannot replay or create a subscription.
  IF NOT EXISTS (
    SELECT 1 FROM public.browser_sessions s JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_subscription_managers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.user_id = actor AND s.revoked_at IS NULL
      AND s.expires_at > clock_timestamp() AND s.mfa_verified
  ) THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  request_doc := jsonb_build_object('institutionId', institution_id, 'planVersionId', plan_id,
    'periodStart', to_char(starts, 'YYYY-MM-DD'), 'periodEnd', to_char(ends, 'YYYY-MM-DD'));
  SELECT * INTO prior FROM public.platform_subscription_creations c
    WHERE c.actor_user_id = actor AND c.idempotency_key = request_key;
  IF FOUND THEN
    IF prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'subscription', prior.result);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tenants t WHERE t.id = institution_id)
    OR NOT EXISTS (SELECT 1 FROM public.plan_versions v WHERE v.id = plan_id) THEN
    RETURN jsonb_build_object('outcome', 'missing');
  END IF;
  IF EXISTS (SELECT 1 FROM public.subscriptions x WHERE x.tenant_id = institution_id AND x.status <> 'cancelled') THEN
    RETURN jsonb_build_object('outcome', 'conflict');
  END IF;
  INSERT INTO public.subscriptions (tenant_id, plan_version_id, status, period_start, period_end)
    VALUES (institution_id, plan_id, 'pending_activation', starts, ends) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'institutionId', institution_id, 'planVersionId', plan_id,
    'status', 'pending_activation', 'periodStart', to_char(starts, 'YYYY-MM-DD'), 'periodEnd', to_char(ends, 'YYYY-MM-DD'));
  INSERT INTO public.platform_subscription_creations (actor_user_id, idempotency_key, subscription_id, request, result)
    VALUES (actor, request_key, new_id, request_doc, payload);
  RETURN jsonb_build_object('outcome', 'ok', 'subscription', payload);
END $sub$;
ALTER FUNCTION public.create_platform_subscription(text, uuid, uuid, date, date, text) OWNER TO vinclea_platform_subscriptions;
REVOKE ALL ON FUNCTION public.create_platform_subscription(text, uuid, uuid, date, date, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_platform_subscription(text, uuid, uuid, date, date, text) TO vinclea_auth;

-- Listing reuses the catalog-reader permission; returns NULL when the session is not authorized.
CREATE FUNCTION public.read_platform_subscriptions(session_digest text, after_id uuid, page_size integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $read$
DECLARE result jsonb;
BEGIN
  IF page_size IS NULL OR page_size NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Invalid subscription query' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_catalog_readers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp() AND s.mfa_verified
  ) THEN RETURN NULL; END IF;
  WITH page AS (
    SELECT x.id, jsonb_build_object('id', x.id, 'institutionId', x.tenant_id, 'planVersionId', x.plan_version_id,
      'status', x.status, 'periodStart', to_char(x.period_start, 'YYYY-MM-DD'), 'periodEnd', to_char(x.period_end, 'YYYY-MM-DD')) AS item
    FROM public.subscriptions x WHERE after_id IS NULL OR x.id > after_id ORDER BY x.id LIMIT page_size + 1
  ), visible AS (SELECT * FROM page ORDER BY id LIMIT page_size)
  SELECT jsonb_build_object('items', coalesce(jsonb_agg(item ORDER BY id), '[]'::jsonb),
    'nextCursor', CASE WHEN (SELECT count(*) FROM page) > page_size
      THEN (SELECT id FROM visible ORDER BY id DESC LIMIT 1) ELSE NULL END)
  INTO result FROM visible;
  RETURN result;
END $read$;
ALTER FUNCTION public.read_platform_subscriptions(text, uuid, integer) OWNER TO vinclea_platform_subscriptions;
REVOKE ALL ON FUNCTION public.read_platform_subscriptions(text, uuid, integer) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_platform_subscriptions(text, uuid, integer) TO vinclea_auth;

-- Extend the closed denial-audit vocabulary with the two new operations.
ALTER TABLE public.platform_denials DROP CONSTRAINT platform_denials_operation_check;
ALTER TABLE public.platform_denials ADD CONSTRAINT platform_denials_operation_check CHECK (operation IN
  ('catalog.read', 'institution.onboard', 'institution.edit', 'institution.status', 'plan.publish', 'subscription.create', 'subscription.read'));
CREATE OR REPLACE FUNCTION public.record_platform_denial(session_digest text, operation_name text, target uuid, denial_reason text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $denial$
DECLARE actor uuid; mfa boolean; final_reason text;
BEGIN
  IF session_digest IS NULL OR operation_name IS NULL OR denial_reason IS NULL
    OR operation_name NOT IN ('catalog.read', 'institution.onboard', 'institution.edit', 'institution.status', 'plan.publish', 'subscription.create', 'subscription.read')
    OR denial_reason NOT IN ('permission', 'origin') THEN
    RETURN false;
  END IF;
  SELECT s.user_id, s.mfa_verified INTO actor, mfa FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp();
  IF actor IS NULL THEN RETURN false; END IF;
  final_reason := CASE WHEN denial_reason = 'permission' AND NOT mfa THEN 'mfa_required' ELSE denial_reason END;
  PERFORM pg_advisory_xact_lock(hashtextextended('denial:' || actor::text, 0));
  IF EXISTS (
    SELECT 1 FROM public.platform_denials d
    WHERE d.actor_user_id = actor AND d.operation = operation_name AND d.reason = final_reason
      AND d.target_id IS NOT DISTINCT FROM target AND d.occurred_at > clock_timestamp() - interval '1 minute'
  ) THEN RETURN false; END IF;
  INSERT INTO public.platform_denials (actor_user_id, operation, target_id, reason)
    VALUES (actor, operation_name, target, final_reason);
  RETURN true;
END $denial$;
COMMIT;
