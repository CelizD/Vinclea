BEGIN;
-- F08 slices 1-3 (RF-06.01..06.04, RF-07.01, RF-07.02): schedule versions, manual editing with optimistic concurrency, publication.
-- CANDIDATES pending owner approval: permissions `scheduling:publish` and `schedule:view` (assigned to `institution-admin`; editing drafts
-- uses `scheduling:manage`). A draft is born from a COMPLETED, validated and not stale job, or forked from another version (max 20 drafts
-- per campus and period). Every edit carries the revision the client saw: a mismatch is a conflict, never a silent overwrite. The API
-- validates with the same independent validator as the engine and passes the verdict; the database also enforces what it can alone: the
-- revision, the draft status, exclusion of overlapping teachers, groups and spaces (GiST) and, for publication, that the number of
-- assignments equals the number of required sessions (no partial publication, BR-22), no newer snapshot exists and the period is not
-- archived. Published and superseded versions are immutable (triggers); one published version per campus and period (partial unique
-- index); publishing replaces the previous one in the same transaction; a locked assignment is not moved or removed (BR-09).
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'scheduling:publish') ON CONFLICT (key) DO NOTHING;
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'schedule:view') ON CONFLICT (key) DO NOTHING;
CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage', 'spaces:manage', 'scheduling:manage', 'scheduling:publish', 'schedule:view')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r JOIN public.permissions p ON p.key IN ('scheduling:publish', 'schedule:view')
  WHERE r.key = 'institution-admin' ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create', 'schedjob.create', 'schedjob.cancel', 'scheduleversion.create', 'scheduleversion.fork', 'scheduleversion.edit', 'scheduleversion.discard', 'schedule.publish'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active', 'schedsnap.create', 'schedjob.create', 'schedjob.cancel', 'scheduleversion.create', 'scheduleversion.fork', 'scheduleversion.edit', 'scheduleversion.discard', 'schedule.publish'));

CREATE TABLE public.schedule_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  snapshot_id uuid NOT NULL,
  parent_id uuid,
  source_job_id uuid,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 200),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'superseded', 'discarded')),
  revision integer NOT NULL DEFAULT 1 CHECK (revision >= 1),
  validation jsonb,
  created_by uuid NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  published_by uuid,
  published_at timestamptz(3),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, campus_id, id),
  FOREIGN KEY (tenant_id, campus_id) REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, period_id) REFERENCES public.academic_periods(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, snapshot_id) REFERENCES public.scheduling_snapshots(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, parent_id) REFERENCES public.schedule_versions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, source_job_id) REFERENCES public.scheduling_jobs(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CHECK ((status IN ('published', 'superseded')) = (published_at IS NOT NULL AND published_by IS NOT NULL))
);
CREATE UNIQUE INDEX schedule_versions_one_published ON public.schedule_versions (tenant_id, campus_id, period_id) WHERE status = 'published';
CREATE INDEX schedule_versions_lookup_idx ON public.schedule_versions (tenant_id, campus_id, period_id, created_at DESC);

CREATE TABLE public.schedule_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  version_id uuid NOT NULL,
  requirement_id text NOT NULL CHECK (length(requirement_id) BETWEEN 1 AND 200),
  occurrence integer NOT NULL CHECK (occurrence >= 0),
  subject_id uuid NOT NULL,
  teacher_id uuid NOT NULL,
  group_ids uuid[] NOT NULL CHECK (cardinality(group_ids) >= 1),
  block_ids text[] NOT NULL CHECK (cardinality(block_ids) >= 1),
  shift_id uuid NOT NULL,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  start_min integer NOT NULL CHECK (start_min >= 0),
  end_min integer NOT NULL CHECK (end_min <= 1440 AND end_min > start_min),
  space_id uuid NOT NULL,
  locked boolean NOT NULL DEFAULT false,
  UNIQUE (tenant_id, id),
  UNIQUE (version_id, requirement_id, occurrence),
  FOREIGN KEY (tenant_id, version_id) REFERENCES public.schedule_versions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, space_id) REFERENCES public.spaces(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, teacher_id) REFERENCES public.academic_teachers(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, subject_id) REFERENCES public.academic_subjects(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX schedule_assignments_version_idx ON public.schedule_assignments (tenant_id, version_id);

-- One row per occupied resource: the GiST exclusion is the database-level guard against double booking (half-open intervals, BR-05).
CREATE TABLE public.schedule_resource_slots (
  tenant_id uuid NOT NULL,
  version_id uuid NOT NULL,
  assignment_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('teacher', 'group', 'space')),
  resource_id uuid NOT NULL,
  span int4range NOT NULL CHECK (NOT isempty(span)),
  FOREIGN KEY (tenant_id, assignment_id) REFERENCES public.schedule_assignments(tenant_id, id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT schedule_resource_no_overlap EXCLUDE USING gist (version_id WITH =, kind WITH =, resource_id WITH =, span WITH &&)
);
CREATE INDEX schedule_resource_slots_assignment_idx ON public.schedule_resource_slots (tenant_id, assignment_id);

CREATE TABLE public.schedule_changes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  version_id uuid NOT NULL,
  revision integer NOT NULL,
  actor_user_id uuid NOT NULL,
  edits jsonb NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  UNIQUE (version_id, revision),
  FOREIGN KEY (tenant_id, version_id) REFERENCES public.schedule_versions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);

