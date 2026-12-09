\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS campus, gen_random_uuid() AS campus2,
  gen_random_uuid() AS campus_b, gen_random_uuid() AS catalog_user, gen_random_uuid() AS unit_user,
  gen_random_uuid() AS m_catalog, gen_random_uuid() AS m_unit, gen_random_uuid() AS role_catalog, gen_random_uuid() AS role_unit,
  repeat('1', 64) AS s_catalog, repeat('2', 64) AS s_unit, repeat('3', 64) AS s_catalog_nomfa;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'acad-ops-a', 'Acad A', 'America/Tijuana', 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT inst_b, 'acad-ops-b', 'Acad B', 'America/Tijuana', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.campuses (id, tenant_id, code, name)
  SELECT campus, inst, 'MAIN', 'Main' FROM ctx UNION ALL SELECT campus2, inst, 'SECOND', 'Second' FROM ctx
  UNION ALL SELECT campus_b, inst_b, 'MAIN', 'Main B' FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT catalog_user, 'acad-catalog@example.test', 'ACTIVE'::"IdentityStatus", true FROM ctx
  UNION ALL SELECT unit_user, 'acad-unit@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_catalog, inst, catalog_user, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_unit, inst, unit_user, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_catalog, inst, 'catalog-manager' FROM ctx
  UNION ALL SELECT role_unit, inst, 'unit-manager' FROM ctx;
INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT inst, role_catalog, (SELECT id FROM public.permissions WHERE key = 'academic-catalog:manage') FROM ctx
  UNION ALL SELECT inst, role_unit, (SELECT id FROM public.permissions WHERE key = 'structure:manage') FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_catalog, role_catalog FROM ctx UNION ALL SELECT inst, m_unit, role_unit FROM ctx;
