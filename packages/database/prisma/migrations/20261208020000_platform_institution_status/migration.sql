BEGIN;
CREATE TABLE public.platform_status_managers (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.platform_status_changes (
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 1 AND 128),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  requested_status public."IdentityStatus" NOT NULL,
  previous_status public."IdentityStatus" NOT NULL,
  result jsonb NOT NULL,
  occurred_at timestamptz(3) NOT NULL DEFAULT now(),
  PRIMARY KEY (actor_user_id, idempotency_key)
);
REVOKE ALL ON public.platform_status_managers, public.platform_status_changes FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_platform_status NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_platform_status;
GRANT SELECT ON public.platform_status_managers TO vinclea_platform_status;
GRANT SELECT, INSERT ON public.platform_status_changes TO vinclea_platform_status;
GRANT SELECT (id, status) ON public.users TO vinclea_platform_status;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_platform_status;
GRANT SELECT (id, slug, name, timezone, status), UPDATE (status) ON public.tenants TO vinclea_platform_status;
CREATE POLICY platform_status_read ON public.tenants FOR SELECT TO vinclea_platform_status USING (true);
CREATE POLICY platform_status_update ON public.tenants FOR UPDATE TO vinclea_platform_status USING (true) WITH CHECK (true);

CREATE FUNCTION public.change_platform_institution_status(session_digest text, institution_id uuid, new_status text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $status$
DECLARE actor uuid; prior public.platform_status_changes%ROWTYPE; old_status public."IdentityStatus"; payload jsonb;
BEGIN
  IF institution_id IS NULL OR new_status IS NULL OR new_status NOT IN ('ACTIVE', 'SUSPENDED') OR request_key IS NULL OR length(request_key) NOT BETWEEN 1 AND 128
    OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  SELECT s.user_id INTO actor FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_status_managers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp() AND s.mfa_verified;
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || ':' || request_key, 0));
  -- Re-check after waiting so a revoked session or grant cannot replay a status change.
  IF NOT EXISTS (
    SELECT 1 FROM public.browser_sessions s JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_status_managers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.user_id = actor AND s.revoked_at IS NULL
      AND s.expires_at > clock_timestamp() AND s.mfa_verified
  ) THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT * INTO prior FROM public.platform_status_changes e
    WHERE e.actor_user_id = actor AND e.idempotency_key = request_key;
  IF FOUND THEN
    IF prior.tenant_id <> institution_id OR prior.requested_status::text <> new_status THEN
      RETURN jsonb_build_object('outcome', 'conflict');
    END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'institution', prior.result);
  END IF;
  SELECT t.status INTO old_status FROM public.tenants t WHERE t.id = institution_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('outcome', 'missing'); END IF;
  -- Onboarding activation is a separate flow and must verify the invited administrator.
  IF NOT ((old_status = 'ACTIVE' AND new_status = 'SUSPENDED')
      OR (old_status = 'SUSPENDED' AND new_status = 'ACTIVE')) THEN
    RETURN jsonb_build_object('outcome', 'conflict');
  END IF;
  UPDATE public.tenants t SET status = new_status::public."IdentityStatus" WHERE t.id = institution_id
    RETURNING jsonb_build_object('id', t.id, 'slug', t.slug, 'name', t.name, 'timezone', t.timezone, 'status', t.status) INTO payload;
  INSERT INTO public.platform_status_changes (actor_user_id, idempotency_key, tenant_id, requested_status, previous_status, result)
    VALUES (actor, request_key, institution_id, new_status::public."IdentityStatus", old_status, payload);
  RETURN jsonb_build_object('outcome', 'ok', 'institution', payload);
END $status$;
ALTER FUNCTION public.change_platform_institution_status(text, uuid, text, text) OWNER TO vinclea_platform_status;
REVOKE ALL ON FUNCTION public.change_platform_institution_status(text, uuid, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.change_platform_institution_status(text, uuid, text, text) TO vinclea_auth;
COMMIT;
