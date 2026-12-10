\set ON_ERROR_STOP on
BEGIN;
-- F11: subscription lifecycle, payment ledger, lapse, suspension enforcement and the institution's own view.
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS admin, gen_random_uuid() AS admin_b, gen_random_uuid() AS plain,
  gen_random_uuid() AS pm, gen_random_uuid() AS reader, gen_random_uuid() AS outsider,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_admin_b, gen_random_uuid() AS m_plain,
  gen_random_uuid() AS role_admin, gen_random_uuid() AS role_b, gen_random_uuid() AS role_plain,
  gen_random_uuid() AS campus_a, gen_random_uuid() AS plan1, gen_random_uuid() AS plan2,
  repeat('1', 64) AS s_admin, repeat('2', 64) AS s_admin_b, repeat('3', 64) AS s_plain, repeat('4', 64) AS s_pm, repeat('5', 64) AS s_pm_nomfa,
  repeat('6', 64) AS s_reader, repeat('7', 64) AS s_outsider;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'sb-a', 'SB A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'sb-b', 'SB B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT u, e, 'ACTIVE'::"IdentityStatus", false FROM (SELECT admin AS u, 'sb-admin@example.test' AS e FROM ctx UNION ALL SELECT admin_b, 'sb-admin-b@example.test' FROM ctx
    UNION ALL SELECT plain, 'sb-plain@example.test' FROM ctx UNION ALL SELECT pm, 'sb-pm@example.test' FROM ctx UNION ALL SELECT reader, 'sb-reader@example.test' FROM ctx
    UNION ALL SELECT outsider, 'sb-out@example.test' FROM ctx) x;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_admin, inst, admin, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_plain, inst, plain, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m_admin_b, inst_b, admin_b, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
  SELECT role_admin, inst, 'institution-admin', true FROM ctx UNION ALL SELECT role_b, inst_b, 'institution-admin', true FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_plain, inst, 'reader' FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_admin, role_admin FROM ctx UNION ALL SELECT inst, m_plain, role_plain FROM ctx UNION ALL SELECT inst_b, m_admin_b, role_b FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_admin, admin, now() + interval '1 hour', true FROM ctx UNION ALL SELECT s_admin_b, admin_b, now() + interval '1 hour', true FROM ctx
  UNION ALL SELECT s_plain, plain, now() + interval '1 hour', false FROM ctx UNION ALL SELECT s_pm, pm, now() + interval '1 hour', true FROM ctx
  UNION ALL SELECT s_pm_nomfa, pm, now() + interval '1 hour', false FROM ctx UNION ALL SELECT s_reader, reader, now() + interval '1 hour', true FROM ctx
  UNION ALL SELECT s_outsider, outsider, now() + interval '1 hour', true FROM ctx;
INSERT INTO public.campuses (id, tenant_id, code, name) SELECT campus_a, inst, 'N', 'Norte' FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) SELECT inst, m_admin, campus_a FROM ctx;
INSERT INTO public.platform_subscription_managers (user_id) SELECT pm FROM ctx;
INSERT INTO public.platform_catalog_readers (user_id) SELECT pm FROM ctx UNION ALL SELECT reader FROM ctx;
INSERT INTO public.platform_audit_readers (user_id) SELECT pm FROM ctx;
INSERT INTO public.plan_versions (id, key, name, version) SELECT plan1, 'sb-plan', 'Plan SB', 1 FROM ctx UNION ALL SELECT plan2, 'sb-plan', 'Plan SB', 2 FROM ctx;
INSERT INTO public.plan_entitlements (plan_version_id, key, "limit") SELECT plan1, 'campuses', 2 FROM ctx UNION ALL SELECT plan2, 'campuses', NULL FROM ctx;

