\set ON_ERROR_STOP on
BEGIN;
INSERT INTO tenants(id,slug,timezone) VALUES ('00000000-0000-4000-8000-000000000001','test-a','UTC'),('00000000-0000-4000-8000-000000000002','test-b','UTC');
INSERT INTO users(id,email_normalized) VALUES ('00000000-0000-4000-8000-000000000003','test@example.invalid');
INSERT INTO memberships(id,tenant_id,user_id) VALUES ('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
INSERT INTO roles(id,tenant_id,key) VALUES ('00000000-0000-4000-8000-000000000005','00000000-0000-4000-8000-000000000002','admin');
DO $$ BEGIN
  BEGIN
    INSERT INTO membership_roles VALUES ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000005');
    RAISE EXCEPTION 'Cross tenant foreign key accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
END $$;
SET LOCAL ROLE vinclea_runtime;
DO $$ BEGIN
  IF (SELECT count(*) FROM tenants) <> 0 THEN RAISE EXCEPTION 'Missing context leaked rows'; END IF;
  IF has_table_privilege(current_user,'users','SELECT') OR has_table_privilege(current_user,'roles','INSERT') THEN RAISE EXCEPTION 'Excess privileges'; END IF;
END $$;
SELECT set_config('vinclea.tenant_id','00000000-0000-4000-8000-000000000001',true);
DO $$ BEGIN
  IF (SELECT count(*) FROM tenants) <> 1 OR EXISTS(SELECT 1 FROM tenants WHERE id='00000000-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'Tenant leak'; END IF;
  IF (SELECT count(*) FROM memberships) <> 1 OR (SELECT count(*) FROM roles) <> 0 THEN RAISE EXCEPTION 'Membership or role isolation failed'; END IF;
END $$;
SELECT set_config('vinclea.tenant_id','00000000-0000-4000-8000-000000000002',true);
DO $$ BEGIN
  IF (SELECT count(*) FROM memberships) <> 0 OR (SELECT count(*) FROM roles) <> 1 THEN RAISE EXCEPTION 'Tenant switch failed'; END IF;
END $$;
ROLLBACK;
SET ROLE vinclea_runtime;
DO $$ BEGIN
  IF public.current_tenant_id() IS NOT NULL THEN RAISE EXCEPTION 'Context survived transaction'; END IF;
END $$;
RESET ROLE;
