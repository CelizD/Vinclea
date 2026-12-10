BEGIN;
-- F11 (RF-10.03, RF-10.04, BR-17, BR-18): subscription lifecycle, payment ledger and commercial enforcement.
-- CANDIDATES pending owner approval (no provider, prices, taxes, proration or grace length are defined):
--  * explicit, audited transitions run by platform subscription managers (MFA): start_trial, accept (operational acceptance, BR-17),
--    activate (needs acceptance), mark_past_due, start_grace (explicit end date <= 60 days), suspend, reactivate, cancel, change_plan
--    (immediate, no proration);
--  * payments are a provider-neutral ledger keyed by (provider, provider_event_id); a repeated event has no second effect and the
--    effect of out-of-order events is decided by the provider timestamp; amounts are integer minor units with an explicit currency;
--    no card data is stored; a signed provider webhook is NOT implemented (no provider selected);
--  * suspended and cancelled institutions cannot mutate institution data (structure_begin answers not_entitled) but keep reading;
--    nothing is deleted; trial, active, past_due and grace grant plan rights (suspended, cancelled and pending_activation do not);
--  * `subscription:view` lets an institution administrator see its own plan, status and period.
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'subscription:view') ON CONFLICT (key) DO NOTHING;
CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage', 'spaces:manage', 'scheduling:manage', 'scheduling:publish', 'schedule:view', 'portal:manage', 'subscription:view')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r JOIN public.permissions p ON p.key = 'subscription:view'
  WHERE r.key = 'institution-admin' ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

ALTER TABLE public.subscriptions
  ADD COLUMN grace_until date,
  ADD COLUMN operationally_accepted_at timestamptz(3),
  ADD COLUMN cancelled_at timestamptz(3),
  ADD CONSTRAINT subscriptions_grace_only_in_grace CHECK (grace_until IS NULL OR status IN ('grace', 'suspended', 'cancelled')),
  ADD CONSTRAINT subscriptions_cancelled_stamp CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL)),
  ADD CONSTRAINT subscriptions_tenant_id_id_key UNIQUE (tenant_id, id);

CREATE TABLE public.subscription_operations (
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 1 AND 128),
  operation text NOT NULL CHECK (operation IN ('transition', 'lapse')),
  request jsonb NOT NULL,
  result jsonb NOT NULL,
  occurred_at timestamptz(3) NOT NULL DEFAULT now(),
  PRIMARY KEY (actor_user_id, idempotency_key)
);
-- Append-only history of everything that changes a subscription (RF-11.04).
CREATE TABLE public.subscription_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  subscription_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('transition', 'plan_change', 'acceptance', 'payment', 'lapse')),
  action text NOT NULL CHECK (length(action) BETWEEN 1 AND 40),
  from_status text,
  to_status text,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb,
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  occurred_at timestamptz(3) NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, subscription_id) REFERENCES public.subscriptions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX subscription_events_by_subscription ON public.subscription_events (subscription_id, occurred_at DESC, id DESC);
CREATE TABLE public.subscription_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  subscription_id uuid NOT NULL,
  provider text NOT NULL CHECK (provider ~ '^[a-z0-9][a-z0-9_-]{0,39}$'),
  provider_event_id text NOT NULL CHECK (length(provider_event_id) BETWEEN 1 AND 128 AND provider_event_id !~ '[[:cntrl:]]'),
  kind text NOT NULL CHECK (kind IN ('paid', 'failed', 'refunded')),
  amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 0 AND 1000000000000),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  provider_occurred_at timestamptz(3) NOT NULL,
  covers_to date,
  recorded_by uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  recorded_at timestamptz(3) NOT NULL DEFAULT now(),
  UNIQUE (provider, provider_event_id),
  CHECK ((kind = 'paid') = (covers_to IS NOT NULL)),
  CHECK (kind = 'failed' OR amount_minor > 0),
  FOREIGN KEY (tenant_id, subscription_id) REFERENCES public.subscriptions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX subscription_payments_by_subscription ON public.subscription_payments (subscription_id, provider_occurred_at DESC);
