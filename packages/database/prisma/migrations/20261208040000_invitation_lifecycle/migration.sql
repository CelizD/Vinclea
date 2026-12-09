BEGIN;
ALTER TABLE public.institution_invitations
  DROP CONSTRAINT institution_invitations_tenant_id_key,
  DROP CONSTRAINT institution_invitations_created_by_idempotency_key_key,
  ADD COLUMN revoked_at timestamptz(3),
  ADD COLUMN revoked_by uuid REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  ADD COLUMN supersedes_id uuid UNIQUE REFERENCES public.institution_invitations(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  ADD CHECK ((revoked_by IS NULL) = (revoked_at IS NULL)),
  ADD CHECK (revoked_at IS NULL OR accepted_at IS NULL);
CREATE UNIQUE INDEX institution_invitation_initial_key ON public.institution_invitations(created_by,idempotency_key) WHERE supersedes_id IS NULL;
CREATE UNIQUE INDEX institution_invitation_current ON public.institution_invitations(tenant_id) WHERE revoked_at IS NULL;
CREATE INDEX institution_invitations_tenant_idx ON public.institution_invitations(tenant_id);
CREATE TABLE public.institution_invitation_actions (
  actor_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  request_key text NOT NULL,
  invitation_id uuid NOT NULL REFERENCES public.institution_invitations(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  action text NOT NULL CHECK (action IN ('reissue','revoke')),
  result jsonb NOT NULL,
  created_at timestamptz(3) NOT NULL DEFAULT now(),
  PRIMARY KEY(actor_id,request_key)
);
REVOKE ALL ON public.institution_invitation_actions FROM PUBLIC, vinclea_runtime, vinclea_auth;
GRANT SELECT, INSERT ON public.institution_invitation_actions TO vinclea_onboarding;
GRANT UPDATE (revoked_at,revoked_by) ON public.institution_invitations TO vinclea_onboarding;

CREATE OR REPLACE FUNCTION public.onboard_institution(session_digest text, requested_slug text, requested_name text, requested_timezone text, email text, request_key text)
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
  SELECT * INTO prior FROM public.institution_invitations i WHERE i.created_by=actor AND i.idempotency_key=request_key AND i.supersedes_id IS NULL;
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

CREATE OR REPLACE FUNCTION public.enroll_invited_identity(provider_issuer text, provider_subject text, email text)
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
      WHERE i.administrator_email=email AND i.accepted_at IS NULL AND i.revoked_at IS NULL AND i.expires_at>clock_timestamp() AND t.status='INVITED')
  THEN RETURN NULL; END IF;
  new_user := gen_random_uuid();
  BEGIN
    INSERT INTO public.users(id,email_normalized,status,requires_mfa) VALUES(new_user,email,'ACTIVE',true);
    INSERT INTO public.external_identities(issuer,subject,user_id) VALUES(provider_issuer,provider_subject,new_user);
  EXCEPTION WHEN unique_violation THEN RETURN NULL;
  END;
  RETURN new_user;
END $enroll$;

CREATE OR REPLACE FUNCTION public.accept_institution_invitation(session_digest text, invitation_id uuid)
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
  IF invite.accepted_at IS NOT NULL OR invite.revoked_at IS NOT NULL OR invite.expires_at<=clock_timestamp() THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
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


CREATE FUNCTION public.manage_institution_invitation(session_digest text, target_id uuid, requested_action text, request_key text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $manage$
DECLARE actor uuid; invite public.institution_invitations%ROWTYPE; prior public.institution_invitation_actions%ROWTYPE; replacement uuid; payload jsonb;
BEGIN
  IF requested_action IS NULL OR requested_action NOT IN ('reissue','revoke') OR target_id IS NULL
    OR request_key IS NULL OR length(request_key) NOT BETWEEN 1 AND 128 OR btrim(request_key)='' OR request_key ~ '[[:cntrl:]]'
  THEN RETURN jsonb_build_object('outcome','invalid'); END IF;
  SELECT s.user_id INTO actor FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id AND u.status='ACTIVE'
    JOIN public.platform_onboarding_managers p ON p.user_id=u.id
    WHERE s.digest=session_digest AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp() AND s.mfa_verified;
  IF actor IS NULL THEN RETURN jsonb_build_object('outcome','forbidden'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('invitation-action:' || actor::text || ':' || request_key,0));
  SELECT * INTO invite FROM public.institution_invitations WHERE id=target_id FOR UPDATE;
  IF NOT EXISTS (SELECT 1 FROM public.browser_sessions s JOIN public.users u ON u.id=s.user_id AND u.status='ACTIVE'
    JOIN public.platform_onboarding_managers p ON p.user_id=u.id WHERE s.digest=session_digest AND s.user_id=actor
    AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp() AND s.mfa_verified)
  THEN RETURN jsonb_build_object('outcome','forbidden'); END IF;
  SELECT * INTO prior FROM public.institution_invitation_actions a WHERE a.actor_id=actor AND a.request_key=manage_institution_invitation.request_key;
  IF FOUND THEN
    IF prior.invitation_id<>target_id OR prior.action<>requested_action THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
    RETURN prior.result;
  END IF;
  IF invite.id IS NULL THEN RETURN jsonb_build_object('outcome','missing'); END IF;
  IF invite.accepted_at IS NOT NULL OR NOT EXISTS (SELECT 1 FROM public.tenants t WHERE t.id=invite.tenant_id AND t.status='INVITED')
    OR EXISTS (SELECT 1 FROM public.institution_invitations i WHERE i.supersedes_id=target_id)
    OR (requested_action='revoke' AND invite.revoked_at IS NOT NULL)
  THEN RETURN jsonb_build_object('outcome','conflict'); END IF;
  IF invite.revoked_at IS NULL THEN
    UPDATE public.institution_invitations SET revoked_at=clock_timestamp(),revoked_by=actor WHERE id=target_id;
  END IF;
  IF requested_action='reissue' THEN
    replacement := gen_random_uuid();
    INSERT INTO public.institution_invitations(id,tenant_id,created_by,administrator_email,idempotency_key,requested,result,expires_at,created_at,supersedes_id)
      VALUES(replacement,invite.tenant_id,actor,invite.administrator_email,request_key,invite.requested,invite.result,
        clock_timestamp()+interval '7 days',clock_timestamp(),target_id);
    payload := jsonb_build_object('outcome','ok','invitationId',replacement,'previousInvitationId',target_id,'status','PENDING');
  ELSE
    payload := jsonb_build_object('outcome','ok','invitationId',target_id,'previousInvitationId',NULL,'status','REVOKED');
  END IF;
  INSERT INTO public.institution_invitation_actions(actor_id,request_key,invitation_id,action,result)
    VALUES(actor,request_key,target_id,requested_action,payload);
  RETURN payload;
END $manage$;
ALTER FUNCTION public.manage_institution_invitation(text,uuid,text,text) OWNER TO vinclea_onboarding;
REVOKE ALL ON FUNCTION public.manage_institution_invitation(text,uuid,text,text) FROM PUBLIC, vinclea_runtime;
GRANT EXECUTE ON FUNCTION public.manage_institution_invitation(text,uuid,text,text) TO vinclea_auth;
COMMIT;
