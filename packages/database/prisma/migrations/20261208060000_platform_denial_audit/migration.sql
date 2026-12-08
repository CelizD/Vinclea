BEGIN;
-- Denied privileged attempts by an authenticated actor. Requests without a valid session are
-- not recorded (no actor; unauthenticated callers must not be able to grow this table).
-- No raw client input is stored: the target is a parsed UUID and operations are a closed list.
CREATE TABLE public.platform_denials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  operation text NOT NULL CHECK (operation IN ('catalog.read', 'institution.onboard', 'institution.edit', 'institution.status', 'plan.publish')),
  target_id uuid,
  reason text NOT NULL CHECK (reason IN ('permission', 'mfa_required', 'origin')),
  occurred_at timestamptz(3) NOT NULL DEFAULT now()
);
CREATE INDEX platform_denials_actor_time ON public.platform_denials (actor_user_id, occurred_at);
REVOKE ALL ON public.platform_denials FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_platform_audit NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_platform_audit;
GRANT SELECT, INSERT ON public.platform_denials TO vinclea_platform_audit;
GRANT SELECT (id, status) ON public.users TO vinclea_platform_audit;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_platform_audit;

CREATE FUNCTION public.record_platform_denial(session_digest text, operation_name text, target uuid, denial_reason text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $denial$
DECLARE actor uuid; mfa boolean; final_reason text;
BEGIN
  IF session_digest IS NULL OR operation_name IS NULL OR denial_reason IS NULL
    OR operation_name NOT IN ('catalog.read', 'institution.onboard', 'institution.edit', 'institution.status', 'plan.publish')
    OR denial_reason NOT IN ('permission', 'origin') THEN
    RETURN false;
  END IF;
  SELECT s.user_id, s.mfa_verified INTO actor, mfa FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp();
  IF actor IS NULL THEN RETURN false; END IF;
  final_reason := CASE WHEN denial_reason = 'permission' AND NOT mfa THEN 'mfa_required' ELSE denial_reason END;
  -- Serialize per actor so repeated attempts collapse into one row per minute.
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
ALTER FUNCTION public.record_platform_denial(text, text, uuid, text) OWNER TO vinclea_platform_audit;
REVOKE ALL ON FUNCTION public.record_platform_denial(text, text, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.record_platform_denial(text, text, uuid, text) TO vinclea_auth;
COMMIT;
