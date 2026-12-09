BEGIN;
-- F05 slice 1 (RF-02.01, RF-02.02, BR-02, BR-03): academic periods, subjects and teachers.
-- CANDIDATES pending owner approval: permission `academic-planning:manage` (institution-wide, assigned to
-- `institution-admin` like the F04 permissions; reads use the same permission); period status moves only
-- DRAFT -> ACTIVE -> ARCHIVED (or DRAFT -> ARCHIVED), never back, and an ARCHIVED period is not edited
-- (BR-02); several periods may be ACTIVE at once and may overlap; period dates 2000-01-01..2200-12-31;
-- codes unique per institution and kind; teachers carry only a code and a name (no personal data, DATA_PRIVACY).
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'academic-planning:manage') ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit', 'academic-planning:manage')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r
  JOIN public.permissions p ON p.key = 'academic-planning:manage'
  WHERE r.key = 'institution-admin'
  ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status'));
ALTER TABLE public.structure_denials DROP CONSTRAINT structure_denials_operation_check;
ALTER TABLE public.structure_denials ADD CONSTRAINT structure_denials_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update',
                       'planning.create', 'planning.update', 'planning.set_active', 'planning.period_status'));

GRANT SELECT, INSERT ON public.academic_periods, public.academic_subjects, public.academic_teachers TO vinclea_structure;
GRANT UPDATE (code, name, start_date, end_date, status) ON public.academic_periods TO vinclea_structure;
GRANT UPDATE (code, name, active) ON public.academic_subjects, public.academic_teachers TO vinclea_structure;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['academic_periods','academic_subjects','academic_teachers'] LOOP
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;

CREATE FUNCTION public.planning_dates_ok(start_on date, end_on date) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT start_on IS NOT NULL AND end_on IS NOT NULL AND start_on <= end_on
    AND start_on >= DATE '2000-01-01' AND end_on <= DATE '2200-12-31'
$$;
ALTER FUNCTION public.planning_dates_ok(date, date) OWNER TO vinclea_structure;