CREATE FUNCTION public.subscription_history_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Subscription history is append-only' USING ERRCODE = '42501'; END $$;
CREATE TRIGGER subscription_events_append_only BEFORE UPDATE OR DELETE ON public.subscription_events FOR EACH ROW EXECUTE FUNCTION public.subscription_history_guard();
CREATE TRIGGER subscription_payments_append_only BEFORE UPDATE OR DELETE ON public.subscription_payments FOR EACH ROW EXECUTE FUNCTION public.subscription_history_guard();
REVOKE ALL ON public.subscription_operations, public.subscription_events, public.subscription_payments FROM PUBLIC, vinclea_runtime, vinclea_auth;

CREATE ROLE vinclea_billing NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_billing;
GRANT SELECT ON public.platform_subscription_managers, public.platform_catalog_readers TO vinclea_billing;
GRANT SELECT, INSERT ON public.subscription_operations, public.subscription_events, public.subscription_payments TO vinclea_billing;
GRANT SELECT ON public.subscriptions TO vinclea_billing;
GRANT UPDATE (status, plan_version_id, period_end, grace_until, operationally_accepted_at, cancelled_at) ON public.subscriptions TO vinclea_billing;
GRANT SELECT (id, key, name, version) ON public.plan_versions TO vinclea_billing;
GRANT SELECT (id, status) ON public.users TO vinclea_billing;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_billing;

-- Internal helper (not granted to any caller role): the MFA-verified subscription manager behind a session, or NULL.
CREATE FUNCTION public.billing_actor(session_digest text, need_manager boolean) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT s.user_id FROM public.browser_sessions s
  JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
  WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp() AND s.mfa_verified
    AND CASE WHEN need_manager
      THEN EXISTS (SELECT 1 FROM public.platform_subscription_managers p WHERE p.user_id = u.id)
      ELSE EXISTS (SELECT 1 FROM public.platform_catalog_readers p WHERE p.user_id = u.id) END
$$;
ALTER FUNCTION public.billing_actor(text, boolean) OWNER TO vinclea_billing;
REVOKE ALL ON FUNCTION public.billing_actor(text, boolean) FROM PUBLIC, vinclea_runtime, vinclea_auth;

CREATE FUNCTION public.billing_event(sub uuid, kind_name text, action_name text, old_status text, new_status text, info jsonb, actor uuid) RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.subscription_events (tenant_id, subscription_id, kind, action, from_status, to_status, detail, actor_user_id)
  SELECT s.tenant_id, s.id, kind_name, action_name, old_status, new_status, info, actor FROM public.subscriptions s WHERE s.id = sub
$$;
ALTER FUNCTION public.billing_event(uuid, text, text, text, text, jsonb, uuid) OWNER TO vinclea_billing;
REVOKE ALL ON FUNCTION public.billing_event(uuid, text, text, text, text, jsonb, uuid) FROM PUBLIC, vinclea_runtime, vinclea_auth;

