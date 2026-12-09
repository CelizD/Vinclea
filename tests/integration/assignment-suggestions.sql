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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; s uuid; t1 uuid; t2 uuid; lv uuid; gr uuid; ga uuid; gb uuid; gc uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Mate', NULL, NULL, 'k2')->'item'->>'id')::uuid;
  t1 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D1', 'Docente 1', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  t2 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D2', 'Docente 2', NULL, NULL, 'k5')->'item'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G1', 'Grado 1', 1, 'k7')->'grade'->>'id')::uuid;
  PERFORM public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 50, 'k9');   -- 100 weekly minutes per group
  ga := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 20, 'k12')->'group'->>'id')::uuid;
  gb := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1B', 25, 'k13')->'group'->>'id')::uuid;
  gc := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1C', 30, 'k14')->'group'->>'id')::uuid;

  -- Nobody declared availability: every pair is unmatched and nothing is suggested.
  r := public.suggest_teaching_assignments(c.s_admin, c.inst, c.campus_a, p);
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'suggestions'->'proposals') <> 0 OR jsonb_array_length(r->'suggestions'->'unmatched') <> 3 THEN RAISE EXCEPTION 'no availability: %', r; END IF;
  IF r->'suggestions'->'unmatched'->0->>'reason' <> 'no_candidate' THEN RAISE EXCEPTION 'reason'; END IF;

  -- t1: 120 min (room for one group), t2: 250 min (room for two): greedy by remaining minutes.
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t1, p, 1, '08:00', '10:00', 'w1');
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t2, p, 1, '08:00', '12:10', 'w2');
  r := public.suggest_teaching_assignments(c.s_admin, c.inst, c.campus_a, p);
  IF jsonb_array_length(r->'suggestions'->'proposals') <> 3 OR jsonb_array_length(r->'suggestions'->'unmatched') <> 0 THEN RAISE EXCEPTION 'three fit: %', r; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(r->'suggestions'->'proposals') e WHERE (e->>'teacherId')::uuid = t2) <> 2 THEN RAISE EXCEPTION 'capacity respected: %', r; END IF;
  -- A suggestion changes nothing.
  RESET ROLE;
  IF (SELECT count(*) FROM public.teaching_assignments) <> 0 THEN RAISE EXCEPTION 'suggestion wrote an assignment'; END IF;
  SET LOCAL ROLE vinclea_auth;
  -- Existing assignments consume capacity: with t2 busy for gc, only one of the other pairs fits on t1.
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t2, 'a1');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gb, s, t2, 'a2');
  r := public.suggest_teaching_assignments(c.s_admin, c.inst, c.campus_a, p);
  IF jsonb_array_length(r->'suggestions'->'proposals') <> 1 OR (r->'suggestions'->'proposals'->0->>'teacherId')::uuid <> t1 OR (r->'suggestions'->'proposals'->0->>'groupId')::uuid <> gc THEN RAISE EXCEPTION 'remaining after assignments: %', r; END IF;
  -- Deactivated teachers are not suggested.
  PERFORM public.set_planning_active(c.s_admin, c.inst, 'teacher', t1, false, 'd1');
  r := public.suggest_teaching_assignments(c.s_admin, c.inst, c.campus_a, p);
  IF jsonb_array_length(r->'suggestions'->'proposals') <> 0 OR jsonb_array_length(r->'suggestions'->'unmatched') <> 1 THEN RAISE EXCEPTION 'inactive teacher: %', r; END IF;

  -- Negative paths.
  IF public.suggest_teaching_assignments(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no permission'; END IF;
  IF public.suggest_teaching_assignments(c.s_admin, c.inst, c.campus_free, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no campus grant'; END IF;
  IF public.suggest_teaching_assignments(c.s_admin, c.inst_b, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cross tenant'; END IF;
  IF public.suggest_teaching_assignments(c.s_admin, c.inst, c.campus_a, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown period'; END IF;
  IF public.suggest_teaching_assignments(NULL, c.inst, c.campus_a, p)->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'null'; END IF;
END $$;
ROLLBACK;
