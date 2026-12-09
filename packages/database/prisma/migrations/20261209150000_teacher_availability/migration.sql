BEGIN;
-- F05 slice 4 (RF-03.02, BR-05): recurring weekly availability of a teacher per period, with dated exceptions.
-- CANDIDATES pending owner approval: availability is declared per teacher and period (windows per ISO weekday,
-- half-open [start, end), no overlap among active windows); a dated exception either makes the whole day
-- UNAVAILABLE or REPLACEs the weekly windows of that date with its own (BR-23 style); at most one active
-- exception per teacher, period and date, and its date must fall inside the period; a teacher without declared
-- windows is NOT treated as always available: `teacher_is_available` answers false, so a session can never be
-- considered valid on the strength of missing data (honest states); a session is available when its interval is
-- fully covered by the windows of that day; periods that are ARCHIVED are not edited (BR-02); records are
-- deactivated, never deleted (BR-03). Authorization: academic-planning:manage, institution-wide.
CREATE TABLE public.teacher_availability_windows (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  teacher_id uuid NOT NULL,
  period_id uuid NOT NULL,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  starts_at time(0) NOT NULL,
  ends_at time(0) NOT NULL,
  active boolean NOT NULL DEFAULT true,
  CHECK (starts_at < ends_at),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, teacher_id) REFERENCES public.academic_teachers(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, period_id) REFERENCES public.academic_periods(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT teacher_windows_no_overlap EXCLUDE USING gist (
    tenant_id WITH =, teacher_id WITH =, period_id WITH =, weekday WITH =,
    int4range(EXTRACT(EPOCH FROM starts_at)::integer, EXTRACT(EPOCH FROM ends_at)::integer, '[)') WITH &&
  ) WHERE (active)
);
CREATE INDEX teacher_windows_lookup_idx ON public.teacher_availability_windows (tenant_id, teacher_id, period_id);

CREATE TABLE public.teacher_availability_exceptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  teacher_id uuid NOT NULL,
  period_id uuid NOT NULL,
  on_date date NOT NULL,
  kind text NOT NULL CHECK (kind IN ('UNAVAILABLE', 'REPLACE')),
  reason text NOT NULL CHECK (length(btrim(reason)) > 0),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, teacher_id) REFERENCES public.academic_teachers(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, period_id) REFERENCES public.academic_periods(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE UNIQUE INDEX teacher_exceptions_active_idx ON public.teacher_availability_exceptions (tenant_id, teacher_id, period_id, on_date) WHERE active;

CREATE TABLE public.teacher_exception_windows (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  exception_id uuid NOT NULL,
  starts_at time(0) NOT NULL,
  ends_at time(0) NOT NULL,
  CHECK (starts_at < ends_at),
  FOREIGN KEY (tenant_id, exception_id) REFERENCES public.teacher_availability_exceptions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT teacher_exception_windows_no_overlap EXCLUDE USING gist (
    tenant_id WITH =, exception_id WITH =,
    int4range(EXTRACT(EPOCH FROM starts_at)::integer, EXTRACT(EPOCH FROM ends_at)::integer, '[)') WITH &&
  )
);
CREATE INDEX teacher_exception_windows_idx ON public.teacher_exception_windows (tenant_id, exception_id);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['teacher_availability_windows','teacher_availability_exceptions','teacher_exception_windows'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO vinclea_structure', t);
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;
GRANT UPDATE (active) ON public.teacher_availability_windows, public.teacher_availability_exceptions TO vinclea_structure;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active',
                       'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active',
                       'availability.window', 'availability.exception', 'availability.set_active'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status',
                       'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active',
                       'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active',
                       'availability.window', 'availability.exception', 'availability.set_active'));

