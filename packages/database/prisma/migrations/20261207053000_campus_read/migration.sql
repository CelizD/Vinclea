INSERT INTO public.permissions (id, key)
VALUES ('41f710c2-9bc6-4ace-b6ba-1c90c6847a1a', 'campus:read')
ON CONFLICT (key) DO NOTHING;

-- Permission keys are product metadata. Tenant-specific assignments remain under RLS.
GRANT SELECT (id, key) ON public.permissions TO vinclea_runtime;
