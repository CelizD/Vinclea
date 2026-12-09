BEGIN;
-- F05 slice 3 (RF-03.01, RF-03.04, BR-04, BR-21): previous assignment of teachers and subjects to groups, and
-- explicit joint sessions.
-- CANDIDATES pending owner approval: one teacher per group and subject (the same teacher may teach many groups);
-- an assignment needs an active group, an active subject and teacher and an active curriculum entry of the
-- group's grade for that subject, in a period that is not ARCHIVED (BR-02); a joint session links 2..20 groups of
-- the same campus and period that share subject and teacher through assignments (a shared curriculum alone never
-- links groups, BR-21); each group-subject sits in at most one active joint session; its total size is reported so
-- the room capacity can be checked later (F06/solver). Authorization: academic-planning:manage + campus grant.
CREATE TABLE public.teaching_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  group_id uuid NOT NULL,
  subject_id uuid NOT NULL,
  teacher_id uuid NOT NULL,
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, group_id, subject_id),
  UNIQUE (tenant_id, group_id, subject_id, teacher_id),
  FOREIGN KEY (tenant_id, campus_id, period_id, group_id)
    REFERENCES public.academic_groups(tenant_id, campus_id, period_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, subject_id) REFERENCES public.academic_subjects(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, teacher_id) REFERENCES public.academic_teachers(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX teaching_assignments_tenant_teacher_idx ON public.teaching_assignments (tenant_id, teacher_id);
CREATE INDEX teaching_assignments_tenant_period_idx ON public.teaching_assignments (tenant_id, campus_id, period_id);

CREATE TABLE public.joint_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  subject_id uuid NOT NULL,
  teacher_id uuid NOT NULL,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, id, subject_id, teacher_id),
  UNIQUE (tenant_id, campus_id, period_id, code),
  FOREIGN KEY (tenant_id, campus_id) REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, period_id) REFERENCES public.academic_periods(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
-- Members repeat subject and teacher so the database itself refuses a group whose assignment differs.
CREATE TABLE public.joint_session_members (
  tenant_id uuid NOT NULL,
  joint_session_id uuid NOT NULL,
  group_id uuid NOT NULL,
  subject_id uuid NOT NULL,
  teacher_id uuid NOT NULL,
  active boolean NOT NULL DEFAULT true,
  PRIMARY KEY (tenant_id, joint_session_id, group_id),
  FOREIGN KEY (tenant_id, joint_session_id, subject_id, teacher_id)
    REFERENCES public.joint_sessions(tenant_id, id, subject_id, teacher_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  FOREIGN KEY (tenant_id, group_id, subject_id, teacher_id)
    REFERENCES public.teaching_assignments(tenant_id, group_id, subject_id, teacher_id) ON DELETE RESTRICT ON UPDATE RESTRICT
);
CREATE UNIQUE INDEX joint_session_members_active_idx ON public.joint_session_members (tenant_id, group_id, subject_id) WHERE active;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['teaching_assignments','joint_sessions','joint_session_members'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO vinclea_structure', t);
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;
GRANT UPDATE (teacher_id, active) ON public.teaching_assignments TO vinclea_structure;
GRANT UPDATE (active) ON public.joint_sessions, public.joint_session_members TO vinclea_structure;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active',
                       'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active',
                       'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active'));

-- Assign (or reassign) the teacher of a subject in a group; an inactive assignment is reactivated.
CREATE FUNCTION public.set_teaching_assignment(session_digest text, target_tenant uuid, target_campus uuid, target_group uuid, target_subject uuid, target_teacher uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; g public.academic_groups%ROWTYPE; period_status public."AcademicPeriodStatus";
  subject_active boolean; teacher_active boolean; entry_ok boolean; existing public.teaching_assignments%ROWTYPE; assignment uuid;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_group IS NULL OR target_subject IS NULL OR target_teacher IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'group', target_group, 'subject', target_subject, 'teacher', target_teacher);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'assignment.set', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'assignment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO g FROM public.academic_groups x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_group FOR SHARE;
  SELECT s.active INTO subject_active FROM public.academic_subjects s WHERE s.tenant_id = target_tenant AND s.id = target_subject;
  SELECT t.active INTO teacher_active FROM public.academic_teachers t WHERE t.tenant_id = target_tenant AND t.id = target_teacher;
  IF g.id IS NULL OR subject_active IS NULL OR teacher_active IS NULL OR NOT subject_active OR NOT teacher_active THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = g.period_id;
  entry_ok := EXISTS (SELECT 1 FROM public.curriculum_entries c WHERE c.tenant_id = target_tenant AND c.grade_id = g.grade_id AND c.subject_id = target_subject AND c.active);
  IF NOT g.active OR period_status = 'ARCHIVED' OR NOT entry_ok THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT * INTO existing FROM public.teaching_assignments a WHERE a.tenant_id = target_tenant AND a.group_id = target_group AND a.subject_id = target_subject FOR UPDATE;
  IF FOUND THEN
    -- A teacher change would contradict a joint session the group is (or was) part of; its history keeps the teacher.
    IF existing.teacher_id <> target_teacher AND EXISTS (SELECT 1 FROM public.joint_session_members m WHERE m.tenant_id = target_tenant AND m.group_id = target_group AND m.subject_id = target_subject) THEN
      PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict');
    END IF;
    UPDATE public.teaching_assignments SET teacher_id = target_teacher, active = true WHERE tenant_id = target_tenant AND id = existing.id;
    assignment := existing.id;
  ELSE
    INSERT INTO public.teaching_assignments (tenant_id, campus_id, period_id, group_id, subject_id, teacher_id)
      VALUES (target_tenant, target_campus, g.period_id, target_group, target_subject, target_teacher) RETURNING id INTO assignment;
  END IF;
  payload := jsonb_build_object('id', assignment, 'groupId', target_group, 'subjectId', target_subject, 'teacherId', target_teacher, 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'assignment.set', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'assignment', payload);
END $fn$;
ALTER FUNCTION public.set_teaching_assignment(text, uuid, uuid, uuid, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_teaching_assignment(text, uuid, uuid, uuid, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_teaching_assignment(text, uuid, uuid, uuid, uuid, uuid, text) TO vinclea_auth;

CREATE FUNCTION public.set_assignment_active(session_digest text, target_tenant uuid, target_campus uuid, target_assignment uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; a public.teaching_assignments%ROWTYPE; period_status public."AcademicPeriodStatus";
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_assignment IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'assignment', target_assignment, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'assignment.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'assignment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO a FROM public.teaching_assignments x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_assignment FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = a.period_id;
  IF period_status = 'ARCHIVED' OR (NOT new_active AND EXISTS (SELECT 1 FROM public.joint_session_members m WHERE m.tenant_id = target_tenant AND m.group_id = a.group_id AND m.subject_id = a.subject_id AND m.active))
    OR (new_active AND NOT EXISTS (SELECT 1 FROM public.academic_groups g WHERE g.tenant_id = target_tenant AND g.id = a.group_id AND g.active)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict');
  END IF;
  UPDATE public.teaching_assignments SET active = new_active WHERE tenant_id = target_tenant AND id = target_assignment;
  payload := jsonb_build_object('id', target_assignment, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'assignment.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'assignment', payload);
END $fn$;
ALTER FUNCTION public.set_assignment_active(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_assignment_active(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_assignment_active(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

-- group_ids is a JSON array of group ids; they must already share subject and teacher through active assignments.
CREATE FUNCTION public.create_joint_session(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid, target_subject uuid, target_teacher uuid, joint_code text, group_ids jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; ids uuid[]; joint uuid; period_status public."AcademicPeriodStatus"; matched integer; total integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL OR target_subject IS NULL OR target_teacher IS NULL
    OR NOT public.structure_text_ok(joint_code, 40) OR NOT public.structure_text_ok(request_key, 128)
    OR group_ids IS NULL OR jsonb_typeof(group_ids) <> 'array' OR jsonb_array_length(group_ids) NOT BETWEEN 2 AND 20
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(group_ids) e WHERE jsonb_typeof(e) <> 'string' OR (e #>> '{}') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  SELECT array_agg(DISTINCT (e #>> '{}')::uuid ORDER BY (e #>> '{}')::uuid) INTO ids FROM jsonb_array_elements(group_ids) e;
  IF array_length(ids, 1) <> jsonb_array_length(group_ids) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'period', target_period, 'subject', target_subject, 'teacher', target_teacher, 'code', btrim(joint_code), 'groups', to_jsonb(ids));
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'joint.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'joint', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period FOR SHARE;
  IF period_status IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  -- Every group must hold an active assignment of this subject to this teacher in this campus and period.
  PERFORM 1 FROM public.teaching_assignments a WHERE a.tenant_id = target_tenant AND a.campus_id = target_campus AND a.period_id = target_period
    AND a.subject_id = target_subject AND a.teacher_id = target_teacher AND a.active AND a.group_id = ANY (ids) FOR UPDATE;
  SELECT count(*), coalesce(sum(g.size), 0) INTO matched, total FROM public.teaching_assignments a
    JOIN public.academic_groups g ON g.tenant_id = a.tenant_id AND g.id = a.group_id AND g.active
    WHERE a.tenant_id = target_tenant AND a.campus_id = target_campus AND a.period_id = target_period
      AND a.subject_id = target_subject AND a.teacher_id = target_teacher AND a.active AND a.group_id = ANY (ids);
  IF matched <> array_length(ids, 1) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF EXISTS (SELECT 1 FROM public.joint_sessions j WHERE j.tenant_id = target_tenant AND j.campus_id = target_campus AND j.period_id = target_period AND j.code = btrim(joint_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  IF EXISTS (SELECT 1 FROM public.joint_session_members m WHERE m.tenant_id = target_tenant AND m.subject_id = target_subject AND m.group_id = ANY (ids) AND m.active) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict');
  END IF;
  INSERT INTO public.joint_sessions (tenant_id, campus_id, period_id, subject_id, teacher_id, code)
    VALUES (target_tenant, target_campus, target_period, target_subject, target_teacher, btrim(joint_code)) RETURNING id INTO joint;
  INSERT INTO public.joint_session_members (tenant_id, joint_session_id, group_id, subject_id, teacher_id)
    SELECT target_tenant, joint, gid, target_subject, target_teacher FROM unnest(ids) gid;
  payload := jsonb_build_object('id', joint, 'periodId', target_period, 'subjectId', target_subject, 'teacherId', target_teacher, 'code', btrim(joint_code),
    'groupIds', to_jsonb(ids), 'totalSize', total, 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'joint.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'joint', payload);
END $fn$;
ALTER FUNCTION public.create_joint_session(text, uuid, uuid, uuid, uuid, uuid, text, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_joint_session(text, uuid, uuid, uuid, uuid, uuid, text, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_joint_session(text, uuid, uuid, uuid, uuid, uuid, text, jsonb, text) TO vinclea_auth;

CREATE FUNCTION public.set_joint_session_active(session_digest text, target_tenant uuid, target_campus uuid, target_joint uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; j public.joint_sessions%ROWTYPE; period_status public."AcademicPeriodStatus";
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_joint IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'joint', target_joint, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'academic-planning:manage', request_key, 'joint.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'joint', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO j FROM public.joint_sessions x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_joint FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = j.period_id;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF new_active AND NOT j.active THEN
    -- Reactivation: every member needs an active assignment and no other active joint session may hold it.
    IF EXISTS (SELECT 1 FROM public.joint_session_members m
        LEFT JOIN public.teaching_assignments a ON a.tenant_id = m.tenant_id AND a.group_id = m.group_id AND a.subject_id = m.subject_id AND a.teacher_id = m.teacher_id
        WHERE m.tenant_id = target_tenant AND m.joint_session_id = target_joint AND (a.id IS NULL OR NOT a.active))
      OR EXISTS (SELECT 1 FROM public.joint_session_members m JOIN public.joint_session_members o
        ON o.tenant_id = m.tenant_id AND o.group_id = m.group_id AND o.subject_id = m.subject_id AND o.active AND o.joint_session_id <> m.joint_session_id
        WHERE m.tenant_id = target_tenant AND m.joint_session_id = target_joint) THEN
      PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict');
    END IF;
  END IF;
  UPDATE public.joint_sessions SET active = new_active WHERE tenant_id = target_tenant AND id = target_joint;
  UPDATE public.joint_session_members SET active = new_active WHERE tenant_id = target_tenant AND joint_session_id = target_joint;
  payload := jsonb_build_object('id', target_joint, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'joint.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'joint', payload);
END $fn$;
ALTER FUNCTION public.set_joint_session_active(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_joint_session_active(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_joint_session_active(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.read_teaching_plan(session_digest text, target_tenant uuid, target_campus uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE assignments jsonb; joints jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'periodId', a.period_id, 'groupId', a.group_id, 'subjectId', a.subject_id, 'teacherId', a.teacher_id, 'active', a.active)
    ORDER BY a.period_id, a.group_id, a.subject_id), '[]'::jsonb) INTO assignments
    FROM public.teaching_assignments a WHERE a.tenant_id = target_tenant AND a.campus_id = target_campus;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'periodId', j.period_id, 'subjectId', j.subject_id, 'teacherId', j.teacher_id, 'code', j.code, 'active', j.active,
    'groupIds', (SELECT jsonb_agg(m.group_id ORDER BY m.group_id) FROM public.joint_session_members m WHERE m.tenant_id = j.tenant_id AND m.joint_session_id = j.id),
    'totalSize', (SELECT coalesce(sum(g.size), 0) FROM public.joint_session_members m JOIN public.academic_groups g ON g.tenant_id = m.tenant_id AND g.id = m.group_id WHERE m.tenant_id = j.tenant_id AND m.joint_session_id = j.id))
    ORDER BY j.period_id, j.code), '[]'::jsonb) INTO joints
    FROM public.joint_sessions j WHERE j.tenant_id = target_tenant AND j.campus_id = target_campus;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'plan', jsonb_build_object('assignments', assignments, 'jointSessions', joints));
END $fn$;
ALTER FUNCTION public.read_teaching_plan(text, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_teaching_plan(text, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_teaching_plan(text, uuid, uuid) TO vinclea_auth;
COMMIT;
