\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_free, gen_random_uuid() AS inst_b,
  gen_random_uuid() AS admin, gen_random_uuid() AS plain, gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain,
  gen_random_uuid() AS m_free, gen_random_uuid() AS role_admin, gen_random_uuid() AS role_plain, gen_random_uuid() AS role_free,
  gen_random_uuid() AS inst_zero, gen_random_uuid() AS m_zero, gen_random_uuid() AS role_zero, gen_random_uuid() AS plan_zero,
  gen_random_uuid() AS plan_limited, gen_random_uuid() AS plan_open, gen_random_uuid() AS plan_without,
  repeat('9', 64) AS s_admin, repeat('a', 64) AS s_plain, repeat('b', 64) AS s_free;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.plan_versions (id, key, name, version)
  SELECT plan_limited, 'cc-limited', 'Limited', 1 FROM ctx UNION ALL SELECT plan_open, 'cc-open', 'Open', 1 FROM ctx
  UNION ALL SELECT plan_without, 'cc-without', 'Without', 1 FROM ctx UNION ALL SELECT plan_zero, 'cc-zero', 'Zero', 1 FROM ctx;
INSERT INTO public.plan_entitlements (plan_version_id, key, "limit")
  SELECT plan_limited, 'campuses', 2 FROM ctx UNION ALL SELECT plan_open, 'campuses', NULL FROM ctx
  UNION ALL SELECT plan_without, 'courses', 5 FROM ctx UNION ALL SELECT plan_zero, 'campuses', 0 FROM ctx;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'cc-a', 'CC A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT inst_free, 'cc-free', 'CC Free', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT inst_b, 'cc-b', 'CC B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT inst_zero, 'cc-zero', 'CC Zero', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.subscriptions (tenant_id, plan_version_id, status, period_start, period_end)
  SELECT inst, plan_limited, 'trial', DATE '2027-01-01', DATE '2028-01-01' FROM ctx
  UNION ALL SELECT inst_zero, plan_zero, 'active', DATE '2027-01-01', DATE '2028-01-01' FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'cc-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx
  UNION ALL SELECT plain, 'cc-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_admin, inst, admin, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_plain, inst, plain, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m_free, inst_free, admin, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m_zero, inst_zero, admin, 'ACTIVE'::"IdentityStatus" FROM ctx;
