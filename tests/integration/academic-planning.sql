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
  SELECT inst, 'pl-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'pl-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'pl-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'pl-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; s uuid; t uuid; p2 uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  r := public.create_planning_item(c.s_admin, c.inst, 'period', ' 2027-A ', ' Semestre A ', DATE '2027-02-01', DATE '2027-06-30', 'k1');
  IF r->>'outcome' <> 'ok' OR r->'item'->>'status' <> 'DRAFT' OR r->'item'->>'code' <> '2027-A' THEN RAISE EXCEPTION 'create period: %', r; END IF;
  p := (r->'item'->>'id')::uuid;
  IF public.create_planning_item(c.s_admin, c.inst, 'period', ' 2027-A ', ' Semestre A ', DATE '2027-02-01', DATE '2027-06-30', 'k1') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Otro', DATE '2027-02-01', DATE '2027-06-30', 'k1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Dup', DATE '2027-02-01', DATE '2027-06-30', 'k2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate period'; END IF;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Matemática', NULL, NULL, 'k3')->'item'->>'id')::uuid;
  t := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'MAT', 'Docente Uno', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  IF s IS NULL OR t IS NULL THEN RAISE EXCEPTION 'subject/teacher'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Dup', NULL, NULL, 'k5')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate subject'; END IF;
  -- Invalid input.
  IF public.create_planning_item(c.s_admin, c.inst, 'period', 'X', 'X', DATE '2027-07-01', DATE '2027-06-01', 'i1')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'reversed dates'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'period', 'X', 'X', NULL, NULL, 'i2')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'missing dates'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'period', 'X', 'X', DATE '1999-01-01', DATE '2027-06-01', 'i3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'old dates'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'subject', 'X', 'X', DATE '2027-01-01', NULL, 'i4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'dates on subject'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'group', 'X', 'X', NULL, NULL, 'i5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad kind'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst, 'subject', '', 'X', NULL, NULL, 'i6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'empty code'; END IF;
  -- Denials.
  IF public.create_planning_item(c.s_plain, c.inst, 'subject', 'Z', 'Z', NULL, NULL, 'n1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.create_planning_item(c.s_admin, c.inst_b, 'subject', 'Z', 'Z', NULL, NULL, 'n2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'admin in own other institution'; END IF;
  IF public.create_planning_item('nope', c.inst, 'subject', 'Z2', 'Z', NULL, NULL, 'n3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'bad session'; END IF;
  IF public.read_academic_planning(c.s_plain, c.inst)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain read'; END IF;

  -- Update.
  r := public.update_planning_item(c.s_admin, c.inst, 'period', p, '2027-A', 'Semestre A bis', DATE '2027-02-02', DATE '2027-07-01', 'u1');
  IF r->>'outcome' <> 'ok' OR r->'item'->>'name' <> 'Semestre A bis' THEN RAISE EXCEPTION 'update period: %', r; END IF;
  p2 := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-B', 'Semestre B', DATE '2027-08-01', DATE '2027-12-15', 'u2')->'item'->>'id')::uuid;
  IF public.update_planning_item(c.s_admin, c.inst, 'period', p2, '2027-A', 'x', DATE '2027-08-01', DATE '2027-12-15', 'u3')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate on update'; END IF;
  IF public.update_planning_item(c.s_admin, c.inst, 'subject', s, 'MAT', 'Matemáticas', NULL, NULL, 'u4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'update subject'; END IF;
  IF public.update_planning_item(c.s_admin, c.inst, 'teacher', t, 'D1', 'Docente 1', NULL, NULL, 'u5')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'update teacher'; END IF;
  IF public.update_planning_item(c.s_admin, c.inst, 'subject', t, 'Q', 'Q', NULL, NULL, 'u6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'wrong kind id'; END IF;
  IF public.update_planning_item(c.s_admin, c.inst_b, 'subject', s, 'Q', 'Q', NULL, NULL, 'u7')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant update'; END IF;
  IF public.update_planning_item(c.s_plain, c.inst, 'subject', s, 'Q', 'Q', NULL, NULL, 'u8')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain update'; END IF;

  -- Status machine (BR-02).
  IF public.set_period_status(c.s_admin, c.inst, p, 'ACTIVE', 's1')->'item'->>'status' <> 'ACTIVE' THEN RAISE EXCEPTION 'activate'; END IF;
  IF public.set_period_status(c.s_admin, c.inst, p, 'ACTIVE', 's2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'same status'; END IF;
  IF public.set_period_status(c.s_admin, c.inst, p, 'DRAFT', 's3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'back to draft'; END IF;
  IF public.set_period_status(c.s_admin, c.inst, p, 'ARCHIVED', 's4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'archive'; END IF;
  IF public.set_period_status(c.s_admin, c.inst, p, 'ACTIVE', 's5')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'unarchive'; END IF;
  IF public.update_planning_item(c.s_admin, c.inst, 'period', p, '2027-A', 'Nuevo', DATE '2027-02-02', DATE '2027-07-01', 'u9')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'archived period edited'; END IF;
  IF public.set_period_status(c.s_admin, c.inst, p2, 'ARCHIVED', 's6')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'draft to archived'; END IF;
  IF public.set_period_status(c.s_admin, c.inst, p2, 'BOGUS', 's7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad status'; END IF;
  IF public.set_period_status(c.s_admin, c.inst_b, p2, 'ACTIVE', 's8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant status'; END IF;
  IF public.set_period_status(c.s_plain, c.inst, p2, 'ACTIVE', 's9')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain status'; END IF;

  -- Deactivation, not deletion (BR-03).
  IF public.set_planning_active(c.s_admin, c.inst, 'subject', s, false, 'a1')->'item'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate subject'; END IF;
  IF public.set_planning_active(c.s_admin, c.inst, 'teacher', t, false, 'a2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate teacher'; END IF;
  IF public.set_planning_active(c.s_admin, c.inst, 'teacher', t, true, 'a3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate teacher'; END IF;
  IF public.set_planning_active(c.s_admin, c.inst, 'period', p, false, 'a4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'period has status, not active'; END IF;
  IF public.set_planning_active(c.s_admin, c.inst, 'subject', t, false, 'a5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'wrong id'; END IF;
  IF public.set_planning_active(c.s_plain, c.inst, 'subject', s, true, 'a6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain active'; END IF;

  -- Read: dates as plain dates, only this institution.
  r := public.read_academic_planning(c.s_admin, c.inst);
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'planning'->'periods') <> 2 OR jsonb_array_length(r->'planning'->'subjects') <> 1
    OR jsonb_array_length(r->'planning'->'teachers') <> 1 THEN RAISE EXCEPTION 'read: %', r; END IF;
  IF (r->'planning'->'periods'->0->>'startDate') <> '2027-08-01' OR (r->'planning'->'subjects'->0->>'active') <> 'false' THEN RAISE EXCEPTION 'read content: %', r; END IF;
  IF jsonb_array_length(public.read_academic_planning(c.s_admin, c.inst_b)->'planning'->'subjects') <> 1 THEN RAISE EXCEPTION 'other institution read'; END IF;
  -- Scope flag.
  IF NOT (public.read_my_structure_scope(c.s_admin)->'institutions'->0 ? 'canPlan') THEN RAISE EXCEPTION 'scope canPlan: %', public.read_my_structure_scope(c.s_admin); END IF;

  RESET ROLE;
  -- Direct table access stays closed to the runtime role.
  BEGIN
    SET LOCAL ROLE vinclea_runtime;
    PERFORM 1 FROM public.academic_periods;
    RAISE EXCEPTION 'runtime read periods';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
