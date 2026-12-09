\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS admin, gen_random_uuid() AS plain,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain, gen_random_uuid() AS m_b, gen_random_uuid() AS role_admin,
  gen_random_uuid() AS role_plain, gen_random_uuid() AS role_b,
  gen_random_uuid() AS campus_a, gen_random_uuid() AS campus_b2,
  gen_random_uuid() AS outsider, repeat('c', 64) AS s_outsider,
  repeat('9', 64) AS s_admin, repeat('a', 64) AS s_plain;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'sa-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'sa-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'sa-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'sa-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_admin, inst, admin, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_plain, inst, plain, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m_b, inst_b, admin, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
  SELECT role_admin, inst, 'institution-admin', true FROM ctx UNION ALL SELECT role_b, inst_b, 'institution-admin', true FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_plain, inst, 'reader' FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_admin, role_admin FROM ctx UNION ALL SELECT inst, m_plain, role_plain FROM ctx UNION ALL SELECT inst_b, m_b, role_b FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa) SELECT outsider, 'sa-out@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_outsider, outsider, now() + interval '1 hour', false FROM ctx UNION ALL SELECT s_admin, admin, now() + interval '1 hour', true FROM ctx UNION ALL SELECT s_plain, plain, now() + interval '1 hour', false FROM ctx;
