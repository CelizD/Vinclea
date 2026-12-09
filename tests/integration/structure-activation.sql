\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS admin, gen_random_uuid() AS plain,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain, gen_random_uuid() AS m_b, gen_random_uuid() AS role_admin,
  gen_random_uuid() AS role_plain, gen_random_uuid() AS role_b,
  gen_random_uuid() AS campus_a, gen_random_uuid() AS campus_b2,
  repeat('9', 64) AS s_admin, repeat('a', 64) AS s_plain;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'sa-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'sa-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'sa-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'sa-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_admin, inst, admin, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_plain, inst, plain, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m_b, inst_b, admin, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
  SELECT role_admin, inst, 'institution-admin', true FROM ctx UNION ALL SELECT role_b, inst_b, 'institution-admin', true FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_plain, inst, 'reader' FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_admin, role_admin FROM ctx UNION ALL SELECT inst, m_plain, role_plain FROM ctx UNION ALL SELECT inst_b, m_b, role_b FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_admin, admin, now() + interval '1 hour', true FROM ctx UNION ALL SELECT s_plain, plain, now() + interval '1 hour', false FROM ctx;
-- A campus with a grant for the administrator (and one in another institution).
INSERT INTO public.campuses (id, tenant_id, code, name)
  SELECT campus_a, inst, 'N', 'Norte' FROM ctx UNION ALL SELECT campus_b2, inst_b, 'B', 'Otro' FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT m.tenant_id, m.id, c.id FROM public.memberships m JOIN public.campuses c ON c.tenant_id = m.tenant_id
  WHERE m.id IN (SELECT m_admin FROM ctx UNION SELECT m_b FROM ctx);

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; campus uuid; campus_b uuid; r jsonb; b uuid; f uuid; u1 uuid; u2 uuid; sh uuid; lv uuid; pr uuid; gr uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  campus := c.campus_a; campus_b := c.campus_b2;
  b := (public.create_campus_building(c.s_admin, c.inst, campus, 'A', 'Edificio', 'k1')->'building'->>'id')::uuid;
  f := (public.create_campus_floor(c.s_admin, c.inst, campus, b, 1, 'Piso 1', true, 'k2')->'floor'->>'id')::uuid;
  u1 := (public.create_academic_unit(c.s_admin, c.inst, campus, NULL, 'U1', 'Unidad 1', 'k3')->'unit'->>'id')::uuid;
  u2 := (public.create_academic_unit(c.s_admin, c.inst, campus, u1, 'U2', 'Unidad 2', 'k4')->'unit'->>'id')::uuid;
  sh := (public.create_campus_shift(c.s_admin, c.inst, campus, 'M', 'Mañana', 'k5')->'shift'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  pr := (public.create_academic_program(c.s_admin, c.inst, lv, 'P', 'Programa', 'k7')->'program'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, pr, 'G', 'Grado', 1, 'k8')->'grade'->>'id')::uuid;

  -- Parents with active children cannot be deactivated (no cascade).
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'building', b, false, 's1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'building with active floor'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'unit', u1, false, 's2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'unit with active child'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'level', lv, false, 's3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'level with active program'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'program', pr, false, 's4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'program with active grade'; END IF;

  -- Leaf first, then parent; the result is idempotent and replays return the stored result.
  r := public.set_structure_active(c.s_admin, c.inst, campus, 'floor', f, false, 's5');
  IF r->>'outcome' <> 'ok' OR (r->'element'->>'active')::boolean THEN RAISE EXCEPTION 'deactivate floor: %', r; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'floor', f, false, 's5') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'floor', f, true, 's5')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'floor', f, false, 's6')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'no-op repeat'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'building', b, false, 's7')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate building'; END IF;
  -- Nothing can be created under an inactive parent and a child cannot be reactivated under it.
  IF public.create_campus_floor(c.s_admin, c.inst, campus, b, 2, 'Piso 2', false, 's8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'floor under inactive building'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'floor', f, true, 's9')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'floor reactivated under inactive building'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'building', b, true, 's10')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate building'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'floor', f, true, 's11')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate floor'; END IF;

  -- Units: child first; a child cannot be created or reactivated under an inactive parent.
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'unit', u2, false, 's12')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate child unit'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'unit', u1, false, 's13')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate parent unit'; END IF;
  IF public.create_academic_unit(c.s_admin, c.inst, campus, u1, 'U3', 'Unidad 3', 's14')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unit under inactive parent'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'unit', u2, true, 's15')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'unit reactivated under inactive parent'; END IF;

  -- Shifts: no new blocks on an inactive shift.
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'shift', sh, false, 's16')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate shift'; END IF;
  IF public.create_schedule_block(c.s_admin, c.inst, campus, sh, 1, '08:00', '09:00', 's17')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'block on inactive shift'; END IF;

  -- Academic catalog: grade, program, then level; nothing is created under inactive parents.
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'grade', gr, false, 's18')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate grade'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'program', pr, false, 's19')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate program'; END IF;
  IF public.create_academic_grade(c.s_admin, c.inst, lv, pr, 'G2', 'Grado 2', 2, 's20')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'grade under inactive program'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'grade', gr, true, 's21')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'grade reactivated under inactive program'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'level', lv, false, 's22')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate level'; END IF;
  IF public.create_academic_program(c.s_admin, c.inst, lv, 'P2', 'Programa 2', 's23')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'program under inactive level'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'program', pr, true, 's24')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'program reactivated under inactive level'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'level', lv, true, 's25')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate level'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'program', pr, true, 's26')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate program'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'grade', gr, true, 's27')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate grade'; END IF;

  -- Reads expose the flag.
  IF (public.read_academic_catalog(c.s_admin, c.inst)->'levels'->0->>'active') <> 'true' THEN RAISE EXCEPTION 'catalog lacks active'; END IF;
  r := public.read_campus_structure(c.s_admin, c.inst, campus)->'structure';
  IF (r->'shifts'->0->>'active') <> 'false' OR (r->'buildings'->0->>'active') <> 'true' OR (r->'buildings'->0->'floors'->0->>'active') <> 'true'
    OR (r->'units'->0->>'active') IS NULL THEN RAISE EXCEPTION 'structure lacks active: %', r; END IF;

  -- Denials: no permission, other institution, another campus's element, wrong scope, bad input, unknown session.
  IF public.set_structure_active(c.s_plain, c.inst, campus, 'building', b, false, 'd1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.set_structure_active(c.s_plain, c.inst, NULL, 'level', lv, false, 'd2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member catalog'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst_b, campus_b, 'building', b, false, 'd3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant element: other institution must not see it'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst_b, campus, 'building', b, false, 'd4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'foreign campus'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus_b, 'building', b, false, 'd5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus of another institution'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst_b, NULL, 'level', lv, false, 'd6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'foreign level'; END IF;
  IF public.set_structure_active(repeat('f', 64), c.inst, campus, 'building', b, false, 'd7')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, NULL, 'building', b, false, 'd8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'building without campus'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'level', lv, false, 'd9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'level with campus'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'campus', b, false, 'd10')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'campus kind accepted'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'building', b, NULL, 'd11')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'null flag'; END IF;
  IF public.set_structure_active(c.s_admin, c.inst, campus, 'building', gen_random_uuid(), false, 'd12')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown element'; END IF;
  -- An element of another campus of the same institution is not reachable through this campus.
  RESET ROLE;
  -- The runtime role cannot change the flag directly.
  SET LOCAL ROLE vinclea_runtime;
  BEGIN
    UPDATE public.buildings SET active = false;
    RAISE EXCEPTION 'runtime updated buildings';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
