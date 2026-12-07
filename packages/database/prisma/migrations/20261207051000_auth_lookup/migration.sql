CREATE ROLE vinclea_auth NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO vinclea_auth;
GRANT SELECT (issuer, subject, user_id) ON public.external_identities TO vinclea_auth;
GRANT SELECT (id, status) ON public.users TO vinclea_auth;
