# Endurecimiento técnico (plan, candidato)

Origen: deuda diferida de F12 y F13 (`FASE_12_ACCEPTANCE.md`, `FASE_13_ACCEPTANCE.md`). No es una fase del plan maestro ni depende de datos de una escuela. Todo es candidato hasta aprobación expresa del propietario.

## 1. Límite de tasa compartido
- `apps/api/src/security/shared-limiter.ts`: almacén Redis con la misma estimación de dos ventanas ponderadas que el limitador local, ejecutada de forma atómica en un script Lua. Se activa con `RATE_LIMIT_REDIS_URL`; sin ella, o si Redis falla, cada instancia limita por su cuenta (el límite **nunca** se apaga) y se cuenta en `vinclea_rate_limit_store_fallbacks_total`.
- Privacidad: Redis solo ve un resumen SHA-256 de la clave (nunca la cookie de sesión ni la dirección); las claves caducan solas.
- Dependencia nueva: `ioredis@5.11.1` en la API. Justificación: ya estaba en el árbol (la usa BullMQ del worker), el lockfile solo suma el enlace; es el cliente que BullMQ exige.
- Pruebas: `shared-limiter.test.ts` (contrato, privacidad, degradación) y `rate-limit-redis.test.mjs` contra Redis real (dos instancias comparten un presupuesto, incluso de forma concurrente; caída de Redis; dos `createApp` responden 429 de un mismo presupuesto). Paso de CI contra el Redis de compose.
- Límite conocido: las instancias deben tener los relojes sincronizados (la ventana se calcula con la hora local de cada una).

## 2. CSP con nonce (web)
- `apps/web/middleware.ts` + `lib/csp.ts`: nonce de 128 bits por petición; `script-src 'self' 'nonce-…' 'strict-dynamic'`, **sin `unsafe-inline` ni `unsafe-eval` en producción**. El layout lee las cabeceras para que todas las páginas se rendericen por petición y Next.js ponga el nonce en sus scripts.
- Se mantiene `style-src 'unsafe-inline'`: React/Tailwind emiten atributos `style` que un nonce no cubre (riesgo residual bajo; diferido).
- Costo: sin prerenderizado estático; el HTML no debe cachearse por una capa intermedia (runbook DEPLOY).
- Pruebas: `csp.test.ts`, prueba e2e de cabeceras (nonce presente en la cabecera y en el HTML, distinto en cada petición) y los 55 e2e simulados corren bajo la política estricta.

## 3. Carga sobre rutas con base de datos
- `tests/performance/load-baseline.mjs` exporta `measure` (y admite `HEADERS` para sesión). El bloque de la prueba HTTP mide la lectura pública del portal y dos lecturas autenticadas contra PostgreSQL: **mide e informa, sin SLA**; exige cero 5xx y solo 200. Referencia local (informativa): ~1100–1200 peticiones/s, p95 ≈ 12 ms con 8 conexiones.

## Diferido
Escrituras bajo carga, pruebas de carga contra un entorno real, nonce para estilos, Redis Cluster/Sentinel probados, límite por inquilino, SLA.
