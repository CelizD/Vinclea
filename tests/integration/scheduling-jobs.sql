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
DECLARE c ctx%ROWTYPE; r jsonb; j1 uuid; j2 uuid; j3 uuid; j4 uuid; w jsonb; snap2 uuid; p uuid; s uuid; t1 uuid; lv uuid; gr uuid; ga uuid; gb uuid; sh uuid; bld uuid; fl uuid; sp uuid; snap uuid; h1 text; doc jsonb; entry uuid;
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
  -- Create: idempotent, validated, authorized, limited.
  r := public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 1, false, 'j1');
  IF r->>'outcome' <> 'ok' OR r->'job'->>'jobStatus' <> 'queued' OR r->'job'->>'stale' <> 'false' OR r->'job'->'params'->>'timeLimitSeconds' <> '30' THEN RAISE EXCEPTION 'create job: %', r; END IF;
  j1 := (r->'job'->>'id')::uuid;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 1, false, 'j1') <> r THEN RAISE EXCEPTION 'job replay'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 31, 1, false, 'j1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'job changed replay'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 0, 1, false, 'x1')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'time limit low'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 301, 1, false, 'x2')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'time limit high'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, -1, false, 'x3')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'seed'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, c.inst, 30, 1, false, 'x4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown snapshot'; END IF;
  IF public.create_scheduling_job(c.s_plain, c.inst, c.campus_a, snap, 30, 1, false, 'x5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no permission'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_free, snap, 30, 1, false, 'x6')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'no campus grant'; END IF;
  IF public.create_scheduling_job(c.s_admin, c.inst_b, c.campus_a, snap, 30, 1, false, 'x7')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cross tenant'; END IF;
  j2 := (public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 2, false, 'j2')->'job'->>'id')::uuid;
  j3 := (public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 3, false, 'j3')->'job'->>'id')::uuid;
  IF public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 30, 4, false, 'j4')->>'outcome' <> 'limit_reached' THEN RAISE EXCEPTION 'tenant limit of active jobs'; END IF;

  -- Runner: only a queued job can be claimed; the work carries the stored document and the parameters.
  w := public.claim_scheduling_job(c.inst, j1);
  IF w->>'outcome' <> 'ok' OR w->'work'->'document'->>'schemaVersion' <> '1' OR w->'work'->'params'->>'seed' <> '1' THEN RAISE EXCEPTION 'claim: %', w; END IF;
  IF public.claim_scheduling_job(c.inst, j1)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'double claim'; END IF;
  IF public.claim_scheduling_job(c.inst_b, j1)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'claim across tenants'; END IF;
  IF public.read_scheduling_job(c.s_admin, c.inst, c.campus_a, j1)->'job'->>'jobStatus' <> 'running' THEN RAISE EXCEPTION 'running'; END IF;
  IF public.finish_scheduling_job(c.inst, j1, 'optimal', 'complete', '{"placements": []}'::jsonb, '{"valid": true}'::jsonb, NULL)->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'finish'; END IF;
  r := public.read_scheduling_job(c.s_admin, c.inst, c.campus_a, j1)->'job';
  IF r->>'jobStatus' <> 'completed' OR r->>'solverStatus' <> 'optimal' OR r->>'completeness' <> 'complete' OR r->'validation'->>'valid' <> 'true' THEN RAISE EXCEPTION 'completed: %', r; END IF;
  IF public.finish_scheduling_job(c.inst, j1, 'optimal', 'complete', '{}'::jsonb, '{}'::jsonb, NULL)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'finish twice'; END IF;
  IF public.finish_scheduling_job(c.inst, j2, 'optimal', 'complete', '{}'::jsonb, '{}'::jsonb, NULL)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'finish a queued job'; END IF;
  IF public.finish_scheduling_job(c.inst, j2, 'weird', 'complete', '{}'::jsonb, '{}'::jsonb, NULL)->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad solver status'; END IF;
  IF public.cancel_scheduling_job(c.s_admin, c.inst, c.campus_a, j1, 'c0')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'cancel a completed job'; END IF;

  -- Cancellation: a cancelled job never receives a result, not even from a runner that was already working.
  IF public.cancel_scheduling_job(c.s_admin, c.inst, c.campus_a, j2, 'c1')->'job'->>'jobStatus' <> 'cancelled' THEN RAISE EXCEPTION 'cancel queued'; END IF;
  IF public.cancel_scheduling_job(c.s_admin, c.inst, c.campus_a, j2, 'c1')->'job'->>'jobStatus' <> 'cancelled' THEN RAISE EXCEPTION 'cancel replay'; END IF;
  IF public.claim_scheduling_job(c.inst, j2)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'claim cancelled'; END IF;
  PERFORM public.claim_scheduling_job(c.inst, j3);
  IF public.cancel_scheduling_job(c.s_admin, c.inst, c.campus_a, j3, 'c2')->'job'->>'jobStatus' <> 'cancelled' THEN RAISE EXCEPTION 'cancel running'; END IF;
  IF public.finish_scheduling_job(c.inst, j3, 'optimal', 'complete', '{"placements": [1]}'::jsonb, '{}'::jsonb, NULL)->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'result for a cancelled job'; END IF;
  IF (public.read_scheduling_job(c.s_admin, c.inst, c.campus_a, j3)->'job'->'result') <> 'null'::jsonb THEN RAISE EXCEPTION 'cancelled job keeps no result'; END IF;
  IF public.cancel_scheduling_job(c.s_admin, c.inst, c.campus_a, c.inst, 'c3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cancel unknown'; END IF;
  IF public.cancel_scheduling_job(c.s_plain, c.inst, c.campus_a, j1, 'c4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'cancel permission'; END IF;

  -- A failed job keeps the reason and the validator verdict but no placements.
  j4 := (public.create_scheduling_job(c.s_admin, c.inst, c.campus_a, snap, 10, 5, true, 'j5')->'job'->>'id')::uuid;
  PERFORM public.claim_scheduling_job(c.inst, j4);
  IF public.finish_scheduling_job(c.inst, j4, NULL, NULL, NULL, '{"valid": false}'::jsonb, 'validator rejected the proposal')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'fail job'; END IF;
  r := public.read_scheduling_job(c.s_admin, c.inst, c.campus_a, j4)->'job';
  IF r->>'jobStatus' <> 'failed' OR r->>'failure' <> 'validator rejected the proposal' OR r->>'solverStatus' IS NOT NULL OR r->'result' <> 'null'::jsonb THEN RAISE EXCEPTION 'failed: %', r; END IF;

  -- Stale: new data produces a newer snapshot and the old results are marked, never promoted.
  PERFORM public.create_space_reservation(c.s_admin, c.inst, c.campus_a, sp, TIMESTAMPTZ '2027-03-01 08:00+00', TIMESTAMPTZ '2027-03-01 09:00+00', 'Bloqueo', 'BLOCK', NULL, 'rz1');
  snap2 := (public.create_scheduling_snapshot(c.s_admin, c.inst, c.campus_a, p, 'ss9')->'snapshot'->>'id')::uuid;
  IF snap2 = snap THEN RAISE EXCEPTION 'new snapshot'; END IF;
  IF public.read_scheduling_job(c.s_admin, c.inst, c.campus_a, j1)->'job'->>'stale' <> 'true' THEN RAISE EXCEPTION 'old result is stale'; END IF;
  IF jsonb_array_length(public.read_scheduling_jobs(c.s_admin, c.inst, c.campus_a, p)->'jobs') <> 4 THEN RAISE EXCEPTION 'list'; END IF;
  IF public.read_scheduling_jobs(c.s_plain, c.inst, c.campus_a, p)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'list permission'; END IF;
  IF public.read_scheduling_job(c.s_admin, c.inst, c.campus_free, j1)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read campus'; END IF;
  IF public.read_scheduling_job(c.s_admin, c.inst, c.campus_a, c.inst)->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'read unknown'; END IF;
  BEGIN PERFORM * FROM public.scheduling_jobs; RAISE EXCEPTION 'table readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
