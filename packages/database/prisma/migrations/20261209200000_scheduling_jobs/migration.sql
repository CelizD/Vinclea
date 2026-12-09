BEGIN;
-- F07 slice 4 (RF-05.02, RF-05.06, RF-05.07): generation jobs over a stored snapshot. CANDIDATES pending owner approval:
-- a job has three separate states (jobStatus queued|running|completed|cancelled|failed, solverStatus optimal|feasible|infeasible|unknown,
-- completeness complete|partial|none); at most 3 queued or running jobs per institution (`limit_reached`); creating a job is idempotent by
-- key; cancelling only works while queued or running and a cancelled job never receives a result (RF-05.07); a result is stored only after
-- the independent validator accepted it (an invalid proposal makes the job `failed` and its placements are discarded); a job is STALE
-- when a newer snapshot of the same campus and period exists, and a stale result is never promoted over newer data; a result is evidence
-- and is never published (F08). The runner functions take no user session: they are granted to the API role only and are never exposed
-- through HTTP; they need the job id and the institution id.
CREATE TABLE public.scheduling_jobs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  snapshot_id uuid NOT NULL,
  job_status text NOT NULL DEFAULT 'queued' CHECK (job_status IN ('queued', 'running', 'completed', 'cancelled', 'failed')),
  solver_status text CHECK (solver_status IN ('optimal', 'feasible', 'infeasible', 'unknown')),
  completeness text CHECK (completeness IN ('complete', 'partial', 'none')),
  params jsonb NOT NULL,
  result jsonb,
  validation jsonb,
  failure text CHECK (failure IS NULL OR length(failure) <= 500),
  created_by uuid NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  started_at timestamptz(3),
  finished_at timestamptz(3),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, campus_id) REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, period_id) REFERENCES public.academic_periods(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, snapshot_id) REFERENCES public.scheduling_snapshots(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CHECK ((job_status = 'completed') = (completeness IS NOT NULL AND solver_status IS NOT NULL AND result IS NOT NULL))
);
CREATE INDEX scheduling_jobs_lookup_idx ON public.scheduling_jobs (tenant_id, campus_id, period_id, created_at DESC);
CREATE INDEX scheduling_jobs_active_idx ON public.scheduling_jobs (tenant_id) WHERE job_status IN ('queued', 'running');
ALTER TABLE public.scheduling_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scheduling_jobs FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.scheduling_jobs FROM PUBLIC;
GRANT SELECT, INSERT ON public.scheduling_jobs TO vinclea_structure;
GRANT UPDATE (job_status, solver_status, completeness, result, validation, failure, started_at, finished_at) ON public.scheduling_jobs TO vinclea_structure;
CREATE POLICY structure_read ON public.scheduling_jobs FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id());
CREATE POLICY structure_insert ON public.scheduling_jobs FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id());
CREATE POLICY structure_update ON public.scheduling_jobs FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id());

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create', 'schedjob.create', 'schedjob.cancel'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create', 'schedjob.create', 'schedjob.cancel'));

CREATE FUNCTION public.create_scheduling_job(session_digest text, target_tenant uuid, target_campus uuid, target_snapshot uuid, time_limit integer, solver_seed integer, complete_required boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; snap_period uuid; active_count integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_snapshot IS NULL OR time_limit IS NULL OR solver_seed IS NULL OR complete_required IS NULL
    OR time_limit NOT BETWEEN 1 AND 300 OR solver_seed NOT BETWEEN 0 AND 2147483647 OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'snapshot', target_snapshot, 'timeLimit', time_limit, 'seed', solver_seed, 'requireComplete', complete_required);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'schedjob.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'job', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT s.period_id INTO snap_period FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_snapshot;
  IF snap_period IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT count(*) INTO active_count FROM public.scheduling_jobs j WHERE j.tenant_id = target_tenant AND j.job_status IN ('queued', 'running');
  IF active_count >= 3 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'limit_reached'); END IF;
  INSERT INTO public.scheduling_jobs (tenant_id, campus_id, period_id, snapshot_id, params, created_by)
    VALUES (target_tenant, target_campus, snap_period, target_snapshot, jsonb_build_object('timeLimitSeconds', time_limit, 'seed', solver_seed, 'requireComplete', complete_required), (begun->>'actor')::uuid) RETURNING id INTO new_id;
  SELECT jsonb_build_object('id', j.id, 'campusId', j.campus_id, 'periodId', j.period_id, 'snapshotId', j.snapshot_id, 'jobStatus', j.job_status, 'solverStatus', j.solver_status, 'completeness', j.completeness, 'params', j.params, 'failure', j.failure, 'createdAt', j.created_at, 'startedAt', j.started_at, 'finishedAt', j.finished_at, 'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n WHERE n.tenant_id = j.tenant_id AND n.campus_id = j.campus_id AND n.period_id = j.period_id AND n.seq > sn.seq)) INTO payload FROM public.scheduling_jobs j JOIN public.scheduling_snapshots sn ON sn.tenant_id = j.tenant_id AND sn.id = j.snapshot_id WHERE j.tenant_id = target_tenant AND j.id = new_id;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result) VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'schedjob.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'job', payload);
