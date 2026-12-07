CREATE TABLE public.browser_sessions (
 digest text PRIMARY KEY CHECK (digest ~ '^[0-9a-f]{64}$'),
 user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 created_at timestamptz(3) NOT NULL DEFAULT now(),
 expires_at timestamptz(3) NOT NULL,
 revoked_at timestamptz(3),
 CHECK (expires_at > created_at AND expires_at <= created_at + interval '8 hours'),
 CHECK (revoked_at IS NULL OR revoked_at >= created_at)
);
CREATE INDEX browser_sessions_user_id_idx ON public.browser_sessions(user_id);
CREATE INDEX browser_sessions_expires_at_idx ON public.browser_sessions(expires_at);
REVOKE ALL ON public.browser_sessions FROM PUBLIC, vinclea_runtime;
GRANT SELECT, INSERT ON public.browser_sessions TO vinclea_auth;
GRANT UPDATE (revoked_at) ON public.browser_sessions TO vinclea_auth;
