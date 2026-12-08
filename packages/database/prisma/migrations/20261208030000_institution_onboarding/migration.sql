BEGIN;
ALTER TABLE public.browser_sessions ADD COLUMN verified_email text;
GRANT INSERT (verified_email) ON public.browser_sessions TO vinclea_auth;
CREATE TABLE public.platform_onboarding_managers (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE TABLE public.institution_invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL UNIQUE REFERENCES public.tenants(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  created_by uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  administrator_email text NOT NULL,
  idempotency_key text NOT NULL,
  requested jsonb NOT NULL,
  result jsonb NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  expires_at timestamptz(3) NOT NULL,
  accepted_by uuid REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  accepted_at timestamptz(3),
  UNIQUE (created_by, idempotency_key),
  CHECK ((accepted_by IS NULL) = (accepted_at IS NULL)),
  CHECK (expires_at > created_at)
);
CREATE INDEX institution_invitations_email_idx ON public.institution_invitations(administrator_email);
REVOKE ALL ON public.platform_onboarding_managers, public.institution_invitations FROM PUBLIC, vinclea_runtime, vinclea_auth;
CREATE ROLE vinclea_onboarding NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_onboarding;
GRANT SELECT ON public.platform_onboarding_managers TO vinclea_onboarding;
GRANT SELECT, INSERT, UPDATE (accepted_by, accepted_at) ON public.institution_invitations TO vinclea_onboarding;
GRANT SELECT (id, email_normalized, status), INSERT (id, email_normalized, status, requires_mfa) ON public.users TO vinclea_onboarding;
GRANT SELECT, INSERT ON public.external_identities TO vinclea_onboarding;
GRANT SELECT (digest, user_id, expires_at, revoked_at, mfa_verified, verified_email) ON public.browser_sessions TO vinclea_onboarding;
GRANT SELECT (id, slug, name, timezone, status), INSERT (id, slug, name, timezone, status), UPDATE (status) ON public.tenants TO vinclea_onboarding;
GRANT INSERT ON public.memberships, public.roles, public.membership_roles TO vinclea_onboarding;
CREATE POLICY onboarding_tenant_read ON public.tenants FOR SELECT TO vinclea_onboarding USING (true);
CREATE POLICY onboarding_tenant_insert ON public.tenants FOR INSERT TO vinclea_onboarding WITH CHECK (status = 'INVITED');
CREATE POLICY onboarding_tenant_activate ON public.tenants FOR UPDATE TO vinclea_onboarding USING (status = 'INVITED') WITH CHECK (status = 'ACTIVE');
CREATE POLICY onboarding_membership_insert ON public.memberships FOR INSERT TO vinclea_onboarding WITH CHECK (status = 'ACTIVE');
CREATE POLICY onboarding_role_insert ON public.roles FOR INSERT TO vinclea_onboarding WITH CHECK (key = 'institution-admin' AND requires_mfa);
CREATE POLICY onboarding_member_role_insert ON public.membership_roles FOR INSERT TO vinclea_onboarding WITH CHECK (true);

CREATE FUNCTION public.onboard_institution(session_digest text, requested_slug text, requested_name text, requested_timezone text, email text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $onboard$
DECLARE actor uuid; institution uuid; invitation uuid; prior public.institution_invitations%ROWTYPE; payload jsonb; requested_data jsonb;
BEGIN
  IF requested_slug IS NULL OR length(requested_slug) NOT BETWEEN 1 AND 80 OR requested_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
    OR requested_name IS NULL OR length(requested_name) NOT BETWEEN 1 AND 200 OR btrim(requested_name) = '' OR requested_name ~ '[[:cntrl:]]'
    OR requested_timezone IS NULL OR length(requested_timezone) > 100 OR NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = requested_timezone)
    OR email IS NULL OR length(email) > 254 OR email <> lower(email) OR email !~ '^[^[:space:]@[:cntrl:]]+@[^[:space:]@[:cntrl:]]+\.[^[:space:]@[:cntrl:]]+$'
    OR request_key IS NULL OR length(request_key) NOT BETWEEN 1 AND 128 OR btrim(request_key) = '' OR request_key ~ '[[:cntrl:]]'
  THEN RETURN jsonb_build_object('outcome','invalid'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('onboard:' || session_digest || ':' || request_key,0));
  SELECT s.user_id INTO actor FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id AND u.status='ACTIVE'
    JOIN public.platform_onboarding_managers p ON p.user_id=u.id
    WHERE s.digest=session_digest AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp() AND s.mfa_verified;
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome','forbidden'); END IF;
  -- Serialize retries across different sessions of the same actor.
  PERFORM pg_advisory_xact_lock(hashtextextended('onboard-actor:' || actor::text || ':' || request_key,0));
  IF NOT EXISTS (SELECT 1 FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id AND u.status='ACTIVE'
    JOIN public.platform_onboarding_managers p ON p.user_id=u.id WHERE s.digest=session_digest AND s.user_id=actor
    AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp() AND s.mfa_verified)
  THEN RETURN jsonb_build_object('outcome','forbidden'); END IF;
  requested_data := jsonb_build_object('slug',requested_slug,'name',requested_name,'timezone',requested_timezone,'email',email);
  SELECT * INTO prior FROM public.institution_invitations i WHERE i.created_by=actor AND i.idempotency_key=request_key;
  IF FOUND THEN
    IF prior.requested <> requested_data THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
    RETURN jsonb_build_object('outcome','ok','institution',prior.result,'invitationId',prior.id);
  END IF;
  institution := gen_random_uuid(); invitation := gen_random_uuid();
  INSERT INTO public.tenants(id,slug,name,timezone,status)
    VALUES(institution,requested_slug,requested_name,requested_timezone,'INVITED')
    ON CONFLICT (slug) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
  payload := jsonb_build_object('id',institution,'slug',requested_slug,'name',requested_name,'timezone',requested_timezone,'status','INVITED');
  INSERT INTO public.institution_invitations(id,tenant_id,created_by,administrator_email,idempotency_key,requested,result,expires_at)
    VALUES(invitation,institution,actor,email,request_key,requested_data,payload,now()+interval '7 days');
  RETURN jsonb_build_object('outcome','ok','institution',payload,'invitationId',invitation);
END $onboard$;

-- Called only after signed OIDC email_verified + MFA and matching active-token introspection.
-- Never link an existing local account by email, even if its provider identity is absent.
CREATE FUNCTION public.enroll_invited_identity(provider_issuer text, provider_subject text, email text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $enroll$
DECLARE new_user uuid;
BEGIN
  IF provider_issuer IS NULL OR provider_subject IS NULL OR email IS NULL OR length(email)>254
    OR length(provider_subject) NOT BETWEEN 1 AND 255 OR length(provider_issuer) NOT BETWEEN 1 AND 2048
    OR email <> lower(email) THEN RETURN NULL; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('enroll:' || email,0));
  IF EXISTS (SELECT 1 FROM public.external_identities WHERE issuer=provider_issuer AND subject=provider_subject)
    OR EXISTS (SELECT 1 FROM public.users WHERE email_normalized=email)
    OR NOT EXISTS (SELECT 1 FROM public.institution_invitations i JOIN public.tenants t ON t.id=i.tenant_id
      WHERE i.administrator_email=email AND i.accepted_at IS NULL AND i.expires_at>clock_timestamp() AND t.status='INVITED')
  THEN RETURN NULL; END IF;
  new_user := gen_random_uuid();
  BEGIN
    INSERT INTO public.users(id,email_normalized,status,requires_mfa) VALUES(new_user,email,'ACTIVE',true);
    INSERT INTO public.external_identities(issuer,subject,user_id) VALUES(provider_issuer,provider_subject,new_user);
  EXCEPTION WHEN unique_violation THEN RETURN NULL;
  END;
  RETURN new_user;
END $enroll$;

CREATE FUNCTION public.accept_institution_invitation(session_digest text, invitation_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $accept$
DECLARE actor uuid; verified text; invite public.institution_invitations%ROWTYPE; membership uuid; admin_role uuid; payload jsonb;
BEGIN
  IF invitation_id IS NULL THEN RETURN jsonb_build_object('outcome','missing'); END IF;
  SELECT s.user_id,s.verified_email INTO actor,verified FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id AND u.status='ACTIVE'
    WHERE s.digest=session_digest AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp() AND s.mfa_verified AND s.verified_email=u.email_normalized;
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome','forbidden'); END IF;
  SELECT * INTO invite FROM public.institution_invitations i WHERE i.id=invitation_id FOR UPDATE;
  IF NOT FOUND OR invite.administrator_email<>verified THEN RETURN jsonb_build_object('outcome','missing'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id AND u.status='ACTIVE'
    WHERE s.digest=session_digest AND s.user_id=actor AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp()
    AND s.mfa_verified AND s.verified_email=verified AND u.email_normalized=verified)
  THEN RETURN jsonb_build_object('outcome','forbidden'); END IF;
  IF invite.accepted_at IS NOT NULL OR invite.expires_at<=clock_timestamp() THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
  UPDATE public.tenants t SET status='ACTIVE' WHERE t.id=invite.tenant_id AND t.status='INVITED'
    RETURNING jsonb_build_object('id',t.id,'slug',t.slug,'name',t.name,'timezone',t.timezone,'status',t.status) INTO payload;
  IF NOT FOUND THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
  membership := gen_random_uuid(); admin_role := gen_random_uuid();
  INSERT INTO public.memberships(id,tenant_id,user_id,status) VALUES(membership,invite.tenant_id,actor,'ACTIVE');
  INSERT INTO public.roles(id,tenant_id,key,requires_mfa) VALUES(admin_role,invite.tenant_id,'institution-admin',true);
  INSERT INTO public.membership_roles(tenant_id,membership_id,role_id) VALUES(invite.tenant_id,membership,admin_role);
  UPDATE public.institution_invitations SET accepted_by=actor,accepted_at=clock_timestamp() WHERE id=invitation_id;
  RETURN jsonb_build_object('outcome','ok','institution',payload);
END $accept$;

ALTER FUNCTION public.onboard_institution(text,text,text,text,text,text) OWNER TO vinclea_onboarding;
ALTER FUNCTION public.enroll_invited_identity(text,text,text) OWNER TO vinclea_onboarding;
ALTER FUNCTION public.accept_institution_invitation(text,uuid) OWNER TO vinclea_onboarding;
REVOKE ALL ON FUNCTION public.onboard_institution(text,text,text,text,text,text), public.enroll_invited_identity(text,text,text), public.accept_institution_invitation(text,uuid) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.onboard_institution(text,text,text,text,text,text), public.enroll_invited_identity(text,text,text), public.accept_institution_invitation(text,uuid) TO vinclea_auth;
COMMIT;