CREATE FUNCTION public.availability_time_ok(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT value IS NOT NULL AND value ~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$'
$$;
ALTER FUNCTION public.availability_time_ok(text) OWNER TO vinclea_structure;

-- Internal helper for the validator and the solver (no grant to the API): is [start, end) on a date fully covered?
CREATE FUNCTION public.teacher_is_available(target_tenant uuid, target_teacher uuid, target_period uuid, on_day date, start_at time, end_at time)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE exc public.teacher_availability_exceptions%ROWTYPE; covered integer; needed integer := EXTRACT(EPOCH FROM end_at - start_at)::integer;
BEGIN
  IF target_tenant IS NULL OR target_teacher IS NULL OR target_period IS NULL OR on_day IS NULL OR start_at IS NULL OR end_at IS NULL OR start_at >= end_at THEN RETURN false; END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  SELECT * INTO exc FROM public.teacher_availability_exceptions e
    WHERE e.tenant_id = target_tenant AND e.teacher_id = target_teacher AND e.period_id = target_period AND e.on_date = on_day AND e.active;
  IF FOUND AND exc.kind = 'UNAVAILABLE' THEN RETURN false; END IF;
  IF FOUND THEN
    SELECT coalesce(sum(GREATEST(0, EXTRACT(EPOCH FROM LEAST(w.ends_at, end_at) - GREATEST(w.starts_at, start_at))::integer)), 0) INTO covered
      FROM public.teacher_exception_windows w WHERE w.tenant_id = target_tenant AND w.exception_id = exc.id;
  ELSE
    SELECT coalesce(sum(GREATEST(0, EXTRACT(EPOCH FROM LEAST(w.ends_at, end_at) - GREATEST(w.starts_at, start_at))::integer)), 0) INTO covered
      FROM public.teacher_availability_windows w
      WHERE w.tenant_id = target_tenant AND w.teacher_id = target_teacher AND w.period_id = target_period AND w.active AND w.weekday = EXTRACT(ISODOW FROM on_day)::integer;
  END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
  -- Active windows never overlap, so the covered seconds add up exactly.
  RETURN covered >= needed;
END $fn$;
ALTER FUNCTION public.teacher_is_available(uuid, uuid, uuid, date, time, time) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.teacher_is_available(uuid, uuid, uuid, date, time, time) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.add_teacher_window(session_digest text, target_tenant uuid, target_teacher uuid, target_period uuid, day_of_week integer, start_text text, end_text text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; period_status public."AcademicPeriodStatus"; teacher_ok boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_teacher IS NULL OR target_period IS NULL
    OR day_of_week IS NULL OR day_of_week NOT BETWEEN 1 AND 7 OR NOT public.availability_time_ok(start_text) OR NOT public.availability_time_ok(end_text)
    OR start_text::time >= end_text::time OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('teacher', target_teacher, 'period', target_period, 'weekday', day_of_week, 'start', start_text::time(0), 'end', end_text::time(0));
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'availability.window', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'window', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period FOR SHARE;
  SELECT t.active INTO teacher_ok FROM public.academic_teachers t WHERE t.tenant_id = target_tenant AND t.id = target_teacher;
  IF period_status IS NULL OR teacher_ok IS NULL OR NOT teacher_ok THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  BEGIN
    INSERT INTO public.teacher_availability_windows (tenant_id, teacher_id, period_id, weekday, starts_at, ends_at)
      VALUES (target_tenant, target_teacher, target_period, day_of_week, start_text::time, end_text::time) RETURNING id INTO new_id;
  EXCEPTION WHEN exclusion_violation THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'overlap');
  END;
  payload := jsonb_build_object('id', new_id, 'teacherId', target_teacher, 'periodId', target_period, 'weekday', day_of_week,
    'start', to_char(start_text::time, 'HH24:MI:SS'), 'end', to_char(end_text::time, 'HH24:MI:SS'), 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'availability.window', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'window', payload);
END $fn$;
ALTER FUNCTION public.add_teacher_window(text, uuid, uuid, uuid, integer, text, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.add_teacher_window(text, uuid, uuid, uuid, integer, text, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.add_teacher_window(text, uuid, uuid, uuid, integer, text, text, text) TO vinclea_auth;

-- windows: JSON array of { start, end }; empty for UNAVAILABLE, at least one for REPLACE.
CREATE FUNCTION public.add_teacher_exception(session_digest text, target_tenant uuid, target_teacher uuid, target_period uuid, exception_day date, exception_kind text, exception_reason text, windows jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; p public.academic_periods%ROWTYPE; teacher_ok boolean; w jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_teacher IS NULL OR target_period IS NULL OR exception_day IS NULL
    OR exception_kind IS NULL OR exception_kind NOT IN ('UNAVAILABLE', 'REPLACE') OR NOT public.structure_text_ok(exception_reason, 200)
    OR NOT public.structure_text_ok(request_key, 128) OR windows IS NULL OR jsonb_typeof(windows) <> 'array' OR jsonb_array_length(windows) > 20
    OR (exception_kind = 'UNAVAILABLE' AND jsonb_array_length(windows) <> 0) OR (exception_kind = 'REPLACE' AND jsonb_array_length(windows) = 0) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  FOR w IN SELECT * FROM jsonb_array_elements(windows) LOOP
    IF jsonb_typeof(w) <> 'object' OR jsonb_typeof(w->'start') <> 'string' OR jsonb_typeof(w->'end') <> 'string'
      OR NOT public.availability_time_ok(w->>'start') OR NOT public.availability_time_ok(w->>'end') OR (w->>'start')::time >= (w->>'end')::time THEN
      RETURN jsonb_build_object('outcome', 'invalid');
    END IF;
  END LOOP;
  doc := jsonb_build_object('teacher', target_teacher, 'period', target_period, 'date', exception_day, 'kind', exception_kind, 'reason', btrim(exception_reason), 'windows', windows);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'availability.exception', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'exception', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO p FROM public.academic_periods x WHERE x.tenant_id = target_tenant AND x.id = target_period FOR SHARE;
  SELECT t.active INTO teacher_ok FROM public.academic_teachers t WHERE t.tenant_id = target_tenant AND t.id = target_teacher;
  IF p.id IS NULL OR teacher_ok IS NULL OR NOT teacher_ok THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF p.status = 'ARCHIVED' OR exception_day < p.start_date OR exception_day > p.end_date THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF EXISTS (SELECT 1 FROM public.teacher_availability_exceptions e WHERE e.tenant_id = target_tenant AND e.teacher_id = target_teacher AND e.period_id = target_period AND e.on_date = exception_day AND e.active) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.teacher_availability_exceptions (tenant_id, teacher_id, period_id, on_date, kind, reason)
    VALUES (target_tenant, target_teacher, target_period, exception_day, exception_kind, btrim(exception_reason)) RETURNING id INTO new_id;
  BEGIN
    INSERT INTO public.teacher_exception_windows (tenant_id, exception_id, starts_at, ends_at)
      SELECT target_tenant, new_id, (x->>'start')::time, (x->>'end')::time FROM jsonb_array_elements(windows) x;
  EXCEPTION WHEN exclusion_violation THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'overlap';
  END;
  payload := jsonb_build_object('id', new_id, 'teacherId', target_teacher, 'periodId', target_period, 'date', to_char(exception_day, 'YYYY-MM-DD'),
    'kind', exception_kind, 'reason', btrim(exception_reason), 'active', true,
    'windows', coalesce((SELECT jsonb_agg(jsonb_build_object('start', to_char(x.starts_at, 'HH24:MI:SS'), 'end', to_char(x.ends_at, 'HH24:MI:SS')) ORDER BY x.starts_at)
      FROM public.teacher_exception_windows x WHERE x.tenant_id = target_tenant AND x.exception_id = new_id), '[]'::jsonb));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'availability.exception', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'exception', payload);
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM = 'overlap' THEN RETURN jsonb_build_object('outcome', 'overlap'); END IF;
  RAISE;
END $fn$;
ALTER FUNCTION public.add_teacher_exception(text, uuid, uuid, uuid, date, text, text, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.add_teacher_exception(text, uuid, uuid, uuid, date, text, text, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.add_teacher_exception(text, uuid, uuid, uuid, date, text, text, jsonb, text) TO vinclea_auth;

-- kind: window | exception.
CREATE FUNCTION public.set_teacher_availability_active(session_digest text, target_tenant uuid, item_kind text, target_item uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; period uuid; teacher uuid; period_status public."AcademicPeriodStatus"; found_row boolean := false;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_item IS NULL OR new_active IS NULL OR item_kind NOT IN ('window', 'exception')
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('kind', item_kind, 'id', target_item, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'availability.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'item', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF item_kind = 'window' THEN
    SELECT true, w.period_id INTO found_row, period FROM public.teacher_availability_windows w WHERE w.tenant_id = target_tenant AND w.id = target_item FOR UPDATE;
  ELSE
    SELECT true, e.period_id INTO found_row, period FROM public.teacher_availability_exceptions e WHERE e.tenant_id = target_tenant AND e.id = target_item FOR UPDATE;
  END IF;
  IF NOT coalesce(found_row, false) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT p.status INTO period_status FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = period;
  IF period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  BEGIN
    IF item_kind = 'window' THEN
      UPDATE public.teacher_availability_windows SET active = new_active WHERE tenant_id = target_tenant AND id = target_item;
    ELSE
      UPDATE public.teacher_availability_exceptions SET active = new_active WHERE tenant_id = target_tenant AND id = target_item;
    END IF;
  EXCEPTION WHEN exclusion_violation THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'overlap');
  WHEN unique_violation THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END;
  payload := jsonb_build_object('kind', item_kind, 'id', target_item, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'availability.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'item', payload);
END $fn$;
ALTER FUNCTION public.set_teacher_availability_active(text, uuid, text, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_teacher_availability_active(text, uuid, text, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_teacher_availability_active(text, uuid, text, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.read_teacher_availability(session_digest text, target_tenant uuid, target_teacher uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE windows jsonb; exceptions jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_teacher IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'weekday', w.weekday, 'start', to_char(w.starts_at, 'HH24:MI:SS'), 'end', to_char(w.ends_at, 'HH24:MI:SS'), 'active', w.active)
    ORDER BY w.weekday, w.starts_at), '[]'::jsonb) INTO windows
    FROM public.teacher_availability_windows w WHERE w.tenant_id = target_tenant AND w.teacher_id = target_teacher AND w.period_id = target_period;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'date', to_char(e.on_date, 'YYYY-MM-DD'), 'kind', e.kind, 'reason', e.reason, 'active', e.active,
    'windows', coalesce((SELECT jsonb_agg(jsonb_build_object('start', to_char(x.starts_at, 'HH24:MI:SS'), 'end', to_char(x.ends_at, 'HH24:MI:SS')) ORDER BY x.starts_at)
      FROM public.teacher_exception_windows x WHERE x.tenant_id = e.tenant_id AND x.exception_id = e.id), '[]'::jsonb)) ORDER BY e.on_date), '[]'::jsonb) INTO exceptions
    FROM public.teacher_availability_exceptions e WHERE e.tenant_id = target_tenant AND e.teacher_id = target_teacher AND e.period_id = target_period;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'availability', jsonb_build_object('windows', windows, 'exceptions', exceptions));
END $fn$;
ALTER FUNCTION public.read_teacher_availability(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_teacher_availability(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_teacher_availability(text, uuid, uuid, uuid) TO vinclea_auth;
COMMIT;