CREATE TABLE public.schedule_publications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  version_id uuid NOT NULL,
  published_by uuid NOT NULL,
  verdict jsonb NOT NULL,
  published_at timestamptz(3) NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, version_id),
  FOREIGN KEY (tenant_id, version_id) REFERENCES public.schedule_versions(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['schedule_versions', 'schedule_assignments', 'schedule_resource_slots', 'schedule_changes', 'schedule_publications'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;
GRANT SELECT, INSERT ON public.schedule_versions, public.schedule_assignments, public.schedule_resource_slots, public.schedule_changes, public.schedule_publications TO vinclea_structure;
GRANT UPDATE (status, revision, validation, published_by, published_at) ON public.schedule_versions TO vinclea_structure;
GRANT UPDATE (locked) ON public.schedule_assignments TO vinclea_structure;
GRANT DELETE ON public.schedule_assignments TO vinclea_structure;
CREATE POLICY structure_update ON public.schedule_versions FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id());
CREATE POLICY structure_update ON public.schedule_assignments FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id());
CREATE POLICY structure_delete ON public.schedule_assignments FOR DELETE TO vinclea_structure USING (tenant_id = public.current_tenant_id());
-- Slots are removed only by the cascade of their assignment (the referential action runs as the table owner).
GRANT DELETE ON public.schedule_resource_slots TO vinclea_structure;
CREATE POLICY structure_delete ON public.schedule_resource_slots FOR DELETE TO vinclea_structure USING (tenant_id = public.current_tenant_id());

-- Immutability. Rows of a version may change only while it is a draft; a version only moves draft -> published|discarded and
-- published -> superseded; superseded and discarded are final.
CREATE FUNCTION public.schedule_draft_only() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE current_status text;
BEGIN
  SELECT v.status INTO current_status FROM public.schedule_versions v WHERE v.tenant_id = coalesce(NEW.tenant_id, OLD.tenant_id) AND v.id = coalesce(NEW.version_id, OLD.version_id);
  IF current_status IS DISTINCT FROM 'draft' THEN RAISE EXCEPTION 'schedule version is not a draft' USING ERRCODE = 'check_violation'; END IF;
  RETURN coalesce(NEW, OLD);
END $$;
CREATE TRIGGER schedule_assignments_draft_only BEFORE INSERT OR UPDATE OR DELETE ON public.schedule_assignments FOR EACH ROW EXECUTE FUNCTION public.schedule_draft_only();
CREATE TRIGGER schedule_slots_draft_only BEFORE INSERT OR UPDATE OR DELETE ON public.schedule_resource_slots FOR EACH ROW EXECUTE FUNCTION public.schedule_draft_only();
CREATE FUNCTION public.schedule_version_guard() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
  IF OLD.status IN ('superseded', 'discarded') THEN RAISE EXCEPTION 'schedule version is final' USING ERRCODE = 'check_violation'; END IF;
  IF OLD.status = 'published' AND (NEW.status <> 'superseded' OR NEW.revision <> OLD.revision OR NEW.validation IS DISTINCT FROM OLD.validation) THEN
    RAISE EXCEPTION 'a published schedule version is immutable' USING ERRCODE = 'check_violation';
  END IF;
  IF OLD.status = 'draft' AND NEW.status NOT IN ('draft', 'published', 'discarded') THEN RAISE EXCEPTION 'invalid transition' USING ERRCODE = 'check_violation'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER schedule_versions_guard BEFORE UPDATE ON public.schedule_versions FOR EACH ROW EXECUTE FUNCTION public.schedule_version_guard();