-- Platform manager transitions. Returns outcome: forbidden | invalid | missing | conflict | ok (+ subscription).
CREATE FUNCTION public.transition_subscription(session_digest text, target_subscription uuid, action_name text, reason_text text, grace_end date, new_plan uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $transition$
DECLARE actor uuid; prior public.subscription_operations%ROWTYPE; request_doc jsonb; sub public.subscriptions%ROWTYPE; next_status text; payload jsonb; plan_ok boolean;
BEGIN
  IF target_subscription IS NULL OR action_name IS NULL OR action_name NOT IN ('start_trial', 'accept', 'activate', 'mark_past_due', 'start_grace', 'suspend', 'reactivate', 'cancel', 'change_plan')
    OR reason_text IS NULL OR length(btrim(reason_text)) NOT BETWEEN 1 AND 300 OR reason_text ~ '[[:cntrl:]]'
    OR (action_name = 'start_grace') <> (grace_end IS NOT NULL) OR (action_name = 'change_plan') <> (new_plan IS NOT NULL)
    OR request_key IS NULL OR length(request_key) NOT BETWEEN 1 AND 128 OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  actor := public.billing_actor(session_digest, true);
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || ':' || request_key, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('subscription:' || target_subscription::text, 0));
  IF public.billing_actor(session_digest, true) IS DISTINCT FROM actor THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  request_doc := jsonb_build_object('subscriptionId', target_subscription, 'action', action_name, 'reason', reason_text,
    'graceEnd', to_char(grace_end, 'YYYY-MM-DD'), 'planVersionId', new_plan);
  SELECT * INTO prior FROM public.subscription_operations o WHERE o.actor_user_id = actor AND o.idempotency_key = request_key;
  IF FOUND THEN
    IF prior.operation <> 'transition' OR prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'subscription', prior.result);
  END IF;
  SELECT * INTO sub FROM public.subscriptions s WHERE s.id = target_subscription FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('outcome', 'missing'); END IF;
  IF sub.status = 'cancelled' THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  next_status := CASE action_name
    WHEN 'start_trial' THEN CASE WHEN sub.status = 'pending_activation' THEN 'trial' END
    WHEN 'activate' THEN CASE WHEN sub.status IN ('pending_activation', 'trial') AND sub.operationally_accepted_at IS NOT NULL THEN 'active' END
    WHEN 'mark_past_due' THEN CASE WHEN sub.status = 'active' THEN 'past_due' END
    WHEN 'start_grace' THEN CASE WHEN sub.status = 'past_due' THEN 'grace' END
    WHEN 'suspend' THEN CASE WHEN sub.status IN ('active', 'past_due', 'grace') THEN 'suspended' END
    WHEN 'reactivate' THEN CASE WHEN sub.status = 'suspended' THEN 'active' END
    WHEN 'cancel' THEN 'cancelled'
    WHEN 'accept' THEN CASE WHEN sub.status IN ('pending_activation', 'trial') AND sub.operationally_accepted_at IS NULL THEN sub.status END
    WHEN 'change_plan' THEN sub.status
  END;
  IF next_status IS NULL THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF action_name = 'start_grace' AND (grace_end <= current_date OR grace_end > current_date + 60) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  IF action_name = 'change_plan' THEN
    SELECT EXISTS (SELECT 1 FROM public.plan_versions v WHERE v.id = new_plan) INTO plan_ok;
    IF NOT plan_ok THEN RETURN jsonb_build_object('outcome', 'missing'); END IF;
    IF new_plan = sub.plan_version_id THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  END IF;
  UPDATE public.subscriptions SET
    status = next_status,
    grace_until = CASE WHEN action_name = 'start_grace' THEN grace_end WHEN next_status IN ('active', 'past_due', 'trial') THEN NULL ELSE grace_until END,
    operationally_accepted_at = CASE WHEN action_name = 'accept' THEN clock_timestamp() ELSE operationally_accepted_at END,
    cancelled_at = CASE WHEN action_name = 'cancel' THEN clock_timestamp() ELSE cancelled_at END,
    plan_version_id = CASE WHEN action_name = 'change_plan' THEN new_plan ELSE plan_version_id END
  WHERE id = sub.id;
  PERFORM public.billing_event(sub.id,
    CASE action_name WHEN 'change_plan' THEN 'plan_change' WHEN 'accept' THEN 'acceptance' ELSE 'transition' END,
    action_name, sub.status, next_status,
    jsonb_build_object('reason', reason_text) || CASE WHEN action_name = 'start_grace' THEN jsonb_build_object('graceEnd', to_char(grace_end, 'YYYY-MM-DD'))
      WHEN action_name = 'change_plan' THEN jsonb_build_object('fromPlanVersionId', sub.plan_version_id, 'toPlanVersionId', new_plan) ELSE '{}'::jsonb END, actor);
  SELECT jsonb_build_object('id', s.id, 'institutionId', s.tenant_id, 'planVersionId', s.plan_version_id, 'status', s.status,
    'periodStart', to_char(s.period_start, 'YYYY-MM-DD'), 'periodEnd', to_char(s.period_end, 'YYYY-MM-DD'),
    'graceUntil', to_char(s.grace_until, 'YYYY-MM-DD'), 'accepted', s.operationally_accepted_at IS NOT NULL) INTO payload
    FROM public.subscriptions s WHERE s.id = sub.id;
  INSERT INTO public.subscription_operations (actor_user_id, idempotency_key, operation, request, result)
    VALUES (actor, request_key, 'transition', request_doc, payload);
  RETURN jsonb_build_object('outcome', 'ok', 'subscription', payload);
