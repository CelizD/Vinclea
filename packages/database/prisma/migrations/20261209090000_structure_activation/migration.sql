BEGIN;
-- F04 slice 8: deactivate / reactivate structure elements (never delete: history stays).
-- CANDIDATES pending owner approval: kinds covered (campus is NOT covered: whether an
-- inactive campus counts toward the plan limit is a commercial decision); a parent cannot
-- be deactivated while it has active children (conflict, no cascade); a child cannot be
-- reactivated or created under an inactive parent; codes of inactive elements stay reserved.
ALTER TABLE public.buildings ADD COLUMN active boolean NOT NULL DEFAULT true;
ALTER TABLE public.floors ADD COLUMN active boolean NOT NULL DEFAULT true;
ALTER TABLE public.academic_levels ADD COLUMN active boolean NOT NULL DEFAULT true;
ALTER TABLE public.academic_grades ADD COLUMN active boolean NOT NULL DEFAULT true;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active'));

GRANT UPDATE (active) ON public.buildings, public.floors, public.academic_levels, public.academic_programs,
  public.academic_grades, public.academic_units, public.shifts TO vinclea_structure;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['buildings','floors','academic_levels','academic_programs','academic_grades','academic_units','shifts'] LOOP
    EXECUTE format('CREATE POLICY structure_update ON public.%I FOR UPDATE TO vinclea_structure USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;

-- Creation under an inactive parent is refused (reported as not_found: the parent is not usable).
DO $$
DECLARE
  patches text[][] := ARRAY[
    ARRAY['create_campus_floor', 'AND b.id = target_building) THEN', 'AND b.id = target_building AND b.active) THEN'],
    ARRAY['create_academic_program', 'AND l.id = target_level) THEN', 'AND l.id = target_level AND l.active) THEN'],
    ARRAY['create_academic_grade', 'AND l.id = target_level)' || E'\n    OR', 'AND l.id = target_level AND l.active)' || E'\n    OR'],
    ARRAY['create_academic_grade', 'AND p.id = target_program))', 'AND p.id = target_program AND p.active))'],
    ARRAY['create_academic_unit', 'AND u.id = target_parent) THEN', 'AND u.id = target_parent AND u.active) THEN'],
    ARRAY['create_schedule_block', 'AND x.id = target_shift) THEN', 'AND x.id = target_shift AND x.active) THEN']
  ];
  i integer; def text; patched text;
BEGIN
  FOR i IN 1..array_length(patches, 1) LOOP
    SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p
      WHERE p.pronamespace = 'public'::regnamespace AND p.proname = patches[i][1];
    patched := replace(def, patches[i][2], patches[i][3]);
    IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'patch % did not apply', patches[i][1]; END IF;
    EXECUTE patched;
  END LOOP;
END $$;

-- kind: building | floor | unit | shift (campus-scoped, structure:manage + campus grant)
--       level | program | grade (tenant-wide, academic-catalog:manage; target_campus must be NULL).
CREATE FUNCTION public.set_structure_active(session_digest text, target_tenant uuid, target_campus uuid, element_kind text, target_element uuid, new_active boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; permission text; found_row boolean := false; current_active boolean; blocked boolean := false; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_element IS NULL OR new_active IS NULL
    OR element_kind IS NULL OR NOT public.structure_text_ok(request_key, 128)
    OR element_kind NOT IN ('building', 'floor', 'unit', 'shift', 'level', 'program', 'grade')
    OR (element_kind IN ('building', 'floor', 'unit', 'shift') AND target_campus IS NULL)
    OR (element_kind IN ('level', 'program', 'grade') AND target_campus IS NOT NULL) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  permission := CASE WHEN element_kind IN ('building', 'floor', 'unit', 'shift') THEN 'structure:manage' ELSE 'academic-catalog:manage' END;
  doc := jsonb_build_object('campus', target_campus, 'kind', element_kind, 'id', target_element, 'active', new_active);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, permission, request_key, 'structure.set_active', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'element', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;

  IF element_kind = 'building' THEN
    SELECT true, x.active INTO found_row, current_active FROM public.buildings x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
    IF found_row AND NOT new_active THEN blocked := EXISTS (SELECT 1 FROM public.floors f WHERE f.tenant_id = target_tenant AND f.building_id = target_element AND f.active); END IF;
  ELSIF element_kind = 'floor' THEN
    SELECT true, x.active INTO found_row, current_active FROM public.floors x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
    IF found_row AND new_active THEN blocked := NOT EXISTS (SELECT 1 FROM public.buildings b JOIN public.floors f ON f.tenant_id = b.tenant_id AND f.campus_id = b.campus_id AND f.building_id = b.id WHERE f.id = target_element AND f.tenant_id = target_tenant AND b.active); END IF;
  ELSIF element_kind = 'unit' THEN
    SELECT true, x.active INTO found_row, current_active FROM public.academic_units x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
    IF found_row AND NOT new_active THEN blocked := EXISTS (SELECT 1 FROM public.academic_units c WHERE c.tenant_id = target_tenant AND c.parent_id = target_element AND c.active); END IF;
    IF found_row AND new_active THEN blocked := EXISTS (SELECT 1 FROM public.academic_units c JOIN public.academic_units p ON p.tenant_id = c.tenant_id AND p.id = c.parent_id WHERE c.tenant_id = target_tenant AND c.id = target_element AND NOT p.active); END IF;
  ELSIF element_kind = 'shift' THEN
    SELECT true, x.active INTO found_row, current_active FROM public.shifts x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
  ELSIF element_kind = 'level' THEN
    SELECT true, x.active INTO found_row, current_active FROM public.academic_levels x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    IF found_row AND NOT new_active THEN
      blocked := EXISTS (SELECT 1 FROM public.academic_programs p WHERE p.tenant_id = target_tenant AND p.level_id = target_element AND p.active)
        OR EXISTS (SELECT 1 FROM public.academic_grades g WHERE g.tenant_id = target_tenant AND g.level_id = target_element AND g.active);
    END IF;
  ELSIF element_kind = 'program' THEN
    SELECT true, x.active INTO found_row, current_active FROM public.academic_programs x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    IF found_row AND NOT new_active THEN blocked := EXISTS (SELECT 1 FROM public.academic_grades g WHERE g.tenant_id = target_tenant AND g.program_id = target_element AND g.active); END IF;
    IF found_row AND new_active THEN blocked := EXISTS (SELECT 1 FROM public.academic_programs p JOIN public.academic_levels l ON l.tenant_id = p.tenant_id AND l.id = p.level_id WHERE p.tenant_id = target_tenant AND p.id = target_element AND NOT l.active); END IF;
  ELSE
    SELECT true, x.active INTO found_row, current_active FROM public.academic_grades x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    IF found_row AND new_active THEN
      blocked := EXISTS (SELECT 1 FROM public.academic_grades g JOIN public.academic_levels l ON l.tenant_id = g.tenant_id AND l.id = g.level_id
          LEFT JOIN public.academic_programs p ON p.tenant_id = g.tenant_id AND p.id = g.program_id
        WHERE g.tenant_id = target_tenant AND g.id = target_element AND (NOT l.active OR (g.program_id IS NOT NULL AND NOT p.active)));
    END IF;
  END IF;
  IF NOT coalesce(found_row, false) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF blocked THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'conflict'); END IF;

  IF current_active IS DISTINCT FROM new_active THEN
    IF element_kind = 'building' THEN UPDATE public.buildings SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    ELSIF element_kind = 'floor' THEN UPDATE public.floors SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    ELSIF element_kind = 'unit' THEN UPDATE public.academic_units SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    ELSIF element_kind = 'shift' THEN UPDATE public.shifts SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    ELSIF element_kind = 'level' THEN UPDATE public.academic_levels SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    ELSIF element_kind = 'program' THEN UPDATE public.academic_programs SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    ELSE UPDATE public.academic_grades SET active = new_active WHERE tenant_id = target_tenant AND id = target_element;
    END IF;
  END IF;
  payload := jsonb_build_object('kind', element_kind, 'id', target_element, 'active', new_active);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'structure.set_active', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'element', payload);
