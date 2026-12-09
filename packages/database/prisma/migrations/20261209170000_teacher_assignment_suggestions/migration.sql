BEGIN;
-- F05 slice 6 (RF-03.05, CANDIDATE pending owner approval): suggested teacher for each group-subject that has no
-- active assignment. It is READ-ONLY: nothing is assigned, saved or published; the manual assignment (set_teaching_assignment)
-- stays the only way to write. CANDIDATES: no teacher-subject competence data exists in the model, so the suggestion
-- considers ONLY declared weekly availability in the period (active windows) minus the weekly minutes already
-- required by active assignments and by earlier suggestions of the same run; it picks the teacher with the most
-- remaining minutes (ties by id) and reports `no_candidate` when nobody has enough. Day/hour overlap and subject
-- competence are NOT checked: they belong to the validator/solver (F06) and to a future competence model.
CREATE FUNCTION public.suggest_teaching_assignments(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE period_ok boolean; remaining jsonb; suggestions jsonb := '[]'::jsonb; unmatched jsonb := '[]'::jsonb; r record; pick uuid; pick_left integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT true INTO period_ok FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period;
  IF period_ok IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  -- Remaining weekly minutes per active teacher with declared availability (available minus already required).
  SELECT coalesce(jsonb_object_agg(h.teacher_id::text, h.minutes - coalesce(n.minutes, 0)), '{}'::jsonb) INTO remaining
  FROM (SELECT w.teacher_id, sum(EXTRACT(EPOCH FROM w.ends_at - w.starts_at) / 60)::integer AS minutes
          FROM public.teacher_availability_windows w JOIN public.academic_teachers t ON t.tenant_id = w.tenant_id AND t.id = w.teacher_id AND t.active
          WHERE w.tenant_id = target_tenant AND w.period_id = target_period AND w.active GROUP BY w.teacher_id) h
  LEFT JOIN (SELECT teacher_id, sum(weekly)::integer AS minutes FROM (
               SELECT teacher_id, max(spw) * max(sm) * max(cb) AS weekly FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE teacher_id IS NOT NULL
               GROUP BY jid, subject_id, teacher_id, CASE WHEN jid IS NULL THEN gid END) q GROUP BY teacher_id) n ON n.teacher_id = h.teacher_id;
  FOR r IN SELECT gid, subject_id, spw * sm * cb AS need FROM public.session_requirement_rows(target_tenant, target_campus, target_period) WHERE teacher_id IS NULL ORDER BY gid, subject_id LOOP
    SELECT e.key::uuid, e.value::integer INTO pick, pick_left FROM jsonb_each_text(remaining) e WHERE e.value::integer >= r.need ORDER BY e.value::integer DESC, e.key LIMIT 1;
    IF pick IS NULL THEN
      unmatched := unmatched || jsonb_build_object('groupId', r.gid, 'subjectId', r.subject_id, 'requiredMinutes', r.need, 'reason', 'no_candidate');
    ELSE
      suggestions := suggestions || jsonb_build_object('groupId', r.gid, 'subjectId', r.subject_id, 'teacherId', pick, 'requiredMinutes', r.need, 'remainingMinutesAfter', pick_left - r.need);
      remaining := jsonb_set(remaining, ARRAY[pick::text], to_jsonb(pick_left - r.need));
    END IF;
  END LOOP;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'suggestions', jsonb_build_object('proposals', suggestions, 'unmatched', unmatched));
END $fn$;
ALTER FUNCTION public.suggest_teaching_assignments(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.suggest_teaching_assignments(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.suggest_teaching_assignments(text, uuid, uuid, uuid) TO vinclea_auth;
COMMIT;
