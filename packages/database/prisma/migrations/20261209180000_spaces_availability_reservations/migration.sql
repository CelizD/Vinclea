BEGIN;
-- F06 (RF-04.01 a RF-04.04, BR-05, BR-07, BR-08, BR-09, BR-10): spaces, equipment, availability, reservations and blocks,
-- usage rules and manual laboratory assignment. CANDIDATES pending owner approval:
--  * permission `spaces:manage` (institution-wide, assigned to `institution-admin`); every campus-scoped operation also needs the campus grant;
--  * equipment is an institution catalog (code, name; deactivated, never deleted) with a quantity per space (0 = none);
--  * `spaces.accessible` is a plain indicator; groups only carry `requires_accessible` (no diagnosis, no personal data, BR-08);
--  * a space without declared weekly windows is NOT considered available (honest states, like teachers);
--  * reservations and blocks are half-open intervals that exclude each other per space (BR-05); a PARTIAL reservation (seats) is allowed
--    only in LABORATORY spaces, excludes full reservations/blocks and the total of overlapping partial seats cannot exceed the capacity
--    (conservative sum, not peak concurrency); its exact meaning for Informatica is pending (BR-09);
--  * a usage rule per curriculum entry fixes the space kind and required equipment (mandatory) and a preferred floor (preference only, BR-10);
--  * a manual assignment is rejected when the space is inactive, too small, of another kind, lacks equipment or is not accessible when the group
--    requires it (BR-07/BR-08); later changes make an assignment INVALID and the plan report lists it instead of hiding it; a LOCKED
--    assignment cannot be replaced, deactivated or left on a deactivated space (BR-09, conflict);
--  * periods that are ARCHIVED accept no new assignment (BR-02); records are deactivated, never deleted (BR-03).
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'spaces:manage') ON CONFLICT (key) DO NOTHING;
CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage', 'spaces:manage')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r JOIN public.permissions p ON p.key = 'spaces:manage'
  WHERE r.key = 'institution-admin' ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create', 'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update', 'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status', 'group.create', 'group.update', 'group.set_active', 'curriculum.set', 'curriculum.set_active', 'assignment.set', 'assignment.set_active', 'joint.create', 'joint.set_active', 'availability.window', 'availability.exception', 'availability.set_active', 'curriculum.blocks', 'space.create', 'space.update', 'space.set_active', 'equipment.create', 'equipment.set_active', 'space.equipment', 'space.window', 'space.window_active', 'reservation.create', 'reservation.cancel', 'spacerule.set', 'groupneed.set', 'spaceassign.set', 'spaceassign.lock', 'spaceassign.set_active'));

-- Existing tables: the structure role can now manage them through the functions below.
ALTER TABLE public.spaces ADD COLUMN accessible boolean NOT NULL DEFAULT false;
ALTER TABLE public.spaces ADD CONSTRAINT spaces_tenant_id_id_key UNIQUE (tenant_id, id);
ALTER TABLE public.space_reservations ADD COLUMN kind text NOT NULL DEFAULT 'RESERVATION' CHECK (kind IN ('RESERVATION', 'BLOCK'));
ALTER TABLE public.space_reservations ADD COLUMN seats integer CHECK (seats IS NULL OR seats > 0);
ALTER TABLE public.space_reservations ADD CONSTRAINT space_reservations_block_is_full CHECK (kind = 'RESERVATION' OR seats IS NULL);
ALTER TABLE public.space_reservations DROP CONSTRAINT space_reservations_no_overlap;
ALTER TABLE public.space_reservations ADD CONSTRAINT space_reservations_no_overlap EXCLUDE USING gist (
  tenant_id WITH =, campus_id WITH =, space_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&
) WHERE (cancelled_at IS NULL AND seats IS NULL);
GRANT SELECT, INSERT ON public.spaces, public.space_reservations TO vinclea_structure;
GRANT UPDATE (name, kind, capacity, accessible, active) ON public.spaces TO vinclea_structure;
GRANT UPDATE (cancelled_at) ON public.space_reservations TO vinclea_structure;

