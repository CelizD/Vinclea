BEGIN;
-- F07 slice 1 (RF-05.01, RF-05.06): versioned, hashed input snapshot of a campus and period for the scheduling engine.
-- CANDIDATES pending owner approval: permission `scheduling:manage` (institution-wide, assigned to `institution-admin`; the
-- campus grant is also required); the snapshot is a JSON document (schemaVersion 1) with times normalized to minutes of the
-- institution's local day, built ONLY from active data: blocks of active shifts, active groups, requirements with an active
-- assignment (the rest are listed in `unscheduled`, never silently dropped), teacher and space weekly windows, usage rules and
-- space assignments. A dated reservation or block removes its weekly slot from the space for the whole period (conservative
-- reading of a recurring pattern); a partial reservation reduces the seats of that slot. Dated exceptions (calendar and teacher)
-- are NOT resolved in v1: they are counted in `unsupported` so the engine can say so (BR-23 honest states). Groups have no shift
-- of their own in the model: every active shift is a candidate. The hash is the SHA-256 of the document text; an identical
-- document is stored once per campus and period.
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'scheduling:manage') ON CONFLICT (key) DO NOTHING;
CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage', 'spaces:manage', 'scheduling:manage')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r JOIN public.permissions p ON p.key = 'scheduling:manage'
  WHERE r.key = 'institution-admin' ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create'));

CREATE TABLE public.scheduling_snapshots (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seq bigint GENERATED ALWAYS AS IDENTITY,
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  schema_version integer NOT NULL CHECK (schema_version >= 1),
  content_hash text NOT NULL CHECK (content_hash ~ '^[0-9a-f]{64}$'),
  document jsonb NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, campus_id, period_id, content_hash),
  FOREIGN KEY (tenant_id, campus_id) REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, period_id) REFERENCES public.academic_periods(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX scheduling_snapshots_lookup_idx ON public.scheduling_snapshots (tenant_id, campus_id, period_id, created_at DESC);
ALTER TABLE public.scheduling_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scheduling_snapshots FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.scheduling_snapshots FROM PUBLIC;
GRANT SELECT, INSERT ON public.scheduling_snapshots TO vinclea_structure;
CREATE POLICY structure_read ON public.scheduling_snapshots FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id());
CREATE POLICY structure_insert ON public.scheduling_snapshots FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id());
-- A snapshot is immutable evidence: no update, no delete for any role.

-- The snapshot needs only the timezone of the current institution.
GRANT SELECT (id, timezone) ON public.tenants TO vinclea_structure;
CREATE POLICY structure_tenant_timezone ON public.tenants FOR SELECT TO vinclea_structure USING (id = public.current_tenant_id());

