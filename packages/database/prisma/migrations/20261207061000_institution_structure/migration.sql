CREATE TABLE public.buildings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  UNIQUE (tenant_id, campus_id, id),
  UNIQUE (tenant_id, campus_id, code),
  FOREIGN KEY (tenant_id, campus_id) REFERENCES public.campuses(tenant_id, id)
    ON DELETE RESTRICT ON UPDATE CASCADE
);

CREATE TABLE public.floors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  building_id uuid NOT NULL,
  level integer NOT NULL,
  label text NOT NULL CHECK (length(btrim(label)) > 0),
  accessible boolean NOT NULL DEFAULT false,
  UNIQUE (tenant_id, campus_id, id),
  UNIQUE (tenant_id, campus_id, building_id, level),
  FOREIGN KEY (tenant_id, campus_id, building_id)
    REFERENCES public.buildings(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);

ALTER TABLE public.buildings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buildings FORCE ROW LEVEL SECURITY;
ALTER TABLE public.floors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.floors FORCE ROW LEVEL SECURITY;
