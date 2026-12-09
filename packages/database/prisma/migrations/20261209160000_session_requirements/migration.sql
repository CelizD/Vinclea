BEGIN;
-- F05 slice 5 (RF-03.03, BR-04, BR-05, BR-06, BR-21): consecutive blocks per curriculum entry and the derived
-- session requirements with an honest readiness report. RF-03.05 (automatic teacher assignment) is a CANDIDATE
-- pending approval and is NOT implemented: the previous manual assignment remains the only path.
-- CANDIDATES pending owner approval: `consecutive_blocks` 1..3 (a session of N blocks needs N back-to-back
-- blocks with no incompatible break; the length of a session is blocks x minutes per block); a requirement is one
-- weekly session pattern per (group, subject), or one per joint session (occupants add up, groups are never
-- duplicated); readiness lists issues instead of hiding them: unassigned (curriculum subject without an active
-- assignment), teacher_without_availability, insufficient_availability (weekly window minutes below the weekly
-- teaching minutes required), joint_curriculum_mismatch (linked groups whose curriculum differs).
-- Whether the shifts of a campus can host a session of N consecutive blocks is a scheduling matter for the
-- validator/solver, not checked here.
ALTER TABLE public.curriculum_entries ADD COLUMN consecutive_blocks smallint NOT NULL DEFAULT 1 CHECK (consecutive_blocks BETWEEN 1 AND 3);
GRANT UPDATE (consecutive_blocks) ON public.curriculum_entries TO vinclea_structure;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active',
                       'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active',
                       'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active',
                       'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active',
                       'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks'));

CREATE FUNCTION public.set_curriculum_blocks(session_digest text, target_tenant uuid, target_entry uuid, blocks integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; found_row boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_entry IS NULL OR blocks IS NULL OR blocks NOT BETWEEN 1 AND 3
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('entry', target_entry, 'blocks', blocks);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'curriculum.blocks', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'entry', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  UPDATE public.curriculum_entries SET consecutive_blocks = blocks WHERE tenant_id = target_tenant AND id = target_entry;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  payload := jsonb_build_object('id', target_entry, 'consecutiveBlocks', blocks);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'curriculum.blocks', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'entry', payload);
END $fn$;
ALTER FUNCTION public.set_curriculum_blocks(text, uuid, uuid, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_curriculum_blocks(text, uuid, uuid, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_curriculum_blocks(text, uuid, uuid, integer, text) TO vinclea_auth;

-- The curriculum read now reports consecutive blocks.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_curriculum';
  patched := replace(def, '''sessionMinutes'', c.session_minutes,', '''sessionMinutes'', c.session_minutes, ''consecutiveBlocks'', c.consecutive_blocks,');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'curriculum read patch did not apply'; END IF;
  EXECUTE patched;
END $$;

-- Internal helper (no grant to the API): one row per active group and active curriculum subject of its grade.
CREATE FUNCTION public.session_requirement_rows(target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS TABLE (gid uuid, size integer, subject_id uuid, spw integer, sm integer, cb integer, teacher_id uuid, jid uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT g.id, g.size, c.subject_id, c.sessions_per_week::integer, c.session_minutes::integer, c.consecutive_blocks::integer, a.teacher_id, m.joint_session_id
  FROM public.academic_groups g
  JOIN public.curriculum_entries c ON c.tenant_id = g.tenant_id AND c.grade_id = g.grade_id AND c.active
  JOIN public.academic_subjects s ON s.tenant_id = c.tenant_id AND s.id = c.subject_id AND s.active
  LEFT JOIN public.teaching_assignments a ON a.tenant_id = g.tenant_id AND a.group_id = g.id AND a.subject_id = c.subject_id AND a.active
  LEFT JOIN public.joint_session_members m ON m.tenant_id = g.tenant_id AND m.group_id = g.id AND m.subject_id = c.subject_id AND m.active
  WHERE g.tenant_id = target_tenant AND g.campus_id = target_campus AND g.period_id = target_period AND g.active
$$;
ALTER FUNCTION public.session_requirement_rows(uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.session_requirement_rows(uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.read_session_requirements(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE requirements jsonb; issues jsonb; period_ok boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT true INTO period_ok FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period;
  IF period_ok IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  -- One requirement per group-subject, or per joint session (groups never duplicated, occupants add up).
  SELECT coalesce(jsonb_agg(r ORDER BY r->>'subjectId', r->>'teacherId', r->>'firstGroupId'), '[]'::jsonb) INTO requirements FROM (
    SELECT jsonb_build_object('kind', CASE WHEN jid IS NULL THEN 'single' ELSE 'joint' END, 'jointSessionId', jid, 'subjectId', subject_id, 'teacherId', teacher_id,
      'groupIds', jsonb_agg(gid ORDER BY gid), 'firstGroupId', min(gid::text), 'occupants', sum(size),
      'sessionsPerWeek', max(spw), 'minutesPerBlock', max(sm), 'consecutiveBlocks', max(cb), 'minutesPerSession', max(sm) * max(cb),
      'weeklyMinutes', max(spw) * max(sm) * max(cb)) AS r
    FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE teacher_id IS NOT NULL
    GROUP BY jid, subject_id, teacher_id, CASE WHEN jid IS NULL THEN gid END
  ) x;
  SELECT coalesce(jsonb_agg(i ORDER BY i->>'type', i->>'subjectId', i->>'groupId', i->>'teacherId'), '[]'::jsonb) INTO issues FROM (
    SELECT jsonb_build_object('type', 'unassigned', 'groupId', gid, 'subjectId', subject_id) AS i FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE teacher_id IS NULL
    UNION ALL
    SELECT jsonb_build_object('type', 'teacher_without_availability', 'teacherId', t.teacher_id)
      FROM (SELECT DISTINCT teacher_id FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE teacher_id IS NOT NULL) t
      WHERE NOT EXISTS (SELECT 1 FROM public.teacher_availability_windows w WHERE w.tenant_id = target_tenant AND w.teacher_id = t.teacher_id AND w.period_id = target_period AND w.active)
    UNION ALL
    SELECT jsonb_build_object('type', 'insufficient_availability', 'teacherId', need.teacher_id, 'requiredMinutes', need.minutes, 'availableMinutes', have.minutes)
      FROM (SELECT teacher_id, sum(weekly) AS minutes FROM (
              SELECT teacher_id, max(spw) * max(sm) * max(cb) AS weekly FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE teacher_id IS NOT NULL
              GROUP BY jid, subject_id, teacher_id, CASE WHEN jid IS NULL THEN gid END) q GROUP BY teacher_id) need
      JOIN (SELECT w.teacher_id, sum(EXTRACT(EPOCH FROM w.ends_at - w.starts_at) / 60)::integer AS minutes FROM public.teacher_availability_windows w
              WHERE w.tenant_id = target_tenant AND w.period_id = target_period AND w.active GROUP BY w.teacher_id) have ON have.teacher_id = need.teacher_id
      WHERE have.minutes < need.minutes
    UNION ALL
    SELECT jsonb_build_object('type', 'joint_curriculum_mismatch', 'jointSessionId', jid, 'subjectId', subject_id)
      FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE jid IS NOT NULL GROUP BY jid, subject_id HAVING count(DISTINCT (spw, sm, cb)) > 1
  ) y;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'readiness', jsonb_build_object('ready', jsonb_array_length(issues) = 0 AND jsonb_array_length(requirements) > 0,
    'requirements', requirements, 'issues', issues));
END $fn$;
ALTER FUNCTION public.read_session_requirements(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_session_requirements(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_session_requirements(text, uuid, uuid, uuid) TO vinclea_auth;
COMMIT;
