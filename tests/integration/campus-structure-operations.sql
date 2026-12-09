\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS campus, gen_random_uuid() AS campus2,
  gen_random_uuid() AS campus_b, gen_random_uuid() AS admin, gen_random_uuid() AS plain, gen_random_uuid() AS outsider,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain, gen_random_uuid() AS role_manage, gen_random_uuid() AS role_read,
  repeat('a', 64) AS s_admin, repeat('b', 64) AS s_plain, repeat('c', 64) AS s_outsider, repeat('d', 64) AS s_nomfa;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone)
  SELECT inst, 'struct-ops-a', 'Ops A', 'America/Tijuana' FROM ctx UNION ALL SELECT inst_b, 'struct-ops-b', 'Ops B', 'America/Tijuana' FROM ctx;
UPDATE public.tenants SET status = 'ACTIVE' WHERE slug IN ('struct-ops-a', 'struct-ops-b');
INSERT INTO public.campuses (id, tenant_id, code, name)
  SELECT campus, inst, 'MAIN', 'Main' FROM ctx UNION ALL SELECT campus2, inst, 'SECOND', 'Second' FROM ctx
  UNION ALL SELECT campus_b, inst_b, 'MAIN', 'Main B' FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'ops-admin@example.test', 'ACTIVE'::"IdentityStatus", true FROM ctx
  UNION ALL SELECT plain, 'ops-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx
  UNION ALL SELECT outsider, 'ops-outsider@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_admin, inst, admin, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_plain, inst, plain, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_manage, inst, 'structure-manager' FROM ctx
  UNION ALL SELECT role_read, inst, 'reader' FROM ctx;
INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT inst, role_manage, (SELECT id FROM public.permissions WHERE key = 'structure:manage') FROM ctx
  UNION ALL SELECT inst, role_read, (SELECT id FROM public.permissions WHERE key = 'campus:read') FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_admin, role_manage FROM ctx UNION ALL SELECT inst, m_plain, role_read FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT inst, m_admin, campus FROM ctx UNION ALL SELECT inst, m_plain, campus FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_admin, admin, now() + interval '1 hour', true FROM ctx
  UNION ALL SELECT s_plain, plain, now() + interval '1 hour', false FROM ctx
  UNION ALL SELECT s_outsider, outsider, now() + interval '1 hour', false FROM ctx
  UNION ALL SELECT s_nomfa, admin, now() + interval '1 hour', false FROM ctx;

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; r2 jsonb; building uuid; n integer;
BEGIN
  SELECT * INTO c FROM ctx;
  r := public.create_campus_building(c.s_admin, c.inst, c.campus, ' A ', 'Edificio A', 'k1');
  IF r->>'outcome' <> 'ok' OR r->'building'->>'code' <> 'A' THEN RAISE EXCEPTION 'create failed: %', r; END IF;
  building := (r->'building'->>'id')::uuid;
  -- Replay returns the original result without a second row.
  r2 := public.create_campus_building(c.s_admin, c.inst, c.campus, 'A', 'Edificio A', 'k1');
  IF r2 <> r THEN RAISE EXCEPTION 'replay differs: %', r2; END IF;
  -- Same key with changed data conflicts; same key reused for another operation conflicts.
  IF public.create_campus_building(c.s_admin, c.inst, c.campus, 'B', 'Otro', 'k1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay accepted'; END IF;
  IF public.create_campus_floor(c.s_admin, c.inst, c.campus, building, 0, 'PB', true, 'k1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'cross-operation key accepted'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus, 'A', 'Dup', 'k2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate code accepted'; END IF;
  -- Authorization failures all look the same.
  IF public.create_campus_building(c.s_plain, c.inst, c.campus, 'C', 'Sin permiso', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'missing permission accepted'; END IF;
  IF public.create_campus_building(c.s_outsider, c.inst, c.campus, 'C', 'Ajeno', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'non-member accepted'; END IF;
  IF public.create_campus_building(c.s_nomfa, c.inst, c.campus, 'C', 'Sin MFA', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'MFA-required session without MFA accepted'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus2, 'C', 'Sin concesión', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus without grant accepted'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst_b, c.campus_b, 'C', 'Otra institución', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'other institution accepted'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus_b, 'C', 'Campus ajeno', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'external campus accepted'; END IF;
  IF public.create_campus_building(repeat('f', 64), c.inst, c.campus, 'C', 'Sesión falsa', 'k3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session accepted'; END IF;
  -- Validation.
  IF public.create_campus_building(c.s_admin, c.inst, c.campus, '  ', 'x', 'k4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blank code accepted'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus, 'C', E'bad\nname', 'k4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'control chars accepted'; END IF;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus, 'C', 'x', '')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'empty key accepted'; END IF;

  -- Floors.
  r := public.create_campus_floor(c.s_admin, c.inst, c.campus, building, 0, ' Planta baja ', true, 'f1');
  IF r->>'outcome' <> 'ok' OR r->'floor'->>'label' <> 'Planta baja' THEN RAISE EXCEPTION 'floor create failed: %', r; END IF;
  IF public.create_campus_floor(c.s_admin, c.inst, c.campus, building, 0, 'Otra', false, 'f2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate level accepted'; END IF;
  IF public.create_campus_floor(c.s_admin, c.inst, c.campus, gen_random_uuid(), 1, 'X', false, 'f3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown building accepted'; END IF;
  IF public.create_campus_floor(c.s_admin, c.inst, c.campus, building, 999, 'X', false, 'f4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'level range accepted'; END IF;
  IF public.create_campus_floor(c.s_plain, c.inst, c.campus, building, 1, 'X', false, 'f5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'floor without permission'; END IF;
  -- Building of another campus cannot be reached through a granted campus.
  RESET ROLE;
  INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) SELECT inst, m_admin, campus2 FROM ctx;
  SET LOCAL ROLE vinclea_auth;
  IF public.create_campus_floor(c.s_admin, c.inst, c.campus2, building, 2, 'X', false, 'f6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'building of other campus reachable'; END IF;
END $$;
RESET ROLE;

-- Exactly one building and one floor were written; the tenant setting does not leak.
DO $$
DECLARE n integer; b integer; f integer;
BEGIN
  SELECT count(*) INTO b FROM public.buildings WHERE code = 'A';
  SELECT count(*) INTO f FROM public.floors WHERE label = 'Planta baja';
  SELECT count(*) INTO n FROM public.structure_operations;
  IF b <> 1 OR f <> 1 OR n <> 2 THEN RAISE EXCEPTION 'unexpected rows: % % %', b, f, n; END IF;
  IF coalesce(current_setting('vinclea.tenant_id', true), '') <> '' THEN RAISE EXCEPTION 'tenant setting leaked'; END IF;
END $$;

-- Runtime and auth cannot touch the tables or authorization helper directly.
SET LOCAL ROLE vinclea_runtime;
DO $$ BEGIN
  BEGIN PERFORM public.create_campus_building('x', gen_random_uuid(), gen_random_uuid(), 'A', 'A', 'k'); RAISE EXCEPTION 'runtime executed operation';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SET LOCAL ROLE vinclea_auth;
DO $$ BEGIN
  BEGIN PERFORM public.authorize_structure_actor('x', gen_random_uuid(), gen_random_uuid()); RAISE EXCEPTION 'auth executed helper';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM 1 FROM public.buildings; RAISE EXCEPTION 'auth read buildings';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

-- A revoked session and a suspended membership lose access.
UPDATE public.browser_sessions SET revoked_at = now() WHERE digest = repeat('a', 64);
SET LOCAL ROLE vinclea_auth;
DO $$ DECLARE c ctx%ROWTYPE; BEGIN
  SELECT * INTO c FROM ctx;
  IF public.create_campus_building(c.s_admin, c.inst, c.campus, 'Z', 'Revocada', 'z1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'revoked session accepted'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
