BEGIN;
-- Read-only, unified view of privileged platform activity: applied actions from the idempotent
-- histories and denied attempts. It exposes no idempotency keys, e-mail addresses, request bodies
-- or results; event identifiers are derived with a hash so they are stable but not reversible.
CREATE TABLE public.platform_audit_readers (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
REVOKE ALL ON public.platform_audit_readers FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_platform_audit_read NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_platform_audit_read;
GRANT SELECT ON public.platform_audit_readers, public.platform_institution_edits, public.platform_status_changes,
  public.platform_plan_creations, public.platform_subscription_creations, public.platform_denials TO vinclea_platform_audit_read;
GRANT SELECT (id, created_by, tenant_id, created_at) ON public.institution_invitations TO vinclea_platform_audit_read;
GRANT SELECT (id, status) ON public.users TO vinclea_platform_audit_read;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_platform_audit_read;

CREATE FUNCTION public.read_platform_audit(session_digest text, cursor_at timestamptz, cursor_id text, page_size integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $audit$
DECLARE result jsonb;
BEGIN
  IF page_size IS NULL OR page_size NOT BETWEEN 1 AND 100 OR (cursor_at IS NULL) <> (cursor_id IS NULL)
    OR length(cursor_id) > 300 OR cursor_id ~ '[[:cntrl:]]' THEN
    RAISE EXCEPTION 'Invalid audit query' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_audit_readers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp() AND s.mfa_verified
  ) THEN RETURN NULL; END IF;
  WITH events AS (
    SELECT occurred_at, 'institution.edit:' || actor_user_id || ':' || encode(sha256(convert_to(idempotency_key, 'UTF8')), 'hex') AS id,
      actor_user_id AS actor, 'institution.edit' AS operation, 'applied' AS outcome, tenant_id AS target
    FROM public.platform_institution_edits
    UNION ALL
    SELECT occurred_at, 'institution.status:' || actor_user_id || ':' || encode(sha256(convert_to(idempotency_key, 'UTF8')), 'hex'),
      actor_user_id, 'institution.status', 'applied', tenant_id FROM public.platform_status_changes
    UNION ALL
    SELECT created_at, 'institution.onboard:' || id, created_by, 'institution.onboard', 'applied', tenant_id
    FROM public.institution_invitations
    UNION ALL
    SELECT occurred_at, 'plan.publish:' || actor_user_id || ':' || encode(sha256(convert_to(idempotency_key, 'UTF8')), 'hex'),
      actor_user_id, 'plan.publish', 'applied', plan_version_id FROM public.platform_plan_creations
    UNION ALL
    SELECT occurred_at, 'subscription.create:' || actor_user_id || ':' || encode(sha256(convert_to(idempotency_key, 'UTF8')), 'hex'),
      actor_user_id, 'subscription.create', 'applied', subscription_id FROM public.platform_subscription_creations
    UNION ALL
    SELECT occurred_at, 'denied:' || id, actor_user_id, operation, 'denied:' || reason, target_id FROM public.platform_denials
  ), page AS (
    SELECT * FROM events e
    WHERE cursor_at IS NULL OR (e.occurred_at, e.id) < (cursor_at, cursor_id)
    ORDER BY e.occurred_at DESC, e.id DESC LIMIT page_size + 1
  ), visible AS (SELECT * FROM page ORDER BY occurred_at DESC, id DESC LIMIT page_size)
  SELECT jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object('id', id,
      'occurredAt', to_char(occurred_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'actorUserId', actor, 'operation', operation, 'outcome', outcome, 'targetId', target)
      ORDER BY occurred_at DESC, id DESC), '[]'::jsonb),
    'nextCursor', CASE WHEN (SELECT count(*) FROM page) > page_size THEN (
      SELECT to_char(v.occurred_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') || '|' || v.id
      FROM visible v ORDER BY v.occurred_at ASC, v.id ASC LIMIT 1) ELSE NULL END)
  INTO result FROM visible;
  RETURN result;
END $audit$;
ALTER FUNCTION public.read_platform_audit(text, timestamptz, text, integer) OWNER TO vinclea_platform_audit_read;
REVOKE ALL ON FUNCTION public.read_platform_audit(text, timestamptz, text, integer) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_platform_audit(text, timestamptz, text, integer) TO vinclea_auth;
-- Extend the closed denial vocabulary: reading the audit is itself a privileged operation.
ALTER TABLE public.platform_denials DROP CONSTRAINT platform_denials_operation_check;
ALTER TABLE public.platform_denials ADD CONSTRAINT platform_denials_operation_check CHECK (operation IN
  ('catalog.read', 'institution.onboard', 'institution.edit', 'institution.status', 'plan.publish', 'subscription.create', 'subscription.read', 'audit.read'));
CREATE OR REPLACE FUNCTION public.record_platform_denial(session_digest text, operation_name text, target uuid, denial_reason text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $denial$
DECLARE actor uuid; mfa boolean; final_reason text;
BEGIN
  IF session_digest IS NULL OR operation_name IS NULL OR denial_reason IS NULL
    OR operation_name NOT IN ('catalog.read', 'institution.onboard', 'institution.edit', 'institution.status', 'plan.publish', 'subscription.create', 'subscription.read', 'audit.read')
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
