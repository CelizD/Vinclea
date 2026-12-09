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
  SELECT inst, 'gc-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'gc-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'gc-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'gc-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
DECLARE c ctx%ROWTYPE; r jsonb; p uuid; p_arch uuid; s uuid; s2 uuid; lv uuid; gr uuid; gr_off uuid; g uuid; e uuid; pb uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  p := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-A', 'Sem A', DATE '2027-02-01', DATE '2027-06-30', 'k1')->'item'->>'id')::uuid;
  p_arch := (public.create_planning_item(c.s_admin, c.inst, 'period', '2026-A', 'Sem viejo', DATE '2026-02-01', DATE '2026-06-30', 'k2')->'item'->>'id')::uuid;
  PERFORM public.set_period_status(c.s_admin, c.inst, p_arch, 'ARCHIVED', 'k3');
  s := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'MAT', 'Mate', NULL, NULL, 'k4')->'item'->>'id')::uuid;
  s2 := (public.create_planning_item(c.s_admin, c.inst, 'subject', 'FIS', 'Física', NULL, NULL, 'k5')->'item'->>'id')::uuid;
  lv := (public.create_academic_level(c.s_admin, c.inst, 'L', 'Nivel', 1, 'k6')->'level'->>'id')::uuid;
  gr := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G1', 'Grado 1', 1, 'k7')->'grade'->>'id')::uuid;
  gr_off := (public.create_academic_grade(c.s_admin, c.inst, lv, NULL, 'G2', 'Grado 2', 2, 'k8')->'grade'->>'id')::uuid;
  PERFORM public.set_structure_active(c.s_admin, c.inst, NULL, 'grade', gr_off, false, 'k9');

  -- Groups.
  r := public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, ' 1A ', 30, 'g1');
  IF r->>'outcome' <> 'ok' OR r->'group'->>'code' <> '1A' OR (r->'group'->>'size')::int <> 30 THEN RAISE EXCEPTION 'create group: %', r; END IF;
  g := (r->'group'->>'id')::uuid;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, ' 1A ', 30, 'g1') <> r THEN RAISE EXCEPTION 'replay differs'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 31, 'g1')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'changed replay'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '1A', 25, 'g2')->>'outcome' <> 'duplicate' THEN RAISE EXCEPTION 'duplicate group'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p_arch, gr, '1A', 25, 'g3')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'archived period'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr_off, '2A', 25, 'g4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'inactive grade'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, c.inst, gr, '3A', 25, 'g5')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown period'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, c.inst, '3A', 25, 'g6')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown grade'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '3A', 0, 'g7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'size 0'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, '3A', 1001, 'g8')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'size 1001'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, p, gr, ' ', 20, 'g9')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'blank code'; END IF;
  -- Campus scope: no grant, other institution, plain member, bad session.
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_free, p, gr, '1A', 20, 'n1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus without grant'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_b2, p, gr, '1A', 20, 'n2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'campus of another institution'; END IF;
  IF public.create_academic_group(c.s_admin, c.inst_b, c.campus_b2, p, gr, '1A', 20, 'n3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant ids'; END IF;
  IF public.create_academic_group(c.s_plain, c.inst, c.campus_a, p, gr, 'Z', 20, 'n4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member'; END IF;
  IF public.create_academic_group('nope', c.inst, c.campus_a, p, gr, 'Z', 20, 'n5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'bad session'; END IF;
  -- Same code in another campus is fine only when the actor holds that campus; same code in another period is fine.
  pb := (public.create_planning_item(c.s_admin, c.inst, 'period', '2027-B', 'Sem B', DATE '2027-08-01', DATE '2027-12-15', 'k10')->'item'->>'id')::uuid;
  IF public.create_academic_group(c.s_admin, c.inst, c.campus_a, pb, gr, '1A', 22, 'g10')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'same code, other period'; END IF;
  -- Update / activation.
  IF public.update_academic_group(c.s_admin, c.inst, c.campus_a, g, '1B', 28, 'u1')->'group'->>'code' <> '1B' THEN RAISE EXCEPTION 'update group'; END IF;
  IF public.update_academic_group(c.s_admin, c.inst, c.campus_a, g, '1B', 28, 'u2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'own code is not a duplicate'; END IF;
  IF public.update_academic_group(c.s_admin, c.inst, c.campus_free, g, '1C', 28, 'u3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'update without campus grant'; END IF;
  IF public.update_academic_group(c.s_admin, c.inst, c.campus_a, c.inst, '1C', 28, 'u4')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'update unknown'; END IF;
  IF public.set_academic_group_active(c.s_admin, c.inst, c.campus_a, g, false, 'a1')->'group'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate group'; END IF;
  IF public.set_academic_group_active(c.s_admin, c.inst, c.campus_a, g, true, 'a2')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'reactivate group'; END IF;
  IF public.set_academic_group_active(c.s_plain, c.inst, c.campus_a, g, true, 'a3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain activation'; END IF;
  -- BR-02: archiving the period freezes its groups.
  PERFORM public.set_period_status(c.s_admin, c.inst, p, 'ARCHIVED', 'k11');
  IF public.update_academic_group(c.s_admin, c.inst, c.campus_a, g, '1Z', 28, 'u5')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'group of archived period edited'; END IF;
  IF public.set_academic_group_active(c.s_admin, c.inst, c.campus_a, g, false, 'a4')->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'group of archived period deactivated'; END IF;
  r := public.read_academic_groups(c.s_admin, c.inst, c.campus_a);
  IF jsonb_array_length(r->'groups') <> 2 THEN RAISE EXCEPTION 'read groups: %', r; END IF;
  IF public.read_academic_groups(c.s_admin, c.inst, c.campus_free)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'read without grant'; END IF;
  IF public.read_academic_groups(c.s_plain, c.inst, c.campus_a)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain read'; END IF;

  -- Curriculum.
  r := public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 4, 50, 'c1');
  IF r->>'outcome' <> 'ok' OR (r->'entry'->>'sessionsPerWeek')::int <> 4 THEN RAISE EXCEPTION 'set curriculum: %', r; END IF;
  e := (r->'entry'->>'id')::uuid;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 4, 50, 'c1') <> r THEN RAISE EXCEPTION 'curriculum replay'; END IF;
  r := public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 5, 45, 'c2');
  IF (r->'entry'->>'id')::uuid <> e OR (r->'entry'->>'sessionMinutes')::int <> 45 THEN RAISE EXCEPTION 'upsert keeps the entry: %', r; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, s2, 3, 60, 'c3')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'second subject'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 0, 45, 'c4')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '0 sessions'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 21, 45, 'c5')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '21 sessions'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 3, 14, 'c6')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '14 minutes'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 3, 241, 'c7')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '241 minutes'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr_off, s, 3, 45, 'c8')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'inactive grade'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst, gr, c.inst, 3, 45, 'c9')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown subject'; END IF;
  IF public.set_curriculum_entry(c.s_admin, c.inst_b, gr, s, 3, 45, 'c10')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant curriculum'; END IF;
  IF public.set_curriculum_entry(c.s_plain, c.inst, gr, s, 3, 45, 'c11')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain curriculum'; END IF;
  IF public.set_curriculum_active(c.s_admin, c.inst, e, false, 'd1')->'entry'->>'active' <> 'false' THEN RAISE EXCEPTION 'deactivate entry'; END IF;
  IF public.set_curriculum_active(c.s_admin, c.inst, c.inst, false, 'd2')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'unknown entry'; END IF;
  IF public.set_curriculum_active(c.s_admin, c.inst_b, e, true, 'd3')->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'cross-tenant entry'; END IF;
  IF public.set_curriculum_active(c.s_plain, c.inst, e, true, 'd4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain entry activation'; END IF;
  r := public.read_curriculum(c.s_admin, c.inst);
  IF jsonb_array_length(r->'curriculum') <> 2 THEN RAISE EXCEPTION 'read curriculum: %', r; END IF;
  IF public.read_curriculum(c.s_plain, c.inst)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain curriculum read'; END IF;
  -- Re-setting a deactivated entry reactivates it.
  IF NOT (public.set_curriculum_entry(c.s_admin, c.inst, gr, s, 2, 90, 'c12')->'entry'->>'active')::boolean THEN RAISE EXCEPTION 'reactivation by set'; END IF;
  -- Deactivating a subject or grade keeps history: entries and groups are still readable.
  PERFORM public.set_planning_active(c.s_admin, c.inst, 'subject', s, false, 'k12');
  IF jsonb_array_length(public.read_curriculum(c.s_admin, c.inst)->'curriculum') <> 2 THEN RAISE EXCEPTION 'history lost'; END IF;
  -- The planning read lists the institution's grades (and only its own) for the pickers.
  r := public.read_academic_planning(c.s_admin, c.inst);
  IF jsonb_array_length(r->'planning'->'grades') <> 2 OR (r->'planning'->'grades'->0->>'code') <> 'G1' THEN RAISE EXCEPTION 'planning grades: %', r; END IF;
  IF jsonb_array_length(public.read_academic_planning(c.s_admin, c.inst_b)->'planning'->'grades') <> 0 THEN RAISE EXCEPTION 'grades of another institution'; END IF;
  RESET ROLE;
  BEGIN
    SET LOCAL ROLE vinclea_runtime;
    PERFORM 1 FROM public.curriculum_entries;
    RAISE EXCEPTION 'runtime read curriculum';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
