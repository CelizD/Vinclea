\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  institution_a uuid := gen_random_uuid();
  institution_b uuid := gen_random_uuid();
  campus_a uuid := gen_random_uuid();
  campus_other uuid := gen_random_uuid();
  building_a uuid;
  floor_a uuid;
  period_a uuid;
  period_b uuid;
  laboratory uuid;
  reservation uuid;
BEGIN
  INSERT INTO public.tenants (id, slug, name, timezone) VALUES
    (institution_a, 'structures-a', 'Structure A', 'America/Tijuana'),
    (institution_b, 'structures-b', 'Structure B', 'America/Tijuana');
  INSERT INTO public.campuses (id, tenant_id, code, name) VALUES
    (campus_a, institution_a, 'MAIN', 'Campus Main'),
    (campus_other, institution_a, 'SECOND', 'Campus Second');
  INSERT INTO public.buildings (tenant_id, campus_id, code, name)
  VALUES (institution_a, campus_a, 'A', 'Edificio A') RETURNING id INTO building_a;
  INSERT INTO public.floors (tenant_id, campus_id, building_id, level, label, accessible)
  VALUES (institution_a, campus_a, building_a, 0, 'Planta baja', true) RETURNING id INTO floor_a;
  BEGIN
    INSERT INTO public.floors (tenant_id, campus_id, building_id, level, label)
    VALUES (institution_a, campus_other, building_a, 1, 'Piso de otro campus');
    RAISE EXCEPTION 'Floor crossed campus';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;

  INSERT INTO public.academic_periods (tenant_id, code, name, start_date, end_date)
  VALUES (institution_a, '2027-A', '2027 A', '2027-01-11', '2027-06-18') RETURNING id INTO period_a;
  INSERT INTO public.academic_periods (tenant_id, code, name, start_date, end_date)
  VALUES (institution_b, '2027-A', '2027 A', '2027-01-11', '2027-06-18') RETURNING id INTO period_b;
  INSERT INTO public.academic_groups (tenant_id, campus_id, period_id, code, size)
  VALUES (institution_a, campus_a, period_a, 'G1', 30);
  BEGIN
    INSERT INTO public.academic_groups (tenant_id, campus_id, period_id, code, size)
    VALUES (institution_a, campus_a, period_b, 'G2', 30);
    RAISE EXCEPTION 'Group used another institution period';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;

  INSERT INTO public.spaces (tenant_id, campus_id, floor_id, code, name, kind, capacity)
  VALUES (institution_a, campus_a, floor_a, 'LAB', 'Laboratorio', 'LABORATORY', 30) RETURNING id INTO laboratory;
  BEGIN
    INSERT INTO public.spaces (tenant_id, campus_id, floor_id, code, name, kind, capacity)
    VALUES (institution_a, campus_a, floor_a, 'INVALID', 'Sin capacidad', 'CLASSROOM', 0);
    RAISE EXCEPTION 'Zero room capacity accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  INSERT INTO public.space_reservations (tenant_id, campus_id, space_id, starts_at, ends_at, label)
  VALUES (institution_a, campus_a, laboratory, '2027-01-13 16:00Z', '2027-01-13 17:00Z', 'Informática')
  RETURNING id INTO reservation;
  INSERT INTO public.space_reservations (tenant_id, campus_id, space_id, starts_at, ends_at, label)
  VALUES (institution_a, campus_a, laboratory, '2027-01-13 17:00Z', '2027-01-13 18:00Z', 'Reserva contigua');
  BEGIN
    INSERT INTO public.space_reservations (tenant_id, campus_id, space_id, starts_at, ends_at, label)
    VALUES (institution_a, campus_a, laboratory, '2027-01-13 16:30Z', '2027-01-13 17:30Z', 'Reserva superpuesta');
    RAISE EXCEPTION 'Overlapping lab reservation accepted';
  EXCEPTION WHEN exclusion_violation THEN NULL;
  END;
  UPDATE public.space_reservations SET cancelled_at = now() WHERE id = reservation;
  INSERT INTO public.space_reservations (tenant_id, campus_id, space_id, starts_at, ends_at, label)
  VALUES (institution_a, campus_a, laboratory, '2027-01-13 16:00Z', '2027-01-13 16:30Z', 'Usar intervalo liberado');
END $$;
SET LOCAL ROLE vinclea_runtime;
DO $$
BEGIN
  IF has_table_privilege(current_user, 'public.buildings', 'SELECT')
    OR has_table_privilege(current_user, 'public.academic_groups', 'SELECT')
    OR has_table_privilege(current_user, 'public.space_reservations', 'INSERT')
  THEN
    RAISE EXCEPTION 'New catalogs exposed before API authorization is wired';
  END IF;
END $$;
ROLLBACK;
