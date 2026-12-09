BEGIN;
-- F04 slice 4: server-side creation of shifts, weekly blocks and dated exceptions.
-- CANDIDATE: campus-scoped, authorized with `structure:manage` plus the campus grant
-- (a dedicated calendar permission needs owner approval).
ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create'));

GRANT SELECT, INSERT ON public.shifts, public.schedule_blocks, public.calendar_exceptions, public.calendar_exception_blocks TO vinclea_structure;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['shifts','schedule_blocks','calendar_exceptions','calendar_exception_blocks'] LOOP
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;

-- The deferred consistency trigger of the calendar tables fires at COMMIT, after the
-- operation functions have returned, with the caller's role and without a tenant
-- setting. Run it as the structure owner and scope it to the row's own tenant,
-- restoring the previous setting afterwards.
CREATE OR REPLACE FUNCTION public.check_calendar_exception_blocks() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $$
DECLARE
  target uuid;
  tenant uuid;
  previous text := current_setting('vinclea.tenant_id', true);
  exception_kind text;
  block_count integer;
BEGIN
  IF TG_OP = 'DELETE' THEN target := OLD.exception_id; tenant := OLD.tenant_id;
  ELSIF TG_TABLE_NAME = 'calendar_exceptions' THEN target := NEW.id; tenant := NEW.tenant_id;
  ELSE target := NEW.exception_id; tenant := NEW.tenant_id; END IF;
  PERFORM set_config('vinclea.tenant_id', tenant::text, true);
  SELECT e.kind INTO exception_kind FROM public.calendar_exceptions e
  WHERE e.tenant_id = tenant AND e.id = target;
  IF exception_kind IS NOT NULL THEN
    SELECT count(*) INTO block_count FROM public.calendar_exception_blocks b
    WHERE b.tenant_id = tenant AND b.exception_id = target;
    IF (exception_kind = 'NO_CLASSES' AND block_count > 0)
       OR (exception_kind = 'REPLACE' AND block_count = 0) THEN
      PERFORM set_config('vinclea.tenant_id', coalesce(previous, ''), true);
      RAISE EXCEPTION 'calendar exception blocks do not match its kind' USING ERRCODE = '23514';
    END IF;
  END IF;
  PERFORM set_config('vinclea.tenant_id', coalesce(previous, ''), true);
  RETURN NULL;
END $$;
ALTER FUNCTION public.check_calendar_exception_blocks() OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.check_calendar_exception_blocks() FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.structure_time_ok(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT value IS NOT NULL AND value ~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$'
$$;
ALTER FUNCTION public.structure_time_ok(text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.structure_time_ok(text) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.create_campus_shift(session_digest text, target_tenant uuid, target_campus uuid, shift_code text, shift_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL
    OR NOT public.structure_text_ok(shift_code, 40) OR NOT public.structure_text_ok(shift_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'code', btrim(shift_code), 'name', btrim(shift_name));
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'structure:manage', request_key, 'shift.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'shift', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF EXISTS (SELECT 1 FROM public.shifts s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.code = btrim(shift_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.shifts (tenant_id, campus_id, code, name)
    VALUES (target_tenant, target_campus, btrim(shift_code), btrim(shift_name)) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'code', btrim(shift_code), 'name', btrim(shift_name));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'shift.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'shift', payload);
END $fn$;

CREATE FUNCTION public.create_schedule_block(session_digest text, target_tenant uuid, target_campus uuid, target_shift uuid, block_weekday integer, block_start text, block_end text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb; s time; e time;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_shift IS NULL
    OR block_weekday IS NULL OR block_weekday NOT BETWEEN 1 AND 7
    OR NOT public.structure_time_ok(block_start) OR NOT public.structure_time_ok(block_end)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  s := block_start::time; e := block_end::time;
  IF s >= e THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'shift', target_shift, 'weekday', block_weekday,
    'start', to_char(s, 'HH24:MI:SS'), 'end', to_char(e, 'HH24:MI:SS'));
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'structure:manage', request_key, 'block.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'block', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.shifts x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_shift) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  -- Serialize block writes per shift so the overlap check and insert are consistent.
  PERFORM pg_advisory_xact_lock(hashtextextended('shift-blocks:' || target_shift::text, 0));
  IF EXISTS (SELECT 1 FROM public.schedule_blocks b WHERE b.tenant_id = target_tenant AND b.campus_id = target_campus
             AND b.shift_id = target_shift AND b.weekday = block_weekday AND b.starts_at < e AND s < b.ends_at) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'overlap');
  END IF;
  INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
    VALUES (target_tenant, target_campus, target_shift, block_weekday, s, e) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'shiftId', target_shift, 'weekday', block_weekday,
    'start', to_char(s, 'HH24:MI:SS'), 'end', to_char(e, 'HH24:MI:SS'));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'block.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'block', payload);
