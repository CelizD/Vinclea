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
- `API_TENANT_RATE_LIMIT` (opcional) fija las peticiones autorizadas por minuto por institución; el valor por defecto (6000) es un candidato sin datos reales de uso. Se mide con `vinclea_rate_limited_total{policy="tenant"}`.
- Con más de una instancia de la API, definir `RATE_LIMIT_REDIS_URL` para que compartan los contadores; si Redis falla, cada instancia limita por su cuenta (`vinclea_rate_limit_store_fallbacks_total` en las métricas) y el límite nunca se apaga. Redis solo contiene resúmenes SHA-256 de las claves y caducan solos.
- El web fija una CSP con nonce por petición (`apps/web/middleware.ts`): todas las páginas se renderizan por petición, así que ninguna capa intermedia (CDN, proxy) debe cachear el HTML ni quitar la cabecera `Content-Security-Policy`.
