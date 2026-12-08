CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TYPE public."SpaceKind" AS ENUM ('CLASSROOM', 'LABORATORY', 'SPECIAL');

CREATE TABLE public.spaces (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  floor_id uuid NOT NULL,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  kind public."SpaceKind" NOT NULL,
  capacity integer NOT NULL CHECK (capacity > 0),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, campus_id, id),
  UNIQUE (tenant_id, campus_id, code),
  FOREIGN KEY (tenant_id, campus_id, floor_id) REFERENCES public.floors(tenant_id, campus_id, id)
    ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX spaces_tenant_campus_floor_idx ON public.spaces (tenant_id, campus_id, floor_id);

CREATE TABLE public.space_reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  space_id uuid NOT NULL,
  starts_at timestamptz(3) NOT NULL,
  ends_at timestamptz(3) NOT NULL,
  label text NOT NULL CHECK (length(btrim(label)) > 0),
  cancelled_at timestamptz(3),
  CHECK (starts_at < ends_at),
  FOREIGN KEY (tenant_id, campus_id, space_id)
    REFERENCES public.spaces(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT space_reservations_no_overlap EXCLUDE USING gist (
    tenant_id WITH =,
    campus_id WITH =,
    space_id WITH =,
    tstzrange(starts_at, ends_at, '[)') WITH &&
  ) WHERE (cancelled_at IS NULL)
);
CREATE INDEX space_reservations_tenant_campus_space_idx
ON public.space_reservations (tenant_id, campus_id, space_id);

ALTER TABLE public.spaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.spaces FORCE ROW LEVEL SECURITY;
ALTER TABLE public.space_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_reservations FORCE ROW LEVEL SECURITY;
