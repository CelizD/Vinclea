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
DECLARE c ctx%ROWTYPE; campus uuid; campus_b uuid; r jsonb; b uuid; b2 uuid; f uuid; u1 uuid; u2 uuid; sh uuid; lv uuid; lv2 uuid; pr uuid; gr uuid; gr2 uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  campus := c.campus_a; campus_b := c.campus_b2;
  b := (public.create_campus_building(c.s_admin, c.inst, campus, 'A', 'Edificio', 'k1')->'building'->>'id')::uuid;
  b2 := (public.create_campus_building(c.s_admin, c.inst, campus, 'B', 'Edificio B', 'k1b')->'building'->>'id')::uuid;
  f := (public.create_campus_floor(c.s_admin, c.inst, campus, b, 1, 'Piso 1', false, 'k2')->'floor'->>'id')::uuid;
  u1 := (public.create_academic_unit(c.s_admin, c.inst, campus, NULL, 'U1', 'Unidad 1', 'k3')->'unit'->>'id')::uuid;
  u2 := (public.create_academic_unit(c.s_admin, c.inst, campus, u1, 'U2', 'Unidad 2', 'k4')->'unit'->>'id')::uuid;
  sh := (public.create_campus_shift(c.s_admin, c.inst, campus, 'M', 'Mañana', 'k5')->'shift'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  lv2 := (public.create_academic_level(c.s_admin, c.inst, 'L2', 'Nivel 2', 2, 'k6b')->'level'->>'id')::uuid;
  pr := (public.create_academic_program(c.s_admin, c.inst, lv, 'P', 'Programa', 'k7')->'program'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, pr, 'G', 'Grado', 1, 'k8')->'grade'->>'id')::uuid;
  gr2 := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G2', 'Grado 2', 2, 'k9')->'grade'->>'id')::uuid;

  -- Every kind can be edited; ids and relations are untouched.
  r := public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, ' AA ', ' Edificio Nuevo ', NULL, 'e1');
  IF r->>'outcome' <> 'ok' OR r->'element'->>'code' <> 'AA' OR r->'element'->>'name' <> 'Edificio Nuevo' THEN RAISE EXCEPTION 'edit building: %', r; END IF;
  IF (public.read_campus_structure(c.s_admin, c.inst, campus)->'structure'->'buildings'->0->>'code') <> 'AA'
    OR jsonb_array_length(public.read_campus_structure(c.s_admin, c.inst, campus)->'structure'->'buildings'->0->'floors') <> 1 THEN RAISE EXCEPTION 'building edit not visible or lost floors'; END IF;
  -- Replays return the stored result; changed data under the same key conflicts.
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, ' AA ', ' Edificio Nuevo ', NULL, 'e1') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, 'AA', 'Otro', NULL, 'e1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  -- Same values under a new key succeed (no-op); keeping the own code is not a duplicate.
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, 'AA', 'Edificio Nuevo', NULL, 'e2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'no-op edit'; END IF;
  r := public.update_structure_element(c.s_admin, c.inst, campus, 'floor', f, NULL, 'Planta uno', true, 'e3');
  IF r->>'outcome' <> 'ok' OR r->'element'->>'label' <> 'Planta uno' OR NOT (r->'element'->>'accessible')::boolean THEN RAISE EXCEPTION 'edit floor: %', r; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'unit', u2, 'U2X', 'Unidad dos', NULL, 'e4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit unit'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'shift', sh, 'T', 'Tarde', NULL, 'e5')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit shift'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'level', lv, 'LX', 'Nivel X', NULL, 'e6')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit level'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'program', pr, 'PX', 'Programa X', NULL, 'e7')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit program'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'grade', gr, 'GX', 'Grado X', NULL, 'e8')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit grade'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'campus', campus, 'NN', 'Norte nuevo', NULL, 'e9')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit campus'; END IF;
  r := public.read_academic_catalog(c.s_admin, c.inst);
  IF (r->'levels'->0->>'code') <> 'LX' OR (r->'levels'->0->'programs'->0->>'code') <> 'PX' THEN RAISE EXCEPTION 'catalog edits not visible: %', r; END IF;

  -- Duplicate codes in the same scope are refused; the same code in another scope is allowed.
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b2, 'AA', 'Choque', NULL, 'd1')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate building code'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'unit', u1, 'U2X', 'Choque', NULL, 'd2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate unit code'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'level', lv2, 'LX', 'Choque', NULL, 'd3')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate level code'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'grade', gr2, 'GX', 'Choque', NULL, 'd4')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate grade code'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'campus', campus, 'NN', 'Mismo', NULL, 'd5')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'own campus code'; END IF;
  -- Grade codes are unique per level only: the same code under another level is fine.
  IF public.create_academic_grade(c.s_admin, c.inst, lv2, NULL, 'GX', 'Otro nivel', 1, 'd6')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'grade code per level'; END IF;

  -- Denials and invalid input.
  IF public.update_structure_element(c.s_plain, c.inst, campus, 'building', b, 'Z', 'Z', NULL, 'n1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.update_structure_element(c.s_plain, c.inst, NULL, 'level', lv, 'Z', 'Z', NULL, 'n2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member catalog'; END IF;
  IF public.update_structure_element(c.s_plain, c.inst, NULL, 'campus', campus, 'Z', 'Z', NULL, 'n3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member campus'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst_b, campus_b, 'building', b, 'Z', 'Z', NULL, 'n4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'foreign element'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst_b, campus, 'building', b, 'Z', 'Z', NULL, 'n5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'foreign campus'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'campus', campus_b, 'Z', 'Z', NULL, 'n6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'campus of another institution'; END IF;
  IF public.update_structure_element(repeat('f', 64), c.inst, campus, 'building', b, 'Z', 'Z', NULL, 'n7')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', gen_random_uuid(), 'Z', 'Z', NULL, 'n8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown element'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, ' ', 'Z', NULL, 'n9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blank code'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, 'Z', repeat('x', 201), NULL, 'n10')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'long name'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, 'Z', E'a\nb', NULL, 'n11')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'control char'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'building', b, 'Z', 'Z', true, 'n12')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'accessible on building'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'floor', f, 'Z', 'Z', true, 'n13')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'code on floor'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'floor', f, NULL, 'Z', NULL, 'n14')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'floor without accessible'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, NULL, 'building', b, 'Z', 'Z', NULL, 'n15')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'building without campus'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'level', lv, 'Z', 'Z', NULL, 'n16')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'level with campus'; END IF;
  IF public.update_structure_element(c.s_admin, c.inst, campus, 'space', b, 'Z', 'Z', NULL, 'n17')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'unknown kind'; END IF;
  RESET ROLE;
  SET LOCAL ROLE vinclea_runtime;
  BEGIN
    UPDATE public.buildings SET name = 'x';
    RAISE EXCEPTION 'runtime updated buildings';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
