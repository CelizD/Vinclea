BEGIN;
-- F04 slice 3: server-side creation of levels, programs, grades and academic units.
-- CANDIDATE: levels/programs/grades are institution-wide and need the independent
-- permission `academic-catalog:manage` (no campus grant). Academic units are campus
-- scoped and reuse `structure:manage` plus the campus grant. No role receives either
-- permission automatically.
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'academic-catalog:manage')
ON CONFLICT (key) DO NOTHING;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create'));

GRANT SELECT, INSERT ON public.academic_levels, public.academic_programs, public.academic_grades, public.academic_units TO vinclea_structure;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['academic_levels','academic_programs','academic_grades','academic_units'] LOOP
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;

-- Generic authorization: campus NULL = institution-wide (no campus grant needed).
CREATE FUNCTION public.authorize_tenant_actor(session_digest text, target_tenant uuid, target_campus uuid, permission_key text)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT s.user_id
  FROM public.browser_sessions s
  JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
  JOIN public.tenants t ON t.id = target_tenant AND t.status = 'ACTIVE'
  JOIN public.memberships m ON m.tenant_id = t.id AND m.user_id = u.id AND m.status = 'ACTIVE'
  WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp()
    AND (s.mfa_verified OR NOT public.user_requires_mfa(u.id))
    AND (target_campus IS NULL OR EXISTS (
      SELECT 1 FROM public.campus_grants g
      WHERE g.tenant_id = m.tenant_id AND g.membership_id = m.id AND g.campus_id = target_campus))
    AND EXISTS (
      SELECT 1 FROM public.membership_roles mr
      JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
      JOIN public.permissions p ON p.id = rp.permission_id AND p.key = permission_key
      WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id)
$$;
ALTER FUNCTION public.authorize_tenant_actor(text, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.authorize_tenant_actor(text, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.structure_text_ok(value text, max_length integer) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT value IS NOT NULL AND length(btrim(value)) BETWEEN 1 AND max_length AND value !~ '[[:cntrl:]]'
$$;
ALTER FUNCTION public.structure_text_ok(text, integer) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.structure_text_ok(text, integer) FROM PUBLIC, vinclea_runtime;

-- Authorizes, serializes by key, re-checks, and resolves idempotent replays.
-- Returns {outcome: forbidden|conflict|replay|proceed, actor, result}.
CREATE FUNCTION public.structure_begin(session_digest text, target_tenant uuid, target_campus uuid, permission_key text, request_key text, operation_name text, request_doc jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE actor uuid; prior public.structure_operations%ROWTYPE;
BEGIN
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  actor := public.authorize_tenant_actor(session_digest, target_tenant, target_campus, permission_key);
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_tenant::text || ':' || actor::text || ':' || request_key, 0));
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, permission_key) IS DISTINCT FROM actor THEN
    RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT * INTO prior FROM public.structure_operations o
    WHERE o.tenant_id = target_tenant AND o.actor_user_id = actor AND o.idempotency_key = request_key;
  IF FOUND THEN
    IF prior.operation <> operation_name OR prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'replay', 'result', prior.result);
  END IF;
  RETURN jsonb_build_object('outcome', 'proceed', 'actor', actor);
