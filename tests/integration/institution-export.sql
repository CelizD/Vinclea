\set ON_ERROR_STOP on
-- RF-10.05 (candidate): self-service export of one institution's own data.
BEGIN;
CREATE TEMP TABLE ctx AS SELECT
  gen_random_uuid() AS inst, gen_random_uuid() AS inst_b, gen_random_uuid() AS admin, gen_random_uuid() AS plain, gen_random_uuid() AS nomfa,
  gen_random_uuid() AS m_admin, gen_random_uuid() AS m_plain, gen_random_uuid() AS m_nomfa, gen_random_uuid() AS m_b, gen_random_uuid() AS role_admin, gen_random_uuid() AS role_plain,
  gen_random_uuid() AS role_b, gen_random_uuid() AS campus_a, gen_random_uuid() AS campus_b, gen_random_uuid() AS outsider, gen_random_uuid() AS plan,
  repeat('c', 64) AS s_outsider, repeat('9', 64) AS s_admin, repeat('a', 64) AS s_plain, repeat('d', 64) AS s_nomfa;
GRANT SELECT ON ctx TO vinclea_auth;
INSERT INTO public.tenants (id, slug, name, timezone, status)
  SELECT inst, 'ex-a', 'Export A', 'America/Mexico_City', 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT inst_b, 'ex-b', 'Export B', 'UTC', 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.users (id, email_normalized, status, requires_mfa)
  SELECT admin, 'ex-admin@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT plain, 'ex-plain@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx
  UNION ALL SELECT nomfa, 'ex-nomfa@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx UNION ALL SELECT outsider, 'ex-out@example.test', 'ACTIVE'::"IdentityStatus", false FROM ctx;
INSERT INTO public.memberships (id, tenant_id, user_id, status)
  SELECT m_admin, inst, admin, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_plain, inst, plain, 'ACTIVE'::"IdentityStatus" FROM ctx
  UNION ALL SELECT m_nomfa, inst, nomfa, 'ACTIVE'::"IdentityStatus" FROM ctx UNION ALL SELECT m_b, inst_b, admin, 'ACTIVE'::"IdentityStatus" FROM ctx;
INSERT INTO public.roles (id, tenant_id, key, requires_mfa)
  SELECT role_admin, inst, 'institution-admin', true FROM ctx UNION ALL SELECT role_b, inst_b, 'institution-admin', true FROM ctx;
INSERT INTO public.roles (id, tenant_id, key) SELECT role_plain, inst, 'reader' FROM ctx;
INSERT INTO public.membership_roles (tenant_id, membership_id, role_id)
  SELECT inst, m_admin, role_admin FROM ctx UNION ALL SELECT inst, m_plain, role_plain FROM ctx UNION ALL SELECT inst, m_nomfa, role_admin FROM ctx UNION ALL SELECT inst_b, m_b, role_b FROM ctx;
UPDATE public.users SET requires_mfa = true WHERE id IN (SELECT nomfa FROM ctx);
INSERT INTO public.browser_sessions (digest, user_id, expires_at, mfa_verified)
  SELECT s_outsider, outsider, now() + interval '1 hour', false FROM ctx UNION ALL SELECT s_admin, admin, now() + interval '1 hour', true FROM ctx
  UNION ALL SELECT s_plain, plain, now() + interval '1 hour', true FROM ctx UNION ALL SELECT s_nomfa, nomfa, now() + interval '1 hour', false FROM ctx;
INSERT INTO public.campuses (id, tenant_id, code, name) SELECT campus_a, inst, 'N', 'Norte' FROM ctx UNION ALL SELECT campus_b, inst_b, 'B', 'Otro' FROM ctx;
INSERT INTO public.campus_grants (tenant_id, membership_id, campus_id)
  SELECT inst, m_admin, campus_a FROM ctx UNION ALL SELECT inst_b, m_b, campus_b FROM ctx;
INSERT INTO public.academic_subjects (id, tenant_id, code, name, active) SELECT gen_random_uuid(), inst, 'MAT', 'Matematicas', true FROM ctx UNION ALL SELECT gen_random_uuid(), inst_b, 'OTRA', 'Otra', true FROM ctx;
INSERT INTO public.academic_teachers (id, tenant_id, code, name, active) SELECT gen_random_uuid(), inst, 'T1', 'Docente Sintetico', true FROM ctx UNION ALL SELECT gen_random_uuid(), inst_b, 'T9', 'Docente Ajeno', true FROM ctx;
INSERT INTO public.plan_versions (id, key, name, version) SELECT plan, 'ex-plan', 'Plan EX', 1 FROM ctx;
INSERT INTO public.subscriptions (tenant_id, plan_version_id, status, period_start, period_end, cancelled_at)
  SELECT inst, plan, 'cancelled', current_date - 60, current_date - 30, now() FROM ctx;

SET LOCAL ROLE vinclea_auth;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; txt text; n integer;
BEGIN
  SELECT * INTO c FROM ctx;
  PERFORM public.create_campus_building(c.s_admin, c.inst, c.campus_a, 'A', 'Edificio', 'seed1');
EXCEPTION WHEN OTHERS THEN
  -- The institution is already cancelled: structure writes are blocked (402 path), which is exactly why the export must not depend on it.
  NULL;
