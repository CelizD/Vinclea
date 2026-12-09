BEGIN;
-- F04 slice 10: audit of structure operations. Successful operations are already stored in
-- structure_operations (actor, operation, request, result, time); this migration adds the record
-- of denials and an institution-scoped read.
-- CANDIDATES pending owner approval: permission `structure:audit` (institution-wide, assigned to
-- `institution-admin` only); a denial is recorded only when the session is valid, MFA-satisfied and
-- belongs to an ACTIVE member of that institution (outsiders cannot write into another institution's
-- log); the campus of a denial is the unverified id the caller named; denials are not throttled
-- (retention and rate limits are F10 decisions); reads of the structure are not audited.
INSERT INTO public.permissions (id, key) VALUES (gen_random_uuid(), 'structure:audit') ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.grant_institution_admin_permissions() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT NEW.tenant_id, NEW.id, p.id FROM public.permissions p
  WHERE p.key IN ('structure:manage', 'academic-catalog:manage', 'campus:manage', 'structure:audit')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $$;
CREATE FUNCTION public.backfill_institution_admin_permissions() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.role_permissions (tenant_id, role_id, permission_id)
  SELECT r.tenant_id, r.id, p.id FROM public.roles r
  JOIN public.permissions p ON p.key = 'structure:audit'
  WHERE r.key = 'institution-admin'
  ON CONFLICT DO NOTHING
$$;
ALTER FUNCTION public.backfill_institution_admin_permissions() OWNER TO vinclea_role_defaults;
SELECT public.backfill_institution_admin_permissions();
DROP FUNCTION public.backfill_institution_admin_permissions();

CREATE TABLE public.structure_denials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  operation text NOT NULL CHECK (operation IN ('building.create', 'floor.create', 'level.create', 'program.create', 'grade.create', 'unit.create',
    'shift.create', 'block.create', 'exception.create', 'campus.create', 'structure.set_active', 'structure.update')),
  -- The campus the caller named; deliberately without a foreign key (it is unverified input).
  campus_id uuid,
  occurred_at timestamptz(3) NOT NULL DEFAULT now()
);
CREATE INDEX structure_denials_tenant_time_idx ON public.structure_denials (tenant_id, occurred_at DESC, id DESC);
ALTER TABLE public.structure_denials ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.structure_denials FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.structure_denials FROM PUBLIC, vinclea_runtime, vinclea_auth;
GRANT SELECT, INSERT ON public.structure_denials TO vinclea_structure;
CREATE POLICY structure_read ON public.structure_denials FOR SELECT TO vinclea_structure USING (tenant_id = public.current_tenant_id());
CREATE POLICY structure_insert ON public.structure_denials FOR INSERT TO vinclea_structure WITH CHECK (tenant_id = public.current_tenant_id());

-- Must run after the caller applied the tenant setting. Records nothing for unknown sessions or non-members.
CREATE FUNCTION public.record_structure_denial(session_digest text, target_tenant uuid, target_campus uuid, operation_name text) RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
  INSERT INTO public.structure_denials (tenant_id, actor_user_id, operation, campus_id)
  SELECT t.id, u.id, operation_name, target_campus
  FROM public.browser_sessions s
  JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
  JOIN public.tenants t ON t.id = target_tenant AND t.status = 'ACTIVE'
  JOIN public.memberships m ON m.tenant_id = t.id AND m.user_id = u.id AND m.status = 'ACTIVE'
  WHERE s.digest = session_digest AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp()
    AND (s.mfa_verified OR NOT public.user_requires_mfa(u.id))
$$;
ALTER FUNCTION public.record_structure_denial(text, uuid, uuid, text) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.record_structure_denial(text, uuid, uuid, text) FROM PUBLIC, vinclea_runtime, vinclea_auth;

