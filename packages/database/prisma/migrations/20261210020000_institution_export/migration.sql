BEGIN;
-- RF-10.05 (CANDIDATE pending owner approval): self-service export of ONE institution's own data, for the end of the service and for portability.
-- Candidate decisions: permission `institution:export` (assigned to `institution-admin`; MFA applies through authorize_tenant_actor); format `vinclea.institution-export` v1
-- (a single JSON document); every export is audited (operation `institution.export`, counts only, never the data); it is NOT blocked by a suspended or cancelled
-- subscription (that is its purpose), so it deliberately does not use structure_begin. Excluded on purpose: identities and e-mail addresses, sessions, invitations,
-- portal link digests, subscription and payment records, imports, scheduling snapshots/jobs (derived) and the audit trail. Retention policy stays pending.
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'institution:export') ON CONFLICT (key) DO NOTHING;
DO $patch$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.grant_institution_admin_permissions()'::regprocedure);
  IF position('''subscription:view'')' IN def) = 0 THEN RAISE EXCEPTION 'unexpected permission list'; END IF;
  EXECUTE replace(def, '''subscription:view'')', '''subscription:view'', ''institution:export'')');
END $patch$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r JOIN public.permissions p ON p.key = 'institution:export'
  WHERE r.key = 'institution-admin' ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

DO $patch$
DECLARE name text; def text;
BEGIN
  FOR name IN SELECT unnest(ARRAY['structure_operations', 'structure_denials']) LOOP
    SELECT pg_get_constraintdef(c.oid) INTO def FROM pg_constraint c WHERE c.conname = name || '_operation_check';
    IF position('''portalshare.revoke''::text]' IN def) = 0 THEN RAISE EXCEPTION 'unexpected operation list'; END IF;
    EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT %I', name, name || '_operation_check');
    EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I %s', name, name || '_operation_check',
      replace(def, '''portalshare.revoke''::text]', '''portalshare.revoke''::text, ''institution.export''::text]'));
  END LOOP;
END $patch$;

CREATE FUNCTION public.export_institution_data(session_digest text, target_tenant uuid, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE actor uuid; data jsonb; summary jsonb; tenant_row jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  actor := public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'institution:export');
  IF actor IS NULL THEN
    PERFORM public.record_structure_denial(session_digest, target_tenant, NULL, 'institution.export');
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT jsonb_build_object('name', t.name, 'timezone', t.timezone, 'status', t.status) INTO tenant_row FROM public.tenants t WHERE t.id = target_tenant;
  data := jsonb_build_object(
    'structure', jsonb_build_object(
      'campuses', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.campuses x WHERE x.tenant_id = target_tenant),
      'buildings', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.buildings x WHERE x.tenant_id = target_tenant),
      'floors', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.floors x WHERE x.tenant_id = target_tenant),
      'shifts', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.shifts x WHERE x.tenant_id = target_tenant),
      'scheduleBlocks', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.schedule_blocks x WHERE x.tenant_id = target_tenant),
      'calendarExceptions', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.calendar_exceptions x WHERE x.tenant_id = target_tenant),
      'calendarExceptionBlocks', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.calendar_exception_blocks x WHERE x.tenant_id = target_tenant),
      'academicUnits', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_units x WHERE x.tenant_id = target_tenant),
      'spaces', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.spaces x WHERE x.tenant_id = target_tenant),
      'equipmentTypes', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.equipment_types x WHERE x.tenant_id = target_tenant),
      'spaceEquipment', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.space_equipment x WHERE x.tenant_id = target_tenant),
      'spaceAvailabilityWindows', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.space_availability_windows x WHERE x.tenant_id = target_tenant),
      'spaceReservations', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.space_reservations x WHERE x.tenant_id = target_tenant)),
    'academics', jsonb_build_object(
      'levels', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_levels x WHERE x.tenant_id = target_tenant),
      'programs', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_programs x WHERE x.tenant_id = target_tenant),
      'grades', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_grades x WHERE x.tenant_id = target_tenant),
      'periods', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_periods x WHERE x.tenant_id = target_tenant),
      'subjects', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_subjects x WHERE x.tenant_id = target_tenant),
      'teachers', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_teachers x WHERE x.tenant_id = target_tenant),
      'groups', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.academic_groups x WHERE x.tenant_id = target_tenant),
      'curriculumEntries', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.curriculum_entries x WHERE x.tenant_id = target_tenant),
      'curriculumSpaceRules', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.curriculum_space_rules x WHERE x.tenant_id = target_tenant),
      'groupSpaceNeeds', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.group_space_needs x WHERE x.tenant_id = target_tenant),
      'spaceAssignments', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.space_assignments x WHERE x.tenant_id = target_tenant),
      'teachingAssignments', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.teaching_assignments x WHERE x.tenant_id = target_tenant),
      'jointSessions', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.joint_sessions x WHERE x.tenant_id = target_tenant),
      'jointSessionMembers', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.joint_session_members x WHERE x.tenant_id = target_tenant),
      'teacherAvailabilityWindows', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.teacher_availability_windows x WHERE x.tenant_id = target_tenant),
      'teacherAvailabilityExceptions', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.teacher_availability_exceptions x WHERE x.tenant_id = target_tenant),
      'teacherExceptionWindows', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.teacher_exception_windows x WHERE x.tenant_id = target_tenant)),
    'schedules', jsonb_build_object(
      'versions', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.schedule_versions x WHERE x.tenant_id = target_tenant),
      'assignments', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.schedule_assignments x WHERE x.tenant_id = target_tenant),
      'publications', (SELECT coalesce(jsonb_agg(to_jsonb(x) - 'tenant_id' ORDER BY to_jsonb(x)::text), '[]'::jsonb) FROM public.schedule_publications x WHERE x.tenant_id = target_tenant)));
  summary := jsonb_build_object('structure', (SELECT jsonb_object_agg(k, jsonb_array_length(v)) FROM jsonb_each(data->'structure') e(k, v)),
    'academics', (SELECT jsonb_object_agg(k, jsonb_array_length(v)) FROM jsonb_each(data->'academics') e(k, v)),
    'schedules', (SELECT jsonb_object_agg(k, jsonb_array_length(v)) FROM jsonb_each(data->'schedules') e(k, v)));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, actor, request_key, 'institution.export', '{}'::jsonb, summary) ON CONFLICT DO NOTHING;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'export', jsonb_build_object('format', 'vinclea.institution-export', 'version', 1,
    'exportedAt', to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'institution', tenant_row, 'counts', summary) || data);
END $fn$;
ALTER FUNCTION public.export_institution_data(text, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.export_institution_data(text, uuid, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.export_institution_data(text, uuid, text) TO vinclea_auth;

-- The institution scope reports whether the member may export the institution's data.
DO $$
DECLARE def text; patched text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'read_my_structure_scope';
  patched := replace(def, '''campuses'', coalesce((',
    '''canExport'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''institution:export''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce((');
  IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'scope patch 1 did not apply'; END IF;
  def := patched;
  patched := replace(def, 'OR (entry->>''canSubscription'')::boolean;', 'OR (entry->>''canSubscription'')::boolean OR (entry->>''canExport'')::boolean;');
  IF patched = def THEN RAISE EXCEPTION 'scope patch 2 did not apply'; END IF;
  EXECUTE patched;
END $$;
COMMIT;
