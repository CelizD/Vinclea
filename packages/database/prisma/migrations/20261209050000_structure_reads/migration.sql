BEGIN;
-- F04 slice 6: read side of the institutional structure.
-- CANDIDATE: reading is limited to holders of the same permission that allows managing
-- (structure:manage + campus grant for campus data, academic-catalog:manage for the catalog).
-- A dedicated read permission needs owner approval.

-- Discovery of the actor's own scope spans institutions, so it runs under a separate
-- role with cross-institution read policies limited to the columns below; the function
-- filters by the session's user and never returns another user's data.
CREATE ROLE vinclea_structure_discovery NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_structure_discovery;
GRANT SELECT (code, name) ON public.campuses TO vinclea_structure;
GRANT EXECUTE ON FUNCTION public.user_requires_mfa(uuid) TO vinclea_structure_discovery;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_structure_discovery;
GRANT SELECT (id, status) ON public.users TO vinclea_structure_discovery;
GRANT SELECT (id, name, timezone, status) ON public.tenants TO vinclea_structure_discovery;
GRANT SELECT (id, tenant_id, user_id, status) ON public.memberships TO vinclea_structure_discovery;
GRANT SELECT (tenant_id, membership_id, role_id) ON public.membership_roles TO vinclea_structure_discovery;
GRANT SELECT (tenant_id, role_id, permission_id) ON public.role_permissions TO vinclea_structure_discovery;
GRANT SELECT (id, key) ON public.permissions TO vinclea_structure_discovery;
GRANT SELECT (tenant_id, membership_id, campus_id) ON public.campus_grants TO vinclea_structure_discovery;
GRANT SELECT (id, tenant_id, code, name) ON public.campuses TO vinclea_structure_discovery;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tenants','memberships','membership_roles','role_permissions','campus_grants','campuses'] LOOP
    EXECUTE format('CREATE POLICY structure_discovery ON public.%I FOR SELECT TO vinclea_structure_discovery USING (true)', t);
  END LOOP;
END $$;

CREATE FUNCTION public.read_my_structure_scope(session_digest text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE actor uuid; result jsonb;
BEGIN
  IF session_digest IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT s.user_id INTO actor FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp()
      AND (s.mfa_verified OR NOT public.user_requires_mfa(u.id));
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry->>'name', entry->>'id'), '[]'::jsonb) INTO result FROM (
    SELECT jsonb_build_object(
      'id', t.id, 'name', t.name, 'timezone', t.timezone,
      'canManageCatalog', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = 'academic-catalog:manage'
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      'campuses', coalesce((
        SELECT jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name) ORDER BY c.code)
        FROM public.campus_grants g JOIN public.campuses c ON c.tenant_id = g.tenant_id AND c.id = g.campus_id
        WHERE g.tenant_id = m.tenant_id AND g.membership_id = m.id AND EXISTS (
          SELECT 1 FROM public.membership_roles mr
          JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
          JOIN public.permissions p ON p.id = rp.permission_id AND p.key = 'structure:manage'
          WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id)
      ), '[]'::jsonb)) AS entry
    FROM public.memberships m JOIN public.tenants t ON t.id = m.tenant_id AND t.status = 'ACTIVE'
    WHERE m.user_id = actor AND m.status = 'ACTIVE'
  ) scope
  WHERE jsonb_array_length(entry->'campuses') > 0 OR (entry->>'canManageCatalog')::boolean;
  RETURN jsonb_build_object('outcome', 'ok', 'institutions', result);
END $fn$;
ALTER FUNCTION public.read_my_structure_scope(text) OWNER TO vinclea_structure_discovery;
REVOKE ALL ON FUNCTION public.read_my_structure_scope(text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_my_structure_scope(text) TO vinclea_auth;

CREATE FUNCTION public.read_campus_structure(session_digest text, target_tenant uuid, target_campus uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, target_campus, 'structure:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT jsonb_build_object(
    'campus', (SELECT jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name) FROM public.campuses c WHERE c.tenant_id = target_tenant AND c.id = target_campus),
    'buildings', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'floors', coalesce((
        SELECT jsonb_agg(jsonb_build_object('id', f.id, 'level', f.level, 'label', f.label, 'accessible', f.accessible) ORDER BY f.level)
        FROM public.floors f WHERE f.tenant_id = b.tenant_id AND f.campus_id = b.campus_id AND f.building_id = b.id), '[]'::jsonb)) ORDER BY b.code)
      FROM public.buildings b WHERE b.tenant_id = target_tenant AND b.campus_id = target_campus), '[]'::jsonb),
    'units', coalesce((SELECT jsonb_agg(jsonb_build_object('id', u.id, 'code', u.code, 'name', u.name, 'parentId', u.parent_id) ORDER BY u.code)
      FROM public.academic_units u WHERE u.tenant_id = target_tenant AND u.campus_id = target_campus), '[]'::jsonb),
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'name', s.name, 'blocks', coalesce((
        SELECT jsonb_agg(jsonb_build_object('id', k.id, 'weekday', k.weekday, 'start', to_char(k.starts_at, 'HH24:MI:SS'), 'end', to_char(k.ends_at, 'HH24:MI:SS')) ORDER BY k.weekday, k.starts_at)
        FROM public.schedule_blocks k WHERE k.tenant_id = s.tenant_id AND k.campus_id = s.campus_id AND k.shift_id = s.id), '[]'::jsonb)) ORDER BY s.code)
      FROM public.shifts s WHERE s.tenant_id = target_tenant AND s.campus_id = target_campus), '[]'::jsonb),
    'exceptions', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'date', e.exception_date, 'kind', e.kind, 'reason', e.reason, 'shiftId', e.shift_id, 'blocks', coalesce((
        SELECT jsonb_agg(jsonb_build_object('start', to_char(k.starts_at, 'HH24:MI:SS'), 'end', to_char(k.ends_at, 'HH24:MI:SS')) ORDER BY k.starts_at)
        FROM public.calendar_exception_blocks k WHERE k.tenant_id = e.tenant_id AND k.exception_id = e.id), '[]'::jsonb)) ORDER BY e.exception_date, e.id)
      FROM public.calendar_exceptions e WHERE e.tenant_id = target_tenant AND e.campus_id = target_campus), '[]'::jsonb)
  ) INTO result;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'structure', result);
END $fn$;
ALTER FUNCTION public.read_campus_structure(text, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_campus_structure(text, uuid, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_campus_structure(text, uuid, uuid) TO vinclea_auth;

CREATE FUNCTION public.read_academic_catalog(session_digest text, target_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE result jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'academic-catalog:manage') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'code', l.code, 'name', l.name, 'position', l.position,
      'programs', coalesce((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'code', p.code, 'name', p.name, 'active', p.active) ORDER BY p.code)
        FROM public.academic_programs p WHERE p.tenant_id = l.tenant_id AND p.level_id = l.id), '[]'::jsonb),
      'grades', coalesce((SELECT jsonb_agg(jsonb_build_object('id', g.id, 'code', g.code, 'name', g.name, 'position', g.position, 'programId', g.program_id) ORDER BY g.position, g.code)
        FROM public.academic_grades g WHERE g.tenant_id = l.tenant_id AND g.level_id = l.id), '[]'::jsonb)) ORDER BY l.position, l.code), '[]'::jsonb)
    INTO result FROM public.academic_levels l WHERE l.tenant_id = target_tenant;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'levels', result);
END $fn$;
ALTER FUNCTION public.read_academic_catalog(text, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_academic_catalog(text, uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_academic_catalog(text, uuid) TO vinclea_auth;
COMMIT;