-- Internal: the document. The caller sets the tenant and has authorized the actor.
CREATE FUNCTION public.scheduling_snapshot_document(target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE tz text; p_start date; p_end date; doc jsonb;
BEGIN
  SELECT t.timezone INTO tz FROM public.tenants t WHERE t.id = target_tenant;
  SELECT p.start_date, p.end_date INTO p_start, p_end FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period;
  SELECT jsonb_build_object(
    'schemaVersion', 1, 'tenantId', target_tenant, 'campusId', target_campus, 'periodId', target_period, 'timezone', tz,
    'blocks', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'shiftId', b.shift_id, 'weekday', b.weekday,
        'start', (EXTRACT(EPOCH FROM b.starts_at) / 60)::integer, 'end', (EXTRACT(EPOCH FROM b.ends_at) / 60)::integer) ORDER BY b.weekday, b.starts_at, b.id)
      FROM public.schedule_blocks b JOIN public.shifts s ON s.tenant_id = b.tenant_id AND s.campus_id = b.campus_id AND s.id = b.shift_id AND s.active
      WHERE b.tenant_id = target_tenant AND b.campus_id = target_campus), '[]'::jsonb),
    'groups', coalesce((SELECT jsonb_agg(jsonb_build_object('id', g.id, 'code', g.code, 'size', g.size, 'requiresAccessible', coalesce(n.requires_accessible, false)) ORDER BY g.id)
      FROM public.academic_groups g LEFT JOIN public.group_space_needs n ON n.tenant_id = g.tenant_id AND n.group_id = g.id
      WHERE g.tenant_id = target_tenant AND g.campus_id = target_campus AND g.period_id = target_period AND g.active), '[]'::jsonb),
    'teachers', coalesce((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'code', t.code,
        'windows', coalesce((SELECT jsonb_agg(jsonb_build_object('weekday', w.weekday, 'start', (EXTRACT(EPOCH FROM w.starts_at) / 60)::integer, 'end', (EXTRACT(EPOCH FROM w.ends_at) / 60)::integer) ORDER BY w.weekday, w.starts_at)
          FROM public.teacher_availability_windows w WHERE w.tenant_id = t.tenant_id AND w.teacher_id = t.id AND w.period_id = target_period AND w.active), '[]'::jsonb)) ORDER BY t.id)
      FROM public.academic_teachers t WHERE t.tenant_id = target_tenant AND t.active), '[]'::jsonb),
    'spaces', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'kind', s.kind, 'capacity', s.capacity, 'accessible', s.accessible, 'floorLevel', f.level,
        'equipment', coalesce((SELECT jsonb_object_agg(q.equipment_id::text, q.quantity) FROM public.space_equipment q WHERE q.tenant_id = s.tenant_id AND q.space_id = s.id AND q.quantity > 0), '{}'::jsonb),
        'windows', coalesce((SELECT jsonb_agg(jsonb_build_object('weekday', w.weekday, 'start', (EXTRACT(EPOCH FROM w.starts_at) / 60)::integer, 'end', (EXTRACT(EPOCH FROM w.ends_at) / 60)::integer) ORDER BY w.weekday, w.starts_at)
          FROM public.space_availability_windows w WHERE w.tenant_id = s.tenant_id AND w.space_id = s.id AND w.active), '[]'::jsonb)) ORDER BY s.id)
      FROM public.spaces s JOIN public.floors f ON f.tenant_id = s.tenant_id AND f.campus_id = s.campus_id AND f.id = s.floor_id
      WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.active), '[]'::jsonb),
    'reserved', coalesce((SELECT jsonb_agg(jsonb_build_object('spaceId', x.space_id, 'weekday', x.wd, 'start', x.s_min, 'end', x.e_min, 'seats', x.seats) ORDER BY x.space_id, x.wd, x.s_min, x.e_min, x.seats NULLS FIRST)
      FROM (SELECT DISTINCT r.space_id, EXTRACT(ISODOW FROM d.day)::integer AS wd, r.seats,
              floor(EXTRACT(EPOCH FROM (greatest(r.starts_at AT TIME ZONE tz, d.day::timestamp) - d.day::timestamp)) / 60)::integer AS s_min,
              ceil(EXTRACT(EPOCH FROM (least(r.ends_at AT TIME ZONE tz, (d.day + 1)::timestamp) - d.day::timestamp)) / 60)::integer AS e_min
            FROM public.space_reservations r
            CROSS JOIN LATERAL (SELECT g::date AS day FROM generate_series((r.starts_at AT TIME ZONE tz)::date, least(((r.ends_at AT TIME ZONE tz) - interval '1 millisecond')::date, (r.starts_at AT TIME ZONE tz)::date + 400), interval '1 day') g) d
            JOIN public.spaces s ON s.tenant_id = r.tenant_id AND s.campus_id = r.campus_id AND s.id = r.space_id AND s.active
            WHERE r.tenant_id = target_tenant AND r.campus_id = target_campus AND r.cancelled_at IS NULL AND d.day BETWEEN p_start AND p_end) x
      WHERE x.s_min < x.e_min), '[]'::jsonb),
    'requirements', coalesce((SELECT jsonb_agg(jsonb_build_object('id', q.req_id, 'kind', q.kind, 'jointSessionId', q.jid, 'subjectId', q.subject_id, 'teacherId', q.teacher_id,
        'groupIds', q.gids, 'occupants', q.occupants, 'sessionsPerWeek', q.spw, 'blocksPerSession', q.cb, 'minutesPerBlock', q.sm,
        'rule', q.rule, 'assignedSpace', q.assigned) ORDER BY q.req_id)
      FROM (
        SELECT CASE WHEN r.jid IS NULL THEN min(r.gid::text) || ':' || r.subject_id::text ELSE 'J:' || r.jid::text || ':' || r.subject_id::text END AS req_id,
          CASE WHEN r.jid IS NULL THEN 'single' ELSE 'joint' END AS kind, r.jid, r.subject_id, r.teacher_id,
          jsonb_agg(r.gid ORDER BY r.gid) AS gids, sum(r.size)::integer AS occupants, max(r.spw)::integer AS spw, max(r.cb)::integer AS cb, max(r.sm)::integer AS sm,
          (SELECT jsonb_build_object('kind', cr.space_kind, 'preferredFloor', cr.preferred_floor,
              'equipment', coalesce((SELECT jsonb_object_agg(e.equipment_id::text, e.quantity) FROM public.space_rule_equipment e WHERE e.tenant_id = cr.tenant_id AND e.rule_id = cr.id), '{}'::jsonb))
             FROM public.academic_groups g0 JOIN public.curriculum_entries ce ON ce.tenant_id = g0.tenant_id AND ce.grade_id = g0.grade_id AND ce.subject_id = r.subject_id AND ce.active
             JOIN public.curriculum_space_rules cr ON cr.tenant_id = ce.tenant_id AND cr.entry_id = ce.id
             WHERE g0.tenant_id = target_tenant AND g0.id = min(r.gid::text)::uuid) AS rule,
          (SELECT jsonb_build_object('spaceId', a.space_id, 'locked', a.locked, 'valid', jsonb_array_length(public.space_fit_issues(a.tenant_id, a.campus_id, a.group_id, a.subject_id, a.space_id)) = 0)
             FROM public.space_assignments a WHERE a.tenant_id = target_tenant AND a.group_id = min(r.gid::text)::uuid AND a.subject_id = r.subject_id AND a.active) AS assigned
        FROM public.session_requirement_rows(target_tenant, target_campus, target_period) r WHERE r.teacher_id IS NOT NULL
        GROUP BY r.jid, r.subject_id, r.teacher_id, CASE WHEN r.jid IS NULL THEN r.gid END) q), '[]'::jsonb),
    'unscheduled', coalesce((SELECT jsonb_agg(jsonb_build_object('groupId', r.gid, 'subjectId', r.subject_id, 'reason', 'unassigned') ORDER BY r.gid, r.subject_id)
      FROM public.session_requirement_rows(target_tenant, target_campus, target_period) r WHERE r.teacher_id IS NULL), '[]'::jsonb),
    'unsupported', jsonb_build_object(
      'calendarExceptions', (SELECT count(*) FROM public.calendar_exceptions e WHERE e.tenant_id = target_tenant AND e.campus_id = target_campus AND e.exception_date BETWEEN p_start AND p_end),
      'teacherExceptions', (SELECT count(*) FROM public.teacher_availability_exceptions e WHERE e.tenant_id = target_tenant AND e.period_id = target_period AND e.active))
  ) INTO doc;
  RETURN doc;