-- Internal helpers (no grant). `schedule_add_slots` records the occupied resources of an assignment.
CREATE FUNCTION public.schedule_add_slots(a public.schedule_assignments) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE span int4range;
BEGIN
  span := int4range(a.weekday * 1440 + a.start_min, a.weekday * 1440 + a.end_min, '[)');
  INSERT INTO public.schedule_resource_slots (tenant_id, version_id, assignment_id, kind, resource_id, span) VALUES (a.tenant_id, a.version_id, a.id, 'teacher', a.teacher_id, span);
  INSERT INTO public.schedule_resource_slots (tenant_id, version_id, assignment_id, kind, resource_id, span) SELECT a.tenant_id, a.version_id, a.id, 'group', g, span FROM unnest(a.group_ids) g;
  INSERT INTO public.schedule_resource_slots (tenant_id, version_id, assignment_id, kind, resource_id, span) VALUES (a.tenant_id, a.version_id, a.id, 'space', a.space_id, span);
END $fn$;
ALTER FUNCTION public.schedule_add_slots(public.schedule_assignments) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.schedule_add_slots(public.schedule_assignments) FROM PUBLIC, vinclea_runtime;

-- Places one session of a requirement of the snapshot. Raises P0002 when the request does not match the snapshot.
CREATE FUNCTION public.schedule_place(target_tenant uuid, target_version uuid, doc jsonb, req_id text, occ integer, blocks jsonb, target_space uuid, lock_it boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE r jsonb; n integer; days integer; shifts integer; first_day integer; first_start integer; last_end integer; the_shift text; a public.schedule_assignments; version_campus uuid;
BEGIN
  SELECT e.value INTO r FROM jsonb_array_elements(doc->'requirements') e(value) WHERE e.value->>'id' = req_id;
  IF r IS NULL OR blocks IS NULL OR occ IS NULL OR occ < 0 OR occ >= (r->>'sessionsPerWeek')::integer OR jsonb_typeof(blocks) <> 'array'
    OR jsonb_array_length(blocks) <> (r->>'blocksPerSession')::integer THEN RAISE EXCEPTION 'does not match the snapshot' USING ERRCODE = 'P0002'; END IF;
  SELECT count(*), count(DISTINCT e.value->>'weekday'), count(DISTINCT e.value->>'shiftId'), min((e.value->>'weekday')::integer), min((e.value->>'start')::integer), max((e.value->>'end')::integer), min(e.value->>'shiftId')
    INTO n, days, shifts, first_day, first_start, last_end, the_shift
    FROM jsonb_array_elements(doc->'blocks') e(value) WHERE e.value->>'id' IN (SELECT jsonb_array_elements_text(blocks));
  IF n <> jsonb_array_length(blocks) OR days <> 1 OR shifts <> 1 THEN RAISE EXCEPTION 'blocks do not match the snapshot' USING ERRCODE = 'P0002'; END IF;
  SELECT v.campus_id INTO version_campus FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.id = target_version;
  IF NOT EXISTS (SELECT 1 FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = version_campus AND s.id = target_space) THEN RAISE EXCEPTION 'space outside the campus' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO public.schedule_assignments (tenant_id, version_id, requirement_id, occurrence, subject_id, teacher_id, group_ids, block_ids, shift_id, weekday, start_min, end_min, space_id, locked)
    VALUES (target_tenant, target_version, req_id, occ, (r->>'subjectId')::uuid, (r->>'teacherId')::uuid,
      ARRAY(SELECT jsonb_array_elements_text(r->'groupIds'))::uuid[], ARRAY(SELECT jsonb_array_elements_text(blocks)), the_shift::uuid, first_day, first_start, last_end, target_space, coalesce(lock_it, false))
    RETURNING * INTO a;
  PERFORM public.schedule_add_slots(a);
END $fn$;
ALTER FUNCTION public.schedule_place(uuid, uuid, jsonb, text, integer, jsonb, uuid, boolean) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.schedule_place(uuid, uuid, jsonb, text, integer, jsonb, uuid, boolean) FROM PUBLIC, vinclea_runtime;

-- Assignments with readable labels (codes only).
CREATE FUNCTION public.schedule_assignments_json(target_tenant uuid, target_version uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('requirementId', a.requirement_id, 'occurrence', a.occurrence, 'blockIds', to_jsonb(a.block_ids), 'spaceId', a.space_id, 'locked', a.locked,
      'weekday', a.weekday, 'start', a.start_min, 'end', a.end_min, 'shiftId', a.shift_id, 'subjectId', a.subject_id, 'teacherId', a.teacher_id, 'groupIds', to_jsonb(a.group_ids),
      'subject', (SELECT s.code FROM public.academic_subjects s WHERE s.tenant_id = a.tenant_id AND s.id = a.subject_id),
      'teacher', (SELECT t.code FROM public.academic_teachers t WHERE t.tenant_id = a.tenant_id AND t.id = a.teacher_id),
      'space', (SELECT sp.code FROM public.spaces sp WHERE sp.tenant_id = a.tenant_id AND sp.id = a.space_id),
      'groups', (SELECT coalesce(jsonb_agg(g.code ORDER BY g.code), '[]'::jsonb) FROM public.academic_groups g WHERE g.tenant_id = a.tenant_id AND g.id = ANY(a.group_ids)))
    ORDER BY a.weekday, a.start_min, a.requirement_id, a.occurrence), '[]'::jsonb)
  FROM public.schedule_assignments a WHERE a.tenant_id = target_tenant AND a.version_id = target_version
