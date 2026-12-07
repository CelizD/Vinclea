ALTER TABLE public.tenants ADD COLUMN name text;
UPDATE public.tenants SET name = slug;
ALTER TABLE public.tenants ALTER COLUMN name SET NOT NULL;
ALTER TABLE public.tenants
  ADD CONSTRAINT tenants_name_nonblank CHECK (length(btrim(name)) > 0);

CREATE TABLE public.plan_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  key text NOT NULL CHECK (length(btrim(key)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  version integer NOT NULL CHECK (version > 0),
  UNIQUE (key, version)
);

CREATE TABLE public.plan_entitlements (
  plan_version_id uuid NOT NULL
    REFERENCES public.plan_versions(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  key text NOT NULL CHECK (length(btrim(key)) > 0),
  "limit" integer CHECK ("limit" >= 0),
  PRIMARY KEY (plan_version_id, key)
);

REVOKE ALL ON public.plan_versions, public.plan_entitlements
FROM PUBLIC, vinclea_runtime, vinclea_auth;
