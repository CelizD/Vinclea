CREATE TABLE public.browser_session_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  action text NOT NULL CHECK (action IN ('issued', 'revoked')),
  occurred_at timestamptz(3) NOT NULL DEFAULT now()
);

CREATE INDEX browser_session_audit_actor_time_idx
ON public.browser_session_audit (actor_user_id, occurred_at);

REVOKE ALL ON public.browser_session_audit FROM PUBLIC, vinclea_runtime, vinclea_auth;
GRANT INSERT (actor_user_id, action) ON public.browser_session_audit TO vinclea_auth;
