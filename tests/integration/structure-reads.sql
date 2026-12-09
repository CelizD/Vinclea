\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS campus, gen_random_uuid() AS campus2,
  gen_random_uuid() AS campus_b, gen_random_uuid() AS u1, gen_random_uuid() AS u2, gen_random_uuid() AS u3,
  gen_random_uuid() AS m1, gen_random_uuid() AS m2, gen_random_uuid() AS m3, gen_random_uuid() AS m1b,
  gen_random_uuid() AS role_manage, gen_random_uuid() AS role_read, gen_random_uuid() AS role_catalog, gen_random_uuid() AS role_b,
  repeat('6', 64) AS s_manager, repeat('7', 64) AS s_reader, repeat('8', 64) AS s_catalog;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'reads-a', 'Reads A', 'America/Tijuana', 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT inst_b, 'reads-b', 'Reads B', 'America/Tijuana', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.campuses (id, tenant_id, code, name)
  SELECT campus, inst, 'MAIN', 'Main' FROM ctx UNION ALL SELECT campus2, inst, 'SECOND', 'Second' FROM ctx
  UNION ALL SELECT campus_b, inst_b, 'MAIN', 'Main B' FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT u1, 'reads-manager@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx
  UNION ALL SELECT u2, 'reads-reader@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx
  UNION ALL SELECT u3, 'reads-catalog@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m1, inst, u1, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m2, inst, u2, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m3, inst, u3, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m1b, inst_b, u1, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key)
  SELECT role_manage, inst, 'r-manage' FROM ctx UNION ALL SELECT role_read, inst, 'r-read' FROM ctx
  UNION ALL SELECT role_catalog, inst, 'r-catalog' FROM ctx UNION ALL SELECT role_b, inst_b, 'r-b' FROM ctx;
INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT inst, role_manage, (SELECT id FROM public.permissions WHERE key = 'structure:manage') FROM ctx
  UNION ALL SELECT inst, role_read, (SELECT id FROM public.permissions WHERE key = 'campus:read') FROM ctx
  UNION ALL SELECT inst, role_catalog, (SELECT id FROM public.permissions WHERE key = 'academic-catalog:manage') FROM ctx
  UNION ALL SELECT inst_b, role_b, (SELECT id FROM public.permissions WHERE key = 'campus:read') FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m1, role_manage FROM ctx UNION ALL SELECT inst, m2, role_read FROM ctx
  UNION ALL SELECT inst, m3, role_catalog FROM ctx UNION ALL SELECT inst_b, m1b, role_b FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT inst, m1, campus FROM ctx UNION ALL SELECT inst, m2, campus FROM ctx UNION ALL SELECT inst_b, m1b, campus_b FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_manager, u1, now() + interval '1 hour', false FROM ctx UNION ALL SELECT s_reader, u2, now() + interval '1 hour', false FROM ctx
  UNION ALL SELECT s_catalog, u3, now() + interval '1 hour', false FROM ctx;

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; b uuid; sh uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  b := (public.create_campus_building(c.s_manager, c.inst, c.campus, 'A', 'Edificio A', 'r1')->'building'->>'id')::uuid;
  PERFORM public.create_campus_floor(c.s_manager, c.inst, c.campus, b, 0, 'PB', true, 'r2');
  PERFORM public.create_academic_unit(c.s_manager, c.inst, c.campus, NULL, 'FAC', 'Facultad', 'r3');
  sh := (public.create_campus_shift(c.s_manager, c.inst, c.campus, 'AM', 'Matutino', 'r4')->'shift'->>'id')::uuid;
  PERFORM public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 1, '07:00', '07:50', 'r5');
  PERFORM public.create_calendar_exception(c.s_manager, c.inst, c.campus, NULL, DATE '2027-01-12', 'NO_CLASSES', 'Festivo', '[]', 'r6');
  PERFORM public.create_academic_level(c.s_catalog, c.inst, 'PRIM', 'Primaria', 1, 'r7');
  -- Another campus' data must not appear in campus structure.
  RESET ROLE;
  INSERT INTO public.buildings (tenant_id, campus_id, code, name) SELECT inst, campus2, 'OTHER', 'Otro campus' FROM ctx;
  INSERT INTO public.buildings (tenant_id, campus_id, code, name) SELECT inst_b, campus_b, 'EXT', 'Externo' FROM ctx;
  SET LOCAL ROLE vinclea_auth;

  r := public.read_campus_structure(c.s_manager, c.inst, c.campus);
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'read: %', r; END IF;
  IF jsonb_array_length(r->'structure'->'buildings') <> 1 OR r->'structure'->'buildings'->0->>'code' <> 'A'
     OR jsonb_array_length(r->'structure'->'buildings'->0->'floors') <> 1
     OR jsonb_array_length(r->'structure'->'units') <> 1
     OR jsonb_array_length(r->'structure'->'shifts'->0->'blocks') <> 1
     OR jsonb_array_length(r->'structure'->'exceptions') <> 1 THEN RAISE EXCEPTION 'unexpected structure: %', r; END IF;
  IF public.read_campus_structure(c.s_reader, c.inst, c.campus)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'reader read structure'; END IF;
  IF public.read_campus_structure(c.s_catalog, c.inst, c.campus)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'catalog manager read campus'; END IF;
  IF public.read_campus_structure(c.s_manager, c.inst, c.campus2)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus without grant'; END IF;
  IF public.read_campus_structure(c.s_manager, c.inst_b, c.campus_b)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read other institution'; END IF;
  IF public.read_campus_structure(c.s_manager, c.inst, c.campus_b)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read external campus'; END IF;
  IF public.read_campus_structure(repeat('f', 64), c.inst, c.campus)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session'; END IF;

  r := public.read_academic_catalog(c.s_catalog, c.inst);
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'levels') <> 1 THEN RAISE EXCEPTION 'catalog: %', r; END IF;
  IF public.read_academic_catalog(c.s_manager, c.inst)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'manager read catalog'; END IF;
  IF public.read_academic_catalog(c.s_catalog, c.inst_b)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'catalog other institution'; END IF;

  -- Scope discovery lists only the actor's own manageable institutions and campuses.
  r := public.read_my_structure_scope(c.s_manager);
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'institutions') <> 1
     OR r->'institutions'->0->>'name' <> 'Reads A' OR jsonb_array_length(r->'institutions'->0->'campuses') <> 1
     OR (r->'institutions'->0->>'canManageCatalog')::boolean THEN RAISE EXCEPTION 'manager scope: %', r; END IF;
  r := public.read_my_structure_scope(c.s_catalog);
  IF jsonb_array_length(r->'institutions') <> 1 OR NOT (r->'institutions'->0->>'canManageCatalog')::boolean
     OR jsonb_array_length(r->'institutions'->0->'campuses') <> 0 THEN RAISE EXCEPTION 'catalog scope: %', r; END IF;
  IF jsonb_array_length(public.read_my_structure_scope(c.s_reader)->'institutions') <> 0 THEN RAISE EXCEPTION 'reader has scope'; END IF;
  IF public.read_my_structure_scope(repeat('f', 64))->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session scope'; END IF;
  IF position('Reads B' in public.read_my_structure_scope(c.s_manager)::text) > 0 THEN RAISE EXCEPTION 'leaked other institution'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF coalesce(current_setting('vinclea.tenant_id', true), '') <> '' THEN RAISE EXCEPTION 'tenant setting leaked'; END IF;
END $$;
SET LOCAL ROLE vinclea_runtime;
DO $$ BEGIN
  BEGIN PERFORM public.read_my_structure_scope('x'); RAISE EXCEPTION 'runtime read scope';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;
