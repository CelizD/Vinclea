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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; s uuid; t1 uuid; lv uuid; gr uuid; ga uuid; gb uuid; sh uuid; bld uuid; fl uuid; sp uuid; snap uuid; h1 text; doc jsonb; entry uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  sh := (public.create_campus_shift(c.s_admin, c.inst, c.campus_a, 'AM', 'Matutino', 'sh1')->'shift'->>'id')::uuid;
  PERFORM public.create_schedule_block(c.s_admin, c.inst, c.campus_a, sh, 1, '08:00', '08:50', 'sb1');
  PERFORM public.create_schedule_block(c.s_admin, c.inst, c.campus_a, sh, 1, '08:50', '09:40', 'sb2');
  bld := (public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'B1', 'Edificio 1', 'bd1')->'building'->>'id')::uuid;
  fl := (public.create_campus_floor(c.s_admin, c.inst, c.campus_a, bld, 2, 'Piso 2', true, 'fl1')->'floor'->>'id')::uuid;
  sp := (public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'A1', 'Aula 1', 'CLASSROOM', 40, true, 'spc1')->'space'->>'id')::uuid;
  PERFORM public.add_space_window(c.s_admin, c.inst, c.campus_a, sp, 1, '07:00', '15:00', 'sw1');
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Mate', NULL, NULL, 'k2')->'item'->>'id')::uuid;
  t1 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D1', 'Docente 1', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G1', 'Grado 1', 1, 'k7')->'grade'->>'id')::uuid;
  entry := (public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 50, 'k9')->'entry'->>'id')::uuid;
  PERFORM public.set_curriculum_blocks(c.s_admin, c.inst, entry, 2, 'k10');
  ga := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 20, 'k12')->'group'->>'id')::uuid;
  gb := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1B', 25, 'k13')->'group'->>'id')::uuid;
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t1, p, 1, '08:00', '12:00', 'w1');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t1, 'a1');

  r := public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss1');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'snapshot: %', r; END IF;
  snap := (r->'snapshot'->>'id')::uuid; h1 := r->'snapshot'->>'contentHash';
  IF r->'snapshot'->>'requirements' <> '1' OR r->'snapshot'->>'unscheduled' <> '1' THEN RAISE EXCEPTION 'counts: %', r; END IF;
  -- Idempotent replay, changed replay, and an identical document under another key is stored once.
  IF public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss1') <> r THEN RAISE EXCEPTION 'replay'; END IF;
  IF public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, c.inst, 'ss1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF (public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss2')->'snapshot'->>'id')::uuid <> snap THEN RAISE EXCEPTION 'same document stored once'; END IF;
  IF jsonb_array_length(public.read_scheduling_snapshots(c.s_admin, c.inst, c.campus_a, p)->'snapshots') <> 1 THEN RAISE EXCEPTION 'one snapshot'; END IF;
  doc := public.read_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, snap)->'snapshot'->'document';
  IF doc->>'schemaVersion' <> '1' OR jsonb_array_length(doc->'blocks') <> 2 OR (doc->'blocks'->0->>'start')::integer <> 480 OR (doc->'blocks'->0->>'end')::integer <> 530 THEN RAISE EXCEPTION 'blocks in minutes: %', doc->'blocks'; END IF;
  IF jsonb_array_length(doc->'groups') <> 2 OR jsonb_array_length(doc->'spaces') <> 1 OR (doc->'spaces'->0->>'floorLevel')::integer <> 2 THEN RAISE EXCEPTION 'groups/spaces'; END IF;
  IF (doc->'requirements'->0->>'blocksPerSession')::integer <> 2 OR (doc->'requirements'->0->>'sessionsPerWeek')::integer <> 2 OR (doc->'requirements'->0->'groupIds'->>0)::uuid <> ga THEN RAISE EXCEPTION 'requirement: %', doc->'requirements'; END IF;
  IF (doc->'unscheduled'->0->>'groupId')::uuid <> gb OR doc->'unscheduled'->0->>'reason' <> 'unassigned' THEN RAISE EXCEPTION 'unscheduled listed, not dropped'; END IF;
  IF (doc->'teachers'->0->'windows'->0->>'start')::integer <> 480 OR (doc->'teachers'->0->'windows'->0->>'end')::integer <> 720 THEN RAISE EXCEPTION 'teacher window'; END IF;
  IF doc->'unsupported' <> '{"calendarExceptions": 0, "teacherExceptions": 0}'::jsonb THEN RAISE EXCEPTION 'unsupported: %', doc->'unsupported'; END IF;
  -- A dated reservation (Monday 2027-03-01 08:00-09:00 local) removes its weekly slot; a partial one keeps seats.
  PERFORM public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp, TIMESTAMPTZ '2027-03-01 08:00+00', TIMESTAMPTZ '2027-03-01 09:00+00', 'Bloqueo', 'BLOCK', NULL, 'rz1');
  r := public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss3');
  IF r->'snapshot'->>'contentHash' = h1 THEN RAISE EXCEPTION 'hash changes with the data'; END IF;
  doc := public.read_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, (r->'snapshot'->>'id')::uuid)->'snapshot'->'document';
  IF jsonb_array_length(doc->'reserved') <> 1 OR (doc->'reserved'->0->>'weekday')::integer <> 1 OR (doc->'reserved'->0->>'start')::integer <> 480 OR (doc->'reserved'->0->>'end')::integer <> 540 THEN RAISE EXCEPTION 'reserved: %', doc->'reserved'; END IF;
  IF jsonb_array_length(public.read_scheduling_snapshots(c.s_admin, c.inst, c.campus_a, p)->'snapshots') <> 2 THEN RAISE EXCEPTION 'two snapshots'; END IF;

  -- Negative paths.
  IF public.create_scheduling_snapshot(c.s_plain, c.inst, c.campus_a, p, 'n1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no permission'; END IF;
  IF public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_free, p, 'n2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no campus grant'; END IF;
  IF public.create_scheduling_snapshot(c.s_admin, c.inst_b, c.campus_a, p, 'n3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cross tenant'; END IF;
  IF public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, c.inst, 'n4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown period'; END IF;
  IF public.create_scheduling_snapshot(NULL, c.inst, c.campus_a, p, 'n5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'null session'; END IF;
  IF public.read_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown snapshot'; END IF;
  IF public.read_scheduling_snapshot(c.s_admin, c.inst, c.campus_free, snap)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read no campus'; END IF;
  IF public.read_scheduling_snapshots(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'list no permission'; END IF;
  -- The API role cannot read or alter snapshots directly, and the document builder is internal.
  BEGIN PERFORM * FROM public.scheduling_snapshots; RAISE EXCEPTION 'table readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.scheduling_snapshot_document(c.inst, c.campus_a, p); RAISE EXCEPTION 'builder callable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
