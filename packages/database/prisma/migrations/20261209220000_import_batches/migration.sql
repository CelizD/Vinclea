BEGIN;
-- F09 slice 1 (RF-08.02, RF-08.03, RF-08.04, BR-24): import batches for the subject and teacher catalogs.
-- CANDIDATES pending owner approval: reuses `academic-planning:manage` (no new permission); CSV rows are parsed by
-- the API and validated again here; only creations (an existing code is a duplicate error, never an update);
-- 1..1000 rows per batch; a batch is previewed first, expires after 24 hours, and is applied atomically only if
-- it has no errors and the relevant catalog has not changed since the preview (fingerprint); at most 20 live previews
-- per institution; an identical file already applied is refused (retries never duplicate).
ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create', 'schedjob.create', 'schedjob.cancel', 'scheduleversion.create', 'scheduleversion.fork', 'scheduleversion.edit', 'scheduleversion.discard', 'schedule.publish', 'import.preview', 'import.confirm'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create', 'schedjob.create', 'schedjob.cancel', 'scheduleversion.create', 'scheduleversion.fork', 'scheduleversion.edit', 'scheduleversion.discard', 'schedule.publish', 'import.preview', 'import.confirm'));

CREATE TABLE public.import_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  kind text NOT NULL CHECK (kind IN ('subject', 'teacher')),
  status text NOT NULL DEFAULT 'previewed' CHECK (status IN ('previewed', 'applied')),
  content_hash text NOT NULL CHECK (content_hash ~ '^[0-9a-f]{64}$'),
  fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{32}$'),
  rows jsonb NOT NULL CHECK (jsonb_typeof(rows) = 'array' AND jsonb_array_length(rows) BETWEEN 1 AND 1000),
  errors jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(errors) = 'array' AND jsonb_array_length(errors) <= 200),
  total_rows integer NOT NULL CHECK (total_rows BETWEEN 1 AND 1000),
  error_count integer NOT NULL CHECK (error_count >= 0),
  created_count integer NOT NULL DEFAULT 0 CHECK (created_count >= 0),
  created_by uuid NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  expires_at timestamptz(3) NOT NULL,
  applied_by uuid,
  applied_at timestamptz(3),
  UNIQUE (tenant_id, id),
  CHECK ((status = 'applied') = (applied_at IS NOT NULL AND applied_by IS NOT NULL)),
  CHECK (status <> 'applied' OR (error_count = 0 AND created_count = total_rows))
);
CREATE UNIQUE INDEX import_batches_one_applied ON public.import_batches (tenant_id, kind, content_hash) WHERE status = 'applied';
CREATE INDEX import_batches_history_idx ON public.import_batches (tenant_id, created_at DESC);
ALTER TABLE public.import_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.import_batches FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.import_batches FROM PUBLIC;
GRANT SELECT, INSERT ON public.import_batches TO vinclea_structure;
GRANT UPDATE (status, created_count, applied_by, applied_at) ON public.import_batches TO vinclea_structure;
CREATE POLICY structure_read ON public.import_batches FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id());
CREATE POLICY structure_insert ON public.import_batches FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id());
CREATE POLICY structure_update ON public.import_batches FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id());

-- Rows and totals never change after the preview; an applied batch is final.
CREATE FUNCTION public.import_batch_guard() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog AS $fn$
BEGIN
  IF OLD.status = 'applied' THEN RAISE EXCEPTION 'applied import batch is immutable' USING ERRCODE = '55000'; END IF;
  IF NEW.status <> 'applied' THEN RAISE EXCEPTION 'import batch may only move to applied' USING ERRCODE = '55000'; END IF;
  RETURN NEW;
END $fn$;
CREATE TRIGGER import_batch_guard BEFORE UPDATE ON public.import_batches FOR EACH ROW EXECUTE FUNCTION public.import_batch_guard();

