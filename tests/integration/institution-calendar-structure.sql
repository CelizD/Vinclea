\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  inst_a uuid := gen_random_uuid();
  inst_b uuid := gen_random_uuid();
  campus_a uuid := gen_random_uuid();
  campus_a2 uuid := gen_random_uuid();
  campus_b uuid := gen_random_uuid();
  level_primary uuid; level_uni uuid; program_uni uuid; level_b uuid;
  unit_root uuid; unit_child uuid; unit_other_campus uuid;
  shift_am uuid; shift_pm uuid; shift_b uuid;
  ex uuid; n integer; d date;
BEGIN
  INSERT INTO public.tenants (id, slug, name, timezone) VALUES
    (inst_a, 'cal-a', 'Cal A', 'America/Tijuana'),
    (inst_b, 'cal-b', 'Cal B', 'America/Tijuana');
  INSERT INTO public.campuses (id, tenant_id, code, name) VALUES
    (campus_a, inst_a, 'MAIN', 'Main'), (campus_a2, inst_a, 'SECOND', 'Second'),
    (campus_b, inst_b, 'MAIN', 'Main B');

  -- Primary school: levels and grades without programs.
  INSERT INTO public.academic_levels (tenant_id, code, name, position)
  VALUES (inst_a, 'PRIM', 'Primaria', 1) RETURNING id INTO level_primary;
  INSERT INTO public.academic_grades (tenant_id, level_id, code, name, position)
  VALUES (inst_a, level_primary, '1', 'Primero', 1), (inst_a, level_primary, '2', 'Segundo', 2);
  -- University: programs and semesters.
  INSERT INTO public.academic_levels (tenant_id, code, name, position)
  VALUES (inst_a, 'UNI', 'Licenciatura', 2) RETURNING id INTO level_uni;
  INSERT INTO public.academic_programs (tenant_id, level_id, code, name)
  VALUES (inst_a, level_uni, 'ING', 'Ingeniería') RETURNING id INTO program_uni;
  INSERT INTO public.academic_grades (tenant_id, level_id, program_id, code, name, position)
  VALUES (inst_a, level_uni, program_uni, 'S1', 'Semestre 1', 1);
  BEGIN
    INSERT INTO public.academic_levels (tenant_id, code, name, position) VALUES (inst_a, 'PRIM', 'Duplicado', 3);
    RAISE EXCEPTION 'duplicate level code';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  -- Program of another level / institution cannot be used by a grade.
  BEGIN
    INSERT INTO public.academic_grades (tenant_id, level_id, program_id, code, name, position)
    VALUES (inst_a, level_primary, program_uni, 'X', 'Cruzado', 9);
    RAISE EXCEPTION 'grade used a program of another level';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  INSERT INTO public.academic_levels (tenant_id, code, name, position)
  VALUES (inst_b, 'PRIM', 'Primaria B', 1) RETURNING id INTO level_b;
  BEGIN
    INSERT INTO public.academic_grades (tenant_id, level_id, code, name, position)
    VALUES (inst_a, level_b, 'Y', 'Nivel ajeno', 1);
    RAISE EXCEPTION 'grade used a level of another institution';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;

  -- Academic units: hierarchy, same campus, no cycles.
  INSERT INTO public.academic_units (tenant_id, campus_id, code, name)
  VALUES (inst_a, campus_a, 'FAC', 'Facultad') RETURNING id INTO unit_root;
  INSERT INTO public.academic_units (tenant_id, campus_id, parent_id, code, name)
  VALUES (inst_a, campus_a, unit_root, 'DEP', 'Departamento') RETURNING id INTO unit_child;
  INSERT INTO public.academic_units (tenant_id, campus_id, code, name)
  VALUES (inst_a, campus_a2, 'FAC2', 'Otro campus') RETURNING id INTO unit_other_campus;
  BEGIN
    INSERT INTO public.academic_units (tenant_id, campus_id, parent_id, code, name)
    VALUES (inst_a, campus_a, unit_other_campus, 'BAD', 'Padre de otro campus');
    RAISE EXCEPTION 'unit crossed campus';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  BEGIN
    UPDATE public.academic_units SET parent_id = unit_child WHERE id = unit_root;
    RAISE EXCEPTION 'cycle accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    UPDATE public.academic_units SET parent_id = id WHERE id = unit_root;
    RAISE EXCEPTION 'self parent accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.academic_units (tenant_id, campus_id, code, name) VALUES (inst_a, campus_a, 'FAC', 'Dup');
    RAISE EXCEPTION 'duplicate unit code';
  EXCEPTION WHEN unique_violation THEN NULL; END;

  -- Shifts and weekly blocks (50-minute blocks, half-open intervals).
  INSERT INTO public.shifts (tenant_id, campus_id, code, name) VALUES (inst_a, campus_a, 'AM', 'Matutino') RETURNING id INTO shift_am;
  INSERT INTO public.shifts (tenant_id, campus_id, code, name) VALUES (inst_a, campus_a, 'PM', 'Vespertino') RETURNING id INTO shift_pm;
  INSERT INTO public.shifts (tenant_id, campus_id, code, name) VALUES (inst_b, campus_b, 'AM', 'Matutino B') RETURNING id INTO shift_b;
  BEGIN
    INSERT INTO public.shifts (tenant_id, campus_id, code, name) VALUES (inst_a, campus_a, 'AM', 'Dup');
    RAISE EXCEPTION 'duplicate shift code';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
  SELECT inst_a, campus_a, shift_am, w, t, t + interval '50 minutes'
  FROM generate_series(1, 5) w, (VALUES ('07:00'::time), ('07:50'), ('08:40')) v(t);
  SELECT count(*) INTO n FROM public.schedule_blocks WHERE shift_id = shift_am;
  IF n <> 15 THEN RAISE EXCEPTION 'expected 15 weekly blocks, got %', n; END IF;
  BEGIN
    INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
    VALUES (inst_a, campus_a, shift_am, 1, '10:00', '09:00');
    RAISE EXCEPTION 'inverted interval accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
    VALUES (inst_a, campus_a, shift_am, 1, '07:30', '08:00');
    RAISE EXCEPTION 'overlap accepted';
  EXCEPTION WHEN exclusion_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
    VALUES (inst_a, campus_a, shift_am, 8, '12:00', '12:50');
    RAISE EXCEPTION 'invalid weekday accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
    VALUES (inst_a, campus_a2, shift_am, 1, '12:00', '12:50');
    RAISE EXCEPTION 'block used a shift of another campus';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
    VALUES (inst_a, campus_a, shift_b, 1, '12:00', '12:50');
    RAISE EXCEPTION 'block used a shift of another institution';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  -- Same time in another shift is allowed.
  INSERT INTO public.schedule_blocks (tenant_id, campus_id, shift_id, weekday, starts_at, ends_at)
  VALUES (inst_a, campus_a, shift_pm, 1, '07:00', '07:50');

  -- Dated exceptions (BR-23). 2027-01-11 is a Monday.
  d := DATE '2027-01-11';
  PERFORM set_config('vinclea.tenant_id', inst_a::text, true);
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_a, shift_am, d);
  IF n <> 3 THEN RAISE EXCEPTION 'weekly pattern expected 3 blocks, got %', n; END IF;
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_a, shift_am, d + 5);
  IF n <> 0 THEN RAISE EXCEPTION 'Saturday must have no blocks, got %', n; END IF;
  -- External institution's campus is out of scope even if its id is known.
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_b, shift_b, d);
  IF n <> 0 THEN RAISE EXCEPTION 'external campus leaked'; END IF;

  -- Replacement exception for one shift prevails over the weekly pattern.
  INSERT INTO public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date, kind, reason)
  VALUES (inst_a, campus_a, shift_am, d, 'REPLACE', 'Junta de consejo') RETURNING id INTO ex;
  INSERT INTO public.calendar_exception_blocks (tenant_id, campus_id, exception_id, starts_at, ends_at)
  VALUES (inst_a, campus_a, ex, '09:00', '09:50');
  SET CONSTRAINTS ALL IMMEDIATE;
  SET CONSTRAINTS ALL DEFERRED;
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_a, shift_am, d);
  IF n <> 1 THEN RAISE EXCEPTION 'exception must replace pattern, got %', n; END IF;
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_a, shift_pm, d);
  IF n <> 1 THEN RAISE EXCEPTION 'other shift unaffected, got %', n; END IF;
  BEGIN
    INSERT INTO public.calendar_exception_blocks (tenant_id, campus_id, exception_id, starts_at, ends_at)
    VALUES (inst_a, campus_a, ex, '09:30', '10:00');
    RAISE EXCEPTION 'overlapping exception blocks accepted';
  EXCEPTION WHEN exclusion_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date, kind, reason)
    VALUES (inst_a, campus_a, shift_am, d, 'NO_CLASSES', 'Duplicada');
    RAISE EXCEPTION 'two exceptions same shift/day';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date, kind, reason)
    VALUES (inst_a, campus_a, NULL, d, 'REPLACE', 'Sin turno');
    RAISE EXCEPTION 'campus-wide replace accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;

  -- Campus-wide closure removes every shift's blocks that day.
  INSERT INTO public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date, kind, reason)
  VALUES (inst_a, campus_a, NULL, d + 1, 'NO_CLASSES', 'Festivo');
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_a, shift_am, d + 1);
  IF n <> 0 THEN RAISE EXCEPTION 'closure must remove blocks, got %', n; END IF;
  SELECT count(*) INTO n FROM public.effective_schedule_blocks(campus_a, shift_am, d + 2);
  IF n <> 3 THEN RAISE EXCEPTION 'next day keeps pattern, got %', n; END IF;

  -- Institution-local date: 2027-01-12 03:00Z is still Jan 11 in Tijuana (UTC-8).
  IF public.institution_local_date(TIMESTAMPTZ '2027-01-12 03:00+00') <> DATE '2027-01-11' THEN
    RAISE EXCEPTION 'local date must use institution timezone';
  END IF;
END $$;

-- Deferred consistency between exception kind and blocks.
DO $$
DECLARE inst uuid; campus uuid; sh uuid; ex uuid;
BEGIN
  SELECT id INTO inst FROM public.tenants WHERE slug = 'cal-a';
  SELECT id INTO campus FROM public.campuses WHERE tenant_id = inst AND code = 'MAIN';
  SELECT id INTO sh FROM public.shifts WHERE tenant_id = inst AND code = 'PM';
  INSERT INTO public.calendar_exceptions (tenant_id, campus_id, shift_id, exception_date, kind, reason)
  VALUES (inst, campus, sh, '2027-02-01', 'REPLACE', 'Sin bloques') RETURNING id INTO ex;
  BEGIN
    SET CONSTRAINTS ALL IMMEDIATE;
    RAISE EXCEPTION 'REPLACE without blocks accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- Runtime has no direct access until operation-level authorization exists.
DO $$
BEGIN
  SET LOCAL ROLE vinclea_runtime;
  BEGIN
    PERFORM 1 FROM public.shifts;
    RAISE EXCEPTION 'runtime read shifts directly';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
END $$;
ROLLBACK;