-- A campus with a grant for the administrator (and one in another institution).
INSERT INTO public.campuses (id, tenant_id, code, name)
  SELECT campus_a, inst, 'N', 'Norte' FROM ctx UNION ALL SELECT campus_b2, inst_b, 'B', 'Otro' FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT m.tenant_id, m.id, c.id FROM public.memberships m JOIN public.campuses c ON c.tenant_id = m.tenant_id
  WHERE m.id IN (SELECT m_admin FROM ctx UNION SELECT m_b FROM ctx);

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; n integer; b uuid; page1 jsonb; page2 jsonb; next_at timestamptz; next_id text;
BEGIN
  SELECT * INTO c FROM ctx;
  -- Successful operations appear in the log with actor, operation and element.
  b := (public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'A', 'Edificio', 'k1')->'building'->>'id')::uuid;
  PERFORM public.update_structure_element(c.s_admin, c.inst, c.campus_a, 'building', b, 'A2', 'Edificio 2', NULL, 'k2');
  PERFORM public.set_structure_active(c.s_admin, c.inst, c.campus_a, 'building', b, false, 'k3');
  -- Denials are recorded for a member without permission in every write path...
  PERFORM public.create_campus_building(c.s_plain, c.inst, c.campus_a, 'Z', 'Z', 'd1');
  PERFORM public.create_campus_floor(c.s_plain, c.inst, c.campus_a, b, 1, 'x', true, 'd2');
  PERFORM public.create_academic_level(c.s_plain, c.inst, 'Z', 'Z', 1, 'd3');
  PERFORM public.update_structure_element(c.s_plain, c.inst, c.campus_a, 'building', b, 'Z', 'Z', NULL, 'd4');
  PERFORM public.set_structure_active(c.s_plain, c.inst, c.campus_a, 'building', b, true, 'd5');
  PERFORM public.create_institution_campus(c.s_plain, c.inst, 'Z', 'Z', 'd6');
  -- ...but not for outsiders, unknown sessions or invalid input (nothing to attribute or nothing was attempted).
  PERFORM public.create_campus_building(c.s_outsider, c.inst, c.campus_a, 'Z', 'Z', 'o1');
  PERFORM public.create_campus_building(repeat('f', 64), c.inst, c.campus_a, 'Z', 'Z', 'o2');
  PERFORM public.create_campus_building(c.s_plain, c.inst, c.campus_a, ' ', 'Z', 'o3');
  -- A legitimate write in the other institution lands in that institution's log only.
  PERFORM public.create_campus_building(c.s_admin, c.inst_b, c.campus_b2, 'Z', 'Z', 'o4');

  r := public.read_structure_audit(c.s_admin, c.inst, NULL, NULL, 50);
  IF r->>'outcome' <> 'ok' OR (r->>'hasMore')::boolean THEN RAISE EXCEPTION 'audit read: %', r; END IF;
  SELECT count(*) INTO n FROM jsonb_array_elements(r->'events') e WHERE e->>'kind' = 'operation';
  IF n <> 3 THEN RAISE EXCEPTION 'operations logged: % in %', n, r; END IF;
  SELECT count(*) INTO n FROM jsonb_array_elements(r->'events') e WHERE e->>'kind' = 'denial';
  IF n <> 6 THEN RAISE EXCEPTION 'denials logged: % in %', n, r; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(r->'events') e WHERE e->>'id' ~ 'k[123]' OR e->>'actorUserId' IS NULL) THEN RAISE EXCEPTION 'idempotency keys leaked or actor missing: %', r; END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'events') e WHERE e->>'operation' = 'structure.update' AND e->>'elementId' = b::text AND e->>'kind' = 'operation') THEN RAISE EXCEPTION 'update not logged: %', r; END IF;
  r := public.read_structure_audit(c.s_admin, c.inst_b, NULL, NULL, 50);
  IF jsonb_array_length(r->'events') <> 1 OR r->'events'->0->>'kind' <> 'operation' OR r->'events'->0->>'campusId' <> c.campus_b2::text THEN RAISE EXCEPTION 'other institution log mixed: %', r; END IF;

  -- Keyset pagination returns every event exactly once, newest first.
  page1 := public.read_structure_audit(c.s_admin, c.inst, NULL, NULL, 4);
  IF jsonb_array_length(page1->'events') <> 4 OR NOT (page1->>'hasMore')::boolean THEN RAISE EXCEPTION 'page 1: %', page1; END IF;
  next_at := (page1->'events'->3->>'at')::timestamptz; next_id := page1->'events'->3->>'id';
  page2 := public.read_structure_audit(c.s_admin, c.inst, next_at, next_id, 50);
  IF jsonb_array_length(page2->'events') <> 5 OR (page2->>'hasMore')::boolean THEN RAISE EXCEPTION 'page 2: %', page2; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(page1->'events') a JOIN jsonb_array_elements(page2->'events') b2 ON a->>'id' = b2->>'id') THEN RAISE EXCEPTION 'pages overlap'; END IF;

  -- Reading needs structure:audit: members without it, outsiders, unknown sessions and bad input are refused.
  IF public.read_structure_audit(c.s_plain, c.inst, NULL, NULL, 10)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member read audit'; END IF;
  IF public.read_structure_audit(c.s_outsider, c.inst, NULL, NULL, 10)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'outsider read audit'; END IF;
  IF public.read_structure_audit(repeat('f', 64), c.inst, NULL, NULL, 10)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session'; END IF;
  IF public.read_structure_audit(c.s_plain, c.inst_b, NULL, NULL, 10)->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'non-member of the other institution'; END IF;
  FOR n IN 0..1 LOOP
    IF public.read_structure_audit(c.s_admin, c.inst, NULL, NULL, CASE n WHEN 0 THEN 0 ELSE 101 END)->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'page size bounds'; END IF;
  END LOOP;
  IF public.read_structure_audit(c.s_admin, c.inst, now(), NULL, 10)->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'half cursor'; END IF;
  IF public.read_structure_audit(c.s_admin, c.inst, now(), E'a\nb', 10)->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'control cursor'; END IF;
  -- The scope tells the screens who may audit.
  IF NOT (public.read_my_structure_scope(c.s_admin)->'institutions'->0->>'canAudit')::boolean THEN RAISE EXCEPTION 'scope lacks canAudit'; END IF;
  RESET ROLE;
  -- The log cannot be changed through the runtime or auth roles, even to append.
  SET LOCAL ROLE vinclea_runtime;
  BEGIN PERFORM 1 FROM public.structure_denials; RAISE EXCEPTION 'runtime read denials'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  SET LOCAL ROLE vinclea_auth;
  BEGIN INSERT INTO public.structure_denials (tenant_id, actor_user_id, operation) VALUES (c.inst, c.admin, 'campus.create'); RAISE EXCEPTION 'auth inserted denials'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.record_structure_denial(c.s_admin, c.inst, NULL, 'campus.create'); RAISE EXCEPTION 'auth called recorder'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