-- Digest of the codes that exist now: any concurrent change to the catalog changes it (BR-24).
CREATE FUNCTION public.import_fingerprint(target_tenant uuid, item_kind text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT md5(coalesce(string_agg(c.code, E'\n' ORDER BY c.code), '') || '|' || count(*)::text)
  FROM (SELECT s.code FROM public.academic_subjects s WHERE item_kind = 'subject' AND s.tenant_id = target_tenant
        UNION ALL SELECT t.code FROM public.academic_teachers t WHERE item_kind = 'teacher' AND t.tenant_id = target_tenant) c
$$;
ALTER FUNCTION public.import_fingerprint(uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.import_fingerprint(uuid, text) FROM PUBLIC, vinclea_runtime;

-- rows: [{line, code, name}]. Stores the batch even with errors so the user can read them; applies nothing.
CREATE FUNCTION public.preview_import_batch(session_digest text, target_tenant uuid, item_kind text, batch_rows jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; digest text; elem jsonb; ord integer; line_no integer; item_code text; item_name text;
  errs jsonb := '[]'::jsonb; err_count integer := 0; seen text[] := ARRAY[]::text[]; clean jsonb := '[]'::jsonb;
  new_id uuid; payload jsonb; live integer; existing boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR item_kind NOT IN ('subject', 'teacher')
    OR batch_rows IS NULL OR jsonb_typeof(batch_rows) <> 'array' OR jsonb_array_length(batch_rows) NOT BETWEEN 1 AND 1000
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  digest := encode(sha256(convert_to(item_kind || ':' || batch_rows::text, 'UTF8')), 'hex');
  doc := jsonb_build_object('kind', item_kind, 'hash', digest);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'import.preview', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'batch', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT count(*) INTO live FROM public.import_batches b WHERE b.tenant_id = target_tenant AND b.status = 'previewed' AND b.expires_at > now();
  IF live >= 20 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'limit_reached'); END IF;
  FOR elem, ord IN SELECT e.value, e.ordinality FROM jsonb_array_elements(batch_rows) WITH ORDINALITY e(value, ordinality) LOOP
    line_no := CASE WHEN jsonb_typeof(elem) = 'object' AND (elem->>'line') ~ '^[0-9]{1,7}$' THEN (elem->>'line')::integer ELSE ord END;
    IF jsonb_typeof(elem) <> 'object' THEN
      err_count := err_count + 1;
      IF err_count <= 200 THEN errs := errs || jsonb_build_object('row', line_no, 'field', 'row', 'code', 'invalid'); END IF;
      clean := clean || jsonb_build_object('line', line_no, 'code', '', 'name', '');
      CONTINUE;
    END IF;
    item_code := CASE WHEN jsonb_typeof(elem->'code') = 'string' THEN elem->>'code' END;
    item_name := CASE WHEN jsonb_typeof(elem->'name') = 'string' THEN elem->>'name' END;
    IF NOT public.structure_text_ok(item_code, 40) THEN
      err_count := err_count + 1;
      IF err_count <= 200 THEN errs := errs || jsonb_build_object('row', line_no, 'field', 'code', 'code', CASE WHEN item_code IS NULL OR btrim(item_code) = '' THEN 'required' ELSE 'invalid' END); END IF;
    ELSE
      item_code := btrim(item_code);
      IF item_code = ANY (seen) THEN
        err_count := err_count + 1;
        IF err_count <= 200 THEN errs := errs || jsonb_build_object('row', line_no, 'field', 'code', 'code', 'duplicate_in_file'); END IF;
      ELSE
        seen := seen || item_code;
        existing := CASE item_kind
          WHEN 'subject' THEN EXISTS (SELECT 1 FROM public.academic_subjects x WHERE x.tenant_id = target_tenant AND x.code = item_code)
          ELSE EXISTS (SELECT 1 FROM public.academic_teachers x WHERE x.tenant_id = target_tenant AND x.code = item_code) END;
        IF existing THEN
          err_count := err_count + 1;
          IF err_count <= 200 THEN errs := errs || jsonb_build_object('row', line_no, 'field', 'code', 'code', 'already_exists'); END IF;
        END IF;
      END IF;
    END IF;
    IF NOT public.structure_text_ok(item_name, 200) THEN
      err_count := err_count + 1;
      IF err_count <= 200 THEN errs := errs || jsonb_build_object('row', line_no, 'field', 'name', 'code', CASE WHEN item_name IS NULL OR btrim(item_name) = '' THEN 'required' ELSE 'invalid' END); END IF;
    END IF;
    clean := clean || jsonb_build_object('line', line_no, 'code', coalesce(btrim(item_code), ''), 'name', coalesce(btrim(item_name), ''));
  END LOOP;
  INSERT INTO public.import_batches (tenant_id, kind, content_hash, fingerprint, rows, errors, total_rows, error_count, created_by, expires_at)
    VALUES (target_tenant, item_kind, digest, public.import_fingerprint(target_tenant, item_kind), clean, errs, jsonb_array_length(clean), err_count,
            (begun->>'actor')::uuid, now() + interval '24 hours') RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'kind', item_kind, 'status', 'previewed', 'totalRows', jsonb_array_length(clean), 'errorCount', err_count,
    'errors', errs, 'canConfirm', err_count = 0);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'import.preview', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'batch', payload);