END $fn$;

-- blocks: jsonb array of {"start":"HH:MM[:SS]","end":"HH:MM[:SS]"}; empty for NO_CLASSES.
CREATE FUNCTION public.create_calendar_exception(session_digest text, target_tenant uuid, target_campus uuid, target_shift uuid, exception_day date, exception_kind text, exception_reason text, exception_blocks jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb; item jsonb; normalized jsonb := '[]'::jsonb; s time; e time; n integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR exception_day IS NULL
    OR exception_kind IS NULL OR exception_kind NOT IN ('NO_CLASSES', 'REPLACE')
    OR NOT public.structure_text_ok(exception_reason, 300) OR NOT public.structure_text_ok(request_key, 128)
    OR exception_blocks IS NULL OR jsonb_typeof(exception_blocks) <> 'array' OR jsonb_array_length(exception_blocks) > 30
    OR (exception_kind = 'NO_CLASSES' AND jsonb_array_length(exception_blocks) <> 0)
    OR (exception_kind = 'REPLACE' AND (jsonb_array_length(exception_blocks) = 0 OR target_shift IS NULL)) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(exception_blocks) LOOP
    IF jsonb_typeof(item) <> 'object' OR (SELECT count(*) FROM jsonb_object_keys(item)) <> 2
      OR NOT (item ? 'start' AND item ? 'end')
      OR jsonb_typeof(item->'start') <> 'string' OR jsonb_typeof(item->'end') <> 'string'
      OR NOT public.structure_time_ok(item->>'start') OR NOT public.structure_time_ok(item->>'end')
      OR (item->>'start')::time >= (item->>'end')::time THEN
      RETURN jsonb_build_object('outcome', 'invalid');
    END IF;
  END LOOP;
  -- Overlap among the submitted blocks.
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(exception_blocks) WITH ORDINALITY x(v, i)
    JOIN jsonb_array_elements(exception_blocks) WITH ORDINALITY y(v, j) ON x.i < y.j
    WHERE (x.v->>'start')::time < (y.v->>'end')::time AND (y.v->>'start')::time < (x.v->>'end')::time) THEN
    RETURN jsonb_build_object('outcome', 'overlap');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('start', to_char((v->>'start')::time, 'HH24:MI:SS'),
                                               'end', to_char((v->>'end')::time, 'HH24:MI:SS'))
                            ORDER BY (v->>'start')::time), '[]'::jsonb)
    INTO normalized FROM jsonb_array_elements(exception_blocks) v;
  doc := jsonb_build_object('campus', target_campus, 'shift', target_shift, 'date', exception_day,
    'kind', exception_kind, 'reason', btrim(exception_reason), 'blocks', normalized);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'structure:manage', request_key, 'exception.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'exception', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF target_shift IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.shifts x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_shift) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('exceptions:' || target_campus::text || ':' || exception_day::text, 0));
  IF EXISTS (SELECT 1 FROM public.calendar_exceptions x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus
             AND x.exception_date = exception_day AND x.shift_id IS NOT DISTINCT FROM target_shift) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date, kind, reason)
    VALUES (target_tenant, target_campus, target_shift, exception_day, exception_kind, btrim(exception_reason)) RETURNING id INTO new_id;
  INSERT INTO public.calendar_exception_blocks (tenant_id, campus_id, exception_id, starts_at, ends_at)
    SELECT target_tenant, target_campus, new_id, (v->>'start')::time, (v->>'end')::time FROM jsonb_array_elements(normalized) v;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'shiftId', target_shift, 'date', exception_day,
    'kind', exception_kind, 'reason', btrim(exception_reason), 'blocks', normalized);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'exception.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'exception', payload);
END $fn$;

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'create_campus_shift(text, uuid, uuid, text, text, text)',
    'create_schedule_block(text, uuid, uuid, uuid, integer, text, text, text)',
    'create_calendar_exception(text, uuid, uuid, uuid, date, text, text, jsonb, text)'] LOOP
    EXECUTE format('ALTER FUNCTION public.%s OWNER TO vinclea_structure', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, vinclea_runtime', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO vinclea_auth', f);
  END LOOP;
END $$;
COMMIT;
