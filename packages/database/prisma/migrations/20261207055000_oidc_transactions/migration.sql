CREATE TABLE public.oidc_transactions (
  digest text PRIMARY KEY CHECK (digest ~ '^[0-9a-f]{64}$'),
  state text NOT NULL,
  verifier text NOT NULL,
  nonce text NOT NULL,
  expires_at timestamptz(3) NOT NULL
);

CREATE INDEX oidc_transactions_expires_at_idx ON public.oidc_transactions (expires_at);
REVOKE ALL ON public.oidc_transactions FROM PUBLIC, vinclea_runtime;
GRANT SELECT, INSERT, DELETE ON public.oidc_transactions TO vinclea_auth;