END $fn$;
ALTER FUNCTION public.preview_import_batch(text, uuid, text, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.preview_import_batch(text, uuid, text, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.preview_import_batch(text, uuid, text, jsonb, text) TO vinclea_auth;

-- Applies the whole batch or nothing. Outcomes: invalid (it has errors), not_found, conflict (already applied, expired or the
-- catalog changed since the preview: preview again), duplicate (an identical file was already applied).
CREATE FUNCTION public.confirm_import_batch(session_digest text, target_tenant uuid, target_batch uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; b public.import_batches%ROWTYPE; payload jsonb; n integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_batch IS NULL OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('batch', target_batch);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'import.confirm', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'batch', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO b FROM public.import_batches x WHERE x.tenant_id = target_tenant AND x.id = target_batch FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF b.status <> 'previewed' OR b.expires_at <= now() THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF b.error_count > 0 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  IF EXISTS (SELECT 1 FROM public.import_batches x WHERE x.tenant_id = target_tenant AND x.kind = b.kind AND x.content_hash = b.content_hash AND x.status = 'applied') THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  IF public.import_fingerprint(target_tenant, b.kind) <> b.fingerprint THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  BEGIN
    IF b.kind = 'subject' THEN
      INSERT INTO public.academic_subjects (tenant_id, code, name) SELECT target_tenant, r.value->>'code', r.value->>'name' FROM jsonb_array_elements(b.rows) r;
    ELSE
      INSERT INTO public.academic_teachers (tenant_id, code, name) SELECT target_tenant, r.value->>'code', r.value->>'name' FROM jsonb_array_elements(b.rows) r;
    END IF;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> b.total_rows THEN RAISE EXCEPTION 'import count mismatch' USING ERRCODE = 'P0001'; END IF;
  EXCEPTION WHEN unique_violation OR check_violation OR raise_exception THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict');
  END;
  UPDATE public.import_batches SET status = 'applied', created_count = n, applied_by = (begun->>'actor')::uuid, applied_at = now() WHERE tenant_id = target_tenant AND id = target_batch;
  payload := jsonb_build_object('id', b.id, 'kind', b.kind, 'status', 'applied', 'totalRows', b.total_rows, 'createdCount', n);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'import.confirm', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'batch', payload);
END $fn$;
ALTER FUNCTION public.confirm_import_batch(text, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.confirm_import_batch(text, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.confirm_import_batch(text, uuid, uuid, text) TO vinclea_auth;
-- The history never shows the rows' content beyond what the batch needs: totals, status and the errors with row and field (RF-08.04).
CREATE FUNCTION public.read_import_batches(session_digest text, target_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'kind', b.kind,
      'status', CASE WHEN b.status = 'previewed' AND b.expires_at <= now() THEN 'expired' ELSE b.status END,
      'totalRows', b.total_rows, 'errorCount', b.error_count, 'createdCount', b.created_count, 'errors', b.errors,
      'canConfirm', b.status = 'previewed' AND b.expires_at > now() AND b.error_count = 0,
      'createdAt', b.created_at, 'appliedAt', b.applied_at) ORDER BY b.created_at DESC), '[]'::jsonb) INTO result
    FROM (SELECT * FROM public.import_batches x WHERE x.tenant_id = target_tenant ORDER BY x.created_at DESC LIMIT 50) b;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'batches', result);
END $fn$;
ALTER FUNCTION public.read_import_batches(text, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_import_batches(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_import_batches(text, uuid) TO vinclea_auth;
-- F09 slice 3 (RF-09.02): occupancy and location of every space of the campus under the PUBLISHED version. The totals are computed from
-- the same assignments the schedule report lists, so they reconcile; drafts are never reported. Needs `schedule:view`.
CREATE FUNCTION public.read_space_occupancy(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb; ver public.schedule_versions%ROWTYPE;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'schedule:view') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT * INTO ver FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.period_id = target_period AND v.status = 'published';
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'occupancy', 'null'::jsonb); END IF;
  SELECT jsonb_build_object('versionId', ver.id, 'versionName', ver.name, 'publishedAt', ver.published_at,
    'spaces', coalesce(jsonb_agg(jsonb_build_object('spaceId', x.id, 'code', x.code, 'name', x.name, 'kind', x.kind, 'capacity', x.capacity, 'active', x.active,
        'buildingCode', x.building_code, 'buildingName', x.building_name, 'floorLevel', x.floor_level, 'sessions', x.sessions, 'minutes', x.minutes)
      ORDER BY x.building_code, x.floor_level, x.code), '[]'::jsonb),
    'totalSessions', coalesce(sum(x.sessions), 0), 'totalMinutes', coalesce(sum(x.minutes), 0),
    'assignmentsInVersion', (SELECT count(*) FROM public.schedule_assignments a WHERE a.tenant_id = ver.tenant_id AND a.version_id = ver.id),
    'spacesWithoutUse', count(*) FILTER (WHERE x.sessions = 0)) INTO result
  FROM (
    SELECT sp.id, sp.code, sp.name, sp.kind::text AS kind, sp.capacity, sp.active, b.code AS building_code, b.name AS building_name, f.level AS floor_level,
           count(a.id)::integer AS sessions, coalesce(sum(a.end_min - a.start_min), 0)::integer AS minutes
    FROM public.spaces sp
    JOIN public.floors f ON f.tenant_id = sp.tenant_id AND f.campus_id = sp.campus_id AND f.id = sp.floor_id
    JOIN public.buildings b ON b.tenant_id = f.tenant_id AND b.campus_id = f.campus_id AND b.id = f.building_id
    LEFT JOIN public.schedule_assignments a ON a.tenant_id = sp.tenant_id AND a.version_id = ver.id AND a.space_id = sp.id
    WHERE sp.tenant_id = target_tenant AND sp.campus_id = target_campus AND (sp.active OR a.id IS NOT NULL)
    GROUP BY sp.id, b.code, b.name, f.level
  ) x;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'occupancy', result);
END $fn$;
ALTER FUNCTION public.read_space_occupancy(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_space_occupancy(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_space_occupancy(text, uuid, uuid, uuid) TO vinclea_auth;
COMMIT;