$fn$;
ALTER FUNCTION public.schedule_assignments_json(uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.schedule_assignments_json(uuid, uuid) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.create_schedule_version(session_digest text, target_tenant uuid, target_campus uuid, target_job uuid, version_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; j public.scheduling_jobs%ROWTYPE; snap jsonb; new_id uuid; p jsonb; failure text; drafts integer; period_status text; stale boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_job IS NULL OR NOT public.structure_text_ok(version_name, 200) OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('job', target_job, 'name', btrim(version_name));
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'scheduleversion.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'version', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO j FROM public.scheduling_jobs x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_job;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT st.status INTO period_status FROM public.academic_periods st WHERE st.tenant_id = target_tenant AND st.id = j.period_id;
  SELECT EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = target_tenant AND sn.id = j.snapshot_id WHERE n.tenant_id = target_tenant AND n.campus_id = j.campus_id AND n.period_id = j.period_id AND n.seq > sn.seq) INTO stale;
  IF j.job_status <> 'completed' OR j.validation->>'valid' IS DISTINCT FROM 'true' OR stale OR period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT count(*) INTO drafts FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = j.campus_id AND v.period_id = j.period_id AND v.status = 'draft';
  IF drafts >= 20 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'limit_reached'); END IF;
  SELECT s.document INTO snap FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.id = j.snapshot_id;
  BEGIN
    INSERT INTO public.schedule_versions (tenant_id, campus_id, period_id, snapshot_id, source_job_id, name, validation, created_by)
      VALUES (target_tenant, j.campus_id, j.period_id, j.snapshot_id, j.id, btrim(version_name), j.validation, (begun->>'actor')::uuid) RETURNING id INTO new_id;
    FOR p IN SELECT e.value FROM jsonb_array_elements(j.result->'placements') e(value) LOOP
      PERFORM public.schedule_place(target_tenant, new_id, snap, p->>'requirementId', (p->>'occurrence')::integer, p->'blockIds', (p->>'spaceId')::uuid,
        coalesce((SELECT (r.value->'assignedSpace'->>'locked')::boolean AND (r.value->'assignedSpace'->>'valid')::boolean AND r.value->'assignedSpace'->>'spaceId' = p->>'spaceId'
                  FROM jsonb_array_elements(snap->'requirements') r(value) WHERE r.value->>'id' = p->>'requirementId'), false));
    END LOOP;
  EXCEPTION WHEN exclusion_violation OR unique_violation OR foreign_key_violation OR invalid_text_representation OR sqlstate 'P0002' THEN failure := 'conflict';
  END;
  IF failure IS NOT NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) INTO payload FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.id = new_id;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'scheduleversion.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'version', payload);
END $fn$;
ALTER FUNCTION public.create_schedule_version(text, uuid, uuid, uuid, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_schedule_version(text, uuid, uuid, uuid, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_schedule_version(text, uuid, uuid, uuid, text, text) TO vinclea_auth;

CREATE FUNCTION public.fork_schedule_version(session_digest text, target_tenant uuid, target_campus uuid, source_version uuid, version_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; src public.schedule_versions%ROWTYPE; new_id uuid; a public.schedule_assignments; copy public.schedule_assignments; drafts integer; period_status text;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR source_version IS NULL OR NOT public.structure_text_ok(version_name, 200) OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('source', source_version, 'name', btrim(version_name));
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'scheduleversion.fork', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'version', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO src FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.id = source_version;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT st.status INTO period_status FROM public.academic_periods st WHERE st.tenant_id = target_tenant AND st.id = src.period_id;
  IF src.status = 'discarded' OR period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT count(*) INTO drafts FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = src.campus_id AND v.period_id = src.period_id AND v.status = 'draft';
  IF drafts >= 20 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'limit_reached'); END IF;
  INSERT INTO public.schedule_versions (tenant_id, campus_id, period_id, snapshot_id, parent_id, source_job_id, name, validation, created_by)
    VALUES (target_tenant, src.campus_id, src.period_id, src.snapshot_id, src.id, src.source_job_id, btrim(version_name), src.validation, (begun->>'actor')::uuid) RETURNING id INTO new_id;
  FOR a IN SELECT * FROM public.schedule_assignments x WHERE x.tenant_id = target_tenant AND x.version_id = src.id LOOP
    INSERT INTO public.schedule_assignments (tenant_id, version_id, requirement_id, occurrence, subject_id, teacher_id, group_ids, block_ids, shift_id, weekday, start_min, end_min, space_id, locked)
      VALUES (a.tenant_id, new_id, a.requirement_id, a.occurrence, a.subject_id, a.teacher_id, a.group_ids, a.block_ids, a.shift_id, a.weekday, a.start_min, a.end_min, a.space_id, a.locked) RETURNING * INTO copy;
    PERFORM public.schedule_add_slots(copy);
  END LOOP;
  SELECT jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) INTO payload FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.id = new_id;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'scheduleversion.fork', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'version', payload);
