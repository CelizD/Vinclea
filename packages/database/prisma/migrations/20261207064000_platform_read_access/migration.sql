BEGIN;
-- Platform permissions are separate from institutional roles.
CREATE TABLE public.platform_catalog_readers (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
REVOKE ALL ON public.platform_catalog_readers FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_platform_read NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_platform_read;
GRANT SELECT ON public.platform_catalog_readers, public.plan_versions, public.plan_entitlements TO vinclea_platform_read;
GRANT SELECT (id, status) ON public.users TO vinclea_platform_read;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified) ON public.browser_sessions TO vinclea_platform_read;
GRANT SELECT (id, slug, name, timezone, status) ON public.tenants TO vinclea_platform_read;
CREATE POLICY platform_catalog_read ON public.tenants FOR SELECT TO vinclea_platform_read USING (true);

-- Evaluate the current session and its explicit grant in the same statement as
-- the catalog query. Never accept a user ID or tenant scope from the browser.
CREATE FUNCTION public.read_platform_catalog(session_digest text, catalog text, after_id uuid, page_size integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE result jsonb;
BEGIN
  IF page_size IS NULL OR page_size NOT BETWEEN 1 AND 100
    OR catalog IS NULL OR catalog NOT IN ('tenants', 'plans') THEN
    RAISE EXCEPTION 'Invalid catalog query' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.browser_sessions s
    JOIN public.users u ON u.id = s.user_id AND u.status = 'ACTIVE'
    JOIN public.platform_catalog_readers p ON p.user_id = u.id
    WHERE s.digest = session_digest AND s.revoked_at IS NULL
      AND s.expires_at > now() AND s.mfa_verified
  ) THEN RETURN NULL; END IF;
  IF catalog = 'tenants' THEN
    WITH page AS (
      SELECT id, jsonb_build_object('id', id, 'slug', slug, 'name', name,
        'timezone', timezone, 'status', status) AS item
      FROM public.tenants WHERE after_id IS NULL OR id > after_id
      ORDER BY id LIMIT page_size + 1
    ), visible AS (SELECT * FROM page ORDER BY id LIMIT page_size)
    SELECT jsonb_build_object('items', coalesce(jsonb_agg(item ORDER BY id), '[]'::jsonb),
      'nextCursor', CASE WHEN (SELECT count(*) FROM page) > page_size
        THEN (SELECT id FROM visible ORDER BY id DESC LIMIT 1) ELSE NULL END)
    INTO result FROM visible;
  ELSE
    WITH page AS (
      SELECT p.id, jsonb_build_object('id', p.id, 'key', p.key, 'name', p.name,
        'version', p.version, 'entitlements', coalesce((
          SELECT jsonb_agg(jsonb_build_object('key', e.key, 'limit', e."limit") ORDER BY e.key)
          FROM public.plan_entitlements e WHERE e.plan_version_id = p.id
        ), '[]'::jsonb)) AS item
      FROM public.plan_versions p WHERE after_id IS NULL OR p.id > after_id
      ORDER BY p.id LIMIT page_size + 1
    ), visible AS (SELECT * FROM page ORDER BY id LIMIT page_size)
    SELECT jsonb_build_object('items', coalesce(jsonb_agg(item ORDER BY id), '[]'::jsonb),
      'nextCursor', CASE WHEN (SELECT count(*) FROM page) > page_size
        THEN (SELECT id FROM visible ORDER BY id DESC LIMIT 1) ELSE NULL END)
    INTO result FROM visible;
  END IF;
  RETURN result;
END $$;
ALTER FUNCTION public.read_platform_catalog(text, text, uuid, integer) OWNER TO vinclea_platform_read;
REVOKE ALL ON FUNCTION public.read_platform_catalog(text, text, uuid, integer) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.read_platform_catalog(text, text, uuid, integer) TO vinclea_auth;
COMMIT;