END $fn$;
ALTER FUNCTION public.set_structure_active(text, uuid, uuid, text, uuid, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.set_structure_active(text, uuid, uuid, text, uuid, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.set_structure_active(text, uuid, uuid, text, uuid, boolean, text) TO vinclea_auth;

-- Reads now expose `active` so screens can show and reactivate inactive elements.
DO $$
DECLARE
  patches text[][] := ARRAY[
    ARRAY['read_campus_structure', '''name'', b.name, ''floors''', '''name'', b.name, ''active'', b.active, ''floors'''],
    ARRAY['read_campus_structure', '''accessible'', f.accessible)', '''accessible'', f.accessible, ''active'', f.active)'],
    ARRAY['read_campus_structure', '''parentId'', u.parent_id)', '''parentId'', u.parent_id, ''active'', u.active)'],
    ARRAY['read_campus_structure', '''name'', s.name, ''blocks''', '''name'', s.name, ''active'', s.active, ''blocks'''],
    ARRAY['read_academic_catalog', '''position'', l.position,', '''position'', l.position, ''active'', l.active,'],
    ARRAY['read_academic_catalog', '''programId'', g.program_id)', '''programId'', g.program_id, ''active'', g.active)']
  ];
  i integer; def text; patched text;
BEGIN
  FOR i IN 1..array_length(patches, 1) LOOP
    SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p
      WHERE p.pronamespace = 'public'::regnamespace AND p.proname = patches[i][1];
    patched := replace(def, patches[i][2], patches[i][3]);
    IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'read patch % (%) did not apply', patches[i][1], i; END IF;
    EXECUTE patched;
  END LOOP;
END $$;
COMMIT;