-- kind: period | subject | teacher. Dates only for periods (NULL otherwise).
CREATE FUNCTION public.create_planning_item(session_digest text, target_tenant uuid, item_kind text, item_code text, item_name text, start_on date, end_on date, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid; payload jsonb; taken boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR item_kind NOT IN ('period', 'subject', 'teacher')
    OR NOT public.structure_text_ok(item_code, 40) OR NOT public.structure_text_ok(item_name, 200)
    OR NOT public.structure_text_ok(request_key, 128)
    OR (item_kind = 'period' AND NOT public.planning_dates_ok(start_on, end_on))
    OR (item_kind <> 'period' AND (start_on IS NOT NULL OR end_on IS NOT NULL)) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('kind', item_kind, 'code', btrim(item_code), 'name', btrim(item_name), 'start', start_on, 'end', end_on);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'planning.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'item', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  taken := CASE item_kind
    WHEN 'period' THEN EXISTS (SELECT 1 FROM public.academic_periods x WHERE x.tenant_id = target_tenant AND x.code = btrim(item_code))
    WHEN 'subject' THEN EXISTS (SELECT 1 FROM public.academic_subjects x WHERE x.tenant_id = target_tenant AND x.code = btrim(item_code))
    ELSE EXISTS (SELECT 1 FROM public.academic_teachers x WHERE x.tenant_id = target_tenant AND x.code = btrim(item_code)) END;
  IF taken THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate'); END IF;
  IF item_kind = 'period' THEN
    INSERT INTO public.academic_periods (tenant_id, code, name, start_date, end_date) VALUES (target_tenant, btrim(item_code), btrim(item_name), start_on, end_on) RETURNING id INTO new_id;
    payload := jsonb_build_object('kind', 'period', 'id', new_id, 'code', btrim(item_code), 'name', btrim(item_name), 'startDate', start_on, 'endDate', end_on, 'status', 'DRAFT');
  ELSIF item_kind = 'subject' THEN
    INSERT INTO public.academic_subjects (tenant_id, code, name) VALUES (target_tenant, btrim(item_code), btrim(item_name)) RETURNING id INTO new_id;
    payload := jsonb_build_object('kind', 'subject', 'id', new_id, 'code', btrim(item_code), 'name', btrim(item_name), 'active', true);
  ELSE
    INSERT INTO public.academic_teachers (tenant_id, code, name) VALUES (target_tenant, btrim(item_code), btrim(item_name)) RETURNING id INTO new_id;
    payload := jsonb_build_object('kind', 'teacher', 'id', new_id, 'code', btrim(item_code), 'name', btrim(item_name), 'active', true);
  END IF;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'planning.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'item', payload);
END $fn$;
ALTER FUNCTION public.create_planning_item(text, uuid, text, text, text, date, date, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_planning_item(text, uuid, text, text, text, date, date, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_planning_item(text, uuid, text, text, text, date, date, text) TO vinclea_auth;

CREATE FUNCTION public.update_planning_item(session_digest text, target_tenant uuid, item_kind text, target_item uuid, item_code text, item_name text, start_on date, end_on date, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; found_row boolean := false; taken boolean := false; current_status public."AcademicPeriodStatus";
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_item IS NULL OR item_kind NOT IN ('period', 'subject', 'teacher')
    OR NOT public.structure_text_ok(item_code, 40) OR NOT public.structure_text_ok(item_name, 200)
    OR NOT public.structure_text_ok(request_key, 128)
    OR (item_kind = 'period' AND NOT public.planning_dates_ok(start_on, end_on))
    OR (item_kind <> 'period' AND (start_on IS NOT NULL OR end_on IS NOT NULL)) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  doc := jsonb_build_object('kind', item_kind, 'id', target_item, 'code', btrim(item_code), 'name', btrim(item_name), 'start', start_on, 'end', end_on);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'planning.update', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'item', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF item_kind = 'period' THEN
    SELECT true, x.status INTO found_row, current_status FROM public.academic_periods x WHERE x.tenant_id = target_tenant AND x.id = target_item FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_periods x WHERE x.tenant_id = target_tenant AND x.code = btrim(item_code) AND x.id <> target_item);
  ELSIF item_kind = 'subject' THEN
    SELECT true INTO found_row FROM public.academic_subjects x WHERE x.tenant_id = target_tenant AND x.id = target_item FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_subjects x WHERE x.tenant_id = target_tenant AND x.code = btrim(item_code) AND x.id <> target_item);
  ELSE
    SELECT true INTO found_row FROM public.academic_teachers x WHERE x.tenant_id = target_tenant AND x.id = target_item FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_teachers x WHERE x.tenant_id = target_tenant AND x.code = btrim(item_code) AND x.id <> target_item);
  END IF;
  IF NOT coalesce(found_row, false) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  -- BR-02: an archived period is not edited.
  IF item_kind = 'period' AND current_status = 'ARCHIVED' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;
  IF taken THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate'); END IF;
  IF item_kind = 'period' THEN
    UPDATE public.academic_periods SET code = btrim(item_code), name = btrim(item_name), start_date = start_on, end_date = end_on WHERE tenant_id = target_tenant AND id = target_item;
    payload := jsonb_build_object('kind', 'period', 'id', target_item, 'code', btrim(item_code), 'name', btrim(item_name), 'startDate', start_on, 'endDate', end_on, 'status', current_status);
  ELSIF item_kind = 'subject' THEN
    UPDATE public.academic_subjects SET code = btrim(item_code), name = btrim(item_name) WHERE tenant_id = target_tenant AND id = target_item;
    payload := jsonb_build_object('kind', 'subject', 'id', target_item, 'code', btrim(item_code), 'name', btrim(item_name));
  ELSE
    UPDATE public.academic_teachers SET code = btrim(item_code), name = btrim(item_name) WHERE tenant_id = target_tenant AND id = target_item;
    payload := jsonb_build_object('kind', 'teacher', 'id', target_item, 'code', btrim(item_code), 'name', btrim(item_name));
  END IF;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'planning.update', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'item', payload);