END $fn$;
ALTER FUNCTION public.structure_begin(text, uuid, uuid, text, text, text, jsonb) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.structure_begin(text, uuid, uuid, text, text, text, jsonb) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.create_academic_level(session_digest text, target_tenant uuid, level_code text, level_name text, level_position integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR level_position IS NULL OR level_position NOT BETWEEN 0 AND 1000
    OR NOT public.structure_text_ok(level_code, 40) OR NOT public.structure_text_ok(level_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('code', btrim(level_code), 'name', btrim(level_name), 'position', level_position);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-catalog:manage', request_key, 'level.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'level', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF EXISTS (SELECT 1 FROM public.academic_levels l WHERE l.tenant_id = target_tenant AND l.code = btrim(level_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.academic_levels (tenant_id, code, name, position)
    VALUES (target_tenant, btrim(level_code), btrim(level_name), level_position) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'code', btrim(level_code), 'name', btrim(level_name), 'position', level_position);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'level.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'level', payload);
END $fn$;

CREATE FUNCTION public.create_academic_program(session_digest text, target_tenant uuid, target_level uuid, program_code text, program_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_level IS NULL
    OR NOT public.structure_text_ok(program_code, 40) OR NOT public.structure_text_ok(program_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('level', target_level, 'code', btrim(program_code), 'name', btrim(program_name));
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-catalog:manage', request_key, 'program.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'program', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.academic_levels l WHERE l.tenant_id = target_tenant AND l.id = target_level) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  IF EXISTS (SELECT 1 FROM public.academic_programs p WHERE p.tenant_id = target_tenant AND p.code = btrim(program_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.academic_programs (tenant_id, level_id, code, name)
    VALUES (target_tenant, target_level, btrim(program_code), btrim(program_name)) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'levelId', target_level, 'code', btrim(program_code), 'name', btrim(program_name));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'program.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'program', payload);
END $fn$;

CREATE FUNCTION public.create_academic_grade(session_digest text, target_tenant uuid, target_level uuid, target_program uuid, grade_code text, grade_name text, grade_position integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_level IS NULL OR grade_position IS NULL OR grade_position NOT BETWEEN 0 AND 1000
    OR NOT public.structure_text_ok(grade_code, 40) OR NOT public.structure_text_ok(grade_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('level', target_level, 'program', target_program, 'code', btrim(grade_code),
    'name', btrim(grade_name), 'position', grade_position);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-catalog:manage', request_key, 'grade.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'grade', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.academic_levels l WHERE l.tenant_id = target_tenant AND l.id = target_level)
    OR (target_program IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.academic_programs p WHERE p.tenant_id = target_tenant AND p.level_id = target_level AND p.id = target_program)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  IF EXISTS (SELECT 1 FROM public.academic_grades g WHERE g.tenant_id = target_tenant AND g.level_id = target_level AND g.code = btrim(grade_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.academic_grades (tenant_id, level_id, program_id, code, name, position)
    VALUES (target_tenant, target_level, target_program, btrim(grade_code), btrim(grade_name), grade_position) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'levelId', target_level, 'programId', target_program,
    'code', btrim(grade_code), 'name', btrim(grade_name), 'position', grade_position);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'grade.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'grade', payload);
END $fn$;

CREATE FUNCTION public.create_academic_unit(session_digest text, target_tenant uuid, target_campus uuid, target_parent uuid, unit_code text, unit_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL
    OR NOT public.structure_text_ok(unit_code, 40) OR NOT public.structure_text_ok(unit_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'parent', target_parent, 'code', btrim(unit_code), 'name', btrim(unit_name));
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'structure:manage', request_key, 'unit.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'unit', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF target_parent IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.academic_units u WHERE u.tenant_id = target_tenant AND u.campus_id = target_campus AND u.id = target_parent) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  IF EXISTS (SELECT 1 FROM public.academic_units u WHERE u.tenant_id = target_tenant AND u.campus_id = target_campus AND u.code = btrim(unit_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.academic_units (tenant_id, campus_id, parent_id, code, name)
    VALUES (target_tenant, target_campus, target_parent, btrim(unit_code), btrim(unit_name)) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'parentId', target_parent,
    'code', btrim(unit_code), 'name', btrim(unit_name));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'unit.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'unit', payload);
END $fn$;

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'create_academic_level(text, uuid, text, text, integer, text)',
    'create_academic_program(text, uuid, uuid, text, text, text)',
    'create_academic_grade(text, uuid, uuid, uuid, text, text, integer, text)',
    'create_academic_unit(text, uuid, uuid, uuid, text, text, text)'] LOOP
    EXECUTE format('ALTER FUNCTION public.%s OWNER TO vinclea_structure', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, vinclea_runtime', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO vinclea_auth', f);
  END LOOP;
END $$;
COMMIT;
