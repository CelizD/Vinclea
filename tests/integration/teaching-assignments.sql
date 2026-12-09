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
  SELECT inst, 'ta-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'ta-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'ta-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'ta-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; p2 uuid; s uuid; s2 uuid; t1 uuid; t2 uuid; t_off uuid; lv uuid; gr uuid; gr2 uuid; ga uuid; gb uuid; gc uuid; gd uuid; a uuid; j uuid; pr uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  p2 := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-B', 'Sem B', DATE '2027-08-01', DATE '2027-12-15', 'k2')->'item'->>'id')::uuid;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Mate', NULL, NULL, 'k3')->'item'->>'id')::uuid;
  s2 := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'FIS', 'Física', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  t1 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D1', 'Docente 1', NULL, NULL, 'k5')->'item'->>'id')::uuid;
  t2 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D2', 'Docente 2', NULL, NULL, 'k6')->'item'->>'id')::uuid;
  t_off := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D3', 'Docente 3', NULL, NULL, 'k7')->'item'->>'id')::uuid;
  PERFORM public.set_planning_active(c.s_admin, c.inst, 'teacher', t_off, false, 'k8');
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k9')->'level'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G1', 'Grado 1', 1, 'k10')->'grade'->>'id')::uuid;
  gr2 := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G2', 'Grado 2', 2, 'k11')->'grade'->>'id')::uuid;
  PERFORM public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 4, 50, 'k12');
  PERFORM public.set_curriculum_entry(c.s_admin, c.inst, gr, s2, 2, 50, 'k13');
  ga := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 20, 'k14')->'group'->>'id')::uuid;
  gb := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1B', 25, 'k15')->'group'->>'id')::uuid;
  gc := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1C', 30, 'k16')->'group'->>'id')::uuid;
  gd := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr2, '2A', 30, 'k17')->'group'->>'id')::uuid;

  -- Assignments: needs an active curriculum entry of the group's grade.
  r := public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t1, 'a1');
  IF r->>'outcome' <> 'ok' OR r->'assignment'->>'teacherId' <> t1::text THEN RAISE EXCEPTION 'assign: %', r; END IF;
  a := (r->'assignment'->>'id')::uuid;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t1, 'a1') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t2, 'a1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  -- A teacher may teach several groups at once in the plan (no simultaneity is possible until sessions exist).
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gb, s, t1, 'a2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'teacher with two groups'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gc, s, t1, 'a3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'third group'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gd, s, t1, 'a4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'subject not in the curriculum of the grade'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s2, t_off, 'a5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'inactive teacher'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, c.inst, t1, 'a6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown subject'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, c.inst, s, t1, 'a7')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown group'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_free, ga, s, t1, 'a8')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus without grant'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst_b, c.campus_b2, ga, s, t1, 'a9')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant'; END IF;
  IF public.set_teaching_assignment(c.s_plain, c.inst, c.campus_a, ga, s2, t1, 'a10')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.set_teaching_assignment('nope', c.inst, c.campus_a, ga, s2, t1, 'a11')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'bad session'; END IF;
  -- Reassigning the teacher of a group updates the same assignment.
  r := public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gc, s, t2, 'a12');
  IF (r->'assignment'->>'teacherId') <> t2::text THEN RAISE EXCEPTION 'reassign: %', r; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(public.read_teaching_plan(c.s_admin, c.inst, c.campus_a)->'plan'->'assignments') x WHERE x->>'groupId' = gc::text AND x->>'subjectId' = s::text) <> 1 THEN RAISE EXCEPTION 'reassignment duplicated the row'; END IF;
  IF public.set_assignment_active(c.s_admin, c.inst, c.campus_a, (r->'assignment'->>'id')::uuid, false, 'b1')->'assignment'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate assignment'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gc, s, t2, 'a13')->'assignment'->>'active' <> 'true' THEN RAISE EXCEPTION 'reactivation by set'; END IF;
  IF public.set_assignment_active(c.s_admin, c.inst, c.campus_free, a, false, 'b2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'activation without grant'; END IF;
  IF public.set_assignment_active(c.s_admin, c.inst, c.campus_a, c.inst, false, 'b3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown assignment'; END IF;
  IF public.set_assignment_active(c.s_plain, c.inst, c.campus_a, a, false, 'b4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain activation'; END IF;

  -- Joint sessions need explicit links; same subject, teacher, campus and period.
  r := public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, ' TC ', jsonb_build_array(ga, gb), 'j1');
  IF r->>'outcome' <> 'ok' OR (r->'joint'->>'totalSize')::int <> 45 OR r->'joint'->>'code' <> 'TC' THEN RAISE EXCEPTION 'joint: %', r; END IF;
  j := (r->'joint'->>'id')::uuid;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, ' TC ', jsonb_build_array(ga, gb), 'j1') <> r THEN RAISE EXCEPTION 'joint replay differs'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC2', jsonb_build_array(ga, gb), 'j2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'group already in an active joint session'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC', jsonb_build_array(gc, gd), 'j3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'members without matching assignment'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC3', jsonb_build_array(ga), 'j4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'single group'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC3', jsonb_build_array(ga, ga), 'j5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'duplicate group ids'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC3', jsonb_build_array(ga, 'x'), 'j6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad id'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'TC3', '{"a":1}'::jsonb, 'j7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'not an array'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t2, 'TC3', jsonb_build_array(gb, gc), 'j8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'different teachers'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p2, s, t1, 'TC3', jsonb_build_array(gb, gc), 'j9')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'other period'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_free, p, s, t1, 'TC3', jsonb_build_array(ga, gb), 'j10')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'joint without grant'; END IF;
  IF public.create_joint_session(c.s_plain, c.inst, c.campus_a, p, s, t1, 'TC3', jsonb_build_array(ga, gb), 'j11')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain joint'; END IF;
  -- The same teacher in two groups that are NOT linked stays two independent sessions (BR-21).
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(public.read_teaching_plan(c.s_admin, c.inst, c.campus_a)->'plan'->'jointSessions') x, jsonb_array_elements_text(x->'groupIds') g WHERE g = gc::text) THEN RAISE EXCEPTION 'common curriculum linked a group'; END IF;
  -- A member's teacher and active state cannot change under the joint session.
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t2, 'm1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'reassign a joint member'; END IF;
  IF public.set_assignment_active(c.s_admin, c.inst, c.campus_a, a, false, 'm2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'deactivate a joint member'; END IF;
  -- Deactivating the joint session frees the groups; its history keeps the teacher.
  IF public.set_joint_session_active(c.s_admin, c.inst, c.campus_a, j, false, 'd1')->'joint'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate joint'; END IF;
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t2, 'm3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'history keeps the teacher'; END IF;
  IF public.set_assignment_active(c.s_admin, c.inst, c.campus_a, a, false, 'm4')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'free member deactivation'; END IF;
  IF public.set_joint_session_active(c.s_admin, c.inst, c.campus_a, j, true, 'd2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'reactivation with inactive assignment'; END IF;
  PERFORM public.set_assignment_active(c.s_admin, c.inst, c.campus_a, a, true, 'm5');
  IF public.set_joint_session_active(c.s_admin, c.inst, c.campus_a, j, true, 'd3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate joint'; END IF;
  IF public.set_joint_session_active(c.s_admin, c.inst, c.campus_a, c.inst, true, 'd4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown joint'; END IF;
  IF public.set_joint_session_active(c.s_admin, c.inst, c.campus_free, j, true, 'd5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'joint activation without grant'; END IF;
  -- Direct SQL cannot bypass the database rules: a member with another teacher is refused by the composite FK.
  RESET ROLE;
  BEGIN
    INSERT INTO public.joint_sessions (id, tenant_id, campus_id, period_id, subject_id, teacher_id, code) VALUES (c.m_b, c.inst, c.campus_a, p, s, t2, 'RAW');
    INSERT INTO public.joint_session_members (tenant_id, joint_session_id, group_id, subject_id, teacher_id) VALUES (c.inst, c.m_b, gc, s, t1);
    RAISE EXCEPTION 'member with another teacher accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  SET LOCAL ROLE vinclea_auth;
  -- Reads.
  r := public.read_teaching_plan(c.s_admin, c.inst, c.campus_a);
  IF jsonb_array_length(r->'plan'->'assignments') <> 3 OR jsonb_array_length(r->'plan'->'jointSessions') <> 1
    OR (r->'plan'->'jointSessions'->0->>'totalSize')::int <> 45 THEN RAISE EXCEPTION 'read plan: %', r; END IF;
  IF public.read_teaching_plan(c.s_admin, c.inst, c.campus_free)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read without grant'; END IF;
  IF public.read_teaching_plan(c.s_plain, c.inst, c.campus_a)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain read'; END IF;
  -- BR-02: archiving the period freezes assignments and joint sessions.
  PERFORM public.set_period_status(c.s_admin, c.inst, p, 'ARCHIVED', 'z1');
  IF public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gd, s, t1, 'z2')->>'outcome' NOT IN ('conflict') THEN RAISE EXCEPTION 'assignment in archived period'; END IF;
  IF public.set_assignment_active(c.s_admin, c.inst, c.campus_a, a, false, 'z3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'assignment of archived period toggled'; END IF;
  IF public.set_joint_session_active(c.s_admin, c.inst, c.campus_a, j, false, 'z4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'joint of archived period toggled'; END IF;
  IF public.create_joint_session(c.s_admin, c.inst, c.campus_a, p, s, t1, 'NEW', jsonb_build_array(ga, gb), 'z5')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'joint in archived period'; END IF;
  RESET ROLE;
  BEGIN
    SET LOCAL ROLE vinclea_runtime;
    PERFORM 1 FROM public.teaching_assignments;
    RAISE EXCEPTION 'runtime read assignments';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
