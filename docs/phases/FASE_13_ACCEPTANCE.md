# FASE 13 — Producción: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-10)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #14. `DEPLOYMENT_GUIDE.md`, `INFRASTRUCTURE_ARCHITECTURE.md`. Plan: `FASE_13_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Configuración de producción: con `APP_ENV=production` la API no arranca si es insegura (`apps/api/src/config.ts`); los mensajes nombran variables, nunca valores.
- `GET /ready` (200/503, solo booleanos) y `GET /internal/metrics` (404 sin `METRICS_TOKEN`, 401 con token erróneo, etiquetas de patrón de ruta y clase de estado, sin identificadores).
- `Dockerfile` (api/web/worker) y `apps/scheduler/Dockerfile`, no root; el job `images` de CI los construye, comprueba que no son root y arranca API y scheduler (no se publican). No se construyeron localmente (sin daemon): su validación es CI.
- `scripts/backup.sh` (cifrado obligatorio en producción) y `scripts/restore-verify.sh` (restaura en base temporal; compara migraciones, RLS, claves foráneas, funciones y filas); ensayados en local y en CI con PostgreSQL 16 sin datos reales.
- `scripts/check-migrations.mjs` con línea base de 50 migraciones; paso de CI.
- Runbooks `docs/runbooks/` (DEPLOY, ROLLBACK, RESTORE, INCIDENT, RELEASE_CHECKLIST), con pasos de proveedor marcados.

## Pruebas
`tests/unit/ops.test.ts`, `tests/unit/check-migrations.test.ts`, bloque F13 de `browser-session.test.mjs`, pasos de CI de respaldo/restauración, humo de `/ready` y métricas, e imágenes. PR #56 con CI en verde (105 pruebas unitarias, 26 suites SQL, 53 e2e simulados, 3 e2e reales, 38 pytest en la verificación local).

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Sin ADR de hosting: proveedor, TLS/HSTS, WAF, Redis compartido para límites (siguen por instancia), reglas de alerta, retención de logs, escaneo de imágenes, RPO/RTO, entornos reales de staging y producción.
- Ensayo de reversión y restauración sobre infraestructura real; no se ha desplegado nada.
- Sin aprobar: empaquetado Docker, formato y buckets de métricas, cifrado por comando externo, línea base de migraciones.

## Límites y condiciones
No es apto para producción real hasta decidir el hosting y ensayar runbooks en infraestructura. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 13 el 2026-12-10, con el CI de `main` en verde (ver «Evidencia de CI»). El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida.

## Evidencia de CI
CI de `main` en verde en `2022bc7` (ejecución 48479172801), tras el PR #56.
