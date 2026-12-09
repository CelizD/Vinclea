-- F04: academic structure (levels, grades, programs, hierarchical units) and
-- calendar (shifts, weekly blocks, dated exceptions). Schema only: like the
-- other F04–F06 foundation tables, RLS is forced and no runtime grants exist
-- until operation-level authorization (API) is implemented.
-- Candidate decisions pending owner approval are marked "CANDIDATE".

CREATE TABLE public.academic_levels (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  position integer NOT NULL CHECK (position >= 0),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, code)
);

-- Programs are optional (primary school has none, university does).
CREATE TABLE public.academic_programs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  level_id uuid NOT NULL,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, level_id, id),
  UNIQUE (tenant_id, code),
  FOREIGN KEY (tenant_id, level_id)
    REFERENCES public.academic_levels(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);

-- Grades (or semesters for higher education: nomenclature is the label).
CREATE TABLE public.academic_grades (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  level_id uuid NOT NULL,
  program_id uuid,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  position integer NOT NULL CHECK (position >= 0),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, level_id, code),
  FOREIGN KEY (tenant_id, level_id)
    REFERENCES public.academic_levels(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  -- A program must belong to the same level as the grade (NULL program skips the check).
  FOREIGN KEY (tenant_id, level_id, program_id)
    REFERENCES public.academic_programs(tenant_id, level_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX academic_grades_tenant_level_idx ON public.academic_grades (tenant_id, level_id);

-- Hierarchical academic units. CANDIDATE: every unit belongs to one campus.
CREATE TABLE public.academic_units (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  parent_id uuid,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  active boolean NOT NULL DEFAULT true,
  CHECK (parent_id IS NULL OR parent_id <> id),
  UNIQUE (tenant_id, campus_id, id),
  UNIQUE (tenant_id, campus_id, code),
  FOREIGN KEY (tenant_id, campus_id)
    REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  -- The parent must be in the same institution AND campus.
  FOREIGN KEY (tenant_id, campus_id, parent_id)
    REFERENCES public.academic_units(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX academic_units_tenant_parent_idx ON public.academic_units (tenant_id, campus_id, parent_id);

CREATE FUNCTION public.reject_academic_unit_cycle() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog
AS $$
BEGIN
  IF NEW.parent_id IS NULL THEN RETURN NEW; END IF;
  IF EXISTS (
    WITH RECURSIVE ancestors(id, parent_id) AS (
      SELECT u.id, u.parent_id FROM public.academic_units u
      WHERE u.tenant_id = NEW.tenant_id AND u.id = NEW.parent_id
      UNION
      SELECT u.id, u.parent_id FROM public.academic_units u
      JOIN ancestors a ON u.id = a.parent_id
      WHERE u.tenant_id = NEW.tenant_id
    )
    SELECT 1 FROM ancestors WHERE id = NEW.id
  ) THEN
    RAISE EXCEPTION 'academic unit hierarchy cannot contain cycles' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER academic_units_no_cycle
BEFORE INSERT OR UPDATE OF parent_id ON public.academic_units
FOR EACH ROW EXECUTE FUNCTION public.reject_academic_unit_cycle();

-- Shifts are campus-scoped.
CREATE TABLE public.shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  code text NOT NULL CHECK (length(btrim(code)) > 0),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  active boolean NOT NULL DEFAULT true,
  UNIQUE (tenant_id, campus_id, id),
  UNIQUE (tenant_id, campus_id, code),
  FOREIGN KEY (tenant_id, campus_id)
    REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);

-- Weekly recurring pattern. weekday is ISO (1 = Monday ... 7 = Sunday); times are
-- local to the institution timezone, intervals are half-open [start, end).
CREATE TABLE public.schedule_blocks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  shift_id uuid NOT NULL,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  starts_at time(0) NOT NULL,
  ends_at time(0) NOT NULL,
  CHECK (starts_at < ends_at),
  UNIQUE (tenant_id, campus_id, id),
  FOREIGN KEY (tenant_id, campus_id, shift_id)
    REFERENCES public.shifts(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT schedule_blocks_no_overlap EXCLUDE USING gist (
    tenant_id WITH =, campus_id WITH =, shift_id WITH =, weekday WITH =,
    int4range(EXTRACT(EPOCH FROM starts_at)::integer, EXTRACT(EPOCH FROM ends_at)::integer, '[)') WITH &&
  )
);

-- Dated exceptions (BR-23). shift_id NULL = whole campus.
-- CANDIDATE: campus-wide exceptions can only close the day (NO_CLASSES);
-- replacement blocks are defined per shift.
CREATE TABLE public.calendar_exceptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  shift_id uuid,
  exception_date date NOT NULL,
  kind text NOT NULL CHECK (kind IN ('NO_CLASSES', 'REPLACE')),
  reason text NOT NULL CHECK (length(btrim(reason)) > 0),
  CHECK (shift_id IS NOT NULL OR kind = 'NO_CLASSES'),
  UNIQUE (tenant_id, campus_id, id),
  FOREIGN KEY (tenant_id, campus_id)
    REFERENCES public.campuses(tenant_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  FOREIGN KEY (tenant_id, campus_id, shift_id)
    REFERENCES public.shifts(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE UNIQUE INDEX calendar_exceptions_campus_day_key
  ON public.calendar_exceptions (tenant_id, campus_id, exception_date) WHERE shift_id IS NULL;
CREATE UNIQUE INDEX calendar_exceptions_shift_day_key
  ON public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date) WHERE shift_id IS NOT NULL;

CREATE TABLE public.calendar_exception_blocks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  campus_id uuid NOT NULL,
  exception_id uuid NOT NULL,
  starts_at time(0) NOT NULL,
  ends_at time(0) NOT NULL,
  CHECK (starts_at < ends_at),
  FOREIGN KEY (tenant_id, campus_id, exception_id)
    REFERENCES public.calendar_exceptions(tenant_id, campus_id, id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT calendar_exception_blocks_no_overlap EXCLUDE USING gist (
    tenant_id WITH =, exception_id WITH =, int4range(EXTRACT(EPOCH FROM starts_at)::integer, EXTRACT(EPOCH FROM ends_at)::integer, '[)') WITH &&
  )
);
CREATE INDEX calendar_exception_blocks_exception_idx
  ON public.calendar_exception_blocks (tenant_id, exception_id);

-- NO_CLASSES carries no blocks; REPLACE needs at least one. Checked at commit
-- so an exception and its blocks can be written in one transaction.
CREATE FUNCTION public.check_calendar_exception_blocks() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog
AS $$
DECLARE
  target uuid;
  tenant uuid;
  exception_kind text;
  block_count integer;
BEGIN
  IF TG_OP = 'DELETE' THEN target := OLD.exception_id; tenant := OLD.tenant_id;
  ELSIF TG_TABLE_NAME = 'calendar_exceptions' THEN target := NEW.id; tenant := NEW.tenant_id;
  ELSE target := NEW.exception_id; tenant := NEW.tenant_id; END IF;
  SELECT e.kind INTO exception_kind FROM public.calendar_exceptions e
  WHERE e.tenant_id = tenant AND e.id = target;
  IF exception_kind IS NULL THEN RETURN NULL; END IF;
  SELECT count(*) INTO block_count FROM public.calendar_exception_blocks b
  WHERE b.tenant_id = tenant AND b.exception_id = target;
  IF (exception_kind = 'NO_CLASSES' AND block_count > 0)
     OR (exception_kind = 'REPLACE' AND block_count = 0) THEN
    RAISE EXCEPTION 'calendar exception blocks do not match its kind' USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER calendar_exceptions_blocks_match
AFTER INSERT OR UPDATE ON public.calendar_exceptions
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.check_calendar_exception_blocks();
CREATE CONSTRAINT TRIGGER calendar_exception_blocks_match
AFTER INSERT OR UPDATE OR DELETE ON public.calendar_exception_blocks
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.check_calendar_exception_blocks();

-- Institution-local calendar date of an instant (timezone comes from the tenant).
CREATE FUNCTION public.institution_local_date(instant timestamptz) RETURNS date
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $$
  SELECT (instant AT TIME ZONE t.timezone)::date
  FROM public.tenants t WHERE t.id = public.current_tenant_id()
$$;

-- Effective blocks for a campus shift on a local date: a shift exception wins,
-- then a campus-wide closure, then the weekly pattern (BR-23).
CREATE FUNCTION public.effective_schedule_blocks(target_campus uuid, target_shift uuid, target_day date)
RETURNS TABLE (starts_at time, ends_at time, source text)
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $$
  WITH shift_exception AS (
    SELECT e.id, e.kind FROM public.calendar_exceptions e
    WHERE e.tenant_id = public.current_tenant_id() AND e.campus_id = target_campus
      AND e.shift_id = target_shift AND e.exception_date = target_day
  ), campus_closure AS (
    SELECT e.id FROM public.calendar_exceptions e
    WHERE e.tenant_id = public.current_tenant_id() AND e.campus_id = target_campus
      AND e.shift_id IS NULL AND e.exception_date = target_day
  )
  SELECT b.starts_at::time, b.ends_at::time, 'exception'::text
  FROM public.calendar_exception_blocks b JOIN shift_exception s ON s.id = b.exception_id AND s.kind = 'REPLACE'
  WHERE b.tenant_id = public.current_tenant_id()
  UNION ALL
  SELECT w.starts_at::time, w.ends_at::time, 'weekly'::text
  FROM public.schedule_blocks w
  WHERE w.tenant_id = public.current_tenant_id() AND w.campus_id = target_campus
    AND w.shift_id = target_shift
    AND w.weekday = EXTRACT(ISODOW FROM target_day)::smallint
    AND NOT EXISTS (SELECT 1 FROM shift_exception) AND NOT EXISTS (SELECT 1 FROM campus_closure)
  ORDER BY 1
$$;
REVOKE ALL ON FUNCTION public.institution_local_date(timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.effective_schedule_blocks(uuid, uuid, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.institution_local_date(timestamptz) TO vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.effective_schedule_blocks(uuid, uuid, date) TO vinclea_runtime;

DO $$
DECLARE table_name text;
BEGIN
  FOREACH table_name IN ARRAY ARRAY['academic_levels','academic_programs','academic_grades','academic_units','shifts','schedule_blocks','calendar_exceptions','calendar_exception_blocks'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', table_name);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', table_name);
  END LOOP;
END $$;
