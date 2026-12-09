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
  SELECT inst, 'sr-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'sr-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'sr-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'sr-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; s uuid; lv uuid; gr uuid; ga uuid; bld uuid; fl uuid; fl_up uuid; sp_lab uuid; sp_room uuid; sp_small uuid; eq uuid; eq2 uuid; e uuid; w uuid; res uuid; res2 uuid; asg uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  -- Permission is institution-wide plus campus grant.
  bld := (public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'B1', 'Edificio 1', 'sb1')->'building'->>'id')::uuid;
  fl := (public.create_campus_floor(c.s_admin, c.inst, c.campus_a, bld, 1, 'Piso 1', true, 'sf1')->'floor'->>'id')::uuid;
  fl_up := (public.create_campus_floor(c.s_admin, c.inst, c.campus_a, bld, 2, 'Piso 2', false, 'sf2')->'floor'->>'id')::uuid;

  -- RF-04.01 spaces.
  r := public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'LAB1', 'Laboratorio 1', 'LABORATORY', 30, true, 'sp1');
  sp_lab := (r->'space'->>'id')::uuid;
  IF r->>'outcome' <> 'ok' OR r->'space'->>'accessible' <> 'true' THEN RAISE EXCEPTION 'create lab: %', r; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'LAB1', 'Laboratorio 1', 'LABORATORY', 30, true, 'sp1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'create replay'; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'LAB1', 'Otro', 'LABORATORY', 30, true, 'sp1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'create changed replay'; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'LAB1', 'Dup', 'CLASSROOM', 20, false, 'sp2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate code'; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'X', 'X', 'CLASSROOM', 0, false, 'sp3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'zero capacity'; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'X', 'X', 'GYM', 5, false, 'sp4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad kind'; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_a, c.inst, 'X', 'X', 'CLASSROOM', 5, false, 'sp5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown floor'; END IF;
  IF public.create_space(c.s_admin, c.inst, c.campus_free, fl, 'X', 'X', 'CLASSROOM', 5, false, 'sp6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no campus grant'; END IF;
  IF public.create_space(c.s_plain, c.inst, c.campus_a, fl, 'X', 'X', 'CLASSROOM', 5, false, 'sp7')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no permission'; END IF;
  IF public.create_space(c.s_admin, c.inst_b, c.campus_a, fl, 'X', 'X', 'CLASSROOM', 5, false, 'sp8')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cross tenant'; END IF;
  sp_room := (public.create_space(c.s_admin, c.inst, c.campus_a, fl_up, 'A201', 'Aula 201', 'CLASSROOM', 40, false, 'sp9')->'space'->>'id')::uuid;
  sp_small := (public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'A101', 'Aula 101', 'CLASSROOM', 10, true, 'sp10')->'space'->>'id')::uuid;
  IF public.update_space(c.s_admin, c.inst, c.campus_a, sp_room, 'Aula 201 B', 'CLASSROOM', 45, true, 'up1')->'space'->>'capacity' <> '45' THEN RAISE EXCEPTION 'update'; END IF;
  IF public.update_space(c.s_admin, c.inst, c.campus_a, c.inst, 'X', 'CLASSROOM', 5, true, 'up2')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'update unknown'; END IF;
  IF public.update_space(c.s_admin, c.inst, c.campus_a, sp_room, 'Aula 201 B', 'CLASSROOM', -3, true, 'up3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'update capacity'; END IF;
  IF public.read_spaces(c.s_admin, c.inst, c.campus_a)->'spaces'->'spaces' IS NULL THEN RAISE EXCEPTION 'read spaces'; END IF;
  IF jsonb_array_length(public.read_spaces(c.s_admin, c.inst, c.campus_a)->'spaces'->'spaces') <> 3 THEN RAISE EXCEPTION 'three spaces'; END IF;
  IF public.read_spaces(c.s_admin, c.inst, c.campus_free)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read forbidden'; END IF;
  IF public.read_spaces(c.s_plain, c.inst, c.campus_a)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read no permission'; END IF;

  -- Equipment.
  eq := (public.create_equipment_type(c.s_admin, c.inst, 'PC', 'Computadores', 'eq1')->'equipment'->>'id')::uuid;
  eq2 := (public.create_equipment_type(c.s_admin, c.inst, 'PROY', 'Proyector', 'eq2')->'equipment'->>'id')::uuid;
  IF public.create_equipment_type(c.s_admin, c.inst, 'PC', 'Otro', 'eq3')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'equipment duplicate'; END IF;
  IF public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, eq, 25, 'se1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'set equipment'; END IF;
  IF public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, eq, 20, 'se2')->'equipment'->>'quantity' <> '20' THEN RAISE EXCEPTION 'update equipment'; END IF;
  IF public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, eq, -1, 'se3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'negative quantity'; END IF;
  IF public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, c.inst, 5, 'se4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown equipment'; END IF;
  IF public.set_equipment_active(c.s_admin, c.inst, eq2, false, 'ea1')->'equipment'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate equipment'; END IF;
  IF public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, eq2, 1, 'se5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'inactive equipment'; END IF;

  -- RF-04.02 availability windows, reservations, blocks and partial reservations.
  w := (public.add_space_window(c.s_admin, c.inst, c.campus_a, sp_lab, 1, '08:00', '12:00', 'w1')->'window'->>'id')::uuid;
  IF public.add_space_window(c.s_admin, c.inst, c.campus_a, sp_lab, 1, '11:00', '13:00', 'w2')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'window overlap'; END IF;
  IF public.add_space_window(c.s_admin, c.inst, c.campus_a, sp_lab, 1, '12:00', '13:00', 'w3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'adjacent window allowed'; END IF;
  IF public.add_space_window(c.s_admin, c.inst, c.campus_a, sp_lab, 8, '08:00', '09:00', 'w4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'weekday'; END IF;
  IF public.add_space_window(c.s_admin, c.inst, c.campus_a, sp_lab, 2, '10:00', '09:00', 'w5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'reversed window'; END IF;
  IF public.set_space_window_active(c.s_admin, c.inst, c.campus_a, w, false, 'wa1')->'window'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate window'; END IF;
  IF public.set_space_window_active(c.s_admin, c.inst, c.campus_a, w, true, 'wa2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate window'; END IF;
  res := (public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 08:00+00', TIMESTAMPTZ '2027-03-01 10:00+00', 'Informática', 'RESERVATION', NULL, 'r1')->'reservation'->>'id')::uuid;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 09:00+00', TIMESTAMPTZ '2027-03-01 11:00+00', 'Choque', 'BLOCK', NULL, 'r2')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'full overlap'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 10:00+00', TIMESTAMPTZ '2027-03-01 11:00+00', 'Mantenimiento', 'BLOCK', NULL, 'r3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'adjacent block'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 08:30+00', TIMESTAMPTZ '2027-03-01 09:00+00', 'Parcial', 'RESERVATION', 10, 'r4')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'partial over full'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 12:00+00', TIMESTAMPTZ '2027-03-01 13:00+00', 'P1', 'RESERVATION', 20, 'r5')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'partial ok'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 12:30+00', TIMESTAMPTZ '2027-03-01 13:30+00', 'P2', 'RESERVATION', 10, 'r6')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'partial fills capacity'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 12:45+00', TIMESTAMPTZ '2027-03-01 13:00+00', 'P3', 'RESERVATION', 1, 'r7')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'partial over capacity'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 12:15+00', TIMESTAMPTZ '2027-03-01 12:20+00', 'Todo', 'RESERVATION', NULL, 'r8')->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'full over partial'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_room, TIMESTAMPTZ '2027-03-01 08:00+00', TIMESTAMPTZ '2027-03-01 09:00+00', 'Parcial aula', 'RESERVATION', 5, 'r9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'partial only in laboratories'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-02 08:00+00', TIMESTAMPTZ '2027-03-02 07:00+00', 'Al revés', 'RESERVATION', NULL, 'r10')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'reversed interval'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-02 08:00+00', TIMESTAMPTZ '2027-03-02 09:00+00', 'Bloqueo con plazas', 'BLOCK', 3, 'r11')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'block with seats'; END IF;
  IF public.cancel_space_reservation(c.s_admin, c.inst, c.campus_a, res, 'rc1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'cancel'; END IF;
  IF public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp_lab, TIMESTAMPTZ '2027-03-01 08:30+00', TIMESTAMPTZ '2027-03-01 09:00+00', 'Libre', 'RESERVATION', NULL, 'r12')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'cancel frees interval'; END IF;
  IF public.cancel_space_reservation(c.s_admin, c.inst, c.campus_a, res, 'rc2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'cancel twice'; END IF;
  IF public.cancel_space_reservation(c.s_admin, c.inst, c.campus_a, c.inst, 'rc3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cancel unknown'; END IF;

  -- Academic data for rules and assignments.
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'INF', 'Informática', NULL, NULL, 'k2')->'item'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G1', 'Grado 1', 1, 'k7')->'grade'->>'id')::uuid;
  e := (public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 50, 'k9')->'entry'->>'id')::uuid;
  ga := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 25, 'k12')->'group'->>'id')::uuid;

  -- RF-04.03 usage rule and accessibility need.
  r := public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'LABORATORY', 1, jsonb_build_array(jsonb_build_object('equipmentId', eq, 'quantity', 25)), 'ru1');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'set rule: %', r; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'LABORATORY', NULL, '[]'::jsonb, 'ru2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'rule replaced'; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'LABORATORY', 1, jsonb_build_array(jsonb_build_object('equipmentId', eq, 'quantity', 25)), 'ru3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'rule again'; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'GYM', NULL, '[]'::jsonb, 'ru4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'rule kind'; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'LABORATORY', NULL, jsonb_build_array(jsonb_build_object('equipmentId', eq, 'quantity', 0)), 'ru5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'rule quantity'; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'LABORATORY', NULL, jsonb_build_array(jsonb_build_object('equipmentId', eq, 'quantity', 1), jsonb_build_object('equipmentId', eq, 'quantity', 2)), 'ru6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'rule duplicate equipment'; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, e, 'LABORATORY', NULL, jsonb_build_array(jsonb_build_object('equipmentId', c.inst, 'quantity', 1)), 'ru7')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'rule unknown equipment'; END IF;
  IF public.set_curriculum_space_rule(c.s_admin, c.inst, c.inst, 'LABORATORY', NULL, '[]'::jsonb, 'ru8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'rule unknown entry'; END IF;
  IF public.set_curriculum_space_rule(c.s_plain, c.inst, e, 'LABORATORY', NULL, '[]'::jsonb, 'ru9')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'rule permission'; END IF;
  IF jsonb_array_length(public.read_space_rules(c.s_admin, c.inst)->'rules') <> 1 THEN RAISE EXCEPTION 'read rules'; END IF;
  IF public.set_group_space_need(c.s_admin, c.inst, c.campus_a, ga, true, 'gn1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'group need'; END IF;
  IF public.set_group_space_need(c.s_admin, c.inst, c.campus_a, c.inst, true, 'gn2')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'group need unknown'; END IF;
  IF public.set_group_space_need(c.s_admin, c.inst, c.campus_free, ga, true, 'gn3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'group need campus'; END IF;

  -- RF-04.04 manual assignment validated by capacity, kind, equipment and accessibility.
  IF jsonb_array_length(public.read_space_plan(c.s_admin, c.inst, c.campus_a, p)->'plan'->'missing') <> 1 THEN RAISE EXCEPTION 'missing laboratory assignment'; END IF;
  IF public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_room, 'as1')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'wrong kind'; END IF;
  IF public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_small, 'as2')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'too small'; END IF;
  PERFORM public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, eq, 10, 'se6');
  IF public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_lab, 'as3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'missing equipment'; END IF;
  PERFORM public.set_space_equipment(c.s_admin, c.inst, c.campus_a, sp_lab, eq, 25, 'se7');
  PERFORM public.update_space(c.s_admin, c.inst, c.campus_a, sp_lab, 'Laboratorio 1', 'LABORATORY', 30, false, 'up4');
  IF public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_lab, 'as4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'not accessible'; END IF;
  PERFORM public.update_space(c.s_admin, c.inst, c.campus_a, sp_lab, 'Laboratorio 1', 'LABORATORY', 30, true, 'up5');
  r := public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_lab, 'as5');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'valid assignment: %', r; END IF;
  asg := (r->'assignment'->>'id')::uuid;
  IF jsonb_array_length(public.read_space_plan(c.s_admin, c.inst, c.campus_a, p)->'plan'->'missing') <> 0 THEN RAISE EXCEPTION 'nothing missing'; END IF;
  IF public.set_space_assignment_lock(c.s_admin, c.inst, c.campus_a, asg, true, 'al1')->'assignment'->>'locked' <> 'true' THEN RAISE EXCEPTION 'lock'; END IF;
  IF public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_lab, 'as6')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'locked cannot be replaced'; END IF;
  IF public.set_space_assignment_active(c.s_admin, c.inst, c.campus_a, asg, false, 'aa1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'locked cannot be deactivated'; END IF;
  IF public.set_space_active(c.s_admin, c.inst, c.campus_a, sp_lab, false, 'sa1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'space with locked assignment stays active'; END IF;
  -- Later changes make the locked assignment invalid; it is preserved and reported.
  PERFORM public.update_space(c.s_admin, c.inst, c.campus_a, sp_lab, 'Laboratorio 1', 'LABORATORY', 20, true, 'up6');
  r := public.read_space_plan(c.s_admin, c.inst, c.campus_a, p)->'plan'->'assignments'->0;
  IF r->>'valid' <> 'false' OR r->>'locked' <> 'true' OR NOT (r->'issues' ? 'capacity') THEN RAISE EXCEPTION 'invalid locked assignment reported: %', r; END IF;
  IF public.set_space_assignment_lock(c.s_admin, c.inst, c.campus_a, asg, false, 'al2')->'assignment'->>'locked' <> 'false' THEN RAISE EXCEPTION 'unlock'; END IF;
  IF public.set_space_assignment_active(c.s_admin, c.inst, c.campus_a, asg, false, 'aa2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'deactivate'; END IF;
  IF public.set_space_assignment_active(c.s_admin, c.inst, c.campus_a, asg, true, 'aa3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'cannot reactivate an invalid assignment'; END IF;
  -- Archived periods accept no assignment.
  PERFORM public.update_space(c.s_admin, c.inst, c.campus_a, sp_lab, 'Laboratorio 1', 'LABORATORY', 30, true, 'up7');
  PERFORM public.set_period_status(c.s_admin, c.inst, p, 'ARCHIVED', 'ps1');
  IF public.set_space_assignment(c.s_admin, c.inst, c.campus_a, ga, s, sp_lab, 'as7')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'archived period'; END IF;
  IF public.read_space_plan(c.s_admin, c.inst, c.campus_a, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'plan unknown period'; END IF;
  IF public.read_space_plan(c.s_admin, c.inst, c.campus_free, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plan campus'; END IF;

  -- The API role cannot touch the tables or helpers directly.
  BEGIN PERFORM * FROM public.spaces; RAISE EXCEPTION 'spaces readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.space_fit_issues(c.inst, c.campus_a, ga, s, sp_lab); RAISE EXCEPTION 'helper callable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