-- Record the denial in every write path that authorizes first.
DO $$
DECLARE
  patches text[][] := ARRAY[
    ARRAY['structure_begin', 'IF actor IS NULL THEN RETURN jsonb_build_object(''outcome'', ''forbidden''); END IF;',
      'IF actor IS NULL THEN PERFORM public.record_structure_denial(session_digest, target_tenant, target_campus, operation_name); RETURN jsonb_build_object(''outcome'', ''forbidden''); END IF;'],
    ARRAY['create_campus_building', 'IF actor IS NULL THEN PERFORM set_config(''vinclea.tenant_id'', '''', true); RETURN jsonb_build_object(''outcome'', ''forbidden''); END IF;',
      'IF actor IS NULL THEN PERFORM public.record_structure_denial(session_digest, target_tenant, target_campus, ''building.create''); PERFORM set_config(''vinclea.tenant_id'', '''', true); RETURN jsonb_build_object(''outcome'', ''forbidden''); END IF;'],
    ARRAY['create_campus_floor', 'IF actor IS NULL THEN PERFORM set_config(''vinclea.tenant_id'', '''', true); RETURN jsonb_build_object(''outcome'', ''forbidden''); END IF;',
      'IF actor IS NULL THEN PERFORM public.record_structure_denial(session_digest, target_tenant, target_campus, ''floor.create''); PERFORM set_config(''vinclea.tenant_id'', '''', true); RETURN jsonb_build_object(''outcome'', ''forbidden''); END IF;'],
    -- The scope also reports whether the member may read the audit.
    ARRAY['read_my_structure_scope', '''campuses'', coalesce((',
      '''canAudit'', EXISTS (
        SELECT 1 FROM public.membership_roles mr
        JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
        JOIN public.permissions p ON p.id = rp.permission_id AND p.key = ''structure:audit''
        WHERE mr.tenant_id = m.tenant_id AND mr.membership_id = m.id),
      ''campuses'', coalesce(('],
    ARRAY['read_my_structure_scope', 'OR (entry->>''canCreateCampus'')::boolean;', 'OR (entry->>''canCreateCampus'')::boolean OR (entry->>''canAudit'')::boolean;']
  ];
  i integer; def text; patched text;
BEGIN
  FOR i IN 1..array_length(patches, 1) LOOP
    SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p
      WHERE p.pronamespace = 'public'::regnamespace AND p.proname = patches[i][1];
    patched := replace(def, patches[i][2], patches[i][3]);
    IF def IS NULL OR patched = def THEN RAISE EXCEPTION 'patch % (%) did not apply', patches[i][1], i; END IF;
    EXECUTE patched;
  END LOOP;
END $$;

-- Newest first; keyset pagination on (occurred_at, id). Operation ids are a digest so the
-- caller's idempotency keys are not exposed. Only identifiers and operation names are returned.
CREATE FUNCTION public.read_structure_audit(session_digest text, target_tenant uuid, cursor_at timestamptz, cursor_id text, page_size integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
DECLARE rows_found jsonb; more boolean;
BEGIN
  IF session_digest IS NULL OR target_tenant IS NULL OR page_size IS NULL OR page_size NOT BETWEEN 1 AND 100
    OR (cursor_at IS NULL) <> (cursor_id IS NULL) OR length(cursor_id) > 100 OR cursor_id ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome', 'invalid');
  END IF;
  PERFORM set_config('vinclea.tenant_id', target_tenant::text, true);
  IF public.authorize_tenant_actor(session_digest, target_tenant, NULL, 'structure:audit') IS NULL THEN
    PERFORM set_config('vinclea.tenant_id', '', true); RETURN jsonb_build_object('outcome', 'forbidden');
  END IF;
  WITH ev AS (
    SELECT o.occurred_at AS at, 'op:' || md5(o.actor_user_id::text || ':' || o.idempotency_key) AS id, 'operation' AS kind, o.operation,
           o.actor_user_id AS actor, coalesce(o.request->>'campus', o.result->>'campusId') AS campus, o.result->>'id' AS element
    FROM public.structure_operations o WHERE o.tenant_id = target_tenant
    UNION ALL
    SELECT d.occurred_at, 'den:' || d.id::text, 'denial', d.operation, d.actor_user_id, d.campus_id::text, NULL
    FROM public.structure_denials d WHERE d.tenant_id = target_tenant
  ), page AS (
    SELECT * FROM ev WHERE cursor_at IS NULL OR (ev.at, ev.id) < (cursor_at, cursor_id)
    ORDER BY ev.at DESC, ev.id DESC LIMIT page_size + 1
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'at', x.at, 'kind', x.kind, 'operation', x.operation,
           'actorUserId', x.actor, 'campusId', x.campus, 'elementId', x.element) ORDER BY x.at DESC, x.id DESC), '[]'::jsonb),
         (SELECT count(*) FROM page) > page_size
  INTO rows_found, more
  FROM (SELECT * FROM page ORDER BY at DESC, id DESC LIMIT page_size) x;
  PERFORM set_config('vinclea.tenant_id', '', true);
  RETURN jsonb_build_object('outcome', 'ok', 'events', rows_found, 'hasMore', more);
END $fn$;
ALTER FUNCTION public.read_structure_audit(text, uuid, timestamptz, text, integer) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.read_structure_audit(text, uuid, timestamptz, text, integer) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_structure_audit(text, uuid, timestamptz, text, integer) TO vinclea_auth;
COMMIT;
