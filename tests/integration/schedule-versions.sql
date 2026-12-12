\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS admin, gen_random_uuid() AS plain,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain, gen_random_uuid() AS m_b, gen_random_uuid() AS role_admin,
  gen_random_uuid() AS role_plain, gen_random_uuid() AS role_b,
  gen_random_uuid() AS campus_a, gen_random_uuid() AS campus_free, gen_random_uuid() AS campus_b2,
  repeat('9', 64) AS s_admin, repeat('a', 64) AS s_plain;
GRANT SELECT ON ctx TO vinclea_auth;
CREATE TEMP TABLE ids (name text, id uuid);
GRANT ALL ON ids TO PUBLIC;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'sv-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'sv-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'sv-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'sv-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
DECLARE c ctx%ROWTYPE; r jsonb; doc jsonb; sh uuid; bld uuid; fl uuid; sp uuid; sp2 uuid; p uuid; s uuid; t1 uuid; lv uuid; gr uuid; ga uuid; gb uuid; snap uuid; snap2 uuid; entry uuid; ps1 jsonb; ps2 jsonb; ps3 jsonb; pub jsonb; dg1 text; dg2 text; dg3 text; n1 integer;
  job1 uuid; job2 uuid; v1 uuid; v2 uuid; v3 uuid; req1 text; req2 text; m1 jsonb; m2 jsonb; m3 jsonb; m4 jsonb; m5 jsonb; v4 uuid; drafts integer; last_outcome text; verdict_ok jsonb := '{"valid": true, "complete": true}'::jsonb; verdict_bad jsonb := '{"valid": false}'::jsonb;
  placements jsonb; n integer; prog uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  sh := (public.create_campus_shift(c.s_admin, c.inst, c.campus_a, 'AM', 'Matutino', 'sh1')->'shift'->>'id')::uuid;
  FOR n IN 1..5 LOOP
    PERFORM public.create_schedule_block(c.s_admin, c.inst, c.campus_a, sh, n, '08:00', '08:50', 'sb' || n || 'a');
    PERFORM public.create_schedule_block(c.s_admin, c.inst, c.campus_a, sh, n, '08:50', '09:40', 'sb' || n || 'b');
  END LOOP;
  bld := (public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'B1', 'Edificio 1', 'bd1')->'building'->>'id')::uuid;
  fl := (public.create_campus_floor(c.s_admin, c.inst, c.campus_a, bld, 2, 'Piso 2', true, 'fl1')->'floor'->>'id')::uuid;
  sp := (public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'A1', 'Aula 1', 'CLASSROOM', 40, true, 'spc1')->'space'->>'id')::uuid;
  sp2 := (public.create_space(c.s_admin, c.inst, c.campus_a, fl, 'A2', 'Aula 2', 'CLASSROOM', 40, true, 'spc2')->'space'->>'id')::uuid;
  FOR n IN 1..5 LOOP
    PERFORM public.add_space_window(c.s_admin, c.inst, c.campus_a, sp, n, '07:00', '15:00', 'sw' || n);
    PERFORM public.add_space_window(c.s_admin, c.inst, c.campus_a, sp2, n, '07:00', '15:00', 'sx' || n);
  END LOOP;
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Mate', NULL, NULL, 'k2')->'item'->>'id')::uuid;
  t1 := (public.create_planning_item(c.s_admin, c.inst, 'teacher', 'D1', 'Docente 1', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  prog := (public.create_academic_program(c.s_admin, c.inst, lv, 'PR', 'Programa', 'k6b')->'program'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, prog, 'G1', 'Grado 1', 1, 'k7')->'grade'->>'id')::uuid;
  entry := (public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 50, 'k9')->'entry'->>'id')::uuid;
  PERFORM public.set_curriculum_blocks(c.s_admin, c.inst, entry, 2, 'k10');
  ga := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 20, 'k12')->'group'->>'id')::uuid;
  gb := (public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1B', 25, 'k13')->'group'->>'id')::uuid;
  PERFORM public.add_teacher_window(c.s_admin, c.inst, t1, p, 1, '08:00', '12:00', 'w1');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, ga, s, t1, 'a1');
  PERFORM public.set_teaching_assignment(c.s_admin, c.inst, c.campus_a, gb, s, t1, 'a2');

  snap := (public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss1')->'snapshot'->>'id')::uuid;
  doc := public.read_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, snap)->'snapshot'->'document';
  IF jsonb_array_length(doc->'requirements') <> 2 THEN RAISE EXCEPTION 'two requirements expected: %', doc->'requirements'; END IF;
  req1 := doc->'requirements'->0->>'id'; req2 := doc->'requirements'->1->>'id';
  -- Block id pairs per weekday (two consecutive blocks each).
  SELECT jsonb_agg(b->>'id' ORDER BY (b->>'start')::int) INTO m1 FROM jsonb_array_elements(doc->'blocks') b WHERE (b->>'weekday')::int = 1;
  SELECT jsonb_agg(b->>'id' ORDER BY (b->>'start')::int) INTO m2 FROM jsonb_array_elements(doc->'blocks') b WHERE (b->>'weekday')::int = 2;
  SELECT jsonb_agg(b->>'id' ORDER BY (b->>'start')::int) INTO m3 FROM jsonb_array_elements(doc->'blocks') b WHERE (b->>'weekday')::int = 3;
  SELECT jsonb_agg(b->>'id' ORDER BY (b->>'start')::int) INTO m4 FROM jsonb_array_elements(doc->'blocks') b WHERE (b->>'weekday')::int = 4;
  SELECT jsonb_agg(b->>'id' ORDER BY (b->>'start')::int) INTO m5 FROM jsonb_array_elements(doc->'blocks') b WHERE (b->>'weekday')::int = 5;
  IF jsonb_array_length(m1) <> 2 THEN RAISE EXCEPTION 'blocks: %', doc->'blocks'; END IF;

  -- A completed, validated job whose result places every session (the engine's output, here written by hand).
  placements := jsonb_build_array(
    jsonb_build_object('requirementId', req1, 'occurrence', 0, 'blockIds', m1, 'spaceId', sp),
    jsonb_build_object('requirementId', req1, 'occurrence', 1, 'blockIds', m2, 'spaceId', sp),
    jsonb_build_object('requirementId', req2, 'occurrence', 0, 'blockIds', m3, 'spaceId', sp),
    jsonb_build_object('requirementId', req2, 'occurrence', 1, 'blockIds', m4, 'spaceId', sp));
  job1 := (public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 1, false, 'j1')->'job'->>'id')::uuid;
  job2 := (public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 2, false, 'j2')->'job'->>'id')::uuid;
  PERFORM public.claim_scheduling_job(c.inst, job1);
  PERFORM public.finish_scheduling_job(c.inst, job1, 'feasible', 'complete', jsonb_build_object('placements', placements), verdict_ok, NULL);

  -- Create a draft from the job: validated, authorized, idempotent, bounded.
  r := public.create_schedule_version(c.s_admin, c.inst, c.campus_a, job1, 'Propuesta 1', 'v1');
  IF r->>'outcome' <> 'ok' OR r->'version'->>'status' <> 'draft' OR (r->'version'->>'revision')::int <> 1 OR (r->'version'->>'assignments')::int <> 4 OR r->'version'->>'stale' <> 'false' THEN RAISE EXCEPTION 'create version: %', r; END IF;
  v1 := (r->'version'->>'id')::uuid;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_a, job1, 'Propuesta 1', 'v1') <> r THEN RAISE EXCEPTION 'version replay'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_a, job1, 'Otro nombre', 'v1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'replay with other data'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_a, job2, 'Cola', 'v2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'a queued job is not a source'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_a, job1, ' ', 'v3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blank name'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_a, c.inst, 'X', 'v4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown job'; END IF;
  IF public.create_schedule_version(c.s_plain, c.inst, c.campus_a, job1, 'X', 'v5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no permission'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_free, job1, 'X', 'v6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no campus grant'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst_b, c.campus_a, job1, 'X', 'v7')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cross tenant'; END IF;
  r := public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version';
  IF jsonb_array_length(r->'assignmentList') <> 4 OR jsonb_array_length(r->'blocks') <> 10 OR jsonb_array_length(r->'changes') <> 0 OR r->'assignmentList'->0->>'teacher' <> 'D1' OR r->'assignmentList'->0->>'space' <> 'A1' THEN RAISE EXCEPTION 'read version: %', r; END IF;
  IF (r->'pending'->>'total')::int <> 0 OR jsonb_array_length(r->'pending'->'items') <> 0 THEN RAISE EXCEPTION 'a complete draft has nothing pending: %', r->'pending'; END IF;
  IF jsonb_array_length(public.read_schedule_versions(c.s_admin, c.inst, c.campus_a, p)->'versions') <> 1 THEN RAISE EXCEPTION 'list'; END IF;
  IF public.read_schedule_versions(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'list permission'; END IF;
  IF public.read_schedule_version(c.s_admin, c.inst, c.campus_a, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'read unknown'; END IF;
  IF jsonb_array_length(public.read_schedule_version_for_validation(c.s_admin, c.inst, c.campus_a, v1)->'work'->'placements') <> 4 THEN RAISE EXCEPTION 'validation payload'; END IF;

  -- Edits: expected revision, validator verdict, atomicity, hard overlaps, locks.
  r := public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 2, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e0');
  IF r->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'stale revision must conflict: %', r; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_bad, 'e1')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'a rejected verdict is not saved'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, '[]'::jsonb, verdict_ok, 'e2')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'empty edits'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'explode')), verdict_ok, 'e3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'unknown op'; END IF;
  IF public.edit_schedule_version(c.s_plain, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'edit permission'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst_b, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'edit cross tenant'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, c.inst, 1, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'edit unknown version'; END IF;
  -- Moving a session onto a teacher/group/space already busy at that time is refused by the database (and nothing is applied).
  r := public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(
    jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 1, 'blockIds', m3, 'spaceId', sp2),
    jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 0, 'blockIds', m1, 'spaceId', sp2)), verdict_ok, 'e7');
  IF r->>'outcome' <> 'overlap' THEN RAISE EXCEPTION 'teacher overlap must be refused: %', r; END IF;
  r := public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version';
  IF (r->>'revision')::int <> 1 OR (SELECT count(*) FROM jsonb_array_elements(r->'assignmentList') a WHERE a->>'requirementId' = req2 AND (a->>'weekday')::int IN (3, 4)) <> 2 THEN RAISE EXCEPTION 'a refused edit left changes: %', r; END IF;
  -- Edits that do not match the snapshot.
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 0, 'blockIds', jsonb_build_array(m1->0), 'spaceId', sp2)), verdict_ok, 'e8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'wrong number of blocks'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 0, 'blockIds', jsonb_build_array(m1->0, m2->0), 'spaceId', sp2)), verdict_ok, 'e9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blocks of two days'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 0, 'blockIds', m1, 'spaceId', c.inst)), verdict_ok, 'e10')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'space outside the campus'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'place', 'requirementId', 'nope', 'occurrence', 0, 'blockIds', m1, 'spaceId', sp)), verdict_ok, 'e11')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'unknown requirement'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'place', 'requirementId', req1, 'occurrence', 5, 'blockIds', m1, 'spaceId', sp)), verdict_ok, 'e12')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'occurrence beyond the weekly sessions'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'place', 'requirementId', req1, 'occurrence', 0, 'blockIds', m1, 'spaceId', sp)), verdict_ok, 'e13')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'placing an existing session'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'remove', 'requirementId', req1, 'occurrence', 9)), verdict_ok, 'e14')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'remove unknown'; END IF;
  -- A valid move (Thursday -> Friday, other space) succeeds, bumps the revision and is logged; a replay returns the same answer.
  r := public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 1, 'blockIds', m5, 'spaceId', sp2), jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e15');
  IF r->>'outcome' <> 'ok' OR (r->'version'->>'revision')::int <> 2 THEN RAISE EXCEPTION 'move: %', r; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 1, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 1, 'blockIds', m5, 'spaceId', sp2), jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e15') <> r THEN RAISE EXCEPTION 'edit replay'; END IF;
  IF jsonb_array_length(public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version'->'changes') <> 1 THEN RAISE EXCEPTION 'change log'; END IF;
  -- A locked assignment is neither moved nor removed (BR-09) until it is unlocked.
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 2, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req1, 'occurrence', 0, 'blockIds', m5, 'spaceId', sp)), verdict_ok, 'e16')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'move a locked assignment'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 2, jsonb_build_array(jsonb_build_object('op', 'remove', 'requirementId', req1, 'occurrence', 0)), verdict_ok, 'e17')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'remove a locked assignment'; END IF;
  r := public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 2, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', false), jsonb_build_object('op', 'remove', 'requirementId', req1, 'occurrence', 0)), verdict_ok, 'e18');
  IF r->>'outcome' <> 'ok' OR (r->'version'->>'assignments')::int <> 3 OR (r->'version'->>'revision')::int <> 3 THEN RAISE EXCEPTION 'unlock and remove: %', r; END IF;
  -- A removed session is named as pending (subject, group, teacher) and disappears from the list when it is placed back.
  r := public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version';
  IF (r->'pending'->>'total')::int <> 1 OR r->'pending'->'items'->0->>'requirementId' <> req1 OR (r->'pending'->'items'->0->>'occurrence')::int <> 0
     OR r->'pending'->'items'->0->>'subject' IS NULL OR r->'pending'->'items'->0->>'teacher' IS NULL OR jsonb_array_length(r->'pending'->'items'->0->'groups') < 1
     OR jsonb_typeof(r->'pending'->'unassigned') <> 'array' THEN RAISE EXCEPTION 'pending list: %', r->'pending'; END IF;
  -- Publication needs every session placed, the permission, the right revision and a clean verdict (BR-13, BR-22).
  IF public.publish_schedule_version(c.s_plain, c.inst, c.campus_a, v1, 3, verdict_ok, 'p0')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'publish permission'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 3, verdict_ok, 'p1')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'a partial schedule must not be published even with a clean verdict'; END IF;
  r := public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 3, jsonb_build_array(jsonb_build_object('op', 'place', 'requirementId', req1, 'occurrence', 0, 'blockIds', m1, 'spaceId', sp)), verdict_ok, 'e19');
  IF r->>'outcome' <> 'ok' OR (r->'version'->>'assignments')::int <> 4 THEN RAISE EXCEPTION 'place back: %', r; END IF;
  IF (public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version'->'pending'->>'total')::int <> 0 THEN RAISE EXCEPTION 'placed back is no longer pending'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 3, verdict_ok, 'p2')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'publish with a stale revision'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, verdict_bad, 'p3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'publish rejected verdict'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, '{"valid": true, "complete": false}'::jsonb, 'p4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'publish incomplete verdict'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst_b, c.campus_a, v1, 4, verdict_ok, 'p5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'publish cross tenant'; END IF;
  IF (public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, NULL, NULL, NULL)->'published') <> 'null'::jsonb THEN RAISE EXCEPTION 'a draft is never published'; END IF;
  r := public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, verdict_ok, 'p6');
  IF r->>'outcome' <> 'ok' OR r->'version'->>'status' <> 'published' OR r->'version'->>'publishedAt' IS NULL THEN RAISE EXCEPTION 'publish: %', r; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, verdict_ok, 'p6') <> r THEN RAISE EXCEPTION 'publish replay'; END IF;
  -- Consultation of the published version by group, teacher, space, shift and program.
  r := public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, NULL, NULL, NULL)->'published';
  IF jsonb_array_length(r->'assignments') <> 4 OR r->>'id' <> v1::text THEN RAISE EXCEPTION 'published: %', r; END IF;
  IF jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, ga, NULL, NULL, NULL, NULL)->'published'->'assignments') <> 2 THEN RAISE EXCEPTION 'by group'; END IF;
  IF jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, t1, NULL, NULL, NULL)->'published'->'assignments') <> 4 THEN RAISE EXCEPTION 'by teacher'; END IF;
  IF jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, sp2, NULL, NULL)->'published'->'assignments') <> 1 THEN RAISE EXCEPTION 'by space'; END IF;
  -- F09 (RF-09.02): occupancy reconciles with the published assignments; a plain member sees nothing.
  r := public.read_space_occupancy(c.s_admin, c.inst, c.campus_a, p);
  IF r->>'outcome' <> 'ok' OR (r#>>'{occupancy,totalSessions}')::int <> jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, NULL, NULL, NULL)->'published'->'assignments')
     OR (r#>>'{occupancy,totalSessions}')::int <> (r#>>'{occupancy,assignmentsInVersion}')::int THEN RAISE EXCEPTION 'occupancy does not reconcile: %', r; END IF;
  IF (SELECT sum((oc->>'sessions')::int) FROM jsonb_array_elements(r#>'{occupancy,spaces}') oc) <> (r#>>'{occupancy,totalSessions}')::int THEN RAISE EXCEPTION 'occupancy rows do not add up'; END IF;
  IF (SELECT (oc->>'sessions')::int FROM jsonb_array_elements(r#>'{occupancy,spaces}') oc WHERE oc->>'spaceId' = sp2::text) <> 1 THEN RAISE EXCEPTION 'occupancy by space'; END IF;
  IF public.read_space_occupancy(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'occupancy forbidden'; END IF;
  IF public.read_space_occupancy(c.s_admin, c.inst, c.campus_free, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'occupancy campus grant'; END IF;
  IF jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, NULL, sh, NULL)->'published'->'assignments') <> 4 THEN RAISE EXCEPTION 'by shift'; END IF;
  IF jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, NULL, NULL, prog)->'published'->'assignments') <> 4 THEN RAISE EXCEPTION 'by program'; END IF;
  IF jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, c.inst, NULL, NULL, NULL, NULL)->'published'->'assignments') <> 0 THEN RAISE EXCEPTION 'unknown group'; END IF;
  IF public.read_published_schedule(c.s_plain, c.inst, c.campus_a, p, NULL, NULL, NULL, NULL, NULL)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'view permission'; END IF;
  IF public.read_published_schedule(c.s_admin, c.inst, c.campus_free, p, NULL, NULL, NULL, NULL, NULL)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'view campus grant'; END IF;
  IF public.read_published_schedule(c.s_admin, c.inst_b, c.campus_a, p, NULL, NULL, NULL, NULL, NULL)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'view cross tenant'; END IF;
  -- F10: portal links. The secret is the only authority of the public read; it shows the published version and the minimum.
  dg1 := encode(sha256('portal-secret-1'::bytea), 'hex'); dg2 := encode(sha256('portal-secret-2'::bytea), 'hex'); dg3 := encode(sha256('portal-secret-3'::bytea), 'hex');
  ps1 := public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, dg1, 'pl1');
  IF ps1->>'outcome' <> 'ok' OR (ps1->>'created')::boolean IS NOT TRUE OR ps1::text LIKE '%' || dg1 || '%' THEN RAISE EXCEPTION 'group link: %', ps1; END IF;
  ps2 := public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, dg1, 'pl1');
  IF ps2->>'outcome' <> 'ok' OR (ps2->>'created')::boolean IS NOT FALSE OR ps2#>>'{share,id}' <> ps1#>>'{share,id}' THEN RAISE EXCEPTION 'link replay: %', ps2; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, true, true, 30, dg1, 'pl1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'link key reuse'; END IF;
  pub := public.read_public_schedule(dg1);
  IF pub->>'outcome' <> 'ok' OR pub#>>'{schedule,kind}' <> 'group' OR pub#>>'{schedule,title}' <> '1A' OR (pub#>>'{schedule,published}')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'public group read: %', pub; END IF;
  IF jsonb_array_length(pub#>'{schedule,sessions}') <> jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, ga, NULL, NULL, NULL, NULL)->'published'->'assignments') OR jsonb_array_length(pub#>'{schedule,sessions}') = 0 THEN
    RAISE EXCEPTION 'group sessions differ from the published schedule'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(pub#>'{schedule,sessions}') x WHERE x ? 'teacher' OR x ? 'groups' OR NOT (x ? 'space') OR NOT (x ? 'subject'))
    OR pub::text ~* '(teacherId|groupIds|spaceId|tenant|email|digest)' THEN RAISE EXCEPTION 'public read exposes too much or too little: %', pub; END IF;
  ps3 := public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'teacher', t1, false, false, 10, dg2, 'pl2');
  pub := public.read_public_schedule(dg2);
  IF pub->>'outcome' <> 'ok' OR pub#>>'{schedule,title}' <> 'Docente 1' OR jsonb_array_length(pub#>'{schedule,sessions}') <> jsonb_array_length(public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, t1, NULL, NULL, NULL)->'published'->'assignments') THEN
    RAISE EXCEPTION 'public teacher read: %', pub; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(pub#>'{schedule,sessions}') x WHERE x ? 'teacher' OR x ? 'space' OR NOT (x ? 'groups')) THEN RAISE EXCEPTION 'teacher link options: %', pub; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, true, true, 30, dg3, 'pl3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'teacher/space options'; END IF;
  IF (public.read_public_schedule(dg3)#>>'{schedule,sessions,0}') NOT LIKE '%"teacher": "Docente 1"%' THEN RAISE EXCEPTION 'show teacher option'; END IF;
  -- Unknown, malformed and foreign secrets are indistinguishable; nothing else opens the read.
  FOREACH dg1 IN ARRAY ARRAY[encode(sha256('nope'::bytea), 'hex'), 'x', '', repeat('0', 64), upper(encode(sha256('portal-secret-1'::bytea), 'hex'))] LOOP
    IF public.read_public_schedule(dg1) <> '{"outcome": "not_found"}'::jsonb THEN RAISE EXCEPTION 'secret % opened something', dg1; END IF;
  END LOOP;
  IF public.read_public_schedule(NULL) <> '{"outcome": "not_found"}'::jsonb THEN RAISE EXCEPTION 'null secret'; END IF;
  dg1 := encode(sha256('portal-secret-1'::bytea), 'hex');
  -- Creating, listing and revoking need the permission and the campus; targets are scoped to campus and period.
  IF public.create_portal_share(c.s_plain, c.inst, c.campus_a, p, 'group', ga, false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain creates link'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_free, p, 'group', ga, false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus grant'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst_b, c.campus_a, p, 'group', ga, false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cross tenant'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', gen_random_uuid(), false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown group'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'teacher', ga, false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'group id as teacher'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, gen_random_uuid(), 'group', ga, false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown period'; END IF;
  FOREACH n1 IN ARRAY ARRAY[0, 181, -1] LOOP
    IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, n1, encode(sha256('a'::bytea), 'hex'), 'pf7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'days %', n1; END IF;
  END LOOP;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, 'short', 'pf8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad digest'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'room', ga, false, true, 30, encode(sha256('a'::bytea), 'hex'), 'pf9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad kind'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, dg1, 'pf10')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'secret reuse'; END IF;
  pub := public.read_portal_shares(c.s_admin, c.inst, c.campus_a, p);
  IF pub->>'outcome' <> 'ok' OR jsonb_array_length(pub->'shares') <> 3 OR pub::text ~* '(digest|secret)' OR NOT (pub->'shares') @> '[{"kind":"group","label":"1A","status":"active"},{"kind":"teacher","label":"Docente 1","status":"active"}]'::jsonb THEN RAISE EXCEPTION 'list links: %', pub; END IF;
  IF public.read_portal_shares(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' OR public.read_portal_shares(c.s_admin, c.inst_b, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'list links permission'; END IF;
  -- The per-target limit counts live links (ten at most).
  FOR n1 IN 1..8 LOOP
    IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, encode(sha256(('fill' || n1)::bytea), 'hex'), 'fill' || n1)->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'fill %', n1; END IF;
  END LOOP;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, encode(sha256('over'::bytea), 'hex'), 'over')->>'outcome' <> 'limit_reached' THEN RAISE EXCEPTION 'link limit'; END IF;
  -- Revocation is immediate, replayable and final.
  IF public.revoke_portal_share(c.s_plain, c.inst, c.campus_a, (ps1#>>'{share,id}')::uuid, 'rv0')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain revokes'; END IF;
  IF public.revoke_portal_share(c.s_admin, c.inst, c.campus_a, gen_random_uuid(), 'rv1')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'revoke unknown'; END IF;
  IF public.revoke_portal_share(c.s_admin, c.inst, c.campus_free, (ps1#>>'{share,id}')::uuid, 'rv2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'revoke campus grant'; END IF;
  IF public.revoke_portal_share(c.s_admin, c.inst, c.campus_a, (ps1#>>'{share,id}')::uuid, 'rv3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'revoke'; END IF;
  IF public.revoke_portal_share(c.s_admin, c.inst, c.campus_a, (ps1#>>'{share,id}')::uuid, 'rv3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'revoke replay'; END IF;
  IF public.revoke_portal_share(c.s_admin, c.inst, c.campus_a, (ps1#>>'{share,id}')::uuid, 'rv4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'revoke twice'; END IF;
  IF public.read_public_schedule(dg1) <> '{"outcome": "not_found"}'::jsonb THEN RAISE EXCEPTION 'revoked link still opens'; END IF;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'group', ga, false, true, 30, encode(sha256('over'::bytea), 'hex'), 'over2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'revoked links do not count'; END IF;
  BEGIN PERFORM 1 FROM public.portal_shares; RAISE EXCEPTION 'vinclea_auth reads portal_shares'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  IF public.create_portal_share(c.s_admin, c.inst, c.campus_a, p, 'teacher', t1, false, true, 1, encode(sha256('portal-expiring'::bytea), 'hex'), 'pl-exp')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'expiring link'; END IF;
  IF public.read_public_schedule(encode(sha256('portal-expiring'::bytea), 'hex'))->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'link valid before expiry'; END IF;
  -- Published versions are immutable through the API: no edit, no discard.
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e20')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'edit a published version'; END IF;
  IF public.discard_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, 'd0')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'discard a published version'; END IF;
  INSERT INTO ids VALUES ('inst', c.inst), ('v1', v1);
  -- BR-14: a change creates a new draft (fork); publishing it supersedes the previous one, never two published at once.
  r := public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 'Ajuste', 'f1');
  IF r->>'outcome' <> 'ok' OR r->'version'->>'parentId' <> v1::text OR r->'version'->>'status' <> 'draft' OR (r->'version'->>'assignments')::int <> 4 THEN RAISE EXCEPTION 'fork: %', r; END IF;
  v2 := (r->'version'->>'id')::uuid;
  IF public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 'Ajuste', 'f1') <> r THEN RAISE EXCEPTION 'fork replay'; END IF;
  IF public.fork_schedule_version(c.s_plain, c.inst, c.campus_a, v1, 'X', 'f2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'fork permission'; END IF;
  IF public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, c.inst, 'X', 'f3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'fork unknown'; END IF;
  r := public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v2, 1, jsonb_build_array(jsonb_build_object('op', 'move', 'requirementId', req2, 'occurrence', 1, 'blockIds', m4, 'spaceId', sp2)), verdict_ok, 'e21');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'edit the fork: %', r; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version'->'assignmentList') a WHERE a->>'spaceId' = sp2::text AND (a->>'weekday')::int = 5) <> 1 THEN RAISE EXCEPTION 'forking must not touch the source'; END IF;
  r := public.compare_schedule_versions(c.s_admin, c.inst, c.campus_a, v1, v2)->'comparison';
  IF jsonb_array_length(r->'changed') <> 1 OR jsonb_array_length(r->'added') <> 0 OR jsonb_array_length(r->'removed') <> 0 OR (r->>'unchanged')::int <> 3 THEN RAISE EXCEPTION 'compare: %', r; END IF;
  IF public.compare_schedule_versions(c.s_admin, c.inst, c.campus_a, v1, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'compare unknown'; END IF;
  IF public.compare_schedule_versions(c.s_plain, c.inst, c.campus_a, v1, v2)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'compare permission'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v2, 2, verdict_ok, 'p7')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'publish the fork'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(public.read_schedule_versions(c.s_admin, c.inst, c.campus_a, p)->'versions') x WHERE x->>'status' = 'published') <> 1
     OR public.read_schedule_version(c.s_admin, c.inst, c.campus_a, v1)->'version'->>'status' <> 'superseded' THEN RAISE EXCEPTION 'only one published version'; END IF;
  IF public.read_published_schedule(c.s_admin, c.inst, c.campus_a, p, NULL, NULL, NULL, NULL, NULL)->'published'->>'id' <> v2::text THEN RAISE EXCEPTION 'the new publication is served'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v1, 4, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e22')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'edit a superseded version'; END IF;
  INSERT INTO ids VALUES ('v2', v2);
  -- Draft limit (20 per campus and period), discard and the final states.
  drafts := 0; last_outcome := 'ok';
  FOR n IN 1..25 LOOP
    r := public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, v2, 'Copia ' || n, 'lim' || n);
    last_outcome := r->>'outcome';
    EXIT WHEN last_outcome <> 'ok';
    drafts := drafts + 1; v3 := (r->'version'->>'id')::uuid;
  END LOOP;
  IF last_outcome <> 'limit_reached' OR drafts <> 20 THEN RAISE EXCEPTION 'draft limit: % after % drafts', last_outcome, drafts; END IF;
  IF public.discard_schedule_version(c.s_admin, c.inst, c.campus_a, v3, 9, 'd1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'discard with a stale revision'; END IF;
  r := public.discard_schedule_version(c.s_admin, c.inst, c.campus_a, v3, 1, 'd2');
  IF r->>'outcome' <> 'ok' OR r->'version'->>'status' <> 'discarded' THEN RAISE EXCEPTION 'discard: %', r; END IF;
  IF public.discard_schedule_version(c.s_plain, c.inst, c.campus_a, v3, 1, 'd3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'discard permission'; END IF;
  IF public.edit_schedule_version(c.s_admin, c.inst, c.campus_a, v3, 1, jsonb_build_array(jsonb_build_object('op', 'lock', 'requirementId', req1, 'occurrence', 0, 'locked', true)), verdict_ok, 'e23')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'edit a discarded version'; END IF;
  IF public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, v3, 'X', 'f4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'fork a discarded version'; END IF;
  v4 := (public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, v2, 'Para obsolescencia', 'f5')->'version'->>'id')::uuid;
  INSERT INTO ids VALUES ('v4', v4);
  -- Stale data: a newer snapshot blocks both a new draft from the old job and the publication of a draft built on old data.
  PERFORM public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp, TIMESTAMPTZ '2027-03-01 08:00+00', TIMESTAMPTZ '2027-03-01 09:00+00', 'Bloqueo', 'BLOCK', NULL, 'rz1');
  snap2 := (public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss9')->'snapshot'->>'id')::uuid;
  IF snap2 = snap THEN RAISE EXCEPTION 'new snapshot'; END IF;
  IF public.create_schedule_version(c.s_admin, c.inst, c.campus_a, job1, 'Vieja', 'v8')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'a stale job is not a source'; END IF;
  IF public.publish_schedule_version(c.s_admin, c.inst, c.campus_a, v4, 1, verdict_ok, 'p8')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'a draft on old data is not published'; END IF;
  IF (SELECT x->>'stale' FROM jsonb_array_elements(public.read_schedule_versions(c.s_admin, c.inst, c.campus_a, p)->'versions') x WHERE x->>'id' = v2::text) <> 'true' THEN RAISE EXCEPTION 'stale flag'; END IF;
  -- An archived period freezes drafting and publication (BR-02).
  PERFORM public.set_period_status(c.s_admin, c.inst, p, 'ACTIVE', 'ps1');
  IF public.set_period_status(c.s_admin, c.inst, p, 'ARCHIVED', 'ps2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'archive the period'; END IF;
  IF public.fork_schedule_version(c.s_admin, c.inst, c.campus_a, v2, 'X', 'f6')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'fork in an archived period'; END IF;
  -- No direct table access and no helpers for the API role.
  BEGIN PERFORM * FROM public.schedule_versions; RAISE EXCEPTION 'versions readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM * FROM public.schedule_assignments; RAISE EXCEPTION 'assignments readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.schedule_place(c.inst, v4, doc, req1, 0, m1, sp, false); RAISE EXCEPTION 'helper callable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.schedule_assignments_json(c.inst, v4); RAISE EXCEPTION 'helper callable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;

-- F10: an expired link stops opening, shows as expired and nothing but revocation can change a link.
RESET ROLE;
ALTER TABLE public.portal_shares DISABLE TRIGGER portal_share_guard;
UPDATE public.portal_shares SET created_at = now() - interval '3 days', expires_at = now() - interval '1 day' WHERE token_digest = encode(sha256('portal-expiring'::bytea), 'hex');
ALTER TABLE public.portal_shares ENABLE TRIGGER portal_share_guard;
SET LOCAL ROLE vinclea_auth;
DO $$
BEGIN
  IF public.read_public_schedule(encode(sha256('portal-expiring'::bytea), 'hex')) <> '{"outcome": "not_found"}'::jsonb THEN RAISE EXCEPTION 'expired link still opens'; END IF;
END $$;

-- Database-level guarantees, as the owning role (what a bug in the API could not bypass).
RESET ROLE;
SET LOCAL ROLE vinclea_structure;
DO $$
DECLARE tenant uuid; v1 uuid; v2 uuid; v4 uuid; a1 uuid; a2 uuid;
BEGIN
  SELECT id INTO tenant FROM ids WHERE name = 'inst'; SELECT id INTO v1 FROM ids WHERE name = 'v1'; SELECT id INTO v2 FROM ids WHERE name = 'v2'; SELECT id INTO v4 FROM ids WHERE name = 'v4';
  PERFORM set_config('vinclea.tenant_id', tenant::text, true);
  BEGIN UPDATE public.schedule_assignments SET locked = true WHERE tenant_id = tenant AND version_id = v2; RAISE EXCEPTION 'published assignment updated'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN DELETE FROM public.schedule_assignments WHERE tenant_id = tenant AND version_id = v2; RAISE EXCEPTION 'published assignment deleted'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN DELETE FROM public.schedule_assignments WHERE tenant_id = tenant AND version_id = v1; RAISE EXCEPTION 'superseded assignment deleted'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN UPDATE public.schedule_versions SET revision = 99 WHERE tenant_id = tenant AND id = v2; RAISE EXCEPTION 'published version edited'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN UPDATE public.schedule_versions SET status = 'draft' WHERE tenant_id = tenant AND id = v1; RAISE EXCEPTION 'superseded version reopened'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN UPDATE public.schedule_versions SET status = 'superseded' WHERE tenant_id = tenant AND id = v4; RAISE EXCEPTION 'draft skipped to superseded'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN DELETE FROM public.schedule_versions WHERE tenant_id = tenant; RAISE EXCEPTION 'versions deleted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN DELETE FROM public.schedule_publications WHERE tenant_id = tenant; RAISE EXCEPTION 'publication deleted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  IF (SELECT count(*) FROM public.schedule_publications WHERE tenant_id = tenant) <> 2 THEN RAISE EXCEPTION 'two publications are kept as history'; END IF;
  -- The exclusion constraint holds even for direct writes: the same teacher cannot be booked twice at the same time.
  SELECT id INTO a1 FROM public.schedule_assignments WHERE tenant_id = tenant AND version_id = v4 ORDER BY weekday LIMIT 1;
  SELECT id INTO a2 FROM public.schedule_assignments WHERE tenant_id = tenant AND version_id = v4 ORDER BY weekday DESC LIMIT 1;
  BEGIN
    INSERT INTO public.schedule_resource_slots (tenant_id, version_id, assignment_id, kind, resource_id, span)
      SELECT tenant_id, version_id, a2, kind, resource_id, span FROM public.schedule_resource_slots WHERE assignment_id = a1 AND kind = 'teacher';
    RAISE EXCEPTION 'double booking accepted';
  EXCEPTION WHEN exclusion_violation THEN NULL; END;
  -- A published version cannot gain a second published sibling.
  BEGIN UPDATE public.schedule_versions SET status = 'published', published_at = now(), published_by = (SELECT created_by FROM public.schedule_versions WHERE id = v2) WHERE tenant_id = tenant AND id = v4; RAISE EXCEPTION 'second published version'; EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
-- F10: the structure role cannot reshape a link; revocation is final; rows stay inside the institution.
DO $$
DECLARE tenant uuid; other uuid; n integer;
BEGIN
  SELECT id INTO tenant FROM ids WHERE name = 'inst';
  PERFORM set_config('vinclea.tenant_id', tenant::text, true);
  BEGIN UPDATE public.portal_shares SET show_teacher = NOT show_teacher WHERE tenant_id = tenant; RAISE EXCEPTION 'link options are mutable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.portal_shares SET token_digest = repeat('a', 64) WHERE tenant_id = tenant; RAISE EXCEPTION 'link secret is mutable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN DELETE FROM public.portal_shares WHERE tenant_id = tenant; RAISE EXCEPTION 'links are deletable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.portal_shares SET revoked_at = now(), revoked_by = created_by WHERE tenant_id = tenant AND revoked_at IS NOT NULL; RAISE EXCEPTION 'revocation is not final'; EXCEPTION WHEN SQLSTATE '55000' THEN NULL; END;
  SELECT count(*) INTO n FROM public.portal_shares WHERE tenant_id = tenant;
  IF n < 10 THEN RAISE EXCEPTION 'links not visible to their institution: %', n; END IF;
  PERFORM set_config('vinclea.tenant_id', gen_random_uuid()::text, true);
  SELECT count(*) INTO n FROM public.portal_shares;
  IF n <> 0 THEN RAISE EXCEPTION 'links leak to another institution: %', n; END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
END $$;
ROLLBACK;
