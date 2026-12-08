BEGIN;
-- Server-side commercial rights check (BR-18, RF-10.02). Candidate policy, pending owner approval:
-- only a trial or active subscription grants rights; every other status (including
-- pending_activation, grace and suspended) grants none. Status transitions (activation, renewal,
-- non-payment) belong to F11; period dates are not evaluated until the billing zone is defined.
-- The function answers only for the tenant already bound to the session context, so a request
-- cannot ask about another institution.
CREATE ROLE vinclea_entitlements NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_entitlements;
GRANT SELECT (tenant_id, plan_version_id, status) ON public.subscriptions TO vinclea_entitlements;
GRANT SELECT ON public.plan_entitlements TO vinclea_entitlements;
GRANT EXECUTE ON FUNCTION public.current_tenant_id() TO vinclea_entitlements;

CREATE FUNCTION public.resolve_tenant_entitlement(institution_id uuid, entitlement_key text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $entitlement$
DECLARE sub_status text; plan_id uuid; max_value integer;
BEGIN
  IF institution_id IS NULL OR entitlement_key IS NULL OR length(btrim(entitlement_key)) NOT BETWEEN 1 AND 100
    OR entitlement_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('granted', false, 'reason', 'invalid', 'limit', NULL);
  END IF;
  IF institution_id IS DISTINCT FROM public.current_tenant_id() THEN
    RETURN jsonb_build_object('granted', false, 'reason', 'out_of_scope', 'limit', NULL);
  END IF;
  SELECT s.status, s.plan_version_id INTO sub_status, plan_id FROM public.subscriptions s
    WHERE s.tenant_id = institution_id AND s.status <> 'cancelled';
  IF NOT FOUND THEN RETURN jsonb_build_object('granted', false, 'reason', 'no_subscription', 'limit', NULL); END IF;
  IF sub_status NOT IN ('trial', 'active') THEN
    RETURN jsonb_build_object('granted', false, 'reason', 'status_not_entitled', 'limit', NULL);
  END IF;
  SELECT e."limit" INTO max_value FROM public.plan_entitlements e
    WHERE e.plan_version_id = plan_id AND e.key = entitlement_key;
  IF NOT FOUND THEN RETURN jsonb_build_object('granted', false, 'reason', 'no_entitlement', 'limit', NULL); END IF;
  -- A null limit means the right has no numerical cap.
  RETURN jsonb_build_object('granted', true, 'reason', 'ok', 'limit', max_value);
END $entitlement$;
ALTER FUNCTION public.resolve_tenant_entitlement(uuid, text) OWNER TO vinclea_entitlements;
REVOKE ALL ON FUNCTION public.resolve_tenant_entitlement(uuid, text) FROM PUBLIC, vinclea_auth;
GRANT EXECUTE ON FUNCTION public.resolve_tenant_entitlement(uuid, text) TO vinclea_runtime;
COMMIT;
