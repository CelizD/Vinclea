BEGIN;
-- F04: creating a campus (RF-01.02). Owner decision (2026-12-09): the institution administrator is
-- granted the campus they create, and the plan's `campuses` limit applies.
-- CANDIDATE: dedicated institution-wide permission `campus:manage` (assigned to `institution-admin`,
-- like the other F04 permissions). The commercial right is checked with resolve_tenant_entitlement:
-- only a trial/active subscription whose plan includes `campuses` allows creation (candidate policy
-- from F03); a null limit means no numerical cap. Without such a subscription creation is refused
-- as `not_entitled` — subscription activation belongs to F11.
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'campus:manage') ON CONFLICT (key) DO NOTHING;

ALTER TABLE public.structure_operations DROP CONSTRAINT structure_operations_operation_check;
ALTER TABLE public.structure_operations ADD CONSTRAINT structure_operations_operation_check
  CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
                       'shift.create', 'block.create', 'exception.create', 'campus.create'));

-- institution-admin also receives campus:manage (new roles through the trigger, existing ones backfilled).
CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r
  JOIN public.permissions p ON p.key = 'campus:manage'
  WHERE r.key = 'institution-admin'
  ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

GRANT INSERT (id, tenant_id, code, name) ON public.campuses TO vinclea_structure;
GRANT INSERT ON public.campus_grants TO vinclea_structure;
CREATE POLICY structure_insert ON public.campuses FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id());
CREATE POLICY structure_insert ON public.campus_grants FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id());
GRANT EXECUTE ON FUNCTION public.resolve_tenant_entitlement(uuid, text) TO vinclea_structure;

CREATE FUNCTION public.create_institution_campus(session_digest text, target_tenant uuid, campus_code text, campus_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE doc jsonb; begun jsonb; new_id uuid := gen_random_uuid(); payload jsonb; right_state jsonb; campus_count integer; member uuid;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL
    OR NOT public.structure_text_ok(campus_code, 40) OR NOT public.structure_text_ok(campus_name, 200)
    OR NOT public.structure_text_ok(request_key, 128) THEN RETURN jsonb_build_object('outcome', 'invalid'); END IF;
  doc := jsonb_build_object('code', btrim(campus_code), 'name', btrim(campus_name));
  begun := public.structure_begin(session_digest, target_tenant, NULL, 'campus:manage', request_key, 'campus.create', doc);
  IF begun->>'outcome' = 'replay' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'ok', 'campus', begun->'result'); END IF;
  IF begun->>'outcome' <> 'proceed' THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN begun - 'actor' - 'result'; END IF;
  -- Serialize creation per institution so the limit cannot be exceeded by concurrent requests.
  PERFORM pg_advisory_xact_lock(hashtextextended('campuses:' || target_tenant::text, 0));
  right_state := public.resolve_tenant_entitlement(target_tenant, 'campuses');
  IF NOT (right_state->>'granted')::boolean THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_entitled');
  END IF;
  SELECT count(*) INTO campus_count FROM public.campuses c WHERE c.tenant_id = target_tenant;
  IF right_state->'limit' <> 'null'::jsonb AND campus_count >= (right_state->>'limit')::integer THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'limit_reached');
  END IF;
  IF EXISTS (SELECT 1 FROM public.campuses c WHERE c.tenant_id = target_tenant AND c.code = btrim(campus_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  SELECT m.id INTO member FROM public.memberships m
    WHERE m.tenant_id = target_tenant AND m.user_id = (begun->>'actor')::uuid AND m.status = 'ACTIVE';
  IF member IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  INSERT INTO public.campuses (id, tenant_id, code, name) VALUES (new_id, target_tenant, btrim(campus_code), btrim(campus_name));
  -- The creator is granted the campus they create (owner decision); other members are not.
  INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id) VALUES (target_tenant, member, new_id);
  payload := jsonb_build_object('id', new_id, 'code', btrim(campus_code), 'name', btrim(campus_name));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, (begun->>'actor')::uuid, request_key, 'campus.create', doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'campus', payload);
END $fn$;
ALTER FUNCTION public.create_institution_campus(text, uuid, text, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_institution_campus(text, uuid, text, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_institution_campus(text, uuid, text, text, text) TO vinclea_auth;

-- Scope discovery also reports whether the member may create campuses.
CREATE OR REPLACE FUNCTION public.read_my_structure_scope(session_digest text)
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
      'canCreateCampus', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = 'campus:manage'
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
  WHERE jsonb_array_length(entry->'campuses') > 0 OR (entry->>'canManageCatalog')::boolean OR (entry->>'canCreateCampus')::boolean;
  RETURN jsonb_build_object('outcome', 'ok', 'institutions', result);
END $fn$;
COMMIT;