END $transition$;
ALTER FUNCTION public.transition_subscription(text, uuid, text, text, date, uuid, text) OWNER TO vinclea_billing;
REVOKE ALL ON FUNCTION public.transition_subscription(text, uuid, text, text, date, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.transition_subscription(text, uuid, text, text, date, uuid, text) TO vinclea_auth;

-- Provider-neutral payment ledger. Idempotent by (provider, provider_event_id); effects do not depend on arrival order.
CREATE FUNCTION public.record_subscription_payment(session_digest text, target_subscription uuid, provider_name text, event_id text, kind_name text, amount bigint, currency_code text, occurred timestamptz, covered_to date)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $payment$
DECLARE actor uuid; sub public.subscriptions%ROWTYPE; prior public.subscription_payments%ROWTYPE; new_id uuid; next_status text; effect text := 'recorded';
  last_failed timestamptz; last_paid timestamptz; payload jsonb;
BEGIN
  IF target_subscription IS NULL OR provider_name IS NULL OR provider_name !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
    OR event_id IS NULL OR length(event_id) NOT BETWEEN 1 AND 128 OR event_id ~ '[[:cntrl:]]'
    OR kind_name IS NULL OR kind_name NOT IN ('paid', 'failed', 'refunded')
    OR amount IS NULL OR amount NOT BETWEEN 0 AND 1000000000000 OR (kind_name <> 'failed' AND amount < 1)
    OR currency_code IS NULL OR currency_code !~ '^[A-Z]{3}$'
    OR occurred IS NULL OR occurred < now() - interval '5 years' OR occurred > now() + interval '1 day'
    OR (kind_name = 'paid') <> (covered_to IS NOT NULL) OR (covered_to IS NOT NULL AND covered_to NOT BETWEEN date '2000-01-01' AND date '2200-12-31') THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  actor := public.billing_actor(session_digest, true);
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('payment:' || provider_name || ':' || event_id, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('subscription:' || target_subscription::text, 0));
  IF public.billing_actor(session_digest, true) IS DISTINCT FROM actor THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT * INTO prior FROM public.subscription_payments p WHERE p.provider = provider_name AND p.provider_event_id = event_id;
  IF FOUND THEN
    IF prior.subscription_id <> target_subscription OR prior.kind <> kind_name OR prior.amount_minor <> amount OR prior.currency <> currency_code
      OR prior.provider_occurred_at <> occurred::timestamptz(3) OR prior.covers_to IS DISTINCT FROM covered_to THEN
      RETURN jsonb_build_object('outcome', 'conflict');
    END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'duplicate', true, 'payment', jsonb_build_object('id', prior.id, 'kind', prior.kind));
  END IF;
  SELECT * INTO sub FROM public.subscriptions s WHERE s.id = target_subscription FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('outcome', 'missing'); END IF;
  IF sub.status = 'cancelled' THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  INSERT INTO public.subscription_payments (tenant_id, subscription_id, provider, provider_event_id, kind, amount_minor, currency, provider_occurred_at, covers_to, recorded_by)
    VALUES (sub.tenant_id, sub.id, provider_name, event_id, kind_name, amount, currency_code, occurred, covered_to, actor) RETURNING id INTO new_id;
  SELECT max(p.provider_occurred_at) FILTER (WHERE p.kind = 'failed'), max(p.provider_occurred_at) FILTER (WHERE p.kind = 'paid')
    INTO last_failed, last_paid FROM public.subscription_payments p WHERE p.subscription_id = sub.id AND p.id <> new_id;
  next_status := sub.status;
  IF kind_name = 'paid' THEN
    -- The money received covers the period whenever it arrives; the status only recovers if no later failure exists.
    IF covered_to > sub.period_end THEN
      UPDATE public.subscriptions SET period_end = covered_to WHERE id = sub.id;
      effect := 'period_extended';
    END IF;
    IF sub.status IN ('past_due', 'grace', 'suspended') AND (last_failed IS NULL OR occurred::timestamptz(3) >= last_failed) THEN
      next_status := 'active'; effect := 'reactivated';
    END IF;
  ELSIF kind_name = 'failed' THEN
    IF sub.status = 'active' AND (last_paid IS NULL OR occurred::timestamptz(3) > last_paid) THEN next_status := 'past_due'; effect := 'past_due'; END IF;
  END IF;
  IF next_status <> sub.status THEN
    UPDATE public.subscriptions SET status = next_status, grace_until = NULL WHERE id = sub.id;
  END IF;
  PERFORM public.billing_event(sub.id, 'payment', kind_name, sub.status, next_status,
    jsonb_build_object('paymentId', new_id, 'provider', provider_name, 'amountMinor', amount, 'currency', currency_code, 'effect', effect), actor);
  payload := jsonb_build_object('id', new_id, 'kind', kind_name, 'effect', effect, 'status', next_status);
  RETURN jsonb_build_object('outcome', 'ok', 'duplicate', false, 'payment', payload);
