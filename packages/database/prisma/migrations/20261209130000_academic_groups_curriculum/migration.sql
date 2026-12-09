BEGIN;
-- F05 slice 2 (RF-02.03, RF-02.04, BR-02, BR-03, BR-04): groups (campus + period + grade) and curriculum
-- (subject per grade with weekly sessions and duration).
-- CANDIDATES pending owner approval: groups are managed with `academic-planning:manage` and, because a group
-- belongs to a campus, need the campus grant; curriculum is institution-wide (no campus); a group can only be
-- created in a DRAFT or ACTIVE period and is not edited once its period is ARCHIVED (BR-02); sessions per
-- week 1..20 and session length 15..240 minutes; one curriculum entry per grade and subject (re-setting it
-- updates it); groups and entries are deactivated, never deleted (BR-03).
ALTER TABLE public.academic_groups ADD COLUMN grade_id uuid;
ALTER TABLE public.academic_groups ADD CONSTRAINT academic_groups_grade_fk
  FOREIGN KEY (tenant_id, grade_id) REFERENCES public.academic_grades(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE;
CREATE INDEX academic_groups_tenant_grade_idx ON public.academic_groups (tenant_id, grade_id);

CREATE TABLE public.curriculum_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  grade_id uuid NOT NULL,
  subject_id uuid NOT NULL,
  sessions_per_week integer NOT NULL CHECK (sessions_per_week BETWEEN 1 AND 20),
  session_minutes integer NOT NULL CHECK (session_minutes BETWEEN 15 AND 240),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, grade_id, subject_id),
  FOREIGN KEY (tenant_id, grade_id) REFERENCES public.academic_grades(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, subject_id) REFERENCES public.academic_subjects(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX curriculum_entries_tenant_subject_idx ON public.curriculum_entries (tenant_id, subject_id);
ALTER TABLE public.curriculum_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.curriculum_entries FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.curriculum_entries FROM PUBLIC;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active'));

GRANT SELECT, INSERT ON public.academic_groups, public.curriculum_entries TO vinclea_structure;
GRANT UPDATE (code, size, active, grade_id) ON public.academic_groups TO vinclea_structure;
GRANT UPDATE (sessions_per_week, session_minutes, active) ON public.curriculum_entries TO vinclea_structure;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['academic_groups','curriculum_entries'] LOOP
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;

CREATE FUNCTION public.create_academic_group(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid, target_grade uuid, group_code text, group_size integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb; period_status public."AcademicPeriodStatus"; grade_active boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL OR target_grade IS NULL
    OR NOT public.structure_text_ok(group_code, 40) OR group_size IS NULL OR group_size NOT BETWEEN 1 AND 1000
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'period', target_period, 'grade', target_grade, 'code', btrim(group_code), 'size', group_size);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'group.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'group', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period FOR SHARE;
  SELECT g.active INTO grade_active FROM public.academic_grades g WHERE g.tenant_id = target_tenant AND g.id = target_grade;
  IF period_status IS NULL OR grade_active IS NULL OR NOT grade_active THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF EXISTS (SELECT 1 FROM public.academic_groups x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.period_id = target_period AND x.code = btrim(group_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.academic_groups (tenant_id, campus_id, period_id, grade_id, code, size)
    VALUES (target_tenant, target_campus, target_period, target_grade, btrim(group_code), group_size) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'periodId', target_period, 'gradeId', target_grade, 'code', btrim(group_code), 'size', group_size, 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'group.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'group', payload);
END $fn$;
ALTER FUNCTION public.create_academic_group(text, uuid, uuid, uuid, uuid, text, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_academic_group(text, uuid, uuid, uuid, uuid, text, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_academic_group(text, uuid, uuid, uuid, uuid, text, integer, text) TO vinclea_auth;

CREATE FUNCTION public.update_academic_group(session_digest text, target_tenant uuid, target_campus uuid, target_group uuid, group_code text, group_size integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; period uuid; grade uuid; is_active boolean; period_status public."AcademicPeriodStatus";
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_group IS NULL
    OR NOT public.structure_text_ok(group_code, 40) OR group_size IS NULL OR group_size NOT BETWEEN 1 AND 1000
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'group', target_group, 'code', btrim(group_code), 'size', group_size);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'group.update', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'group', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT x.period_id, x.grade_id, x.active INTO period, grade, is_active FROM public.academic_groups x
    WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_group FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = period;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF EXISTS (SELECT 1 FROM public.academic_groups x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.period_id = period AND x.code = btrim(group_code) AND x.id <> target_group) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  UPDATE public.academic_groups SET code = btrim(group_code), size = group_size WHERE tenant_id = target_tenant AND id = target_group;
  payload := jsonb_build_object('id', target_group, 'campusId', target_campus, 'periodId', period, 'gradeId', grade, 'code', btrim(group_code), 'size', group_size, 'active', is_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'group.update', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'group', payload);
END $fn$;
ALTER FUNCTION public.update_academic_group(text, uuid, uuid, uuid, text, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.update_academic_group(text, uuid, uuid, uuid, text, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.update_academic_group(text, uuid, uuid, uuid, text, integer, text) TO vinclea_auth;

CREATE FUNCTION public.set_academic_group_active(session_digest text, target_tenant uuid, target_campus uuid, target_group uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; period uuid; period_status public."AcademicPeriodStatus";
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_group IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'group', target_group, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'group.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'group', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT x.period_id INTO period FROM public.academic_groups x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_group FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = period;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  UPDATE public.academic_groups SET active = new_active WHERE tenant_id = target_tenant AND id = target_group;
  payload := jsonb_build_object('id', target_group, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'group.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'group', payload);
END $fn$;
ALTER FUNCTION public.set_academic_group_active(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_academic_group_active(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_academic_group_active(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

-- period filter is optional; groups only of one campus (the grant is checked for it).
CREATE FUNCTION public.read_academic_groups(session_digest text, target_tenant uuid, target_campus uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'periodId', g.period_id, 'gradeId', g.grade_id, 'code', g.code, 'size', g.size, 'active', g.active)
    ORDER BY g.period_id, g.code), '[]'::jsonb) INTO result
    FROM public.academic_groups g WHERE g.tenant_id = target_tenant AND g.campus_id = target_campus;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'groups', result);
END $fn$;
ALTER FUNCTION public.read_academic_groups(text, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_academic_groups(text, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_academic_groups(text, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.set_curriculum_entry(session_digest text, target_tenant uuid, target_grade uuid, target_subject uuid, weekly_sessions integer, minutes integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; entry uuid; grade_active boolean; subject_active boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_grade IS NULL OR target_subject IS NULL
    OR weekly_sessions IS NULL OR weekly_sessions NOT BETWEEN 1 AND 20 OR minutes IS NULL OR minutes NOT BETWEEN 15 AND 240
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('grade', target_grade, 'subject', target_subject, 'sessions', weekly_sessions, 'minutes', minutes);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'curriculum.set', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'entry', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT g.active INTO grade_active FROM public.academic_grades g WHERE g.tenant_id = target_tenant AND g.id = target_grade;
  SELECT s.active INTO subject_active FROM public.academic_subjects s WHERE s.tenant_id = target_tenant AND s.id = target_subject;
  IF grade_active IS NULL OR subject_active IS NULL OR NOT grade_active OR NOT subject_active THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  INSERT INTO public.curriculum_entries (tenant_id, grade_id, subject_id, sessions_per_week, session_minutes)
    VALUES (target_tenant, target_grade, target_subject, weekly_sessions, minutes)
    ON CONFLICT (tenant_id, grade_id, subject_id) DO UPDATE SET sessions_per_week = excluded.sessions_per_week, session_minutes = excluded.session_minutes, active = true
    RETURNING id INTO entry;
  payload := jsonb_build_object('id', entry, 'gradeId', target_grade, 'subjectId', target_subject, 'sessionsPerWeek', weekly_sessions, 'sessionMinutes', minutes, 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'curriculum.set', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'entry', payload);
END $fn$;
ALTER FUNCTION public.set_curriculum_entry(text, uuid, uuid, uuid, integer, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_curriculum_entry(text, uuid, uuid, uuid, integer, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_curriculum_entry(text, uuid, uuid, uuid, integer, integer, text) TO vinclea_auth;

CREATE FUNCTION public.set_curriculum_active(session_digest text, target_tenant uuid, target_entry uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; found_row boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_entry IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('entry', target_entry, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'curriculum.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'entry', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  UPDATE public.curriculum_entries SET active = new_active WHERE tenant_id = target_tenant AND id = target_entry;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  payload := jsonb_build_object('id', target_entry, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'curriculum.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'entry', payload);
END $fn$;
ALTER FUNCTION public.set_curriculum_active(text, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_curriculum_active(text, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_curriculum_active(text, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.read_curriculum(session_digest text, target_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'gradeId', c.grade_id, 'subjectId', c.subject_id, 'sessionsPerWeek', c.sessions_per_week,
    'sessionMinutes', c.session_minutes, 'active', c.active) ORDER BY c.grade_id, c.subject_id), '[]'::jsonb) INTO result
    FROM public.curriculum_entries c WHERE c.tenant_id = target_tenant;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'curriculum', result);
END $fn$;
ALTER FUNCTION public.read_curriculum(text, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_curriculum(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_curriculum(text, uuid) TO vinclea_auth;
-- Planners choose grades when creating groups and curriculum, so the planning read lists them (read-only, no catalog permission needed).
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_academic_planning';
  patched := replace(def, '''teachers'', coalesce(', '''grades'', coalesce((SELECT jsonb_agg(jsonb_build_object(''id'', gr.id, ''code'', gr.code, ''name'', gr.name, ''levelId'', gr.level_id, ''active'', gr.active) ORDER BY gr.level_id, gr.position, gr.code) FROM public.academic_grades gr WHERE gr.tenant_id = target_tenant), ''[]''::jsonb),
    ''teachers'', coalesce(');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'planning read patch did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