END $fn$;
ALTER FUNCTION public.create_scheduling_job(text, uuid, uuid, uuid, integer, integer, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_scheduling_job(text, uuid, uuid, uuid, integer, integer, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_scheduling_job(text, uuid, uuid, uuid, integer, integer, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.cancel_scheduling_job(session_digest text, target_tenant uuid, target_campus uuid, target_job uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; found_row boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_job IS NULL OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'job', target_job);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'schedjob.cancel', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'job', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.scheduling_jobs j WHERE j.tenant_id = target_tenant AND j.campus_id = target_campus AND j.id = target_job) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  UPDATE public.scheduling_jobs j SET job_status = 'cancelled', finished_at = now(), result = NULL, validation = NULL
    WHERE j.tenant_id = target_tenant AND j.campus_id = target_campus AND j.id = target_job AND j.job_status IN ('queued', 'running');
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT jsonb_build_object('id', j.id, 'campusId', j.campus_id, 'periodId', j.period_id, 'snapshotId', j.snapshot_id, 'jobStatus', j.job_status, 'solverStatus', j.solver_status, 'completeness', j.completeness, 'params', j.params, 'failure', j.failure, 'createdAt', j.created_at, 'startedAt', j.started_at, 'finishedAt', j.finished_at, 'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n WHERE n.tenant_id = j.tenant_id AND n.campus_id = j.campus_id AND n.period_id = j.period_id AND n.seq > sn.seq)) INTO payload FROM public.scheduling_jobs j JOIN public.scheduling_snapshots sn ON sn.tenant_id = j.tenant_id AND sn.id = j.snapshot_id WHERE j.tenant_id = target_tenant AND j.id = target_job;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result) VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'schedjob.cancel', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'job', payload);
END $fn$;
ALTER FUNCTION public.cancel_scheduling_job(text, uuid, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.cancel_scheduling_job(text, uuid, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.cancel_scheduling_job(text, uuid, uuid, uuid, text) TO vinclea_auth;

CREATE FUNCTION public.read_scheduling_jobs(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'campusId', j.campus_id, 'periodId', j.period_id, 'snapshotId', j.snapshot_id, 'jobStatus', j.job_status, 'solverStatus', j.solver_status, 'completeness', j.completeness, 'params', j.params, 'failure', j.failure, 'createdAt', j.created_at, 'startedAt', j.started_at, 'finishedAt', j.finished_at, 'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n WHERE n.tenant_id = j.tenant_id AND n.campus_id = j.campus_id AND n.period_id = j.period_id AND n.seq > sn.seq)) ORDER BY j.created_at DESC, j.id), '[]'::jsonb) INTO result
    FROM public.scheduling_jobs j JOIN public.scheduling_snapshots sn ON sn.tenant_id = j.tenant_id AND sn.id = j.snapshot_id
    WHERE j.tenant_id = target_tenant AND j.campus_id = target_campus AND j.period_id = target_period;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'jobs', result);
END $fn$;
ALTER FUNCTION public.read_scheduling_jobs(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_scheduling_jobs(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_scheduling_jobs(text, uuid, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_scheduling_job(session_digest text, target_tenant uuid, target_campus uuid, target_job uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_job IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT jsonb_build_object('id', j.id, 'campusId', j.campus_id, 'periodId', j.period_id, 'snapshotId', j.snapshot_id, 'jobStatus', j.job_status, 'solverStatus', j.solver_status, 'completeness', j.completeness, 'params', j.params, 'failure', j.failure, 'createdAt', j.created_at, 'startedAt', j.started_at, 'finishedAt', j.finished_at, 'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n WHERE n.tenant_id = j.tenant_id AND n.campus_id = j.campus_id AND n.period_id = j.period_id AND n.seq > sn.seq)) || jsonb_build_object('result', j.result, 'validation', j.validation) INTO result
    FROM public.scheduling_jobs j JOIN public.scheduling_snapshots sn ON sn.tenant_id = j.tenant_id AND sn.id = j.snapshot_id
    WHERE j.tenant_id = target_tenant AND j.campus_id = target_campus AND j.id = target_job;
  IF result IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'job', result);
END $fn$;
ALTER FUNCTION public.read_scheduling_job(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_scheduling_job(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_scheduling_job(text, uuid, uuid, uuid) TO vinclea_auth;

-- Runner functions (API role only, never behind HTTP): claim a queued job and finish a running one.
CREATE FUNCTION public.claim_scheduling_job(target_tenant uuid, target_job uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb; found_row boolean;
BEGIN
  IF target_tenant IS NULL OR target_job IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  UPDATE public.scheduling_jobs j SET job_status = 'running', started_at = now() WHERE j.tenant_id = target_tenant AND j.id = target_job AND j.job_status = 'queued';
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT jsonb_build_object('params', j.params, 'document', s.document) INTO result
    FROM public.scheduling_jobs j JOIN public.scheduling_snapshots s ON s.tenant_id = j.tenant_id AND s.id = j.snapshot_id WHERE j.tenant_id = target_tenant AND j.id = target_job;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'work', result);
END $fn$;
ALTER FUNCTION public.claim_scheduling_job(uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.claim_scheduling_job(uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.claim_scheduling_job(uuid, uuid) TO vinclea_auth;

-- failure_reason NULL means success: the validator accepted the proposal. Only a running job can be finished (a cancelled job keeps no result).
CREATE FUNCTION public.finish_scheduling_job(target_tenant uuid, target_job uuid, new_solver_status text, new_completeness text, new_result jsonb, new_validation jsonb, failure_reason text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE found_row boolean;
BEGIN
  IF target_tenant IS NULL OR target_job IS NULL OR (failure_reason IS NULL AND (new_solver_status IS NULL OR new_completeness IS NULL OR new_result IS NULL OR new_validation IS NULL))
    OR (failure_reason IS NOT NULL AND length(failure_reason) > 500)
    OR new_solver_status NOT IN ('optimal', 'feasible', 'infeasible', 'unknown') OR new_completeness NOT IN ('complete', 'partial', 'none') THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF failure_reason IS NULL THEN
    UPDATE public.scheduling_jobs j SET job_status = 'completed', solver_status = new_solver_status, completeness = new_completeness, result = new_result, validation = new_validation, finished_at = now()
      WHERE j.tenant_id = target_tenant AND j.id = target_job AND j.job_status = 'running';
  ELSE
    UPDATE public.scheduling_jobs j SET job_status = 'failed', failure = failure_reason, validation = new_validation, finished_at = now()
      WHERE j.tenant_id = target_tenant AND j.id = target_job AND j.job_status = 'running';
  END IF;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  PERFORM set_config('vinclea.tenant_id', '', true);
  IF NOT found_row THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  RETURN jsonb_build_object('outcome', 'ok');
END $fn$;
ALTER FUNCTION public.finish_scheduling_job(uuid, uuid, text, text, jsonb, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.finish_scheduling_job(uuid, uuid, text, text, jsonb, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.finish_scheduling_job(uuid, uuid, text, text, jsonb, jsonb, text) TO vinclea_auth;
COMMIT;