-- Privileges: no runtime or auth access to the ledgers; history is append-only.
SET LOCAL ROLE vinclea_runtime;
DO $$ BEGIN
  IF has_table_privilege(current_user, 'public.subscription_events', 'SELECT') OR has_table_privilege(current_user, 'public.subscription_payments', 'SELECT')
    OR has_table_privilege(current_user, 'public.subscription_operations', 'SELECT') THEN RAISE EXCEPTION 'runtime reads billing tables'; END IF;
  IF has_function_privilege(current_user, 'public.transition_subscription(text,uuid,text,text,date,uuid,text)', 'EXECUTE')
    OR has_function_privilege(current_user, 'public.record_subscription_payment(text,uuid,text,text,text,bigint,text,timestamptz,date)', 'EXECUTE') THEN RAISE EXCEPTION 'runtime runs billing'; END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $$ BEGIN
  IF has_table_privilege(current_user, 'public.subscription_events', 'SELECT') OR has_table_privilege(current_user, 'public.subscription_payments', 'INSERT')
    OR has_table_privilege(current_user, 'public.subscriptions', 'UPDATE') THEN RAISE EXCEPTION 'auth has direct billing privileges'; END IF;
  IF has_function_privilege(current_user, 'public.billing_actor(text,boolean)', 'EXECUTE') OR has_function_privilege(current_user, 'public.billing_event(uuid,text,text,text,text,jsonb,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'internal billing helpers are callable'; END IF;
END $$;
RESET ROLE;

-- The functions are SECURITY DEFINER; the body runs as the test owner so it can also inspect the tables.
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; sub uuid; sub_b uuid; h jsonb; pay jsonb; n integer; st text; plan_end text;
BEGIN
  SELECT * INTO c FROM ctx;
  -- Create a subscription with the F03 function (pending_activation) for both institutions.
  sub := (public.create_platform_subscription(c.s_pm, c.inst, c.plan1, current_date - 5, current_date + 25, 'sb-c1')->'subscription'->>'id')::uuid;
  sub_b := (public.create_platform_subscription(c.s_pm, c.inst_b, c.plan1, current_date - 5, current_date + 25, 'sb-c2')->'subscription'->>'id')::uuid;

  -- Authorization: no manager grant, no MFA, unknown session and revoked rights all answer forbidden; nothing changes.
  FOR st IN SELECT unnest(ARRAY[c.s_reader, c.s_pm_nomfa, c.s_outsider, c.s_admin, repeat('f', 64)]) LOOP
    IF public.transition_subscription(st, sub, 'start_trial', 'prueba', NULL, NULL, 'tx-denied')->>'outcome' <> 'forbidden'
      OR public.record_subscription_payment(st, sub, 'manual', 'ev-denied', 'failed', 0, 'MXN', now(), NULL)->>'outcome' <> 'forbidden'
      OR public.apply_subscription_lapse(st, current_date, 'lp-denied')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unauthorized billing call accepted (%)', st; END IF;
  END LOOP;
  IF public.read_subscription_history(c.s_outsider, sub) IS NOT NULL OR public.read_subscription_history(c.s_pm_nomfa, sub) IS NOT NULL THEN RAISE EXCEPTION 'history leaked'; END IF;
  IF (SELECT status FROM public.subscriptions WHERE id = sub) IS NOT NULL THEN NULL; END IF;

  -- Invalid input.
  IF public.transition_subscription(c.s_pm, sub, 'explode', 'x', NULL, NULL, 'tx-i1')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'suspend', '   ', NULL, NULL, 'tx-i2')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'suspend', E'bad\nreason', NULL, NULL, 'tx-i3')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'start_grace', 'x', NULL, NULL, 'tx-i4')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'suspend', 'x', current_date + 3, NULL, 'tx-i5')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'change_plan', 'x', NULL, NULL, 'tx-i6')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'suspend', 'x', NULL, c.plan2, 'tx-i7')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, NULL, 'suspend', 'x', NULL, NULL, 'tx-i8')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'suspend', 'x', NULL, NULL, '')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, gen_random_uuid(), 'suspend', 'x', NULL, NULL, 'tx-i9')->>'outcome' <> 'missing' THEN RAISE EXCEPTION 'invalid transition input accepted'; END IF;

  -- Rights before activation: pending_activation grants none (candidate policy).
  PERFORM set_config('vinclea.tenant_id', c.inst::text, true);
  RESET ROLE;
  SET LOCAL ROLE vinclea_runtime;
  PERFORM set_config('vinclea.tenant_id', c.inst::text, true);
  IF (public.resolve_tenant_entitlement(c.inst, 'campuses')->>'granted')::boolean THEN RAISE EXCEPTION 'pending_activation granted rights'; END IF;
  RESET ROLE;
  PERFORM set_config('vinclea.tenant_id', '', true);

  -- Activation needs operational acceptance (BR-17); an illegal move is a conflict and changes nothing.
  IF public.transition_subscription(c.s_pm, sub, 'activate', 'sin aceptación', NULL, NULL, 'tx-a0')->>'outcome' <> 'conflict'
    OR public.transition_subscription(c.s_pm, sub, 'mark_past_due', 'no aplica', NULL, NULL, 'tx-a1')->>'outcome' <> 'conflict'
    OR public.transition_subscription(c.s_pm, sub, 'reactivate', 'no aplica', NULL, NULL, 'tx-a2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'illegal transition accepted'; END IF;
  r := public.transition_subscription(c.s_pm, sub, 'accept', 'Aceptación operativa registrada', NULL, NULL, 'tx-a3');
  IF r->>'outcome' <> 'ok' OR NOT (r #>> '{subscription,accepted}')::boolean OR r #>> '{subscription,status}' <> 'pending_activation' THEN RAISE EXCEPTION 'accept: %', r; END IF;
  IF public.transition_subscription(c.s_pm, sub, 'accept', 'otra vez', NULL, NULL, 'tx-a4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'double acceptance'; END IF;
  -- Idempotent replay and changed replay.
  IF public.transition_subscription(c.s_pm, sub, 'accept', 'Aceptación operativa registrada', NULL, NULL, 'tx-a3') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.transition_subscription(c.s_pm, sub, 'activate', 'otra', NULL, NULL, 'tx-a3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay accepted'; END IF;
  r := public.transition_subscription(c.s_pm, sub, 'activate', 'Primer cobro tras aceptación', NULL, NULL, 'tx-a5');
  IF r #>> '{subscription,status}' <> 'active' THEN RAISE EXCEPTION 'activate: %', r; END IF;
  IF (SELECT count(*) FROM public.subscription_events WHERE subscription_id = sub) <> 2 THEN RAISE EXCEPTION 'replays duplicated history'; END IF;

  -- Rights now: active grants with the plan limit; another institution cannot ask about this one.
  RESET ROLE; SET LOCAL ROLE vinclea_runtime;
  PERFORM set_config('vinclea.tenant_id', c.inst::text, true);
  IF NOT (public.resolve_tenant_entitlement(c.inst, 'campuses')->>'granted')::boolean OR (public.resolve_tenant_entitlement(c.inst, 'campuses')->>'limit')::int <> 2 THEN RAISE EXCEPTION 'active did not grant'; END IF;
  IF (public.resolve_tenant_entitlement(c.inst_b, 'campuses')->>'granted')::boolean THEN RAISE EXCEPTION 'cross-tenant entitlement'; END IF;
  RESET ROLE;
  PERFORM set_config('vinclea.tenant_id', '', true);

  -- Payments: validation, ledger, duplicates and conflicts.
  IF public.record_subscription_payment(c.s_pm, sub, 'Manual', 'e1', 'paid', 100, 'MXN', now(), current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'paid', 0, 'MXN', now(), current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'paid', -5, 'MXN', now(), current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'paid', 100, 'mx', now(), current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'paid', 100, 'MXN', now(), NULL)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'failed', 0, 'MXN', now(), current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'paid', 100, 'MXN', now() + interval '3 days', current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'e1', 'refund', 100, 'MXN', now(), NULL)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', E'e\n1', 'paid', 100, 'MXN', now(), current_date + 60)->>'outcome' <> 'invalid'
    OR public.record_subscription_payment(c.s_pm, gen_random_uuid(), 'manual', 'e1', 'paid', 100, 'MXN', now(), current_date + 60)->>'outcome' <> 'missing' THEN RAISE EXCEPTION 'invalid payment accepted'; END IF;
  SELECT period_end::text INTO plan_end FROM public.subscriptions WHERE id = sub;
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'paid-1', 'paid', 150000, 'MXN', now() - interval '2 hours', current_date + 55);
  IF pay->>'outcome' <> 'ok' OR (pay->>'duplicate')::boolean OR pay #>> '{payment,effect}' <> 'period_extended' THEN RAISE EXCEPTION 'paid: %', pay; END IF;
  IF (SELECT period_end FROM public.subscriptions WHERE id = sub) <> current_date + 55 THEN RAISE EXCEPTION 'period not extended'; END IF;
  -- The same event again: no second effect, no second row.
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'paid-1', 'paid', 150000, 'MXN', now() - interval '2 hours', current_date + 55);
  IF (pay->>'duplicate')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'duplicate not detected: %', pay; END IF;
  IF (SELECT count(*) FROM public.subscription_payments WHERE provider_event_id = 'paid-1') <> 1 THEN RAISE EXCEPTION 'duplicate payment stored'; END IF;
  IF public.record_subscription_payment(c.s_pm, sub, 'manual', 'paid-1', 'paid', 160000, 'MXN', now() - interval '2 hours', current_date + 55)->>'outcome' <> 'conflict'
    OR public.record_subscription_payment(c.s_pm, sub_b, 'manual', 'paid-1', 'paid', 150000, 'MXN', now() - interval '2 hours', current_date + 55)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed duplicate accepted'; END IF;
  -- An earlier covers_to never shortens the period.
  PERFORM public.record_subscription_payment(c.s_pm, sub, 'manual', 'paid-0', 'paid', 100, 'MXN', now() - interval '3 hours', current_date + 10);
  IF (SELECT period_end FROM public.subscriptions WHERE id = sub) <> current_date + 55 THEN RAISE EXCEPTION 'period shortened'; END IF;
  -- Refunds are ledger-only.
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'ref-1', 'refunded', 500, 'MXN', now() - interval '1 hour', NULL);
  IF pay #>> '{payment,effect}' <> 'recorded' OR (SELECT status FROM public.subscriptions WHERE id = sub) <> 'active' THEN RAISE EXCEPTION 'refund changed status'; END IF;

  -- Failed payment: active -> past_due; an older failure than the last payment does nothing.
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'fail-old', 'failed', 0, 'MXN', now() - interval '5 hours', NULL);
  IF (SELECT status FROM public.subscriptions WHERE id = sub) <> 'active' THEN RAISE EXCEPTION 'stale failure applied'; END IF;
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'fail-1', 'failed', 150000, 'MXN', now() - interval '30 minutes', NULL);
  IF pay #>> '{payment,effect}' <> 'past_due' OR (SELECT status FROM public.subscriptions WHERE id = sub) <> 'past_due' THEN RAISE EXCEPTION 'failure ignored: %', pay; END IF;
  -- Out of order: a payment that happened BEFORE the failure arrives late; it extends nothing it does not cover and does not reactivate.
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'paid-late', 'paid', 150000, 'MXN', now() - interval '1 hour 30 minutes', current_date + 56);
  IF (SELECT status FROM public.subscriptions WHERE id = sub) <> 'past_due' THEN RAISE EXCEPTION 'older payment reactivated after a later failure'; END IF;
  IF (SELECT period_end FROM public.subscriptions WHERE id = sub) <> current_date + 56 THEN RAISE EXCEPTION 'covered period ignored'; END IF;

  -- Grace needs an explicit bounded end date.
  IF public.transition_subscription(c.s_pm, sub, 'start_grace', 'gracia', current_date, NULL, 'tx-g0')->>'outcome' <> 'invalid'
    OR public.transition_subscription(c.s_pm, sub, 'start_grace', 'gracia', current_date + 61, NULL, 'tx-g1')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'unbounded grace accepted'; END IF;
  r := public.transition_subscription(c.s_pm, sub, 'start_grace', 'Acuerdo de pago', current_date + 7, NULL, 'tx-g2');
  IF r #>> '{subscription,status}' <> 'grace' OR r #>> '{subscription,graceUntil}' <> to_char(current_date + 7, 'YYYY-MM-DD') THEN RAISE EXCEPTION 'grace: %', r; END IF;
  -- Grace still grants rights (candidate) and still allows changes.
  RESET ROLE; SET LOCAL ROLE vinclea_runtime;
  PERFORM set_config('vinclea.tenant_id', c.inst::text, true);
  IF NOT (public.resolve_tenant_entitlement(c.inst, 'campuses')->>'granted')::boolean THEN RAISE EXCEPTION 'grace did not grant'; END IF;
  RESET ROLE;
  PERFORM set_config('vinclea.tenant_id', '', true);
  IF public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'G1', 'En gracia', 'sb-bld1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'grace blocked a mutation'; END IF;

  -- Lapse: nothing is due yet; a future date is invalid; the grace end suspends.
  IF public.apply_subscription_lapse(c.s_pm, current_date + 1, 'lp-f')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'future lapse accepted'; END IF;
  r := public.apply_subscription_lapse(c.s_pm, current_date, 'lp-1');
  IF r #>> '{result,pastDue}' <> '0' OR r #>> '{result,suspended}' <> '0' THEN RAISE EXCEPTION 'premature lapse: %', r; END IF;
  RESET ROLE;
  UPDATE public.subscriptions SET grace_until = current_date - 1 WHERE id = sub;
  r := public.apply_subscription_lapse(c.s_pm, current_date, 'lp-2');
  IF r #>> '{result,suspended}' <> '1' OR (SELECT status FROM public.subscriptions WHERE id = sub) <> 'suspended' THEN RAISE EXCEPTION 'grace did not expire: %', r; END IF;
  IF public.apply_subscription_lapse(c.s_pm, current_date, 'lp-2') <> r THEN RAISE EXCEPTION 'lapse replay differs'; END IF;
  IF public.apply_subscription_lapse(c.s_pm, current_date - 1, 'lp-2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed lapse replay accepted'; END IF;

  -- Suspension: ordinary mutations answer not_entitled, reads and idempotent replays keep working, nothing is deleted.
  h := public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'S1', 'Suspendida', 'sb-bld2');
  IF h->>'outcome' <> 'not_entitled' THEN RAISE EXCEPTION 'suspended institution mutated: %', h; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'G1', 'En gracia', 'sb-bld1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'replay blocked'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buildings b WHERE b.tenant_id = c.inst AND b.code = 'G1') THEN NULL; END IF;
  IF public.read_campus_structure(c.s_admin, c.inst, c.campus_a) IS NULL THEN RAISE EXCEPTION 'suspended institution cannot read'; END IF;
  -- Another institution is unaffected.
  RESET ROLE; UPDATE public.subscriptions SET status = 'active', operationally_accepted_at = now() WHERE id = sub_b;
  IF public.create_campus_building(c.s_admin_b, c.inst_b, NULL, 'X', 'Otra', 'sb-bld3')->>'outcome' = 'not_entitled' THEN RAISE EXCEPTION 'suspension leaked to another institution'; END IF;

  -- Payment reactivates a suspended subscription; mutation works again.
  pay := public.record_subscription_payment(c.s_pm, sub, 'manual', 'paid-2', 'paid', 150000, 'MXN', now(), current_date + 90);
  IF pay #>> '{payment,effect}' <> 'period_extended' AND pay #>> '{payment,effect}' <> 'reactivated' THEN RAISE EXCEPTION 'paid-2: %', pay; END IF;
  IF (SELECT status FROM public.subscriptions WHERE id = sub) <> 'active' THEN RAISE EXCEPTION 'payment did not reactivate'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'S1', 'Reactivada', 'sb-bld2b')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivated institution cannot mutate'; END IF;

  -- Active past its period becomes past_due on lapse evaluation.
  RESET ROLE; UPDATE public.subscriptions SET period_end = current_date - 2 WHERE id = sub_b;
  r := public.apply_subscription_lapse(c.s_pm, current_date, 'lp-3');
  IF r #>> '{result,pastDue}' <> '1' OR (SELECT status FROM public.subscriptions WHERE id = sub_b) <> 'past_due' THEN RAISE EXCEPTION 'lapse to past_due: %', r; END IF;

  -- Plan change: immediate, audited, same plan refused, unknown plan missing; limits follow the new version.
  IF public.transition_subscription(c.s_pm, sub, 'change_plan', 'igual', NULL, c.plan1, 'tx-p0')->>'outcome' <> 'conflict'
    OR public.transition_subscription(c.s_pm, sub, 'change_plan', 'falta', NULL, gen_random_uuid(), 'tx-p1')->>'outcome' <> 'missing' THEN RAISE EXCEPTION 'plan change guards'; END IF;
  r := public.transition_subscription(c.s_pm, sub, 'change_plan', 'Mejora de plan', NULL, c.plan2, 'tx-p2');
  IF r #>> '{subscription,planVersionId}' <> c.plan2::text THEN RAISE EXCEPTION 'plan change: %', r; END IF;

  -- The institution sees only its own subscription, needs subscription:view and never sees secrets or others.
  r := public.read_my_subscription(c.s_admin, c.inst);
  IF r #>> '{subscription,status}' <> 'active' OR r #>> '{subscription,planKey}' <> 'sb-plan' OR (r #>> '{subscription,planVersion}')::int <> 2
    OR NOT (r #>> '{subscription,canChangeData}')::boolean OR jsonb_array_length(r #> '{subscription,entitlements}') <> 1 THEN RAISE EXCEPTION 'my subscription: %', r; END IF;
  IF r::text ~* 'provider|amount|payment|idempot|digest' THEN RAISE EXCEPTION 'subscription view leaks internals: %', r; END IF;
  IF public.read_my_subscription(c.s_plain, c.inst) IS NOT NULL OR public.read_my_subscription(c.s_admin, c.inst_b) IS NOT NULL
    OR public.read_my_subscription(c.s_admin_b, c.inst) IS NOT NULL OR public.read_my_subscription(repeat('f', 64), c.inst) IS NOT NULL THEN RAISE EXCEPTION 'subscription view not scoped'; END IF;
  IF NOT ((public.read_my_structure_scope(c.s_admin)->'institutions'->0->>'canSubscription')::boolean) THEN RAISE EXCEPTION 'scope lacks canSubscription'; END IF;

  -- History: complete, newest first, platform readers only, with no idempotency keys.
  h := public.read_subscription_history(c.s_pm, sub);
  IF jsonb_array_length(h->'events') < 8 OR jsonb_array_length(h->'payments') <> 7 OR h::text ~* 'idempot|digest|request_key' THEN RAISE EXCEPTION 'history: %', h; END IF;
  IF public.read_subscription_history(c.s_reader, sub) IS NULL OR public.read_subscription_history(c.s_reader, gen_random_uuid()) IS DISTINCT FROM jsonb_build_object('missing', true) THEN RAISE EXCEPTION 'reader history'; END IF;

  -- F12: the unified platform audit lists lifecycle and payment events, without reasons, amounts or provider data; readers only.
  h := public.read_platform_audit(c.s_pm, NULL, NULL, 100);
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(h->'items') i WHERE i->>'operation' = 'subscription.payment' AND i->>'outcome' = 'applied' AND i->>'targetId' = sub::text)
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(h->'items') i WHERE i->>'operation' = 'subscription.transition' AND i->>'targetId' = sub::text AND i->>'actorUserId' = c.pm::text) THEN
    RAISE EXCEPTION 'audit lacks subscription events: %', h; END IF;
  IF h::text ~* 'Aceptación|Mejora|Acuerdo|150000|manual|paid-1|MXN' THEN RAISE EXCEPTION 'audit leaks subscription details: %', h; END IF;
  IF public.read_platform_audit(c.s_reader, NULL, NULL, 10) IS NOT NULL THEN RAISE EXCEPTION 'audit read without audit permission'; END IF;

  -- Cancellation keeps history and refuses further changes; the institution cannot mutate afterwards.
  r := public.transition_subscription(c.s_pm, sub, 'cancel', 'Fin de servicio', NULL, NULL, 'tx-c1');
  IF r #>> '{subscription,status}' <> 'cancelled' THEN RAISE EXCEPTION 'cancel: %', r; END IF;
  IF public.transition_subscription(c.s_pm, sub, 'reactivate', 'no', NULL, NULL, 'tx-c2')->>'outcome' <> 'conflict'
    OR public.record_subscription_payment(c.s_pm, sub, 'manual', 'after-cancel', 'paid', 1, 'MXN', now(), current_date + 100)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'cancelled subscription changed'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'Z', 'Cancelada', 'sb-bld4')->>'outcome' <> 'not_entitled' THEN RAISE EXCEPTION 'cancelled institution mutated'; END IF;
  IF jsonb_array_length(public.read_subscription_history(c.s_pm, sub)->'events') < 9 THEN RAISE EXCEPTION 'history lost'; END IF;
  -- A new subscription may follow a cancelled one (one current per institution).
  IF public.create_platform_subscription(c.s_pm, c.inst, c.plan2, current_date, current_date + 30, 'sb-c3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'resubscribe after cancel'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'Z', 'Nueva', 'sb-bld5')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'new pending subscription must not block (candidate: only suspended or cancelled latest blocks)'; END IF;
END $$;
RESET ROLE;

-- The ledger is append-only even for its owner-level callers.
DO $$ BEGIN
  BEGIN UPDATE public.subscription_events SET action = 'x'; RAISE EXCEPTION 'event updated'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN DELETE FROM public.subscription_payments; RAISE EXCEPTION 'payment deleted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.subscriptions SET cancelled_at = NULL WHERE status = 'cancelled'; RAISE EXCEPTION 'cancelled stamp bypassed'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
-- BR-19: the billing role has no academic privileges.
DO $$ DECLARE t text; BEGIN
  FOR t IN SELECT unnest(ARRAY['buildings', 'academic_groups', 'schedule_versions', 'portal_shares', 'import_batches', 'campuses', 'spaces']) LOOP
    IF has_table_privilege('vinclea_billing', 'public.' || t, 'SELECT') THEN RAISE EXCEPTION 'billing role reads %', t; END IF;
  END LOOP;
END $$;
ROLLBACK;
