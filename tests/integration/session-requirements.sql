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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; s uuid; s2 uuid; t1 uuid; t2 uuid; lv uuid; gr uuid; gr2 uuid; ga uuid; gb uuid; gc uuid; gd uuid; e uuid; e2 uuid; j uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Mate', NULL, NULL, 'k2')->'item'->>'id')::uuid;
  s2 := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'FIS', 'Física', NULL, NULL, 'k3')->'item'->>'id')::uuid;
  t1 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D1', 'Docente 1', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  t2 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D2', 'Docente 2', NULL, NULL, 'k5')->'item'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G1', 'Grado 1', 1, 'k7')->'grade'->>'id')::uuid;
  gr2 := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G2', 'Grado 2', 2, 'k8')->'grade'->>'id')::uuid;
  e := (public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 50, 'k9')->'entry'->>'id')::uuid;
  e2 := (public.set_curriculum_entry(c.s_admin, c.inst, gr, s2, 3, 60, 'k10')->'entry'->>'id')::uuid;
  PERFORM public.set_curriculum_entry(c.s_admin, c.inst, gr2, s, 2, 50, 'k11');
  ga := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 20, 'k12')->'group'->>'id')::uuid;
  gb := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1B', 25, 'k13')->'group'->>'id')::uuid;
  gc := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1C', 30, 'k14')->'group'->>'id')::uuid;
  gd := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr2, '2A', 18, 'k15')->'group'->>'id')::uuid;

  -- Consecutive blocks (1..3) of a curriculum entry.
  IF public.set_curriculum_blocks(c.s_admin, c.inst, e, 2, 'b1')->'entry'->>'consecutiveBlocks' <> '2' THEN RAISE EXCEPTION 'set blocks'; END IF;
  IF public.set_curriculum_blocks(c.s_admin, c.inst, e, 2, 'b1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'blocks replay'; END IF;
  IF public.set_curriculum_blocks(c.s_admin, c.inst, e, 3, 'b1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'blocks changed replay'; END IF;
  IF public.set_curriculum_blocks(c.s_admin, c.inst, e, 0, 'b2')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '0 blocks'; END IF;
  IF public.set_curriculum_blocks(c.s_admin, c.inst, e, 4, 'b3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '4 blocks'; END IF;
  IF public.set_curriculum_blocks(c.s_admin, c.inst, c.inst, 2, 'b4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown entry'; END IF;
  IF public.set_curriculum_blocks(c.s_admin, c.inst_b, e, 2, 'b5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant entry'; END IF;
  IF public.set_curriculum_blocks(c.s_plain, c.inst, e, 2, 'b6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF (SELECT x->>'consecutiveBlocks' FROM jsonb_array_elements(public.read_curriculum(c.s_admin, c.inst)->'curriculum') x WHERE x->>'id' = e::text) <> '2' THEN RAISE EXCEPTION 'read shows blocks'; END IF;
  -- Re-setting sessions and minutes keeps the blocks.
  PERFORM public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 45, 'b7');
  IF (SELECT x->>'consecutiveBlocks' FROM jsonb_array_elements(public.read_curriculum(c.s_admin, c.inst)->'curriculum') x WHERE x->>'id' = e::text) <> '2' THEN RAISE EXCEPTION 'blocks kept'; END IF;

  -- Nothing assigned: every curriculum subject is reported as unassigned, and it is not ready.
  r := public.read_session_requirements(c.s_admin, c.inst, c.campus_a, p);
  IF r->>'outcome' <> 'ok' OR (r->'readiness'->>'ready')::boolean OR jsonb_array_length(r->'readiness'->'requirements') <> 0
    OR jsonb_array_length(r->'readiness'->'issues') <> 7 THEN RAISE EXCEPTION 'nothing assigned: %', r; END IF;
  -- Assign teachers; teacher t1 teaches MAT to 1A, 1B and 2A and FIS to 1A.
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t1, 'a1');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gb, s, t1, 'a2');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gc, s, t2, 'a3');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gd, s, t1, 'a4');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s2, t1, 'a5');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gb, s2, t2, 'a6');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gc, s2, t2, 'a7');
  r := public.read_session_requirements(c.s_admin, c.inst, c.campus_a, p);
  -- 7 group-subject pairs (3 groups x 2 subjects of G1, plus 2A MAT) -> 7 requirements, no unassigned; both teachers lack availability.
  IF jsonb_array_length(r->'readiness'->'requirements') <> 7 THEN RAISE EXCEPTION 'requirements: %', r; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(r->'readiness'->'issues') x WHERE x->>'type' = 'unassigned') <> 0 THEN RAISE EXCEPTION 'unassigned remains'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(r->'readiness'->'issues') x WHERE x->>'type' = 'teacher_without_availability') <> 2 THEN RAISE EXCEPTION 'missing availability not reported: %', r; END IF;
  IF (r->'readiness'->>'ready')::boolean THEN RAISE EXCEPTION 'ready without availability'; END IF;
  -- 1A MAT: 2 sessions per week of 2 blocks of 45 minutes = 180 minutes.
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'readiness'->'requirements') x WHERE x->'groupIds' = jsonb_build_array(ga) AND x->>'subjectId' = s::text
      AND (x->>'minutesPerSession')::int = 90 AND (x->>'weeklyMinutes')::int = 180 AND (x->>'consecutiveBlocks')::int = 2 AND (x->>'occupants')::int = 20) THEN
    RAISE EXCEPTION 'requirement of 1A MAT: %', r;
  END IF;
  -- Joint session of 1A and 1B (MAT, t1): one requirement, occupants add up, no duplicated groups.
  j := (public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC', jsonb_build_array(ga, gb), 'j1')->'joint'->>'id')::uuid;
  r := public.read_session_requirements(c.s_admin, c.inst, c.campus_a, p);
  IF jsonb_array_length(r->'readiness'->'requirements') <> 6 THEN RAISE EXCEPTION 'joint merges requirements: %', r; END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'readiness'->'requirements') x WHERE x->>'kind' = 'joint' AND (x->>'occupants')::int = 45 AND jsonb_array_length(x->'groupIds') = 2 AND (x->>'weeklyMinutes')::int = 180) THEN
    RAISE EXCEPTION 'joint requirement: %', r;
  END IF;
  -- Availability: t1 needs 180 (joint MAT) + 100 (2A MAT) + 180 (1A FIS) = 460 minutes per week; give less first.
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t1, p, 1, '08:00', '12:00', 'w1');
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t2, p, 1, '08:00', '18:00', 'w2');
  r := public.read_session_requirements(c.s_admin, c.inst, c.campus_a, p);
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'readiness'->'issues') x WHERE x->>'type' = 'insufficient_availability' AND x->>'teacherId' = t1::text AND (x->>'availableMinutes')::int = 240 AND (x->>'requiredMinutes')::int = 460) THEN
    RAISE EXCEPTION 'insufficient availability: %', r;
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(r->'readiness'->'issues') x WHERE x->>'type' = 'teacher_without_availability') THEN RAISE EXCEPTION 'availability declared but reported missing'; END IF;
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t1, p, 2, '08:00', '14:00', 'w3');
  r := public.read_session_requirements(c.s_admin, c.inst, c.campus_a, p);
  IF jsonb_array_length(r->'readiness'->'issues') <> 0 OR NOT (r->'readiness'->>'ready')::boolean THEN RAISE EXCEPTION 'should be ready: %', r; END IF;
  -- Deactivating a group or a subject removes its requirement; an archived-period report still reads.
  PERFORM public.set_academic_group_active(c.s_admin, c.inst, c.campus_a, gc, false, 'g1');
  IF jsonb_array_length(public.read_session_requirements(c.s_admin, c.inst, c.campus_a, p)->'readiness'->'requirements') <> 4 THEN RAISE EXCEPTION 'inactive group still required'; END IF;
  -- Authorization and scope.
  IF public.read_session_requirements(c.s_admin, c.inst, c.campus_free, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'without campus grant'; END IF;
  IF public.read_session_requirements(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.read_session_requirements('nope', c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'bad session'; END IF;
  IF public.read_session_requirements(c.s_admin, c.inst, c.campus_a, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown period'; END IF;
  IF public.read_session_requirements(c.s_admin, c.inst_b, c.campus_b2, p)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant period'; END IF;
  RESET ROLE;
  BEGIN
    SET LOCAL ROLE vinclea_auth;
    PERFORM * FROM public.session_requirement_rows(c.inst, c.campus_a, p);
    RAISE EXCEPTION 'internal helper callable by the API role';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
