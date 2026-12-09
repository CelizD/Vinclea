\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS campus, gen_random_uuid() AS campus2,
  gen_random_uuid() AS campus_b, gen_random_uuid() AS u1, gen_random_uuid() AS u2, gen_random_uuid() AS m1, gen_random_uuid() AS m2,
  gen_random_uuid() AS role_manage, gen_random_uuid() AS role_read, repeat('4', 64) AS s_manager, repeat('5', 64) AS s_reader;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'cal-ops-a', 'Cal A', 'America/Tijuana', 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT inst_b, 'cal-ops-b', 'Cal B', 'America/Tijuana', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.campuses (id, tenant_id, code, name)
  SELECT campus, inst, 'MAIN', 'Main' FROM ctx UNION ALL SELECT campus2, inst, 'SECOND', 'Second' FROM ctx
  UNION ALL SELECT campus_b, inst_b, 'MAIN', 'Main B' FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT u1, 'cal-manager@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx
  UNION ALL SELECT u2, 'cal-reader@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m1, inst, u1, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m2, inst, u2, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_manage, inst, 'cal-manager' FROM ctx UNION ALL SELECT role_read, inst, 'cal-reader' FROM ctx;
INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT inst, role_manage, (SELECT id FROM public.permissions WHERE key = 'structure:manage') FROM ctx
  UNION ALL SELECT inst, role_read, (SELECT id FROM public.permissions WHERE key = 'campus:read') FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m1, role_manage FROM ctx UNION ALL SELECT inst, m2, role_read FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT inst, m1, campus FROM ctx UNION ALL SELECT inst, m2, campus FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_manager, u1, now() + interval '1 hour', false FROM ctx UNION ALL SELECT s_reader, u2, now() + interval '1 hour', false FROM ctx;

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; sh uuid; sh2 uuid; n integer;
BEGIN
  SELECT * INTO c FROM ctx;
  r := public.create_campus_shift(c.s_manager, c.inst, c.campus, 'AM', 'Matutino', 's1');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'shift: %', r; END IF;
  sh := (r->'shift'->>'id')::uuid;
  IF public.create_campus_shift(c.s_manager, c.inst, c.campus, 'AM', 'Matutino', 's1') <> r THEN RAISE EXCEPTION 'shift replay'; END IF;
  IF public.create_campus_shift(c.s_manager, c.inst, c.campus, 'AM', 'Otro', 's1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.create_campus_shift(c.s_manager, c.inst, c.campus, 'AM', 'Dup', 's2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'dup shift'; END IF;
  IF public.create_campus_shift(c.s_reader, c.inst, c.campus, 'PM', 'Sin permiso', 's3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'reader created shift'; END IF;
  IF public.create_campus_shift(c.s_manager, c.inst, c.campus2, 'PM', 'Sin concesión', 's3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus without grant'; END IF;
  IF public.create_campus_shift(c.s_manager, c.inst, c.campus_b, 'PM', 'Ajeno', 's3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'external campus'; END IF;
  sh2 := (public.create_campus_shift(c.s_manager, c.inst, c.campus, 'PM', 'Vespertino', 's4')->'shift'->>'id')::uuid;

  -- Weekly blocks: 50-minute blocks, adjacency allowed, overlap and inverted rejected.
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 1, '07:00', '07:50', 'b1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'block 1'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 1, '07:50', '08:40', 'b2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'adjacent block'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 1, '07:30', '08:00', 'b3')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'overlap accepted'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh2, 1, '07:30', '08:00', 'b4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'other shift may coincide'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 2, '10:00', '09:00', 'b5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'inverted'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 2, '25:00', '26:00', 'b6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad time'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, sh, 8, '10:00', '10:50', 'b7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad weekday'; END IF;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus, gen_random_uuid(), 2, '10:00', '10:50', 'b8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown shift'; END IF;
  IF public.create_schedule_block(c.s_reader, c.inst, c.campus, sh, 2, '10:00', '10:50', 'b9')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'reader block'; END IF;
  RESET ROLE;
  INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) SELECT inst, m1, campus2 FROM ctx;
  SET LOCAL ROLE vinclea_auth;
  IF public.create_schedule_block(c.s_manager, c.inst, c.campus2, sh, 2, '10:00', '10:50', 'b10')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'shift of another campus'; END IF;

  -- Exceptions (BR-23): 2027-01-11 is a Monday.
  r := public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-11', 'REPLACE', 'Junta',
    '[{"start":"09:00","end":"09:50"},{"start":"10:00","end":"10:50"}]', 'e1');
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'exception'->'blocks') <> 2 THEN RAISE EXCEPTION 'replace: %', r; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-11', 'REPLACE', 'Junta',
    '[{"start":"10:00","end":"10:50"},{"start":"09:00","end":"09:50"}]', 'e1') <> r THEN RAISE EXCEPTION 'exception replay (order-insensitive)'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-11', 'NO_CLASSES', 'Otra', '[]', 'e2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'dup exception'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, NULL, DATE '2027-01-12', 'NO_CLASSES', 'Festivo', '[]', 'e3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'campus closure'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, NULL, DATE '2027-01-13', 'REPLACE', 'X', '[{"start":"09:00","end":"09:50"}]', 'e4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'campus-wide replace'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-13', 'REPLACE', 'X', '[]', 'e5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'replace without blocks'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-13', 'NO_CLASSES', 'X', '[{"start":"09:00","end":"09:50"}]', 'e6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'closure with blocks'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-13', 'REPLACE', 'X', '[{"start":"09:00","end":"09:50"},{"start":"09:30","end":"10:00"}]', 'e7')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'overlapping blocks'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-13', 'REPLACE', 'X', '[{"start":"10:00","end":"09:00"}]', 'e8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'inverted exception block'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, sh, DATE '2027-01-13', 'REPLACE', 'X', '[{"start":"09:00"}]', 'e9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'malformed block'; END IF;
  IF public.create_calendar_exception(c.s_manager, c.inst, c.campus, gen_random_uuid(), DATE '2027-01-13', 'NO_CLASSES', 'X', '[]', 'e10')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown shift'; END IF;
  IF public.create_calendar_exception(c.s_reader, c.inst, c.campus, sh, DATE '2027-01-13', 'NO_CLASSES', 'X', '[]', 'e11')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'reader exception'; END IF;
END $$;
RESET ROLE;

-- The calendar function honors what was created through the operations.
DO $$
DECLARE c ctx%ROWTYPE; sh uuid; n integer;
BEGIN
  SELECT * INTO c FROM ctx;
  SELECT id INTO sh FROM public.shifts WHERE tenant_id = c.inst AND code = 'AM';
  PERFORM set_config('vinclea.tenant_id', c.inst::text, true);
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(c.campus, sh, DATE '2027-01-11');
  IF n <> 2 THEN RAISE EXCEPTION 'replacement blocks expected 2, got %', n; END IF;
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(c.campus, sh, DATE '2027-01-12');
  IF n <> 0 THEN RAISE EXCEPTION 'closure expected 0, got %', n; END IF;
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(c.campus, sh, DATE '2027-01-18');
  IF n <> 2 THEN RAISE EXCEPTION 'next Monday keeps weekly pattern, got %', n; END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
  SELECT count(*) INTO n FROM public.calendar_exceptions WHERE reason IN ('Junta', 'Festivo');
  IF n <> 2 THEN RAISE EXCEPTION 'unexpected exception rows %', n; END IF;
END $$;
ROLLBACK;
