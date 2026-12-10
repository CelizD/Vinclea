BEGIN;
-- F12 (RF-11.04): subscription lifecycle and payment events join the unified platform audit view.
-- Only the operation, actor, outcome and target are exposed (as for every other event); reasons, amounts and provider data stay in
-- the subscription history. Identifiers are derived from the event id, which is not a secret.
GRANT SELECT (id, subscription_id, kind, actor_user_id, occurred_at) ON public.subscription_events TO vinclea_platform_audit_read;
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_platform_audit';
  patched := replace(def, E'    UNION ALL\n    SELECT occurred_at, ''denied:'' || id,',
    E'    UNION ALL\n    SELECT occurred_at, ''subscription.event:'' || id, actor_user_id,\n      CASE WHEN kind = ''payment'' THEN ''subscription.payment'' ELSE ''subscription.transition'' END, ''applied'', subscription_id\n    FROM public.subscription_events\n    UNION ALL\n    SELECT occurred_at, ''denied:'' || id,');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'platform audit patch did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