END $$;
DO $$
DECLARE c ctx%ROWTYPE; r jsonb; txt text; n integer; audit jsonb;
BEGIN
  SELECT * INTO c FROM ctx;
  -- A cancelled institution can still export its own data: that is the purpose of the export.
  r := public.export_institution_data(c.s_admin, c.inst, 'e1');
  IF r->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'export refused: %', r; END IF;
  IF r #>> '{export,format}' <> 'vinclea.institution-export' OR (r #>> '{export,version}') <> '1' OR r #>> '{export,institution,name}' <> 'Export A' THEN RAISE EXCEPTION 'envelope: %', r - 'export'; END IF;
  IF jsonb_array_length(r #> '{export,structure,campuses}') <> 1 OR jsonb_array_length(r #> '{export,academics,subjects}') <> 1 OR jsonb_array_length(r #> '{export,academics,teachers}') <> 1 THEN RAISE EXCEPTION 'own rows missing: %', r #> '{export,counts}'; END IF;
  txt := r::text;
  -- Never the other institution's rows, nor tenant ids, identities, e-mail addresses, secrets or billing.
  IF txt ~ 'Docente Ajeno|OTRA|Otro' THEN RAISE EXCEPTION 'foreign institution data leaked'; END IF;
  IF txt ~ '"tenant_id"|ex-admin@|ex-plain@|@example.test|token_digest|digest|subscription|payment|provider' THEN RAISE EXCEPTION 'export carries excluded data'; END IF;
  IF (r #>> '{export,counts,academics,teachers}') <> '1' THEN RAISE EXCEPTION 'counts: %', r #> '{export,counts}'; END IF;
  -- Each export is audited with counts only, never the data itself.
  audit := public.read_structure_audit(c.s_admin, c.inst, NULL, NULL, 50);
  SELECT count(*) INTO n FROM jsonb_array_elements(audit->'events') e WHERE e->>'operation' = 'institution.export' AND e->>'kind' = 'operation';
  IF n <> 1 THEN RAISE EXCEPTION 'export not audited once: %', audit; END IF;
  IF audit::text ~ 'Docente|Matematicas' THEN RAISE EXCEPTION 'audit carries exported data'; END IF;
  -- Replaying the same request key re-reads the data and does not duplicate the audit row.
  IF public.export_institution_data(c.s_admin, c.inst, 'e1')->>'outcome' <> 'ok' THEN RAISE EXCEPTION 'replay'; END IF;
  audit := public.read_structure_audit(c.s_admin, c.inst, NULL, NULL, 50);
  SELECT count(*) INTO n FROM jsonb_array_elements(audit->'events') e WHERE e->>'operation' = 'institution.export' AND e->>'kind' = 'operation';
  IF n <> 1 THEN RAISE EXCEPTION 'replay duplicated audit: %', n; END IF;
  -- Another institution only gets its own data (the administrator is a member of both).
  r := public.export_institution_data(c.s_admin, c.inst_b, 'eb');
  IF r->>'outcome' <> 'ok' OR (r::text ~ 'Docente Sintetico|MAT|Norte') THEN RAISE EXCEPTION 'cross-tenant export: %', r->>'outcome'; END IF;
  -- Refusals: no permission (recorded as a denial), no MFA, outsider, unknown session, wrong institution, bad input.
  IF public.export_institution_data(c.s_plain, c.inst, 'p1')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'plain member exported'; END IF;
  IF public.export_institution_data(c.s_nomfa, c.inst, 'p2')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'session without MFA exported'; END IF;
  IF public.export_institution_data(c.s_outsider, c.inst, 'p3')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'outsider exported'; END IF;
  IF public.export_institution_data(repeat('f', 64), c.inst, 'p4')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'unknown session exported'; END IF;
  IF public.export_institution_data(c.s_plain, c.inst_b, 'p5')->>'outcome' <> 'forbidden' THEN RAISE EXCEPTION 'non-member exported'; END IF;
  IF public.export_institution_data(NULL, c.inst, 'p6')->>'outcome' <> 'invalid' OR public.export_institution_data(c.s_admin, NULL, 'p7')->>'outcome' <> 'invalid'
    OR public.export_institution_data(c.s_admin, c.inst, ' ')->>'outcome' <> 'invalid' THEN RAISE EXCEPTION 'invalid input accepted'; END IF;
  audit := public.read_structure_audit(c.s_admin, c.inst, NULL, NULL, 50);
  SELECT count(*) INTO n FROM jsonb_array_elements(audit->'events') e WHERE e->>'operation' = 'institution.export' AND e->>'kind' = 'denial';
  IF n <> 1 THEN RAISE EXCEPTION 'denials recorded: % (only the member without permission is attributable)', n; END IF;
  -- The runtime role cannot call it, and the auth role has no direct access to the tables behind it.
  IF has_table_privilege(current_user, 'public.academic_teachers', 'SELECT') THEN RAISE EXCEPTION 'auth reads tables directly'; END IF;
END $$;
SET LOCAL ROLE vinclea_runtime;
DO $$
BEGIN
  IF has_function_privilege(current_user, 'public.export_institution_data(text,uuid,text)', 'EXECUTE') THEN RAISE EXCEPTION 'runtime can export'; END IF;
END $$;
ROLLBACK;