END $fn$;
ALTER FUNCTION public.fork_schedule_version(text, uuid, uuid, uuid, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.fork_schedule_version(text, uuid, uuid, uuid, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.fork_schedule_version(text, uuid, uuid, uuid, text, text) TO vinclea_auth;

CREATE FUNCTION public.edit_schedule_version(session_digest text, target_tenant uuid, target_campus uuid, target_version uuid, expected_revision integer, edits jsonb, verdict jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; ver public.schedule_versions%ROWTYPE; snap jsonb; e jsonb; cur public.schedule_assignments; kind text; failure text; new_revision integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_version IS NULL OR expected_revision IS NULL OR expected_revision < 1
    OR edits IS NULL OR jsonb_typeof(edits) <> 'array' OR jsonb_array_length(edits) NOT BETWEEN 1 AND 200 OR verdict IS NULL OR jsonb_typeof(verdict) <> 'object' OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('version', target_version, 'expectedRevision', expected_revision, 'edits', edits);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'scheduleversion.edit', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'version', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO ver FROM public.schedule_versions x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_version FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF ver.status <> 'draft' OR ver.revision <> expected_revision THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF verdict->>'valid' IS DISTINCT FROM 'true' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  SELECT s.document INTO snap FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.id = ver.snapshot_id;
  BEGIN
    FOR e IN SELECT x.value FROM jsonb_array_elements(edits) x(value) LOOP
      kind := e->>'op';
      IF kind IS NULL OR kind NOT IN ('place', 'move', 'remove', 'lock') THEN RAISE EXCEPTION 'invalid' USING ERRCODE = 'P0001'; END IF;
      IF kind <> 'place' THEN
        SELECT * INTO cur FROM public.schedule_assignments a WHERE a.tenant_id = target_tenant AND a.version_id = ver.id AND a.requirement_id = e->>'requirementId' AND a.occurrence = (e->>'occurrence')::integer;
        IF NOT FOUND THEN RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0001'; END IF;
      END IF;
      IF kind = 'place' THEN
        PERFORM public.schedule_place(target_tenant, ver.id, snap, e->>'requirementId', (e->>'occurrence')::integer, e->'blockIds', (e->>'spaceId')::uuid, false);
      ELSIF kind = 'lock' THEN
        IF jsonb_typeof(e->'locked') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'invalid' USING ERRCODE = 'P0001'; END IF;
        UPDATE public.schedule_assignments a SET locked = (e->>'locked')::boolean WHERE a.tenant_id = target_tenant AND a.id = cur.id;
      ELSE
        IF cur.locked THEN RAISE EXCEPTION 'conflict' USING ERRCODE = 'P0001'; END IF;
        DELETE FROM public.schedule_assignments a WHERE a.tenant_id = target_tenant AND a.id = cur.id;
        IF kind = 'move' THEN
          PERFORM public.schedule_place(target_tenant, ver.id, snap, cur.requirement_id, cur.occurrence, e->'blockIds', (e->>'spaceId')::uuid, false);
        END IF;
      END IF;
    END LOOP;
  EXCEPTION
    WHEN exclusion_violation THEN failure := 'overlap';
    WHEN unique_violation THEN failure := 'conflict';
    WHEN foreign_key_violation OR invalid_text_representation OR numeric_value_out_of_range OR sqlstate 'P0002' THEN failure := 'invalid';
    WHEN sqlstate 'P0001' THEN failure := SQLERRM;
  END;
  IF failure IS NOT NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', failure); END IF;
  new_revision := ver.revision + 1;
  UPDATE public.schedule_versions x SET revision = new_revision, validation = verdict WHERE x.tenant_id = target_tenant AND x.id = ver.id;
  INSERT INTO public.schedule_changes (tenant_id, version_id, revision, actor_user_id, edits) VALUES (target_tenant, ver.id, new_revision, (begun->>'actor')::uuid, edits);
  SELECT jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) INTO payload FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.id = target_version;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'scheduleversion.edit', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'version', payload);
END $fn$;
ALTER FUNCTION public.edit_schedule_version(text, uuid, uuid, uuid, integer, jsonb, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.edit_schedule_version(text, uuid, uuid, uuid, integer, jsonb, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.edit_schedule_version(text, uuid, uuid, uuid, integer, jsonb, jsonb, text) TO vinclea_auth;

CREATE FUNCTION public.discard_schedule_version(session_digest text, target_tenant uuid, target_campus uuid, target_version uuid, expected_revision integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; ver public.schedule_versions%ROWTYPE;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_version IS NULL OR expected_revision IS NULL OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('version', target_version, 'expectedRevision', expected_revision);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:manage', request_key, 'scheduleversion.discard', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'version', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO ver FROM public.schedule_versions x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_version FOR UPDATE;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF ver.status <> 'draft' OR ver.revision <> expected_revision THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  UPDATE public.schedule_versions x SET status = 'discarded' WHERE x.tenant_id = target_tenant AND x.id = ver.id;
  SELECT jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) INTO payload FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.id = target_version;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'scheduleversion.discard', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'version', payload);
END $fn$;
ALTER FUNCTION public.discard_schedule_version(text, uuid, uuid, uuid, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.discard_schedule_version(text, uuid, uuid, uuid, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.discard_schedule_version(text, uuid, uuid, uuid, integer, text) TO vinclea_auth;

CREATE FUNCTION public.publish_schedule_version(session_digest text, target_tenant uuid, target_campus uuid, target_version uuid, expected_revision integer, verdict jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; ver public.schedule_versions%ROWTYPE; snap jsonb; expected_sessions integer; placed integer; stale boolean; period_status text;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_version IS NULL OR expected_revision IS NULL OR verdict IS NULL OR jsonb_typeof(verdict) <> 'object'
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('version', target_version, 'expectedRevision', expected_revision);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'scheduling:publish', request_key, 'schedule.publish', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'version', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO ver FROM public.schedule_versions x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_version;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_tenant::text || ':' || ver.campus_id::text || ':' || ver.period_id::text || ':publish', 0));
  SELECT * INTO ver FROM public.schedule_versions x WHERE x.tenant_id = target_tenant AND x.id = target_version FOR UPDATE;
  IF ver.status <> 'draft' OR ver.revision <> expected_revision THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  -- BR-13 / BR-22: validation and completeness; the database re-counts instead of trusting the verdict alone.
  IF verdict->>'valid' IS DISTINCT FROM 'true' OR verdict->>'complete' IS DISTINCT FROM 'true' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  SELECT s.document INTO snap FROM public.scheduling_snapshots s WHERE s.tenant_id = target_tenant AND s.id = ver.snapshot_id;
  SELECT coalesce(sum((r.value->>'sessionsPerWeek')::integer), 0) INTO expected_sessions FROM jsonb_array_elements(snap->'requirements') r(value);
  SELECT count(*) INTO placed FROM public.schedule_assignments a WHERE a.tenant_id = target_tenant AND a.version_id = ver.id;
  IF jsonb_array_length(snap->'unscheduled') > 0 OR placed = 0 OR placed <> expected_sessions THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  SELECT EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = target_tenant AND sn.id = ver.snapshot_id WHERE n.tenant_id = target_tenant AND n.campus_id = ver.campus_id AND n.period_id = ver.period_id AND n.seq > sn.seq) INTO stale;
  SELECT st.status INTO period_status FROM public.academic_periods st WHERE st.tenant_id = target_tenant AND st.id = ver.period_id;
  IF stale OR period_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  UPDATE public.schedule_versions x SET status = 'superseded' WHERE x.tenant_id = target_tenant AND x.campus_id = ver.campus_id AND x.period_id = ver.period_id AND x.status = 'published';
  UPDATE public.schedule_versions x SET status = 'published', validation = verdict, published_by = (begun->>'actor')::uuid, published_at = now() WHERE x.tenant_id = target_tenant AND x.id = ver.id;
  INSERT INTO public.schedule_publications (tenant_id, campus_id, period_id, version_id, published_by, verdict) VALUES (target_tenant, ver.campus_id, ver.period_id, ver.id, (begun->>'actor')::uuid, verdict);
  SELECT jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) INTO payload FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.id = target_version;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'schedule.publish', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'version', payload);