-- Catalog manager has NO campus grant on purpose (institution-wide permission).
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) SELECT inst, m_unit, campus FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_catalog, catalog_user, now() + interval '1 hour', true FROM ctx
  UNION ALL SELECT s_unit, unit_user, now() + interval '1 hour', false FROM ctx
  UNION ALL SELECT s_catalog_nomfa, catalog_user, now() + interval '1 hour', false FROM ctx;

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; lvl uuid; lvl2 uuid; prog uuid; root uuid; child uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  -- Levels.
  r := public.create_academic_level(c.s_catalog, c.inst, ' PRIM ', 'Primaria', 1, 'l1');
  IF r->>'outcome' <> 'ok' OR r->'level'->>'code' <> 'PRIM' THEN RAISE EXCEPTION 'level: %', r; END IF;
  lvl := (r->'level'->>'id')::uuid;
  IF public.create_academic_level(c.s_catalog, c.inst, 'PRIM', 'Primaria', 1, 'l1') <> r THEN RAISE EXCEPTION 'level replay differs'; END IF;
  IF public.create_academic_level(c.s_catalog, c.inst, 'PRIM', 'Otra', 1, 'l1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.create_academic_level(c.s_catalog, c.inst, 'PRIM', 'Dup', 2, 'l2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'dup level'; END IF;
  IF public.create_academic_level(c.s_catalog, c.inst, 'X', 'X', -1, 'l3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'negative position'; END IF;
  lvl2 := (public.create_academic_level(c.s_catalog, c.inst, 'UNI', 'Licenciatura', 2, 'l4')->'level'->>'id')::uuid;
  -- Permission boundaries: unit manager cannot edit the catalog; catalog manager cannot create units.
  IF public.create_academic_level(c.s_unit, c.inst, 'Z', 'Z', 1, 'l5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unit manager edited catalog'; END IF;
  IF public.create_academic_level(c.s_catalog_nomfa, c.inst, 'Z', 'Z', 1, 'l5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'catalog without MFA'; END IF;
  IF public.create_academic_level(c.s_catalog, c.inst_b, 'Z', 'Z', 1, 'l5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'other institution'; END IF;
  IF public.create_academic_unit(c.s_catalog, c.inst, c.campus, NULL, 'U', 'U', 'u0')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'catalog manager created unit'; END IF;
  -- Programs and grades.
  r := public.create_academic_program(c.s_catalog, c.inst, lvl2, 'ING', 'Ingeniería', 'p1');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'program: %', r; END IF;
  prog := (r->'program'->>'id')::uuid;
  IF public.create_academic_program(c.s_catalog, c.inst, gen_random_uuid(), 'X', 'X', 'p2')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown level'; END IF;
  IF public.create_academic_program(c.s_catalog, c.inst, lvl2, 'ING', 'Dup', 'p3')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'dup program'; END IF;
  IF public.create_academic_grade(c.s_catalog, c.inst, lvl, NULL, '1', 'Primero', 1, 'g1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'primary grade without program'; END IF;
  IF public.create_academic_grade(c.s_catalog, c.inst, lvl2, prog, 'S1', 'Semestre 1', 1, 'g2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'university grade'; END IF;
  IF public.create_academic_grade(c.s_catalog, c.inst, lvl, prog, 'X', 'Cruzado', 1, 'g3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'program of another level'; END IF;
  IF public.create_academic_grade(c.s_catalog, c.inst, lvl, NULL, '1', 'Dup', 1, 'g4')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'dup grade'; END IF;
  IF public.create_academic_grade(c.s_catalog, c.inst, lvl, NULL, '9', 'Pos', 5000, 'g5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'position range'; END IF;
  -- Units: hierarchy within a campus, campus grant required.
  r := public.create_academic_unit(c.s_unit, c.inst, c.campus, NULL, 'FAC', 'Facultad', 'u1');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'unit: %', r; END IF;
  root := (r->'unit'->>'id')::uuid;
  r := public.create_academic_unit(c.s_unit, c.inst, c.campus, root, 'DEP', 'Departamento', 'u2');
  IF r->>'outcome' <> 'ok' OR (r->'unit'->>'parentId')::uuid <> root THEN RAISE EXCEPTION 'child unit: %', r; END IF;
  IF public.create_academic_unit(c.s_unit, c.inst, c.campus, gen_random_uuid(), 'X', 'X', 'u3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown parent'; END IF;
  IF public.create_academic_unit(c.s_unit, c.inst, c.campus, NULL, 'FAC', 'Dup', 'u4')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'dup unit'; END IF;
  IF public.create_academic_unit(c.s_unit, c.inst, c.campus2, NULL, 'X', 'X', 'u5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus without grant'; END IF;
  IF public.create_academic_unit(c.s_unit, c.inst, c.campus_b, NULL, 'X', 'X', 'u6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'external campus'; END IF;
  RESET ROLE;
  INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) SELECT inst, m_unit, campus2 FROM ctx;
  SET LOCAL ROLE vinclea_auth;
  -- A parent from another campus is not reachable even with grants on both.
  IF public.create_academic_unit(c.s_unit, c.inst, c.campus2, root, 'X', 'X', 'u7')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'parent from another campus'; END IF;
END $$;
RESET ROLE;
DO $$
DECLARE n integer;
BEGIN
  SELECT count(*) INTO n FROM public.academic_levels WHERE code IN ('PRIM', 'UNI');
  IF n <> 2 THEN RAISE EXCEPTION 'expected 2 levels, got %', n; END IF;
  IF coalesce(current_setting('vinclea.tenant_id', true), '') <> '' THEN RAISE EXCEPTION 'tenant setting leaked'; END IF;
END $$;
SET LOCAL ROLE vinclea_auth;
DO $$ BEGIN
  BEGIN PERFORM public.structure_begin('x', gen_random_uuid(), NULL, 'p', 'k', 'level.create', '{}'); RAISE EXCEPTION 'auth ran helper';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM 1 FROM public.academic_levels; RAISE EXCEPTION 'auth read levels';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;
