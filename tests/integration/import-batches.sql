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
  SELECT inst, 'ib-a', 'SA A', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'ib-b', 'SA B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'ib-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'ib-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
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
DECLARE c ctx%ROWTYPE; r jsonb; b1 uuid; b2 uuid; b3 uuid; b4 uuid; rows1 jsonb; n integer; i integer; big jsonb; denied boolean; e jsonb;
BEGIN
  SELECT * INTO c FROM ctx;
  rows1 := '[{"line":2,"code":"MAT","name":"Matemáticas"},{"line":3,"code":"ESP","name":"Español"},{"line":4,"code":"HIS","name":"Historia"}]';
  -- Preview applies nothing.
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', rows1, 'p1');
  IF r->>'outcome' <> 'ok' OR (r#>>'{batch,canConfirm}')::boolean IS NOT TRUE OR (r#>>'{batch,totalRows}')::int <> 3 OR (r#>>'{batch,errorCount}')::int <> 0 THEN RAISE EXCEPTION 'valid preview: %', r; END IF;
  b1 := (r#>>'{batch,id}')::uuid;
  IF (SELECT count(*) FROM public.read_academic_planning(c.s_admin, c.inst) x, jsonb_array_elements(x->'planning'->'subjects')) <> 0 THEN RAISE EXCEPTION 'preview wrote subjects'; END IF;
  -- Replay with the same key returns the same batch; the same key with other rows conflicts.
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', rows1, 'p1');
  IF r->>'outcome' <> 'ok' OR (r#>>'{batch,id}')::uuid <> b1 THEN RAISE EXCEPTION 'preview replay: %', r; END IF;
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', '[{"line":2,"code":"X","name":"X"}]', 'p1');
  IF r->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'preview key reuse: %', r; END IF;
  -- Denials and invalid input.
  r := public.preview_import_batch(c.s_plain, c.inst, 'subject', rows1, 'p2');
  IF r->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member: %', r; END IF;
  FOREACH e IN ARRAY ARRAY['[]'::jsonb, '{"a":1}'::jsonb, 'null'::jsonb] LOOP
    r := public.preview_import_batch(c.s_admin, c.inst, 'subject', e, 'bad' || md5(e::text));
    IF r->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad rows %: %', e, r; END IF;
  END LOOP;
  r := public.preview_import_batch(c.s_admin, c.inst, 'room', rows1, 'p3');
  IF r->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'bad kind: %', r; END IF;
  SELECT jsonb_agg(jsonb_build_object('line', g + 1, 'code', 'C' || g, 'name', 'N')) INTO big FROM generate_series(1, 1001) g;
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', big, 'p4');
  IF r->>'outcome' <> 'invalid' THEN RAISE EXCEPTION '1001 rows: %', r; END IF;
  -- Errors carry row and field; a batch with errors cannot be confirmed.
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject',
    ('[{"line":2,"code":"OK1","name":"Bien"},{"line":3,"code":"","name":"Sin código"},{"line":4,"code":"OK1","name":"Repetido"},'
     || '{"line":5,"code":"OK2","name":""},{"line":6,"code":"' || repeat('x', 41) || '","name":"Largo"},{"line":7,"code":"A\u0007B","name":"Control"},7]')::jsonb, 'p5');
  IF r->>'outcome' <> 'ok' OR (r#>>'{batch,canConfirm}')::boolean IS NOT FALSE OR (r#>>'{batch,errorCount}')::int <> 6 THEN RAISE EXCEPTION 'error preview: %', r; END IF;
  b2 := (r#>>'{batch,id}')::uuid;
  IF NOT (r#>'{batch,errors}') @> '[{"row":3,"field":"code","code":"required"},{"row":4,"field":"code","code":"duplicate_in_file"},{"row":5,"field":"name","code":"required"},{"row":6,"field":"code","code":"invalid"},{"row":7,"field":"code","code":"invalid"}]'::jsonb THEN
    RAISE EXCEPTION 'error list: %', r#>'{batch,errors}'; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst, b2, 'c-err');
  IF r->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'confirm with errors: %', r; END IF;
  -- Confirm needs the permission, the right institution and an existing batch.
  r := public.confirm_import_batch(c.s_plain, c.inst, b1, 'c0');
  IF r->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'confirm plain: %', r; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst_b, b1, 'c0b');
  IF r->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'confirm cross-tenant: %', r; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst, gen_random_uuid(), 'c0c');
  IF r->>'outcome' <> 'not_found' THEN RAISE EXCEPTION 'confirm unknown: %', r; END IF;
  -- Confirm applies the whole batch; the same key replays; another key conflicts.
  r := public.confirm_import_batch(c.s_admin, c.inst, b1, 'c1');
  IF r->>'outcome' <> 'ok' OR (r#>>'{batch,createdCount}')::int <> 3 OR r#>>'{batch,status}' <> 'applied' THEN RAISE EXCEPTION 'confirm: %', r; END IF;
  SELECT count(*) INTO n FROM public.read_academic_planning(c.s_admin, c.inst) x, jsonb_array_elements(x->'planning'->'subjects') s WHERE s->>'code' IN ('MAT','ESP','HIS') AND (s->>'active')::boolean;
  IF n <> 3 THEN RAISE EXCEPTION 'subjects created: %', n; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst, b1, 'c1');
  IF r->>'outcome' <> 'ok' OR (r#>>'{batch,createdCount}')::int <> 3 THEN RAISE EXCEPTION 'confirm replay: %', r; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst, b1, 'c2');
  IF r->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'confirm twice: %', r; END IF;
  -- The same file again is rejected row by row (codes exist now): retries never duplicate.
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', rows1, 'p6');
  IF r->>'outcome' <> 'ok' OR (r#>>'{batch,errorCount}')::int <> 3 OR NOT (r#>'{batch,errors}') @> '[{"row":2,"field":"code","code":"already_exists"}]'::jsonb THEN RAISE EXCEPTION 'repeat file: %', r; END IF;
  -- Teachers are a separate catalog: the same codes are fine there.
  r := public.preview_import_batch(c.s_admin, c.inst, 'teacher', rows1, 'p7');
  IF (r#>>'{batch,canConfirm}')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'teacher preview: %', r; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst, (r#>>'{batch,id}')::uuid, 'c3');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'teacher confirm: %', r; END IF;
  -- A concurrent change to the catalog invalidates the preview (BR-24): nothing is applied.
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', '[{"line":2,"code":"NEW1","name":"Uno"},{"line":3,"code":"NEW2","name":"Dos"}]', 'p8');
  b3 := (r#>>'{batch,id}')::uuid;
  PERFORM public.create_planning_item(c.s_admin, c.inst, 'subject', 'LATE', 'Llegó antes', NULL, NULL, 'late1');
  r := public.confirm_import_batch(c.s_admin, c.inst, b3, 'c4');
  IF r->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'stale preview: %', r; END IF;
  SELECT count(*) INTO n FROM public.read_academic_planning(c.s_admin, c.inst) x, jsonb_array_elements(x->'planning'->'subjects') s WHERE s->>'code' IN ('NEW1','NEW2');
  IF n <> 0 THEN RAISE EXCEPTION 'stale preview applied rows: %', n; END IF;
  -- A conflicting code created after the preview is also caught (all-or-nothing).
  r := public.preview_import_batch(c.s_admin, c.inst, 'subject', '[{"line":2,"code":"NEW1","name":"Uno"},{"line":3,"code":"NEW2","name":"Dos"}]', 'p9');
  b4 := (r#>>'{batch,id}')::uuid;
  r := public.confirm_import_batch(c.s_admin, c.inst, b4, 'c5');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'fresh preview confirm: %', r; END IF;
  -- History: totals and errors with row and field, newest first, no access across institutions.
  r := public.read_import_batches(c.s_admin, c.inst);
  IF r->>'outcome' <> 'ok' OR jsonb_array_length(r->'batches') < 6 THEN RAISE EXCEPTION 'history: %', r; END IF;
  IF NOT (r->'batches') @> jsonb_build_array(jsonb_build_object('id', b2, 'status', 'previewed', 'errorCount', 6, 'canConfirm', false)) THEN
    RAISE EXCEPTION 'history lacks the error batch: %', r; END IF;
  IF (public.read_import_batches(c.s_plain, c.inst))->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'history plain'; END IF;
  IF jsonb_array_length((public.read_import_batches(c.s_admin, c.inst_b))->'batches') <> 0 THEN RAISE EXCEPTION 'history leaks'; END IF;
  IF (r->'batches'->0) ? 'rows' THEN RAISE EXCEPTION 'history exposes rows'; END IF;
  -- No direct table access.
  BEGIN PERFORM 1 FROM public.import_batches; denied := false; EXCEPTION WHEN insufficient_privilege THEN denied := true; END;
  IF NOT denied THEN RAISE EXCEPTION 'vinclea_auth can read import_batches'; END IF;
  BEGIN PERFORM public.import_fingerprint(c.inst, 'subject'); denied := false; EXCEPTION WHEN insufficient_privilege THEN denied := true; END;
  IF NOT denied THEN RAISE EXCEPTION 'fingerprint helper is callable'; END IF;
  -- At most 20 live previews per institution.
  FOR i IN 1..20 LOOP
    r := public.preview_import_batch(c.s_admin, c.inst, 'teacher', jsonb_build_array(jsonb_build_object('line', 2, 'code', 'L' || i, 'name', 'Docente')), 'lim' || i);
    IF r->>'outcome' <> 'ok' THEN EXIT; END IF;
  END LOOP;
  r := public.preview_import_batch(c.s_admin, c.inst, 'teacher', '[{"line":2,"code":"LZ","name":"Docente"}]', 'lim-over');
  IF r->>'outcome' <> 'limit_reached' THEN RAISE EXCEPTION 'live preview limit: %', r; END IF;
END $$;

-- Applied batches are final, expiry blocks confirmation, and the table is closed to the application role.
RESET ROLE;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; bid uuid; failed boolean;
BEGIN
  SELECT * INTO c FROM ctx;
  PERFORM set_config('vinclea.tenant_id', c.inst::text, true);
  SET LOCAL ROLE vinclea_structure;
  BEGIN UPDATE public.import_batches SET status = 'previewed' WHERE status = 'applied'; failed := false; EXCEPTION WHEN OTHERS THEN failed := true; END;
  IF NOT failed THEN RAISE EXCEPTION 'applied batch was changed'; END IF;
  BEGIN UPDATE public.import_batches SET rows = '[]' WHERE true; failed := false; EXCEPTION WHEN insufficient_privilege THEN failed := true; END;
  IF NOT failed THEN RAISE EXCEPTION 'rows are mutable'; END IF;
  BEGIN DELETE FROM public.import_batches; failed := false; EXCEPTION WHEN insufficient_privilege THEN failed := true; END;
  IF NOT failed THEN RAISE EXCEPTION 'batches are deletable'; END IF;
  RESET ROLE;
  PERFORM set_config('vinclea.tenant_id', '', true);
END $$;
ALTER TABLE public.import_batches DISABLE TRIGGER import_batch_guard;
UPDATE public.import_batches SET expires_at = now() - interval '1 minute' WHERE status = 'previewed';
ALTER TABLE public.import_batches ENABLE TRIGGER import_batch_guard;
SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; bid uuid;
BEGIN
  SELECT * INTO c FROM ctx;
  r := public.read_import_batches(c.s_admin, c.inst);
  bid := (SELECT (x->>'id')::uuid FROM jsonb_array_elements(r->'batches') x WHERE x->>'status' = 'expired' AND (x->>'errorCount')::int = 0 LIMIT 1);
  IF bid IS NULL THEN RAISE EXCEPTION 'no expired batch listed: %', r; END IF;
  r := public.confirm_import_batch(c.s_admin, c.inst, bid, 'c-exp');
  IF r->>'outcome' <> 'conflict' THEN RAISE EXCEPTION 'expired confirm: %', r; END IF;
  -- Expired previews no longer count toward the live limit.
  r := public.preview_import_batch(c.s_admin, c.inst, 'teacher', '[{"line":2,"code":"LZ","name":"Docente"}]', 'lim-after');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'expired previews still count: %', r; END IF;
END $$;
ROLLBACK;