CREATE TABLE public.equipment_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, code)
);
CREATE TABLE public.space_equipment (
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  space_id uuid NOT NULL,
  equipment_id uuid NOT NULL,
  quantity integer NOT NULL CHECK (quantity BETWEEN 0 AND 10000),
  PRIMARY KEY (tenant_id, space_id, equipment_id),
  FOREIGN KEY (tenant_id, campus_id, space_id) REFERENCES public.spaces(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, equipment_id) REFERENCES public.equipment_types(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.space_availability_windows (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  space_id uuid NOT NULL,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  starts_at time(0) NOT NULL,
  ends_at time(0) NOT NULL,
  active boolean NOT NULL DEFAULT true,
  CHECK (starts_at < ends_at),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, campus_id, space_id) REFERENCES public.spaces(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT space_windows_no_overlap EXCLUDE USING gist (
    tenant_id WITH =, space_id WITH =, weekday WITH =,
    int4range(EXTRACT(EPOCH FROM starts_at)::integer, EXTRACT(EPOCH FROM ends_at)::integer, '[)') WITH &&
  ) WHERE (active)
);
CREATE INDEX space_windows_lookup_idx ON public.space_availability_windows (tenant_id, campus_id, space_id);
CREATE TABLE public.curriculum_space_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  entry_id uuid NOT NULL,
  space_kind public."SpaceKind" NOT NULL,
  preferred_floor smallint CHECK (preferred_floor IS NULL OR preferred_floor BETWEEN -10 AND 200),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, entry_id),
  FOREIGN KEY (tenant_id, entry_id) REFERENCES public.curriculum_entries(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.space_rule_equipment (
  tenant_id uuid NOT NULL,
  rule_id uuid NOT NULL,
  equipment_id uuid NOT NULL,
  quantity integer NOT NULL CHECK (quantity BETWEEN 1 AND 10000),
  PRIMARY KEY (tenant_id, rule_id, equipment_id),
  FOREIGN KEY (tenant_id, rule_id) REFERENCES public.curriculum_space_rules(tenant_id, id) ON DELETE CASCADE ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, equipment_id) REFERENCES public.equipment_types(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.group_space_needs (
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  group_id uuid NOT NULL,
  requires_accessible boolean NOT NULL,
  PRIMARY KEY (tenant_id, group_id),
  FOREIGN KEY (tenant_id, campus_id, period_id, group_id) REFERENCES public.academic_groups(tenant_id, campus_id, period_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.space_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  period_id uuid NOT NULL,
  group_id uuid NOT NULL,
  subject_id uuid NOT NULL,
  space_id uuid NOT NULL,
  locked boolean NOT NULL DEFAULT false,
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, group_id, subject_id),
  FOREIGN KEY (tenant_id, campus_id, period_id, group_id) REFERENCES public.academic_groups(tenant_id, campus_id, period_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, subject_id) REFERENCES public.academic_subjects(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, campus_id, space_id) REFERENCES public.spaces(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX space_assignments_lookup_idx ON public.space_assignments (tenant_id, campus_id, period_id);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['equipment_types','space_equipment','space_availability_windows','curriculum_space_rules','space_rule_equipment','group_space_needs','space_assignments'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO vinclea_structure', t);
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['spaces','space_reservations'] LOOP
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;
GRANT UPDATE (active) ON public.equipment_types, public.space_availability_windows, public.space_assignments TO vinclea_structure;
GRANT UPDATE (quantity) ON public.space_equipment TO vinclea_structure;
GRANT UPDATE (space_kind, preferred_floor) ON public.curriculum_space_rules TO vinclea_structure;
GRANT UPDATE (requires_accessible) ON public.group_space_needs TO vinclea_structure;
GRANT UPDATE (space_id, locked) ON public.space_assignments TO vinclea_structure;
GRANT DELETE ON public.space_rule_equipment TO vinclea_structure;
CREATE POLICY structure_delete ON public.space_rule_equipment FOR DELETE TO vinclea_structure USING (tenant_id = public.current_tenant_id());

-- Reservations: partial (seats) reservations coexist up to the laboratory capacity and exclude full reservations/blocks (and vice versa).
CREATE FUNCTION public.space_reservation_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE cap integer; kind_of public."SpaceKind"; used integer;
BEGIN
  IF NEW.cancelled_at IS NOT NULL THEN RETURN NEW; END IF;
  SELECT s.capacity, s.kind INTO cap, kind_of FROM public.spaces s WHERE s.tenant_id = NEW.tenant_id AND s.campus_id = NEW.campus_id AND s.id = NEW.space_id;
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.tenant_id::text || ':reservation:' || NEW.space_id::text, 0));
  IF NEW.seats IS NULL THEN
    IF EXISTS (SELECT 1 FROM public.space_reservations r WHERE r.tenant_id = NEW.tenant_id AND r.space_id = NEW.space_id AND r.cancelled_at IS NULL
      AND r.seats IS NOT NULL AND tstzrange(r.starts_at, r.ends_at, '[)') && tstzrange(NEW.starts_at, NEW.ends_at, '[)')) THEN
      RAISE EXCEPTION 'space reservation overlaps a partial reservation' USING ERRCODE = '23P01';
    END IF;
    RETURN NEW;
  END IF;
  IF kind_of IS DISTINCT FROM 'LABORATORY' OR NEW.seats > cap THEN RAISE EXCEPTION 'invalid partial reservation' USING ERRCODE = '23514'; END IF;
  IF EXISTS (SELECT 1 FROM public.space_reservations r WHERE r.tenant_id = NEW.tenant_id AND r.space_id = NEW.space_id AND r.cancelled_at IS NULL
    AND r.seats IS NULL AND tstzrange(r.starts_at, r.ends_at, '[)') && tstzrange(NEW.starts_at, NEW.ends_at, '[)')) THEN
    RAISE EXCEPTION 'partial reservation overlaps a full reservation' USING ERRCODE = '23P01';
  END IF;
  SELECT coalesce(sum(r.seats), 0) INTO used FROM public.space_reservations r WHERE r.tenant_id = NEW.tenant_id AND r.space_id = NEW.space_id
    AND r.cancelled_at IS NULL AND r.seats IS NOT NULL AND tstzrange(r.starts_at, r.ends_at, '[)') && tstzrange(NEW.starts_at, NEW.ends_at, '[)');
  IF used + NEW.seats > cap THEN RAISE EXCEPTION 'partial reservations exceed the capacity' USING ERRCODE = '23P01'; END IF;
  RETURN NEW;
END $$;
ALTER FUNCTION public.space_reservation_guard() OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.space_reservation_guard() FROM PUBLIC;
CREATE TRIGGER space_reservation_guard BEFORE INSERT ON public.space_reservations FOR EACH ROW EXECUTE FUNCTION public.space_reservation_guard();

-- Internal helper: why a space does not fit a group-subject (empty array = fits).
CREATE FUNCTION public.space_fit_issues(target_tenant uuid, target_campus uuid, target_group uuid, target_subject uuid, target_space uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT coalesce(jsonb_agg(i.issue ORDER BY i.issue), '[]'::jsonb) FROM (
    SELECT 'inactive' AS issue FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space AND NOT s.active
    UNION ALL
    SELECT 'capacity' FROM public.spaces s, public.academic_groups g WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space
      AND g.tenant_id = target_tenant AND g.id = target_group AND s.capacity < g.size
    UNION ALL
    SELECT 'kind' FROM public.spaces s, public.academic_groups g
      JOIN public.curriculum_entries c ON c.tenant_id = g.tenant_id AND c.grade_id = g.grade_id AND c.subject_id = target_subject AND c.active
      JOIN public.curriculum_space_rules r ON r.tenant_id = c.tenant_id AND r.entry_id = c.id
      WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space AND g.tenant_id = target_tenant AND g.id = target_group AND r.space_kind <> s.kind
    UNION ALL
    SELECT 'equipment' WHERE EXISTS (
      SELECT 1 FROM public.academic_groups g
      JOIN public.curriculum_entries c ON c.tenant_id = g.tenant_id AND c.grade_id = g.grade_id AND c.subject_id = target_subject AND c.active
      JOIN public.curriculum_space_rules r ON r.tenant_id = c.tenant_id AND r.entry_id = c.id
      JOIN public.space_rule_equipment q ON q.tenant_id = r.tenant_id AND q.rule_id = r.id
      LEFT JOIN public.space_equipment e ON e.tenant_id = q.tenant_id AND e.space_id = target_space AND e.equipment_id = q.equipment_id
      WHERE g.tenant_id = target_tenant AND g.id = target_group AND coalesce(e.quantity, 0) < q.quantity)
    UNION ALL
    SELECT 'accessibility' FROM public.spaces s JOIN public.group_space_needs n ON n.tenant_id = s.tenant_id AND n.group_id = target_group AND n.requires_accessible
      WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space AND NOT s.accessible
  ) i
$$;
ALTER FUNCTION public.space_fit_issues(uuid, uuid, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.space_fit_issues(uuid, uuid, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.create_space(session_digest text, target_tenant uuid, target_campus uuid, target_floor uuid, space_code text, space_name text, space_kind text, space_capacity integer, space_accessible boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_floor IS NULL OR space_code IS NULL OR space_name IS NULL OR space_kind IS NULL OR space_capacity IS NULL OR space_accessible IS NULL OR space_kind NOT IN ('CLASSROOM', 'LABORATORY', 'SPECIAL') OR space_capacity NOT BETWEEN 1 AND 10000 OR NOT public.structure_text_ok(space_code, 40) OR NOT public.structure_text_ok(space_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'floor', target_floor, 'code', btrim(space_code), 'name', btrim(space_name), 'kind', space_kind, 'capacity', space_capacity, 'accessible', space_accessible);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'space.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'space', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.floors f WHERE f.tenant_id = target_tenant AND f.campus_id = target_campus AND f.id = target_floor AND f.active) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF EXISTS (SELECT 1 FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.code = btrim(space_code)) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate'); END IF;
  INSERT INTO public.spaces (tenant_id, campus_id, floor_id, code, name, kind, capacity, accessible)
    VALUES (target_tenant, target_campus, target_floor, btrim(space_code), btrim(space_name), space_kind::public."SpaceKind", space_capacity, space_accessible) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'floorId', target_floor, 'code', btrim(space_code), 'name', btrim(space_name), 'kind', space_kind, 'capacity', space_capacity, 'accessible', space_accessible, 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'space.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'space', payload);
END $fn$;
ALTER FUNCTION public.create_space(text, uuid, uuid, uuid, text, text, text, integer, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_space(text, uuid, uuid, uuid, text, text, text, integer, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_space(text, uuid, uuid, uuid, text, text, text, integer, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.update_space(session_digest text, target_tenant uuid, target_campus uuid, target_space uuid, space_name text, space_kind text, space_capacity integer, space_accessible boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_space IS NULL OR space_name IS NULL OR space_kind IS NULL OR space_capacity IS NULL OR space_accessible IS NULL OR space_kind NOT IN ('CLASSROOM', 'LABORATORY', 'SPECIAL') OR space_capacity NOT BETWEEN 1 AND 10000 OR NOT public.structure_text_ok(space_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'space', target_space, 'name', btrim(space_name), 'kind', space_kind, 'capacity', space_capacity, 'accessible', space_accessible);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'space.update', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'space', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  UPDATE public.spaces s SET name = btrim(space_name), kind = space_kind::public."SpaceKind", capacity = space_capacity, accessible = space_accessible
    WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT jsonb_build_object('id', s.id, 'floorId', s.floor_id, 'code', s.code, 'name', s.name, 'kind', s.kind, 'capacity', s.capacity, 'accessible', s.accessible, 'active', s.active) INTO payload FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.id = target_space;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'space.update', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'space', payload);
END $fn$;
ALTER FUNCTION public.update_space(text, uuid, uuid, uuid, text, text, integer, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.update_space(text, uuid, uuid, uuid, text, text, integer, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.update_space(text, uuid, uuid, uuid, text, text, integer, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.set_space_active(session_digest text, target_tenant uuid, target_campus uuid, target_space uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_space IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'space', target_space, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'space.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'space', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT new_active AND EXISTS (SELECT 1 FROM public.space_assignments a WHERE a.tenant_id = target_tenant AND a.space_id = target_space AND a.active AND a.locked) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  UPDATE public.spaces s SET active = new_active WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT jsonb_build_object('id', s.id, 'floorId', s.floor_id, 'code', s.code, 'name', s.name, 'kind', s.kind, 'capacity', s.capacity, 'accessible', s.accessible, 'active', s.active) INTO payload FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.id = target_space;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'space.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'space', payload);
END $fn$;
ALTER FUNCTION public.set_space_active(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_space_active(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_space_active(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.create_equipment_type(session_digest text, target_tenant uuid, equipment_code text, equipment_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR equipment_code IS NULL OR equipment_name IS NULL OR NOT public.structure_text_ok(equipment_code, 40) OR NOT public.structure_text_ok(equipment_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('code', btrim(equipment_code), 'name', btrim(equipment_name));
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'spaces:manage', request_key, 'equipment.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'equipment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF EXISTS (SELECT 1 FROM public.equipment_types e WHERE e.tenant_id = target_tenant AND e.code = btrim(equipment_code)) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate'); END IF;
  INSERT INTO public.equipment_types (tenant_id, code, name) VALUES (target_tenant, btrim(equipment_code), btrim(equipment_name)) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'code', btrim(equipment_code), 'name', btrim(equipment_name), 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'equipment.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'equipment', payload);
END $fn$;
ALTER FUNCTION public.create_equipment_type(text, uuid, text, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_equipment_type(text, uuid, text, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_equipment_type(text, uuid, text, text, text) TO vinclea_auth;

CREATE FUNCTION public.set_equipment_active(session_digest text, target_tenant uuid, target_equipment uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_equipment IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('equipment', target_equipment, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'spaces:manage', request_key, 'equipment.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'equipment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  UPDATE public.equipment_types e SET active = new_active WHERE e.tenant_id = target_tenant AND e.id = target_equipment;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT jsonb_build_object('id', e.id, 'code', e.code, 'name', e.name, 'active', e.active) INTO payload FROM public.equipment_types e WHERE e.tenant_id = target_tenant AND e.id = target_equipment;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'equipment.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'equipment', payload);
END $fn$;
ALTER FUNCTION public.set_equipment_active(text, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_equipment_active(text, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_equipment_active(text, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.set_space_equipment(session_digest text, target_tenant uuid, target_campus uuid, target_space uuid, target_equipment uuid, equipment_quantity integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_space IS NULL OR target_equipment IS NULL OR equipment_quantity IS NULL OR equipment_quantity NOT BETWEEN 0 AND 10000
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'space', target_space, 'equipment', target_equipment, 'quantity', equipment_quantity);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'space.equipment', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'equipment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space)
    OR NOT EXISTS (SELECT 1 FROM public.equipment_types e WHERE e.tenant_id = target_tenant AND e.id = target_equipment AND e.active) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  INSERT INTO public.space_equipment (tenant_id, campus_id, space_id, equipment_id, quantity) VALUES (target_tenant, target_campus, target_space, target_equipment, equipment_quantity)
    ON CONFLICT (tenant_id, space_id, equipment_id) DO UPDATE SET quantity = EXCLUDED.quantity;
  payload := jsonb_build_object('spaceId', target_space, 'equipmentId', target_equipment, 'quantity', equipment_quantity);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'space.equipment', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'equipment', payload);
END $fn$;
ALTER FUNCTION public.set_space_equipment(text, uuid, uuid, uuid, uuid, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_space_equipment(text, uuid, uuid, uuid, uuid, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_space_equipment(text, uuid, uuid, uuid, uuid, integer, text) TO vinclea_auth;

CREATE FUNCTION public.add_space_window(session_digest text, target_tenant uuid, target_campus uuid, target_space uuid, window_weekday integer, window_start text, window_end text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_space IS NULL OR window_weekday IS NULL OR window_start IS NULL OR window_end IS NULL OR window_weekday NOT BETWEEN 1 AND 7 OR NOT public.availability_time_ok(window_start) OR NOT public.availability_time_ok(window_end) OR window_start::time >= window_end::time
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'space', target_space, 'weekday', window_weekday, 'start', window_start, 'end', window_end);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'space.window', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'window', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space AND s.active) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  BEGIN
    INSERT INTO public.space_availability_windows (tenant_id, campus_id, space_id, weekday, starts_at, ends_at)
      VALUES (target_tenant, target_campus, target_space, window_weekday, window_start::time, window_end::time) RETURNING id INTO new_id;
  EXCEPTION WHEN exclusion_violation THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'overlap');
  END;
  payload := jsonb_build_object('id', new_id, 'weekday', window_weekday, 'start', to_char(window_start::time, 'HH24:MI:SS'), 'end', to_char(window_end::time, 'HH24:MI:SS'), 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'space.window', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'window', payload);
END $fn$;
ALTER FUNCTION public.add_space_window(text, uuid, uuid, uuid, integer, text, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.add_space_window(text, uuid, uuid, uuid, integer, text, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.add_space_window(text, uuid, uuid, uuid, integer, text, text, text) TO vinclea_auth;

CREATE FUNCTION public.set_space_window_active(session_digest text, target_tenant uuid, target_campus uuid, target_window uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_window IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'window', target_window, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'space.window_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'window', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  BEGIN
    UPDATE public.space_availability_windows w SET active = new_active WHERE w.tenant_id = target_tenant AND w.campus_id = target_campus AND w.id = target_window;
    GET DIAGNOSTICS found_row = ROW_COUNT;
  EXCEPTION WHEN exclusion_violation THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'overlap');
  END;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  payload := jsonb_build_object('id', target_window, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'space.window_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'window', payload);
END $fn$;
ALTER FUNCTION public.set_space_window_active(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_space_window_active(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_space_window_active(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.create_space_reservation(session_digest text, target_tenant uuid, target_campus uuid, target_space uuid, reservation_start timestamptz, reservation_end timestamptz, reservation_label text, reservation_kind text, seat_count integer, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_space IS NULL OR reservation_start IS NULL OR reservation_end IS NULL OR reservation_label IS NULL OR reservation_kind IS NULL OR reservation_start >= reservation_end OR reservation_kind NOT IN ('RESERVATION', 'BLOCK') OR NOT public.structure_text_ok(reservation_label, 200) OR (seat_count IS NOT NULL AND (seat_count NOT BETWEEN 1 AND 10000 OR reservation_kind <> 'RESERVATION'))
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'space', target_space, 'start', reservation_start, 'end', reservation_end, 'label', btrim(reservation_label), 'kind', reservation_kind, 'seats', seat_count);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'reservation.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'reservation', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space AND s.active) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  BEGIN
    INSERT INTO public.space_reservations (tenant_id, campus_id, space_id, starts_at, ends_at, label, kind, seats)
      VALUES (target_tenant, target_campus, target_space, reservation_start, reservation_end, btrim(reservation_label), reservation_kind, seat_count) RETURNING id INTO new_id;
  EXCEPTION
    WHEN exclusion_violation THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'overlap');
    WHEN check_violation THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid');
  END;
  payload := jsonb_build_object('id', new_id, 'spaceId', target_space, 'start', reservation_start, 'end', reservation_end, 'label', btrim(reservation_label), 'kind', reservation_kind, 'seats', seat_count, 'cancelled', false);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'reservation.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'reservation', payload);
END $fn$;
ALTER FUNCTION public.create_space_reservation(text, uuid, uuid, uuid, timestamptz, timestamptz, text, text, integer, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_space_reservation(text, uuid, uuid, uuid, timestamptz, timestamptz, text, text, integer, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_space_reservation(text, uuid, uuid, uuid, timestamptz, timestamptz, text, text, integer, text) TO vinclea_auth;

CREATE FUNCTION public.cancel_space_reservation(session_digest text, target_tenant uuid, target_campus uuid, target_reservation uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_reservation IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'reservation', target_reservation);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'reservation.cancel', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'reservation', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.space_reservations r WHERE r.tenant_id = target_tenant AND r.campus_id = target_campus AND r.id = target_reservation) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  UPDATE public.space_reservations r SET cancelled_at = now() WHERE r.tenant_id = target_tenant AND r.campus_id = target_campus AND r.id = target_reservation AND r.cancelled_at IS NULL;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  payload := jsonb_build_object('id', target_reservation, 'cancelled', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'reservation.cancel', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'reservation', payload);
END $fn$;
ALTER FUNCTION public.cancel_space_reservation(text, uuid, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.cancel_space_reservation(text, uuid, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.cancel_space_reservation(text, uuid, uuid, uuid, text) TO vinclea_auth;

CREATE FUNCTION public.set_curriculum_space_rule(session_digest text, target_tenant uuid, target_entry uuid, rule_kind text, floor_pref integer, rule_equipment jsonb, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; item jsonb; rid uuid; eq_id uuid; qty integer;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_entry IS NULL OR rule_kind IS NULL OR rule_equipment IS NULL OR rule_kind NOT IN ('CLASSROOM', 'LABORATORY', 'SPECIAL') OR (floor_pref IS NOT NULL AND floor_pref NOT BETWEEN -10 AND 200) OR jsonb_typeof(rule_equipment) IS DISTINCT FROM 'array' OR jsonb_array_length(rule_equipment) > 20
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('entry', target_entry, 'kind', rule_kind, 'floor', floor_pref, 'equipment', rule_equipment);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'spaces:manage', request_key, 'spacerule.set', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'rule', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.curriculum_entries c WHERE c.tenant_id = target_tenant AND c.id = target_entry AND c.active) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(rule_equipment) LOOP
    IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR item->>'equipmentId' !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
      OR item->>'quantity' !~ '^[0-9]{1,5}$' OR (item->>'quantity')::integer NOT BETWEEN 1 AND 10000 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
    eq_id := (item->>'equipmentId')::uuid;
    IF NOT EXISTS (SELECT 1 FROM public.equipment_types e WHERE e.tenant_id = target_tenant AND e.id = eq_id AND e.active) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  END LOOP;
  IF (SELECT count(DISTINCT value->>'equipmentId') FROM jsonb_array_elements(rule_equipment)) <> jsonb_array_length(rule_equipment) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  INSERT INTO public.curriculum_space_rules (tenant_id, entry_id, space_kind, preferred_floor) VALUES (target_tenant, target_entry, rule_kind::public."SpaceKind", floor_pref)
    ON CONFLICT (tenant_id, entry_id) DO UPDATE SET space_kind = EXCLUDED.space_kind, preferred_floor = EXCLUDED.preferred_floor
    RETURNING id INTO rid;
  DELETE FROM public.space_rule_equipment q WHERE q.tenant_id = target_tenant AND q.rule_id = rid;
  FOR item IN SELECT value FROM jsonb_array_elements(rule_equipment) LOOP
    INSERT INTO public.space_rule_equipment (tenant_id, rule_id, equipment_id, quantity) VALUES (target_tenant, rid, (item->>'equipmentId')::uuid, (item->>'quantity')::integer);
  END LOOP;
  payload := jsonb_build_object('id', rid, 'entryId', target_entry, 'kind', rule_kind, 'preferredFloor', floor_pref, 'equipment', rule_equipment);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'spacerule.set', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'rule', payload);
END $fn$;
ALTER FUNCTION public.set_curriculum_space_rule(text, uuid, uuid, text, integer, jsonb, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_curriculum_space_rule(text, uuid, uuid, text, integer, jsonb, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_curriculum_space_rule(text, uuid, uuid, text, integer, jsonb, text) TO vinclea_auth;

CREATE FUNCTION public.set_group_space_need(session_digest text, target_tenant uuid, target_campus uuid, target_group uuid, needs_accessible boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; period_ref uuid;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_group IS NULL OR needs_accessible IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'group', target_group, 'accessible', needs_accessible);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'groupneed.set', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'need', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT g.period_id INTO period_ref FROM public.academic_groups g WHERE g.tenant_id = target_tenant AND g.campus_id = target_campus AND g.id = target_group AND g.active;
  IF period_ref IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  INSERT INTO public.group_space_needs (tenant_id, campus_id, period_id, group_id, requires_accessible) VALUES (target_tenant, target_campus, period_ref, target_group, needs_accessible)
    ON CONFLICT (tenant_id, group_id) DO UPDATE SET requires_accessible = EXCLUDED.requires_accessible;
  payload := jsonb_build_object('groupId', target_group, 'requiresAccessible', needs_accessible);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'groupneed.set', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'need', payload);
END $fn$;
ALTER FUNCTION public.set_group_space_need(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_group_space_need(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_group_space_need(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.set_space_assignment(session_digest text, target_tenant uuid, target_campus uuid, target_group uuid, target_subject uuid, target_space uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; period_ref uuid; period_state text; issues jsonb; prior_row public.space_assignments%ROWTYPE;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_group IS NULL OR target_subject IS NULL OR target_space IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'group', target_group, 'subject', target_subject, 'space', target_space);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'spaceassign.set', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'assignment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT g.period_id INTO period_ref FROM public.academic_groups g WHERE g.tenant_id = target_tenant AND g.campus_id = target_campus AND g.id = target_group AND g.active;
  IF period_ref IS NULL OR NOT EXISTS (SELECT 1 FROM public.academic_subjects s WHERE s.tenant_id = target_tenant AND s.id = target_subject AND s.active)
    OR NOT EXISTS (SELECT 1 FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus AND s.id = target_space)
    OR NOT EXISTS (SELECT 1 FROM public.academic_groups g JOIN public.curriculum_entries c ON c.tenant_id = g.tenant_id AND c.grade_id = g.grade_id AND c.subject_id = target_subject AND c.active
                   WHERE g.tenant_id = target_tenant AND g.id = target_group) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT p.status::text INTO period_state FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = period_ref;
  IF period_state = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  issues := public.space_fit_issues(target_tenant, target_campus, target_group, target_subject, target_space);
  IF jsonb_array_length(issues) > 0 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  SELECT * INTO prior_row FROM public.space_assignments a WHERE a.tenant_id = target_tenant AND a.group_id = target_group AND a.subject_id = target_subject;
  IF FOUND THEN
    IF prior_row.locked AND prior_row.active THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    UPDATE public.space_assignments a SET space_id = target_space, active = true WHERE a.tenant_id = target_tenant AND a.id = prior_row.id;
    new_id := prior_row.id;
  ELSE
    INSERT INTO public.space_assignments (tenant_id, campus_id, period_id, group_id, subject_id, space_id) VALUES (target_tenant, target_campus, period_ref, target_group, target_subject, target_space) RETURNING id INTO new_id;
  END IF;
  payload := jsonb_build_object('id', new_id, 'groupId', target_group, 'subjectId', target_subject, 'spaceId', target_space, 'locked', false, 'active', true);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'spaceassign.set', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'assignment', payload);
END $fn$;
ALTER FUNCTION public.set_space_assignment(text, uuid, uuid, uuid, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_space_assignment(text, uuid, uuid, uuid, uuid, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_space_assignment(text, uuid, uuid, uuid, uuid, uuid, text) TO vinclea_auth;

CREATE FUNCTION public.set_space_assignment_lock(session_digest text, target_tenant uuid, target_campus uuid, target_assignment uuid, new_locked boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; 
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_assignment IS NULL OR new_locked IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'assignment', target_assignment, 'locked', new_locked);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'spaceassign.lock', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'assignment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  UPDATE public.space_assignments a SET locked = new_locked WHERE a.tenant_id = target_tenant AND a.campus_id = target_campus AND a.id = target_assignment AND a.active;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  payload := jsonb_build_object('id', target_assignment, 'locked', new_locked);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'spaceassign.lock', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'assignment', payload);
END $fn$;
ALTER FUNCTION public.set_space_assignment_lock(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_space_assignment_lock(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_space_assignment_lock(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.set_space_assignment_active(session_digest text, target_tenant uuid, target_campus uuid, target_assignment uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; new_id uuid; found_row boolean; period_state text; row_a public.space_assignments%ROWTYPE;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_assignment IS NULL OR new_active IS NULL
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('campus', target_campus, 'assignment', target_assignment, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, 'spaces:manage', request_key, 'spaceassign.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'assignment', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT * INTO row_a FROM public.space_assignments a WHERE a.tenant_id = target_tenant AND a.campus_id = target_campus AND a.id = target_assignment;
  IF NOT FOUND THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF row_a.locked AND row_a.active AND NOT new_active THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  SELECT p.status::text INTO period_state FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = row_a.period_id;
  IF period_state = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF new_active AND jsonb_array_length(public.space_fit_issues(target_tenant, target_campus, row_a.group_id, row_a.subject_id, row_a.space_id)) > 0 THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  UPDATE public.space_assignments a SET active = new_active WHERE a.tenant_id = target_tenant AND a.id = target_assignment;
  payload := jsonb_build_object('id', target_assignment, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'spaceassign.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'assignment', payload);
END $fn$;
ALTER FUNCTION public.set_space_assignment_active(text, uuid, uuid, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_space_assignment_active(text, uuid, uuid, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_space_assignment_active(text, uuid, uuid, uuid, boolean, text) TO vinclea_auth;

CREATE FUNCTION public.read_spaces(session_digest text, target_tenant uuid, target_campus uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb; period_ok boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'spaces:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.campuses c WHERE c.tenant_id = target_tenant AND c.id = target_campus) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT jsonb_build_object(
    'equipment', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'code', e.code, 'name', e.name, 'active', e.active) ORDER BY e.code) FROM public.equipment_types e WHERE e.tenant_id = target_tenant), '[]'::jsonb),
    'spaces', coalesce((SELECT jsonb_agg((jsonb_build_object('id', s.id, 'floorId', s.floor_id, 'code', s.code, 'name', s.name, 'kind', s.kind, 'capacity', s.capacity, 'accessible', s.accessible, 'active', s.active) || jsonb_build_object(
        'equipment', coalesce((SELECT jsonb_agg(jsonb_build_object('equipmentId', q.equipment_id, 'quantity', q.quantity) ORDER BY q.equipment_id) FROM public.space_equipment q WHERE q.tenant_id = s.tenant_id AND q.space_id = s.id AND q.quantity > 0), '[]'::jsonb),
        'windows', coalesce((SELECT jsonb_agg(jsonb_build_object('id', w.id, 'weekday', w.weekday, 'start', to_char(w.starts_at, 'HH24:MI:SS'), 'end', to_char(w.ends_at, 'HH24:MI:SS'), 'active', w.active) ORDER BY w.weekday, w.starts_at) FROM public.space_availability_windows w WHERE w.tenant_id = s.tenant_id AND w.space_id = s.id), '[]'::jsonb))) ORDER BY s.code)
      FROM public.spaces s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus), '[]'::jsonb),
    'reservations', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'spaceId', r.space_id, 'start', r.starts_at, 'end', r.ends_at, 'label', r.label, 'kind', r.kind, 'seats', r.seats) ORDER BY r.starts_at, r.id)
      FROM public.space_reservations r WHERE r.tenant_id = target_tenant AND r.campus_id = target_campus AND r.cancelled_at IS NULL), '[]'::jsonb)
  ) INTO result;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'spaces', result);
END $fn$;
ALTER FUNCTION public.read_spaces(text, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_spaces(text, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_spaces(text, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_space_rules(session_digest text, target_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb; period_ok boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'spaces:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'entryId', r.entry_id, 'kind', r.space_kind, 'preferredFloor', r.preferred_floor,
      'equipment', coalesce((SELECT jsonb_agg(jsonb_build_object('equipmentId', q.equipment_id, 'quantity', q.quantity) ORDER BY q.equipment_id) FROM public.space_rule_equipment q WHERE q.tenant_id = r.tenant_id AND q.rule_id = r.id), '[]'::jsonb))
    ORDER BY r.entry_id), '[]'::jsonb) INTO result FROM public.curriculum_space_rules r WHERE r.tenant_id = target_tenant;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'rules', result);
END $fn$;
ALTER FUNCTION public.read_space_rules(text, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_space_rules(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_space_rules(text, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_space_plan(session_digest text, target_tenant uuid, target_campus uuid, target_period uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb; period_ok boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_period IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'spaces:manage') IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT true INTO period_ok FROM public.academic_periods p WHERE p.tenant_id = target_tenant AND p.id = target_period;
  IF period_ok IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  SELECT jsonb_build_object(
    'assignments', coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'groupId', a.group_id, 'subjectId', a.subject_id, 'spaceId', a.space_id, 'locked', a.locked, 'active', a.active,
        'issues', public.space_fit_issues(a.tenant_id, a.campus_id, a.group_id, a.subject_id, a.space_id),
        'valid', jsonb_array_length(public.space_fit_issues(a.tenant_id, a.campus_id, a.group_id, a.subject_id, a.space_id)) = 0) ORDER BY a.group_id, a.subject_id)
      FROM public.space_assignments a WHERE a.tenant_id = target_tenant AND a.campus_id = target_campus AND a.period_id = target_period), '[]'::jsonb),
    'needs', coalesce((SELECT jsonb_agg(jsonb_build_object('groupId', n.group_id, 'requiresAccessible', n.requires_accessible) ORDER BY n.group_id)
      FROM public.group_space_needs n WHERE n.tenant_id = target_tenant AND n.campus_id = target_campus AND n.period_id = target_period), '[]'::jsonb),
    'missing', coalesce((SELECT jsonb_agg(jsonb_build_object('groupId', x.gid, 'subjectId', x.subject_id, 'requiredKind', x.space_kind) ORDER BY x.gid, x.subject_id) FROM (
        SELECT DISTINCT q.gid, q.subject_id, r.space_kind FROM public.session_requirement_rows(target_tenant, target_campus, target_period) q
        JOIN public.academic_groups g ON g.tenant_id = target_tenant AND g.id = q.gid
        JOIN public.curriculum_entries c ON c.tenant_id = g.tenant_id AND c.grade_id = g.grade_id AND c.subject_id = q.subject_id AND c.active
        JOIN public.curriculum_space_rules r ON r.tenant_id = c.tenant_id AND r.entry_id = c.id AND r.space_kind <> 'CLASSROOM'
        WHERE NOT EXISTS (SELECT 1 FROM public.space_assignments a WHERE a.tenant_id = target_tenant AND a.group_id = q.gid AND a.subject_id = q.subject_id AND a.active)) x), '[]'::jsonb)
  ) INTO result;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'plan', result);
END $fn$;
ALTER FUNCTION public.read_space_plan(text, uuid, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_space_plan(text, uuid, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_space_plan(text, uuid, uuid, uuid) TO vinclea_auth;

-- The scope tells the screens who may manage spaces.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_my_structure_scope';
  patched := replace(def, '''campuses'', coalesce((',
    '''canSpaces'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''spaces:manage''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce((');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'scope patch 1 did not apply'; END IF;
  def := patched;
  patched := replace(def, 'OR (entry->>''canPlan'')::boolean;', 'OR (entry->>''canPlan'')::boolean OR (entry->>''canSpaces'')::boolean;');
  IF patched = def THEN RAISE EXCEPTION 'scope patch 2 did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