END $payment$;
ALTER FUNCTION public.record_subscription_payment(text, uuid, text, text, text, bigint, text, timestamptz, date) OWNER TO vinclea_billing;
REVOKE ALL ON FUNCTION public.record_subscription_payment(text, uuid, text, text, text, bigint, text, timestamptz, date) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.record_subscription_payment(text, uuid, text, text, text, bigint, text, timestamptz, date) TO vinclea_auth;

-- Explicit lapse evaluation (no hidden scheduler): active past its period -> past_due; grace past its end -> suspended.
CREATE FUNCTION public.apply_subscription_lapse(session_digest text, as_of date, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $lapse$
DECLARE actor uuid; prior public.subscription_operations%ROWTYPE; request_doc jsonb; row_item record; due integer := 0; suspended integer := 0; payload jsonb;
BEGIN
  IF as_of IS NULL OR as_of NOT BETWEEN date '2000-01-01' AND current_date
    OR request_key IS NULL OR length(request_key) NOT BETWEEN 1 AND 128 OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  actor := public.billing_actor(session_digest, true);
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || ':' || request_key, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('subscription-lapse', 0));
  IF public.billing_actor(session_digest, true) IS DISTINCT FROM actor THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  request_doc := jsonb_build_object('asOf', to_char(as_of, 'YYYY-MM-DD'));
  SELECT * INTO prior FROM public.subscription_operations o WHERE o.actor_user_id = actor AND o.idempotency_key = request_key;
  IF FOUND THEN
    IF prior.operation <> 'lapse' OR prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'result', prior.result);
  END IF;
  FOR row_item IN SELECT s.id, s.status FROM public.subscriptions s
    WHERE (s.status = 'active' AND s.period_end < as_of) OR (s.status = 'grace' AND s.grace_until < as_of) ORDER BY s.id FOR UPDATE LOOP
    IF row_item.status = 'active' THEN
      UPDATE public.subscriptions SET status = 'past_due' WHERE id = row_item.id;
      PERFORM public.billing_event(row_item.id, 'lapse', 'mark_past_due', 'active', 'past_due', jsonb_build_object('asOf', to_char(as_of, 'YYYY-MM-DD')), actor);
      due := due + 1;
    ELSE
      UPDATE public.subscriptions SET status = 'suspended' WHERE id = row_item.id;
      PERFORM public.billing_event(row_item.id, 'lapse', 'suspend', 'grace', 'suspended', jsonb_build_object('asOf', to_char(as_of, 'YYYY-MM-DD')), actor);
      suspended := suspended + 1;
    END IF;
  END LOOP;
  payload := jsonb_build_object('asOf', to_char(as_of, 'YYYY-MM-DD'), 'pastDue', due, 'suspended', suspended);
  INSERT INTO public.subscription_operations (actor_user_id, idempotency_key, operation, request, result) VALUES (actor, request_key, 'lapse', request_doc, payload);
  RETURN jsonb_build_object('outcome', 'ok', 'result', payload);