END $fn$;
ALTER FUNCTION public.scheduling_snapshot_document(uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.scheduling_snapshot_document(uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.create_scheduling_snapshot(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; snapshot_doc jsonb; digest text; new_id uuid; period_ok boolean; ctx jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('campus', target_campus, 'period', target_period);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'schedsnap.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'snapshot', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT true INTO period_ok FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period;
  IF period_ok IS NULL OR NOT EXISTS (SELECT 1 FROM public.campuses c WHERE c.tenant_id = target_tenant AND c.id = target_campus) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  snapshot_doc := public.scheduling_snapshot_document(target_tenant, target_campus, target_period);
  digest := encode(sha256(convert_to(snapshot_doc::text, 'UTF8')), 'hex');
  SELECT s.id INTO new_id FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.period_id = target_period AND s.content_hash = digest;
  IF new_id IS NULL THEN
    INSERT INTO public.scheduling_snapshots (tenant_id, campus_id, period_id, schema_version, content_hash, document, created_by)
      VALUES (target_tenant, target_campus, target_period, 1, digest, snapshot_doc, (begun->>'actor')::uuid) RETURNING id INTO new_id;
  END IF;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'periodId', target_period, 'schemaVersion', 1, 'contentHash', digest,
    'requirements', jsonb_array_length(snapshot_doc->'requirements'), 'unscheduled', jsonb_array_length(snapshot_doc->'unscheduled'), 'unsupported', snapshot_doc->'unsupported');
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'schedsnap.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'snapshot', payload);
END $fn$;
ALTER FUNCTION public.create_scheduling_snapshot(text, uuid, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_scheduling_snapshot(text, uuid, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_scheduling_snapshot(text, uuid, uuid, uuid, text) TO vinclea_auth;

-- Reads: the list (summaries) and one full document.
CREATE FUNCTION public.read_scheduling_snapshots(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'contentHash', s.content_hash, 'schemaVersion', s.schema_version, 'createdAt', s.created_at,
      'requirements', jsonb_array_length(s.document->'requirements'), 'unscheduled', jsonb_array_length(s.document->'unscheduled'), 'unsupported', s.document->'unsupported') ORDER BY s.seq DESC), '[]'::jsonb) INTO result
    FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.period_id = target_period;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'snapshots', result);
END $fn$;
ALTER FUNCTION public.read_scheduling_snapshots(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_scheduling_snapshots(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_scheduling_snapshots(text, uuid, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_scheduling_snapshot(session_digest text, target_tenant uuid, target_campus uuid, target_snapshot uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_snapshot IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT jsonb_build_object('id', s.id, 'contentHash', s.content_hash, 'document', s.document) INTO result
    FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_snapshot;
  IF result IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'snapshot', result);
END $fn$;
ALTER FUNCTION public.read_scheduling_snapshot(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_scheduling_snapshot(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_scheduling_snapshot(text, uuid, uuid, uuid) TO vinclea_auth;

-- The scope tells the screens who may schedule.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_my_structure_scope';
  patched := replace(def, '''campuses'', coalesce((',
    '''canSchedule'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''scheduling:manage''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce((');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'scope patch 1 did not apply'; END IF;
  def := patched;
  patched := replace(def, 'OR (entry->>''canSpaces'')::boolean;', 'OR (entry->>''canSpaces'')::boolean OR (entry->>''canSchedule'')::boolean;');
  IF patched = def THEN RAISE EXCEPTION 'scope patch 2 did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
