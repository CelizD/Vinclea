\set ON_ERROR_STOP on
BEGIN;
INSERT INTO tenants(id,slug,name,timezone) VALUES ('00000000-0000-4000-8000-000000000001','test-a','Test A','UTC'),('00000000-0000-4000-8000-000000000002','test-b','Test B','UTC');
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

BEGIN;
INSERT INTO users(id,email_normalized,status) VALUES ('00000000-0000-4000-8000-000000000099','auth@example.invalid','ACTIVE');
INSERT INTO external_identities VALUES ('https://id.example.invalid','subject','00000000-0000-4000-8000-000000000099');
SET LOCAL ROLE vinclea_auth;
DO $$ BEGIN
  IF (SELECT count(*) FROM external_identities e JOIN users u ON u.id=e.user_id WHERE e.issuer='https://id.example.invalid' AND e.subject='subject' AND u.status='ACTIVE') <> 1 THEN RAISE EXCEPTION 'Identity lookup failed'; END IF;
  IF has_column_privilege(current_user,'users','email_normalized','SELECT')
    OR has_table_privilege(current_user,'memberships','SELECT')
    OR has_table_privilege(current_user,'external_identities','INSERT')
    OR has_column_privilege(current_user,'users','requires_mfa','UPDATE')
    OR has_column_privilege(current_user,'browser_sessions','mfa_verified','UPDATE') THEN
    RAISE EXCEPTION 'Excess auth privileges';
  END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE vinclea_runtime;
DO $$ BEGIN
  IF has_column_privilege(current_user,'external_identities','subject','SELECT')
    OR has_function_privilege(current_user,'public.user_requires_mfa(uuid)','EXECUTE')
    OR has_table_privilege(current_user,'browser_sessions','SELECT') THEN
    RAISE EXCEPTION 'Runtime identity or authentication policy exposure';
  END IF;
END $$;
ROLLBACK;
