BEGIN;
-- F04 slice 2: server-side operations to create buildings and floors inside a
-- campus. The caller supplies only a session digest; the user, tenant
-- membership, permission and campus grant are verified in PostgreSQL.
-- CANDIDATE: permission key `structure:manage`; no role receives it automatically
-- (granting it to `institution-admin` at onboarding needs owner approval).
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'structure:manage')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE public.structure_operations (
  tenant_id uuid NOT NULL,
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 1 AND 128),
  operation text NOT NULL CHECK (operation IN ('building.create', 'floor.create')),
  request jsonb NOT NULL,
  result jsonb NOT NULL,
  occurred_at timestamptz(3) NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, actor_user_id, idempotency_key),
  FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
ALTER TABLE public.structure_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.structure_operations FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.structure_operations FROM PUBLIC, vinclea_runtime, vinclea_auth;

CREATE ROLE vinclea_structure NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_structure;
GRANT EXECUTE ON FUNCTION public.current_tenant_id() TO vinclea_structure;
GRANT EXECUTE ON FUNCTION public.user_requires_mfa(uuid) TO vinclea_structure;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_structure;
GRANT SELECT (id, status) ON public.users TO vinclea_structure;
GRANT SELECT (id, status) ON public.tenants TO vinclea_structure;
GRANT SELECT (id, tenant_id, user_id, status) ON public.memberships TO vinclea_structure;
GRANT SELECT (tenant_id, membership_id, role_id) ON public.membership_roles TO vinclea_structure;
GRANT SELECT (tenant_id, role_id, permission_id) ON public.role_permissions TO vinclea_structure;
GRANT SELECT (id, key) ON public.permissions TO vinclea_structure;
GRANT SELECT (tenant_id, membership_id, campus_id) ON public.campus_grants TO vinclea_structure;
GRANT SELECT (id, tenant_id) ON public.campuses TO vinclea_structure;
GRANT SELECT, INSERT ON public.buildings, public.floors, public.structure_operations TO vinclea_structure;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['memberships','membership_roles','role_permissions','campus_grants','campuses','buildings','floors','structure_operations'] LOOP
    EXECUTE format('CREATE POLICY structure_read ON public.%I FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id())', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['buildings','floors','structure_operations'] LOOP
    EXECUTE format('CREATE POLICY structure_insert ON public.%I FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id())', t);
  END LOOP;
END $$;
CREATE POLICY structure_read ON public.tenants FOR SELECT TO vinclea_structure USING (id = public.current_tenant_id());

-- Returns the actor's user id, or NULL for any failure (no detail is leaked).
-- Must run after the tenant setting is applied.
CREATE FUNCTION public.authorize_structure_actor(session_digest text, target_tenant uuid, target_campus uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT s.user_id
  FROM public.browser_sessions s
  JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
  JOIN public.tenants t ON t.id = target_tenant AND t.status = 'ACTIVE'
  JOIN public.memberships m ON m.tenant_id = t.id AND m.user_id = u.id AND m.status = 'ACTIVE'
  WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp()
    AND (s.mfa_verified OR NOT public.user_requires_mfa(u.id))
    AND EXISTS (
      SELECT 1 FROM public.campus_grants g
      WHERE g.tenant_id = m.tenant_id AND g.membership_id = m.id AND g.campus_id = target_campus)
    AND EXISTS (
      SELECT 1 FROM public.membership_roles mr
      JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
      JOIN public.permissions p ON p.id = rp.permission_id AND p.key = 'structure:manage'
      WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id)
$$;
ALTER FUNCTION public.authorize_structure_actor(text, uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.authorize_structure_actor(text, uuid, uuid) FROM PUBLIC, vinclea_runtime;

CREATE FUNCTION public.create_campus_building(session_digest text, target_tenant uuid, target_campus uuid, building_code text, building_name text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE actor uuid; prior public.structure_operations%ROWTYPE; request_doc jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR building_code IS NULL
    OR building_name IS NULL OR request_key IS NULL
    OR length(btrim(building_code)) NOT BETWEEN 1 AND 40 OR building_code ~ '[[:cntrl:]]'
    OR length(btrim(building_name)) NOT BETWEEN 1 AND 200 OR building_name ~ '[[:cntrl:]]'
    OR length(request_key) NOT BETWEEN 1 AND 128 OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  actor := public.authorize_structure_actor(session_digest, target_tenant, target_campus);
  IF actor IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_tenant::text || ':' || actor::text || ':' || request_key, 0));
  -- Re-check after waiting so a revoked session or grant cannot replay or create.
  IF public.authorize_structure_actor(session_digest, target_tenant, target_campus) IS DISTINCT FROM actor THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  request_doc := jsonb_build_object('campus', target_campus, 'code', btrim(building_code), 'name', btrim(building_name));
  SELECT * INTO prior FROM public.structure_operations o
    WHERE o.tenant_id = target_tenant AND o.actor_user_id = actor AND o.idempotency_key = request_key;
  IF FOUND THEN
    PERFORM set_config('vinclea.tenant_id', '', true);
    IF prior.operation <> 'building.create' OR prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'building', prior.result);
  END IF;
  IF EXISTS (SELECT 1 FROM public.buildings b WHERE b.tenant_id = target_tenant AND b.campus_id = target_campus AND b.code = btrim(building_code)) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.buildings (tenant_id, campus_id, code, name)
    VALUES (target_tenant, target_campus, btrim(building_code), btrim(building_name)) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'code', btrim(building_code), 'name', btrim(building_name));
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, actor, request_key, 'building.create', request_doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'building', payload);
END $fn$;
ALTER FUNCTION public.create_campus_building(text, uuid, uuid, text, text, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_campus_building(text, uuid, uuid, text, text, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_campus_building(text, uuid, uuid, text, text, text) TO vinclea_auth;

CREATE FUNCTION public.create_campus_floor(session_digest text, target_tenant uuid, target_campus uuid, target_building uuid, floor_level integer, floor_label text, floor_accessible boolean, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE actor uuid; prior public.structure_operations%ROWTYPE; request_doc jsonb; new_id uuid; payload jsonb;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR target_campus IS NULL OR target_building IS NULL
    OR floor_level IS NULL OR floor_label IS NULL OR floor_accessible IS NULL OR request_key IS NULL
    OR floor_level NOT BETWEEN -10 AND 200
    OR length(btrim(floor_label)) NOT BETWEEN 1 AND 100 OR floor_label ~ '[[:cntrl:]]'
    OR length(request_key) NOT BETWEEN 1 AND 128 OR length(btrim(request_key)) = 0 OR request_key ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  actor := public.authorize_structure_actor(session_digest, target_tenant, target_campus);
  IF actor IS NULL THEN PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_tenant::text || ':' || actor::text || ':' || request_key, 0));
  IF public.authorize_structure_actor(session_digest, target_tenant, target_campus) IS DISTINCT FROM actor THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  request_doc := jsonb_build_object('campus', target_campus, 'building', target_building, 'level', floor_level,
    'label', btrim(floor_label), 'accessible', floor_accessible);
  SELECT * INTO prior FROM public.structure_operations o
    WHERE o.tenant_id = target_tenant AND o.actor_user_id = actor AND o.idempotency_key = request_key;
  IF FOUND THEN
    PERFORM set_config('vinclea.tenant_id', '', true);
    IF prior.operation <> 'floor.create' OR prior.request <> request_doc THEN RETURN jsonb_build_object('outcome', 'conflict'); END IF;
    RETURN jsonb_build_object('outcome', 'ok', 'floor', prior.result);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buildings b WHERE b.tenant_id = target_tenant AND b.campus_id = target_campus AND b.id = target_building) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'not_found');
  END IF;
  IF EXISTS (SELECT 1 FROM public.floors f WHERE f.tenant_id = target_tenant AND f.campus_id = target_campus
             AND f.building_id = target_building AND f.level = floor_level) THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'duplicate');
  END IF;
  INSERT INTO public.floors (tenant_id, campus_id, building_id, level, label, accessible)
    VALUES (target_tenant, target_campus, target_building, floor_level, btrim(floor_label), floor_accessible) RETURNING id INTO new_id;
  payload := jsonb_build_object('id', new_id, 'campusId', target_campus, 'buildingId', target_building,
    'level', floor_level, 'label', btrim(floor_label), 'accessible', floor_accessible);
  INSERT INTO public.structure_operations (tenant_id, actor_user_id, idempotency_key, operation, request, result)
    VALUES (target_tenant, actor, request_key, 'floor.create', request_doc, payload);
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'floor', payload);
END $fn$;
ALTER FUNCTION public.create_campus_floor(text, uuid, uuid, uuid, integer, text, boolean, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.create_campus_floor(text, uuid, uuid, uuid, integer, text, boolean, text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.create_campus_floor(text, uuid, uuid, uuid, integer, text, boolean, text) TO vinclea_auth;
COMMIT;
