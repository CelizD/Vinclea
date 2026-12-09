BEGIN;
-- F04 slice 9: edit names and codes of structure elements. Ids never change, so every
-- reference (composite FKs, grants, calendar) stays valid. CANDIDATES pending owner approval:
-- editable fields (code+name; floors: label+accessible, the level number is fixed; campus: code+name
-- with the institution-wide `campus:manage`); inactive elements remain editable; positions of
-- levels/grades are not editable yet; unique-code scopes are the same as at creation.
ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update'));

GRANT UPDATE (code, name) ON public.buildings, public.academic_levels, public.academic_programs,
  public.academic_grades, public.academic_units, public.shifts, public.campuses TO vinclea_structure;
GRANT UPDATE (label, accessible) ON public.floors TO vinclea_structure;
CREATE POLICY structure_update ON public.campuses FOR UPDATE TO vinclea_structure
  USING (tenant_id = public.current_tenant_id()) WITH CHECK (tenant_id = public.current_tenant_id());
-- Floors had no update policy yet: set_structure_active added one for the listed tables only.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'floors' AND policyname = 'structure_update') THEN
    RAISE EXCEPTION 'expected structure_update policy on floors';
  END IF;
END $$;

-- kind: campus (campus:manage, campus NULL) | building | unit | shift (structure:manage + campus grant)
--       | level | program | grade (academic-catalog:manage, campus NULL) take (new_code, new_name);
--       floor (structure:manage + campus grant) takes (new_name = label, new_accessible) and no code.
CREATE FUNCTION public.update_structure_element(session_digest text, target_tenant uuid, target_campus uuid, element_kind text, target_element uuid, new_code text, new_name text, new_accessible boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; permission text; scoped boolean; found_row boolean := false; taken boolean := false; payload jsonb; level_of_grade uuid;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_element IS NULL OR element_kind IS NULL
    OR NOT public.structure_text_ok(request_key, 128)
    OR element_kind NOT IN ('campus', 'building', 'floor', 'unit', 'shift', 'level', 'program', 'grade')
    OR (element_kind IN ('building', 'floor', 'unit', 'shift') AND target_campus IS NULL)
    OR (element_kind IN ('campus', 'level', 'program', 'grade') AND target_campus IS NOT NULL)
    OR (element_kind = 'floor' AND (new_code IS NOT NULL OR new_accessible IS NULL OR NOT public.structure_text_ok(new_name, 100)))
    OR (element_kind <> 'floor' AND (new_accessible IS NOT NULL OR NOT public.structure_text_ok(new_code, 40) OR NOT public.structure_text_ok(new_name, 200))) THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  scoped := element_kind IN ('building', 'floor', 'unit', 'shift');
  permission := CASE WHEN element_kind = 'campus' THEN 'campus:manage' WHEN scoped THEN 'structure:manage' ELSE 'academic-catalog:manage' END;
  doc := jsonb_build_object('campus', target_campus, 'kind', element_kind, 'id', target_element, 'code', btrim(new_code),
    'name', btrim(new_name), 'accessible', new_accessible);
  begun := public.structure_begin(session_digest, target_tenant, target_campus, permission, request_key, 'structure.update', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'element', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;

  IF element_kind = 'campus' THEN
    SELECT true INTO found_row FROM public.campuses x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.campuses x WHERE x.tenant_id = target_tenant AND x.code = btrim(new_code) AND x.id <> target_element);
  ELSIF element_kind = 'building' THEN
    SELECT true INTO found_row FROM public.buildings x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.buildings x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.code = btrim(new_code) AND x.id <> target_element);
  ELSIF element_kind = 'floor' THEN
    SELECT true INTO found_row FROM public.floors x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
  ELSIF element_kind = 'unit' THEN
    SELECT true INTO found_row FROM public.academic_units x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_units x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.code = btrim(new_code) AND x.id <> target_element);
  ELSIF element_kind = 'shift' THEN
    SELECT true INTO found_row FROM public.shifts x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.shifts x WHERE x.tenant_id = target_tenant AND x.campus_id = target_campus AND x.code = btrim(new_code) AND x.id <> target_element);
  ELSIF element_kind = 'level' THEN
    SELECT true INTO found_row FROM public.academic_levels x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_levels x WHERE x.tenant_id = target_tenant AND x.code = btrim(new_code) AND x.id <> target_element);
  ELSIF element_kind = 'program' THEN
    SELECT true INTO found_row FROM public.academic_programs x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_programs x WHERE x.tenant_id = target_tenant AND x.code = btrim(new_code) AND x.id <> target_element);
  ELSE
    SELECT true, x.level_id INTO found_row, level_of_grade FROM public.academic_grades x WHERE x.tenant_id = target_tenant AND x.id = target_element FOR UPDATE;
    taken := EXISTS (SELECT 1 FROM public.academic_grades x WHERE x.tenant_id = target_tenant AND x.level_id = level_of_grade AND x.code = btrim(new_code) AND x.id <> target_element);
  END IF;
  IF NOT coalesce(found_row, false) THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found'); END IF;
  IF taken THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate'); END IF;

  IF element_kind = 'campus' THEN UPDATE public.campuses SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  ELSIF element_kind = 'building' THEN UPDATE public.buildings SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  ELSIF element_kind = 'floor' THEN UPDATE public.floors SET label = btrim(new_name), accessible = new_accessible WHERE tenant_id = target_tenant AND id = target_element;
  ELSIF element_kind = 'unit' THEN UPDATE public.academic_units SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  ELSIF element_kind = 'shift' THEN UPDATE public.shifts SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  ELSIF element_kind = 'level' THEN UPDATE public.academic_levels SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  ELSIF element_kind = 'program' THEN UPDATE public.academic_programs SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  ELSE UPDATE public.academic_grades SET code = btrim(new_code), name = btrim(new_name) WHERE tenant_id = target_tenant AND id = target_element;
  END IF;

  payload := CASE WHEN element_kind = 'floor'
    THEN jsonb_build_object('kind', element_kind, 'id', target_element, 'label', btrim(new_name), 'accessible', new_accessible)
    ELSE jsonb_build_object('kind', element_kind, 'id', target_element, 'code', btrim(new_code), 'name', btrim(new_name)) END;
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'structure.update', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'element', payload);
END $fn$;
ALTER FUNCTION public.update_structure_element(text, uuid, uuid, text, uuid, text, text, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.update_structure_element(text, uuid, uuid, text, uuid, text, text, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.update_structure_element(text, uuid, uuid, text, uuid, text, text, boolean, text) TO vinclea_auth;
COMMIT;