-- The trigger gives institution-admin the F04 permissions, campus:manage included.
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
  SELECT role_admin, inst, 'institution-admin', true FROM ctx UNION ALL SELECT role_free, inst_free, 'institution-admin', true FROM ctx
  UNION ALL SELECT role_zero, inst_zero, 'institution-admin', true FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_plain, inst, 'reader' FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_admin, role_admin FROM ctx UNION ALL SELECT inst, m_plain, role_plain FROM ctx UNION ALL SELECT inst_free, m_free, role_free FROM ctx UNION ALL SELECT inst_zero, m_zero, role_zero FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_admin, admin, now() + interval '1 hour', true FROM ctx UNION ALL SELECT s_plain, plain, now() + interval '1 hour', false FROM ctx;

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; campus uuid; scope jsonb;
BEGIN
  SELECT * INTO c FROM ctx;
  -- Before any campus exists the administrator is listed so the creation form can be offered.
  scope := public.read_my_structure_scope(c.s_admin);
  IF jsonb_array_length(scope->'institutions') <> 3 OR NOT (scope->'institutions'->0->>'canCreateCampus')::boolean THEN RAISE EXCEPTION 'scope: %', scope; END IF;
  r := public.create_institution_campus(c.s_admin, c.inst, ' NORTE ', 'Campus Norte', 'c1');
  IF r->>'outcome' <> 'ok' OR r->'campus'->>'code' <> 'NORTE' THEN RAISE EXCEPTION 'create: %', r; END IF;
  campus := (r->'campus'->>'id')::uuid;
  IF public.create_institution_campus(c.s_admin, c.inst, 'NORTE', 'Campus Norte', 'c1') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.create_institution_campus(c.s_admin, c.inst, 'NORTE', 'Otro', 'c1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.create_institution_campus(c.s_admin, c.inst, 'NORTE', 'Dup', 'c2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate code'; END IF;
  -- The creator is granted the new campus and can manage it right away.
  IF public.read_campus_structure(c.s_admin, c.inst, campus)->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'creator has no grant'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, campus, 'A', 'Edificio', 'c3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'creator cannot build'; END IF;
  -- Other members are not granted the campus.
  IF public.read_campus_structure(c.s_plain, c.inst, campus)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'other member granted'; END IF;
  -- Plan limit (2): the second succeeds, the third is refused.
  IF public.create_institution_campus(c.s_admin, c.inst, 'SUR', 'Campus Sur', 'c4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'second campus'; END IF;
  IF public.create_institution_campus(c.s_admin, c.inst, 'ESTE', 'Campus Este', 'c5')->>'outcome' <> 'limit_reached' THEN RAISE EXCEPTION 'limit not applied'; END IF;
  -- Without permission, in another institution, with bad input or unknown session.
  IF public.create_institution_campus(c.s_plain, c.inst, 'X', 'X', 'c6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member created campus'; END IF;
  IF public.create_institution_campus(c.s_admin, c.inst_b, 'X', 'X', 'c6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'other institution'; END IF;
  IF public.create_institution_campus(repeat('f', 64), c.inst, 'X', 'X', 'c6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session'; END IF;
  IF public.create_institution_campus(c.s_admin, c.inst, ' ', 'X', 'c7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blank code'; END IF;
  -- Grace: with no subscription the first campus is allowed, the second is not.
  IF public.create_institution_campus(c.s_admin, c.inst_free, 'G1', 'Primer campus', 'c8')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'first campus refused without subscription'; END IF;
  IF public.create_institution_campus(c.s_admin, c.inst_free, 'X', 'X', 'c8b')->>'outcome' <> 'not_entitled' THEN RAISE EXCEPTION 'second campus accepted without subscription'; END IF;
  IF public.create_institution_campus(c.s_plain, c.inst_free, 'Y', 'Y', 'c8c')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'grace must not bypass permission'; END IF;
  RESET ROLE;
  -- Subscription states and plans (the institution already has its first campus): pending_activation grants nothing; a plan without `campuses` grants nothing; null limit is uncapped.
  INSERT INTO public.subscriptions (tenant_id, plan_version_id, status, period_start, period_end)
    SELECT inst_free, plan_limited, 'pending_activation', '2027-01-01', '2028-01-01' FROM ctx;
  SET LOCAL ROLE vinclea_auth;
  IF public.create_institution_campus(c.s_admin, c.inst_free, 'X', 'X', 'c9')->>'outcome' <> 'not_entitled' THEN RAISE EXCEPTION 'pending_activation accepted'; END IF;
  RESET ROLE;
  UPDATE public.subscriptions SET plan_version_id = c.plan_without, status = 'active' WHERE tenant_id = c.inst_free;
  SET LOCAL ROLE vinclea_auth;
  IF public.create_institution_campus(c.s_admin, c.inst_free, 'X', 'X', 'c10')->>'outcome' <> 'not_entitled' THEN RAISE EXCEPTION 'plan without campuses accepted'; END IF;
  RESET ROLE;
  UPDATE public.subscriptions SET plan_version_id = c.plan_open WHERE tenant_id = c.inst_free;
  SET LOCAL ROLE vinclea_auth;
  -- A plan whose limit is 0 refuses even the first campus: the grace only covers a missing right.
  IF public.create_institution_campus(c.s_admin, c.inst_zero, 'Z1', 'Cero', 'z1')->>'outcome' <> 'limit_reached' THEN RAISE EXCEPTION 'limit 0 must refuse'; END IF;
  FOR i IN 1..3 LOOP
    IF public.create_institution_campus(c.s_admin, c.inst_free, 'U' || i, 'Campus ' || i, 'u' || i)->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'uncapped campus %', i; END IF;
  END LOOP;
END $$;
RESET ROLE;
DO $$
DECLARE n integer;
BEGIN
  SELECT count(*) INTO n FROM public.campuses WHERE code IN ('NORTE', 'SUR', 'ESTE', 'X');
  IF n <> 2 THEN RAISE EXCEPTION 'only NORTE and SUR expected, got %', n; END IF;
  SELECT count(*) INTO n FROM public.campuses WHERE code IN ('G1', 'Z1', 'Y');
  IF n <> 1 THEN RAISE EXCEPTION 'only the grace campus G1 expected, got %', n; END IF;
  IF coalesce(current_setting('vinclea.tenant_id', true), '') <> '' THEN RAISE EXCEPTION 'tenant setting leaked'; END IF;
END $$;
ROLLBACK;