END $fn$;
ALTER FUNCTION public.publish_schedule_version(text, uuid, uuid, uuid, integer, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.publish_schedule_version(text, uuid, uuid, uuid, integer, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.publish_schedule_version(text, uuid, uuid, uuid, integer, jsonb, text) TO vinclea_auth;

CREATE FUNCTION public.read_schedule_versions(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) ORDER BY v.created_at DESC, v.id), '[]'::jsonb) INTO result
    FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.period_id = target_period;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'versions', result);
END $fn$;
ALTER FUNCTION public.read_schedule_versions(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_schedule_versions(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_schedule_versions(text, uuid, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_schedule_version(session_digest text, target_tenant uuid, target_campus uuid, target_version uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_campus IS NULL OR target_version IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT jsonb_build_object('id', v.id, 'campusId', v.campus_id, 'periodId', v.period_id, 'snapshotId', v.snapshot_id, 'parentId', v.parent_id, 'sourceJobId', v.source_job_id, 'name', v.name, 'status', v.status, 'revision', v.revision,
      'validation', v.validation, 'createdAt', v.created_at, 'publishedAt', v.published_at,
      'assignments', (SELECT count(*) FROM public.schedule_assignments asg WHERE asg.tenant_id = v.tenant_id AND asg.version_id = v.id),
      'stale', EXISTS (SELECT 1 FROM public.scheduling_snapshots n JOIN public.scheduling_snapshots sn ON sn.tenant_id = v.tenant_id AND sn.id = v.snapshot_id WHERE n.tenant_id = v.tenant_id AND n.campus_id = v.campus_id AND n.period_id = v.period_id AND n.seq > sn.seq)) || jsonb_build_object('assignmentList', public.schedule_assignments_json(target_tenant, v.id),
      'blocks', (SELECT s.document->'blocks' FROM public.scheduling_snapshots s WHERE s.tenant_id = v.tenant_id AND s.id = v.snapshot_id),
      'spaces', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', sp.id, 'code', sp.code, 'kind', sp.kind, 'capacity', sp.capacity) ORDER BY sp.code), '[]'::jsonb) FROM public.spaces sp WHERE sp.tenant_id = v.tenant_id AND sp.campus_id = v.campus_id AND sp.active),
      'changes', (SELECT coalesce(jsonb_agg(jsonb_build_object('revision', c.revision, 'actorUserId', c.actor_user_id, 'at', c.created_at, 'edits', c.edits) ORDER BY c.revision DESC), '[]'::jsonb)
                  FROM (SELECT * FROM public.schedule_changes x WHERE x.tenant_id = v.tenant_id AND x.version_id = v.id ORDER BY x.revision DESC LIMIT 50) c)) INTO result
    FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.id = target_version;
  IF result IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'version', result);
END $fn$;
ALTER FUNCTION public.read_schedule_version(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_schedule_version(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_schedule_version(text, uuid, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_schedule_version_for_validation(session_digest text, target_tenant uuid, target_campus uuid, target_version uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_campus IS NULL OR target_version IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT jsonb_build_object('id', v.id, 'status', v.status, 'revision', v.revision, 'document', s.document,
      'placements', (SELECT coalesce(jsonb_agg(jsonb_build_object('requirementId', a.requirement_id, 'occurrence', a.occurrence, 'blockIds', to_jsonb(a.block_ids), 'spaceId', a.space_id, 'locked', a.locked)), '[]'::jsonb)
                     FROM public.schedule_assignments a WHERE a.tenant_id = v.tenant_id AND a.version_id = v.id)) INTO result
    FROM public.schedule_versions v JOIN public.scheduling_snapshots s ON s.tenant_id = v.tenant_id AND s.id = v.snapshot_id
    WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.id = target_version;
  IF result IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'work', result);
END $fn$;
ALTER FUNCTION public.read_schedule_version_for_validation(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_schedule_version_for_validation(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_schedule_version_for_validation(text, uuid, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.compare_schedule_versions(session_digest text, target_tenant uuid, target_campus uuid, base_version uuid, other_version uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_campus IS NULL OR base_version IS NULL OR other_version IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'scheduling:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  IF (SELECT count(*) FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.id IN (base_version, other_version)) < (CASE WHEN base_version = other_version THEN 1 ELSE 2 END) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  WITH a AS (SELECT * FROM public.schedule_assignments x WHERE x.tenant_id = target_tenant AND x.version_id = base_version),
       b AS (SELECT * FROM public.schedule_assignments x WHERE x.tenant_id = target_tenant AND x.version_id = other_version)
  SELECT jsonb_build_object(
      'added', (SELECT coalesce(jsonb_agg(jsonb_build_object('requirementId', b.requirement_id, 'occurrence', b.occurrence, 'weekday', b.weekday, 'start', b.start_min, 'spaceId', b.space_id) ORDER BY b.requirement_id, b.occurrence), '[]'::jsonb)
                FROM b WHERE NOT EXISTS (SELECT 1 FROM a WHERE a.requirement_id = b.requirement_id AND a.occurrence = b.occurrence)),
      'removed', (SELECT coalesce(jsonb_agg(jsonb_build_object('requirementId', a.requirement_id, 'occurrence', a.occurrence, 'weekday', a.weekday, 'start', a.start_min, 'spaceId', a.space_id) ORDER BY a.requirement_id, a.occurrence), '[]'::jsonb)
                FROM a WHERE NOT EXISTS (SELECT 1 FROM b WHERE a.requirement_id = b.requirement_id AND a.occurrence = b.occurrence)),
      'changed', (SELECT coalesce(jsonb_agg(jsonb_build_object('requirementId', a.requirement_id, 'occurrence', a.occurrence,
                   'from', jsonb_build_object('weekday', a.weekday, 'start', a.start_min, 'spaceId', a.space_id), 'to', jsonb_build_object('weekday', b.weekday, 'start', b.start_min, 'spaceId', b.space_id)) ORDER BY a.requirement_id, a.occurrence), '[]'::jsonb)
                FROM a JOIN b ON a.requirement_id = b.requirement_id AND a.occurrence = b.occurrence
                WHERE (a.weekday, a.start_min, a.space_id) IS DISTINCT FROM (b.weekday, b.start_min, b.space_id)),
      'unchanged', (SELECT count(*) FROM a JOIN b ON a.requirement_id = b.requirement_id AND a.occurrence = b.occurrence WHERE (a.weekday, a.start_min, a.space_id) IS NOT DISTINCT FROM (b.weekday, b.start_min, b.space_id))) INTO result;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'comparison', result);
END $fn$;
ALTER FUNCTION public.compare_schedule_versions(text, uuid, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.compare_schedule_versions(text, uuid, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.compare_schedule_versions(text, uuid, uuid, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_published_schedule(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid, filter_group uuid, filter_teacher uuid, filter_space uuid, filter_shift uuid, filter_program uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'schedule:view') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT jsonb_build_object('id', v.id, 'name', v.name, 'publishedAt', v.published_at, 'revision', v.revision,
      'blocks', (SELECT s.document->'blocks' FROM public.scheduling_snapshots s WHERE s.tenant_id = v.tenant_id AND s.id = v.snapshot_id),
      'assignments', (SELECT coalesce(jsonb_agg(j.value ORDER BY (j.value->>'weekday')::int, (j.value->>'start')::int, j.value->>'requirementId'), '[]'::jsonb)
         FROM jsonb_array_elements(public.schedule_assignments_json(v.tenant_id, v.id)) j(value)
         WHERE (filter_group IS NULL OR j.value->'groupIds' ? filter_group::text)
           AND (filter_teacher IS NULL OR j.value->>'teacherId' = filter_teacher::text)
           AND (filter_space IS NULL OR j.value->>'spaceId' = filter_space::text)
           AND (filter_shift IS NULL OR j.value->>'shiftId' = filter_shift::text)
           AND (filter_program IS NULL OR EXISTS (SELECT 1 FROM public.academic_groups g JOIN public.academic_grades gr ON gr.tenant_id = g.tenant_id AND gr.id = g.grade_id
                 WHERE g.tenant_id = v.tenant_id AND j.value->'groupIds' ? g.id::text AND gr.program_id = filter_program)))) INTO result
    FROM public.schedule_versions v WHERE v.tenant_id = target_tenant AND v.campus_id = target_campus AND v.period_id = target_period AND v.status = 'published';
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'published', result);
END $fn$;
ALTER FUNCTION public.read_published_schedule(text, uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_published_schedule(text, uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_published_schedule(text, uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid) TO vinclea_auth;



-- The scope tells the screens who may edit, publish and consult.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_my_structure_scope';
  patched := replace(def, '''campuses'', coalesce((',
    '''canPublish'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''scheduling:publish''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''canViewSchedule'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''schedule:view''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce((');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'scope patch 1 did not apply'; END IF;
  def := patched;
  patched := replace(def, 'OR (entry->>''canSchedule'')::boolean;', 'OR (entry->>''canSchedule'')::boolean OR (entry->>''canPublish'')::boolean OR (entry->>''canViewSchedule'')::boolean;');
  IF patched = def THEN RAISE EXCEPTION 'scope patch 2 did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