END $fn$;
ALTER FUNCTION public.update_planning_item(text, uuid, text, uuid, text, text, date, date, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.update_planning_item(text, uuid, text, uuid, text, text, date, date, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.update_planning_item(text, uuid, text, uuid, text, text, date, date, text) TO vinclea_auth;

-- BR-03: subjects and teachers are deactivated, never destroyed.
CREATE FUNCTION public.set_planning_active(session_digest text, target_tenant uuid, item_kind text, target_item uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; found_row boolean := false;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_item IS NULL OR new_active IS NULL OR item_kind NOT IN ('subject', 'teacher')
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('kind', item_kind, 'id', target_item, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'planning.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'item', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  IF item_kind = 'subject' THEN
    UPDATE public.academic_subjects SET active = new_active WHERE tenant_id = target_tenant AND id = target_item;
  ELSE
    UPDATE public.academic_teachers SET active = new_active WHERE tenant_id = target_tenant AND id = target_item;
  END IF;
  GET DIAGNOSTICS found_row = ROW_COUNT;
  IF NOT found_row THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  payload := jsonb_build_object('kind', item_kind, 'id', target_item, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'planning.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'item', payload);
END $fn$;
ALTER FUNCTION public.set_planning_active(text, uuid, text, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_planning_active(text, uuid, text, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_planning_active(text, uuid, text, uuid, boolean, text) TO vinclea_auth;

-- BR-02: DRAFT -> ACTIVE -> ARCHIVED (or DRAFT -> ARCHIVED); repeating the current status is a no-op.
CREATE FUNCTION public.set_period_status(session_digest text, target_tenant uuid, target_period uuid, new_status text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; payload jsonb; current_status public."AcademicPeriodStatus"; found_row boolean := false; wanted public."AcademicPeriodStatus";
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_period IS NULL OR new_status IS NULL
    OR new_status NOT IN ('DRAFT', 'ACTIVE', 'ARCHIVED') OR NOT public.structure_text_ok(request_key, 128) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  wanted := new_status::public."AcademicPeriodStatus";
  doc := jsonb_build_object('id', target_period, 'status', new_status);
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'academic-planning:manage', request_key, 'planning.period_status', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'item', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  SELECT true, x.status INTO found_row, current_status FROM public.academic_periods x WHERE x.tenant_id = target_tenant AND x.id = target_period FOR UPDATE;
  IF NOT coalesce(found_row, false) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF wanted <> current_status AND NOT ((current_status = 'DRAFT' AND wanted IN ('ACTIVE', 'ARCHIVED')) OR (current_status = 'ACTIVE' AND wanted = 'ARCHIVED')) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict');
  END IF;
  UPDATE public.academic_periods SET status = wanted WHERE tenant_id = target_tenant AND id = target_period;
  payload := jsonb_build_object('kind', 'period', 'id', target_period, 'status', new_status);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'planning.period_status', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'item', payload);
END $fn$;
ALTER FUNCTION public.set_period_status(text, uuid, uuid, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_period_status(text, uuid, uuid, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_period_status(text, uuid, uuid, text, text) TO vinclea_auth;

CREATE FUNCTION public.read_academic_planning(session_digest text, target_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'academic-planning:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT jsonb_build_object(
    'periods', coalesce((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'code', p.code, 'name', p.name, 'startDate', to_char(p.start_date, 'YYYY-MM-DD'),
        'endDate', to_char(p.end_date, 'YYYY-MM-DD'), 'status', p.status) ORDER BY p.start_date DESC, p.code) FROM public.academic_periods p WHERE p.tenant_id = target_tenant), '[]'::jsonb),
    'subjects', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'name', s.name, 'active', s.active) ORDER BY s.code) FROM public.academic_subjects s WHERE s.tenant_id = target_tenant), '[]'::jsonb),
    'teachers', coalesce((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'code', t.code, 'name', t.name, 'active', t.active) ORDER BY t.code) FROM public.academic_teachers t WHERE t.tenant_id = target_tenant), '[]'::jsonb)
  ) INTO result;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'planning', result);
END $fn$;
ALTER FUNCTION public.read_academic_planning(text, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_academic_planning(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_academic_planning(text, uuid) TO vinclea_auth;

-- The scope tells the screens who may plan.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_my_structure_scope';
  patched := replace(def, '''campuses'', coalesce((',
    '''canPlan'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''academic-planning:manage''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce((');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'scope patch 1 did not apply'; END IF;
  def := patched;
  patched := replace(def, 'OR (entry->>''canAudit'')::boolean;', 'OR (entry->>''canAudit'')::boolean OR (entry->>''canPlan'')::boolean;');
  IF patched = def THEN RAISE EXCEPTION 'scope patch 2 did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