END $lapse$;
ALTER FUNCTION public.apply_subscription_lapse(text, date, text) OWNER TO vinclea_billing;
REVOKE ALL ON FUNCTION public.apply_subscription_lapse(text, date, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.apply_subscription_lapse(text, date, text) TO vinclea_auth;

-- History for the platform panel (catalog readers). NULL when the session is not authorized.
CREATE FUNCTION public.read_subscription_history(session_digest text, target_subscription uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $history$
BEGIN
  IF target_subscription IS NULL THEN RAISE EXCEPTION 'Invalid subscription query' USING ERRCODE = '22023'; END IF;
  IF public.billing_actor(session_digest, false) IS NULL THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.subscriptions s WHERE s.id = target_subscription) THEN RETURN jsonb_build_object('missing', true); END IF;
  RETURN jsonb_build_object(
    'events', coalesce((SELECT jsonb_agg(x.item ORDER BY x.at DESC, x.id DESC) FROM (
      SELECT e.id, e.occurred_at AS at, jsonb_build_object('id', e.id, 'kind', e.kind, 'action', e.action, 'from', e.from_status, 'to', e.to_status,
        'detail', e.detail, 'at', to_char(e.occurred_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')) AS item
      FROM public.subscription_events e WHERE e.subscription_id = target_subscription ORDER BY e.occurred_at DESC, e.id DESC LIMIT 100) x), '[]'::jsonb),
    'payments', coalesce((SELECT jsonb_agg(x.item ORDER BY x.at DESC, x.id DESC) FROM (
      SELECT p.id, p.provider_occurred_at AS at, jsonb_build_object('id', p.id, 'provider', p.provider, 'eventId', p.provider_event_id, 'kind', p.kind,
        'amountMinor', p.amount_minor, 'currency', p.currency, 'coversTo', to_char(p.covers_to, 'YYYY-MM-DD'),
        'at', to_char(p.provider_occurred_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')) AS item
      FROM public.subscription_payments p WHERE p.subscription_id = target_subscription ORDER BY p.provider_occurred_at DESC, p.id DESC LIMIT 100) x), '[]'::jsonb));
END $history$;
ALTER FUNCTION public.read_subscription_history(text, uuid) OWNER TO vinclea_billing;
REVOKE ALL ON FUNCTION public.read_subscription_history(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_subscription_history(text, uuid) TO vinclea_auth;

-- Platform listing gains the new fields.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_platform_subscriptions';
  patched := replace(def, '''periodEnd'', to_char(x.period_end, ''YYYY-MM-DD''))',
    '''periodEnd'', to_char(x.period_end, ''YYYY-MM-DD''), ''graceUntil'', to_char(x.grace_until, ''YYYY-MM-DD''), ''accepted'', x.operationally_accepted_at IS NOT NULL)');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'subscription listing patch did not apply'; END IF;
  EXECUTE patched;
END $$;

-- Rights: past_due and grace keep working until suspension (candidate); suspended, cancelled and pending_activation grant none.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'resolve_tenant_entitlement';
  patched := replace(def, 'NOT IN (''trial'', ''active'')', 'NOT IN (''trial'', ''active'', ''past_due'', ''grace'')');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'entitlement patch did not apply'; END IF;
  EXECUTE patched;
END $$;

-- Suspended or cancelled institutions cannot mutate (BR-17: reads and exports stay; nothing is deleted).
GRANT SELECT (id, tenant_id, status, created_at) ON public.subscriptions TO vinclea_structure;
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'structure_begin';
  patched := replace(def, '  RETURN jsonb_build_object(''outcome'', ''proceed'', ''actor'', actor);',
    '  IF EXISTS (SELECT 1 FROM (SELECT s.status FROM public.subscriptions s WHERE s.tenant_id = target_tenant ORDER BY (s.status = ''cancelled''), s.created_at DESC, s.id DESC LIMIT 1) latest
    WHERE latest.status IN (''suspended'', ''cancelled'')) THEN RETURN jsonb_build_object(''outcome'', ''not_entitled''); END IF;
  RETURN jsonb_build_object(''outcome'', ''proceed'', ''actor'', actor);');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'structure_begin patch did not apply'; END IF;
  EXECUTE patched;
END $$;

-- The two F04 functions that predate structure_begin get the same guard after their idempotent replay.
DO $$
DECLARE fn text; def text; patched text;
BEGIN
  FOREACH fn IN ARRAY ARRAY['create_campus_building', 'create_campus_floor'] LOOP
    SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = fn;
    patched := regexp_replace(def, '(prior\.result\);\s+END IF;)',
      E'\\1\n  IF EXISTS (SELECT 1 FROM (SELECT s.status FROM public.subscriptions s WHERE s.tenant_id = target_tenant ORDER BY (s.status = ''cancelled''), s.created_at DESC, s.id DESC LIMIT 1) latest\n    WHERE latest.status IN (''suspended'', ''cancelled'')) THEN PERFORM set_config(''vinclea.tenant_id'', '''', true); RETURN jsonb_build_object(''outcome'', ''not_entitled''); END IF;');
    IF def IS NULL OR patched = def THEN RAISE EXCEPTION '% guard patch did not apply', fn; END IF;
    EXECUTE patched;
  END LOOP;
END $$;

-- The institution sees its own subscription (needs subscription:view); never another institution's.
GRANT SELECT (plan_version_id, period_start, period_end, grace_until, operationally_accepted_at) ON public.subscriptions TO vinclea_structure;
GRANT SELECT (id, key, name, version) ON public.plan_versions TO vinclea_structure;
GRANT SELECT ON public.plan_entitlements TO vinclea_structure;
CREATE FUNCTION public.read_my_subscription(session_digest text, target_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $mine$
DECLARE sub record; result jsonb;
BEGIN
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'subscription:view') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN NULL;
  END IF;
  SELECT s.id, s.status, s.period_start, s.period_end, s.grace_until, s.operationally_accepted_at, s.plan_version_id, v.key AS plan_key, v.name AS plan_name, v.version AS plan_version
    INTO sub FROM public.subscriptions s JOIN public.plan_versions v ON v.id = s.plan_version_id
    WHERE s.tenant_id = target_tenant ORDER BY (s.status = 'cancelled'), s.created_at DESC, s.id DESC LIMIT 1;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('subscription', NULL); END IF;
  result := jsonb_build_object('subscription', jsonb_build_object('status', sub.status, 'planKey', sub.plan_key, 'planName', sub.plan_name, 'planVersion', sub.plan_version,
    'periodStart', to_char(sub.period_start, 'YYYY-MM-DD'), 'periodEnd', to_char(sub.period_end, 'YYYY-MM-DD'), 'graceUntil', to_char(sub.grace_until, 'YYYY-MM-DD'),
    'canChangeData', sub.status NOT IN ('suspended', 'cancelled'),
    'entitlements', coalesce((SELECT jsonb_agg(jsonb_build_object('key', e.key, 'limit', e."limit") ORDER BY e.key) FROM public.plan_entitlements e WHERE e.plan_version_id = sub.plan_version_id), '[]'::jsonb)));
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN result;
END $mine$;
ALTER FUNCTION public.read_my_subscription(text, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_my_subscription(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_my_subscription(text, uuid) TO vinclea_auth;

-- Closed denial-audit vocabulary gains the new platform operations.
DO $$
DECLARE def text; patched text; cons text;
BEGIN
  SELECT pg_get_constraintdef(c.oid) INTO cons FROM pg_constraint c WHERE c.conname = 'platform_denials_operation_check' AND c.conrelid = 'public.platform_denials'::regclass;
  IF cons IS NULL OR position('''subscription.read''' IN cons) = 0 THEN RAISE EXCEPTION 'denial constraint not found'; END IF;
  ALTER TABLE public.platform_denials DROP CONSTRAINT platform_denials_operation_check;
  EXECUTE 'ALTER TABLE public.platform_denials ADD CONSTRAINT platform_denials_operation_check ' ||
    replace(cons, '''subscription.read''', '''subscription.read'', ''subscription.transition'', ''subscription.payment'', ''subscription.lapse'', ''subscription.history''');
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'record_platform_denial';
  patched := replace(def, '''subscription.read''', '''subscription.read'', ''subscription.transition'', ''subscription.payment'', ''subscription.lapse'', ''subscription.history''');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'denial function patch did not apply'; END IF;
  EXECUTE patched;
END $$;

-- The institution scope reports whether the member may see the subscription.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_my_structure_scope';
  patched := replace(def, '''campuses'', coalesce((',
    '''canSubscription'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''subscription:view''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce((');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'scope patch 1 did not apply'; END IF;
  def := patched;
  patched := replace(def, 'OR (entry->>''canPortal'')::boolean;', 'OR (entry->>''canPortal'')::boolean OR (entry->>''canSubscription'')::boolean;');
  IF patched = def THEN RAISE EXCEPTION 'scope patch 2 did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
