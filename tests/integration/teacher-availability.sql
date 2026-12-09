\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS admin, gen_random_uuid() AS plain,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain, gen_random_uuid() AS m_b, gen_random_uuid() AS role_admin,
  gen_random_uuid() AS role_plain, gen_random_uuid() AS role_b,
  gen_random_uuid() AS campus_a, gen_random_uuid() AS campus_free, gen_random_uuid() AS campus_b2,
  repeat('9', 64) AS s_admin, repeat('a', 64) AS s_plain;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'av-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'av-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'av-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'av-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
INSERT INTO public.campuses (id, tenant_id, code, name) SELECT campus_free, inst, 'F', 'Sin concesión' FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT m.tenant_id, m.id, c.id FROM public.memberships m JOIN public.campuses c ON c.tenant_id = m.tenant_id
  WHERE m.id IN (SELECT m_admin FROM ctx UNION SELECT m_b FROM ctx) AND c.code <> 'F';

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; p_arch uuid; t uuid; t_off uuid; w uuid; w2 uuid; ex uuid; ex2 uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  p_arch := (public.create_planning_item(c.s_admin, c.inst, 'period', '2026-A', 'Viejo', DATE '2026-02-01', DATE '2026-06-30', 'k2')->'item'->>'id')::uuid;
  PERFORM public.set_period_status(c.s_admin, c.inst, p_arch, 'ARCHIVED', 'k3');
  t := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D1', 'Docente 1', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  t_off := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D2', 'Docente 2', NULL, NULL, 'k5')->'item'->>'id')::uuid;
  PERFORM public.set_planning_active(c.s_admin, c.inst, 'teacher', t_off, false, 'k6');

  -- Weekly windows.
  r := public.add_teacher_window(c.s_admin, c.inst, t, p, 1, '08:00', '12:00', 'w1');
  IF r->>'outcome' <> 'ok' OR r->'window'->>'start' <> '08:00:00' OR r->'window'->>'end' <> '12:00:00' THEN RAISE EXCEPTION 'window: %', r; END IF;
  w := (r->'window'->>'id')::uuid;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 1, '08:00', '12:00', 'w1') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 1, '09:00', '12:00', 'w1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 1, '11:00', '13:00', 'w2')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'overlap'; END IF;
  w2 := (public.add_teacher_window(c.s_admin, c.inst, t, p, 1, '12:00', '14:00', 'w3')->'window'->>'id')::uuid;
  IF w2 IS NULL THEN RAISE EXCEPTION 'adjacent window (half-open) refused'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 2, '08:00', '12:00', 'w4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'other weekday'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 8, '08:00', '12:00', 'w5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'weekday 8'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 0, '08:00', '12:00', 'w5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'weekday 0'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 3, '12:00', '08:00', 'w6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'reversed'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 3, '08:00', '08:00', 'w7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'empty'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 3, '25:00', '26:00', 'w8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad time'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 3, '8:00', '12:00', 'w9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad time format'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p_arch, 1, '08:00', '12:00', 'w10')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'archived period'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t_off, p, 1, '08:00', '12:00', 'w11')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'inactive teacher'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, c.inst, p, 1, '08:00', '12:00', 'w12')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown teacher'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst_b, t, p, 1, '08:00', '12:00', 'w13')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant'; END IF;
  IF public.add_teacher_window(c.s_plain, c.inst, t, p, 3, '08:00', '12:00', 'w14')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.add_teacher_window('nope', c.inst, t, p, 3, '08:00', '12:00', 'w15')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'bad session'; END IF;

  -- Deactivating a window frees its slot; reactivating into an occupied slot is an overlap.
  IF public.set_teacher_availability_active(c.s_admin, c.inst, 'window', w, false, 'a1')->'item'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate window'; END IF;
  IF public.add_teacher_window(c.s_admin, c.inst, t, p, 1, '09:00', '11:00', 'w16')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'slot freed'; END IF;
  IF public.set_teacher_availability_active(c.s_admin, c.inst, 'window', w, true, 'a2')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'reactivation overlap'; END IF;
  IF public.set_teacher_availability_active(c.s_admin, c.inst, 'window', c.inst, true, 'a3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown window'; END IF;
  IF public.set_teacher_availability_active(c.s_admin, c.inst, 'group', w, true, 'a4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad kind'; END IF;
  IF public.set_teacher_availability_active(c.s_plain, c.inst, 'window', w, true, 'a5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain activation'; END IF;
  IF public.set_teacher_availability_active(c.s_admin, c.inst_b, 'window', w, true, 'a6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant activation'; END IF;

  -- Exceptions: whole day off, or replacement windows; date inside the period; one active per date.
  r := public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-01', 'UNAVAILABLE', ' Congreso ', '[]'::jsonb, 'e1');
  IF r->>'outcome' <> 'ok' OR r->'exception'->>'date' <> '2027-03-01' OR r->'exception'->>'reason' <> 'Congreso' THEN RAISE EXCEPTION 'exception: %', r; END IF;
  ex := (r->'exception'->>'id')::uuid;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-01', 'UNAVAILABLE', ' Congreso ', '[]'::jsonb, 'e1') <> r THEN RAISE EXCEPTION 'exception replay differs'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-01', 'UNAVAILABLE', 'Otro', '[]'::jsonb, 'e2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate date'; END IF;
  r := public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-08', 'REPLACE', 'Medio día', '[{"start":"08:00","end":"10:00"},{"start":"10:00","end":"11:00"}]'::jsonb, 'e3');
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'exception'->'windows') <> 2 THEN RAISE EXCEPTION 'replace exception: %', r; END IF;
  ex2 := (r->'exception'->>'id')::uuid;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-15', 'REPLACE', 'X', '[]'::jsonb, 'e4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'REPLACE without windows'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-15', 'UNAVAILABLE', 'X', '[{"start":"08:00","end":"09:00"}]'::jsonb, 'e5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'UNAVAILABLE with windows'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-15', 'REPLACE', 'X', '[{"start":"09:00","end":"08:00"}]'::jsonb, 'e6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'reversed exception window'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-15', 'REPLACE', 'X', '[{"start":"09:00"}]'::jsonb, 'e7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'window without end'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-15', 'REPLACE', 'X', '{"a":1}'::jsonb, 'e8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'windows not an array'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-15', 'REPLACE', 'X', '[{"start":"08:00","end":"10:00"},{"start":"09:00","end":"11:00"}]'::jsonb, 'e9')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'overlapping exception windows'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(public.read_teacher_availability(c.s_admin, c.inst, t, p)->'availability'->'exceptions') x WHERE x->>'date' = '2027-03-15') <> 0 THEN RAISE EXCEPTION 'failed exception left rows'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-07-01', 'UNAVAILABLE', 'X', '[]'::jsonb, 'e10')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'date after the period'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-01-31', 'UNAVAILABLE', 'X', '[]'::jsonb, 'e11')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'date before the period'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p_arch, DATE '2026-03-01', 'UNAVAILABLE', 'X', '[]'::jsonb, 'e12')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'archived period exception'; END IF;
  IF public.add_teacher_exception(c.s_plain, c.inst, t, p, DATE '2027-03-20', 'UNAVAILABLE', 'X', '[]'::jsonb, 'e13')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain exception'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-20', 'UNAVAILABLE', ' ', '[]'::jsonb, 'e14')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blank reason'; END IF;
  -- Deactivate an exception, then a new one for the same date is allowed; reactivating the old one collides.
  IF public.set_teacher_availability_active(c.s_admin, c.inst, 'exception', ex, false, 'x1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate exception'; END IF;
  IF public.add_teacher_exception(c.s_admin, c.inst, t, p, DATE '2027-03-01', 'UNAVAILABLE', 'Nuevo', '[]'::jsonb, 'e15')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'date freed'; END IF;
  IF public.set_teacher_availability_active(c.s_admin, c.inst, 'exception', ex, true, 'x2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'reactivation duplicate'; END IF;

  -- Reads.
  r := public.read_teacher_availability(c.s_admin, c.inst, t, p);
  IF jsonb_array_length(r->'availability'->'windows') <> 4 OR jsonb_array_length(r->'availability'->'exceptions') <> 3 THEN RAISE EXCEPTION 'read: %', r; END IF;
  IF public.read_teacher_availability(c.s_plain, c.inst, t, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain read'; END IF;
  IF public.read_teacher_availability(c.s_admin, c.inst_b, t, p)->'availability'->'windows' <> '[]'::jsonb THEN RAISE EXCEPTION 'other institution sees windows'; END IF;

  -- The validator helper (internal, no API grant). Monday 2027-02-01: windows 09-11 (active) and 12-14.
  RESET ROLE;
  IF NOT public.teacher_is_available(c.inst, t, p, DATE '2027-02-01', TIME '09:00', TIME '11:00') THEN RAISE EXCEPTION 'inside a window'; END IF;
  IF public.teacher_is_available(c.inst, t, p, DATE '2027-02-01', TIME '08:00', TIME '10:00') THEN RAISE EXCEPTION 'starts before the window'; END IF;
  IF public.teacher_is_available(c.inst, t, p, DATE '2027-02-01', TIME '10:00', TIME '13:00') THEN RAISE EXCEPTION 'gap between windows'; END IF;
  IF NOT public.teacher_is_available(c.inst, t, p, DATE '2027-02-01', TIME '12:00', TIME '14:00') THEN RAISE EXCEPTION 'second window'; END IF;
  IF public.teacher_is_available(c.inst, t, p, DATE '2027-02-03', TIME '09:00', TIME '10:00') THEN RAISE EXCEPTION 'wednesday has no windows'; END IF;
  IF public.teacher_is_available(c.inst, t_off, p, DATE '2027-02-01', TIME '09:00', TIME '10:00') THEN RAISE EXCEPTION 'teacher without declared availability is not available'; END IF;
  IF public.teacher_is_available(c.inst_b, t, p, DATE '2027-02-01', TIME '09:00', TIME '10:00') THEN RAISE EXCEPTION 'cross-tenant availability'; END IF;
  IF public.teacher_is_available(c.inst, t, p, DATE '2027-02-01', TIME '11:00', TIME '10:00') THEN RAISE EXCEPTION 'reversed interval'; END IF;
  -- Exceptions prevail over the weekly pattern (BR-23): 2027-03-01 is a Monday with a day off (the active new one).
  IF public.teacher_is_available(c.inst, t, p, DATE '2027-03-01', TIME '09:00', TIME '10:00') THEN RAISE EXCEPTION 'day off ignored'; END IF;
  -- 2027-03-08 (Monday) is replaced by 08-11 (two adjacent windows cover 08:30-10:30).
  IF NOT public.teacher_is_available(c.inst, t, p, DATE '2027-03-08', TIME '08:30', TIME '10:30') THEN RAISE EXCEPTION 'replacement across adjacent windows'; END IF;
  IF public.teacher_is_available(c.inst, t, p, DATE '2027-03-08', TIME '12:00', TIME '14:00') THEN RAISE EXCEPTION 'weekly window used on a replaced day'; END IF;
  -- A deactivated exception stops applying.
  UPDATE public.teacher_availability_exceptions SET active = false WHERE id = ex2;
  IF NOT public.teacher_is_available(c.inst, t, p, DATE '2027-03-08', TIME '12:00', TIME '14:00') THEN RAISE EXCEPTION 'weekly pattern back after deactivation'; END IF;
  BEGIN
    SET LOCAL ROLE vinclea_runtime;
    PERFORM 1 FROM public.teacher_availability_windows;
    RAISE EXCEPTION 'runtime read availability';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
