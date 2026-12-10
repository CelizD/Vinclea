# Despliegue (candidato)

## Artefactos
`Dockerfile` (objetivos `api`, `web`, `worker`) y `apps/scheduler/Dockerfile`. CI los construye sin publicarlos. `API_URL` es argumento de construcción del web (Next.js fija el destino de `/api/v1/*` al construir).

## Orden
1. Cerrar la lista de `RELEASE_CHECKLIST.md`.
2. Respaldo cifrado previo (`scripts/backup.sh`, ver RESTORE).
3. Migraciones: `pnpm --filter @vinclea/database migrate` con el rol de migración (nunca el rol de ejecución). Las migraciones deben ser compatibles hacia atrás (ver ROLLBACK): la versión anterior de la API debe seguir funcionando con el esquema nuevo.
4. Scheduler, luego API, luego worker y web. La API se niega a arrancar con `APP_ENV=production` si la configuración es insegura (`apps/api/src/config.ts`; el mensaje nombra variables, nunca valores).
5. Verificación: `GET /ready` debe dar 200; `GET /internal/metrics` con `Authorization: Bearer <METRICS_TOKEN>` debe responder; el portal público y el inicio de sesión funcionan.

## Reglas
- La API **no se expone directamente**: solo detrás del web/proxy (límites de tasa y `X-Forwarded-For`, F12). `API_TRUSTED_PROXY_HOPS` debe coincidir con los saltos reales. `[PROVEEDOR]`
- TLS/HSTS se termina en el proxy o balanceador. `[PROVEEDOR]`
- `/internal/metrics` y el scheduler solo en red interna.
- Secretos en el gestor del proveedor, nunca en Git ni en imágenes. `[PROVEEDOR]`
- `API_RATE_LIMIT_SCALE` no se define en producción.
