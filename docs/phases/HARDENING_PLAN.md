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
- Estilos: `style-src 'self' 'nonce-…'` (los **elementos** `<style>`/hojas solo de `'self'` o con el nonce de la petición) y `style-src-attr 'unsafe-inline'` solo para **atributos** `style`, que un nonce no puede cubrir y que React/Tailwind emiten. Se comprobó en navegador real que un `<style>` inyectado sin nonce se bloquea (violación `style-src-elem`, sin efecto) y un atributo `style` se permite. Residual: un atributo `style` inyectado puede cambiar la apariencia, no ejecutar código. Compatibilidad: `style-src-attr` es CSP nivel 3 (Chrome 75+, Firefox 105+, Safari 15.4+); un navegador más viejo que lo ignore bloquearía los atributos `style` (apariencia degradada, nunca un hueco de scripts). Pruebas: `csp.test.ts` y e2e «ninguna pantalla rompe la CSP» (26 rutas + calendario con datos, escuchando `securitypolicyviolation`).
- Costo: sin prerenderizado estático; el HTML no debe cachearse por una capa intermedia (runbook DEPLOY).
- Pruebas: `csp.test.ts`, prueba e2e de cabeceras (nonce presente en la cabecera y en el HTML, distinto en cada petición) y los 55 e2e simulados corren bajo la política estricta.

## 3. Carga sobre rutas con base de datos
- `tests/performance/load-baseline.mjs` exporta `measure` (y admite `HEADERS` para sesión). El bloque de la prueba HTTP mide la lectura pública del portal y dos lecturas autenticadas contra PostgreSQL: **mide e informa, sin SLA**; exige cero 5xx y solo 200. Referencia local (informativa): ~1100–1200 peticiones/s, p95 ≈ 12 ms con 8 conexiones.

### Escrituras bajo carga
- `measure` admite `method` y `body`/`headers` como funciones del contador (clave de idempotencia y código únicos por petición).
- La prueba HTTP crea edificios (`POST …/buildings`) con 8 conexiones durante 1,5 s: exige **solo 201**, cero 5xx y que cada escritura aceptada deje **exactamente una fila** en PostgreSQL; además lanza 12 reintentos simultáneos de **una misma** clave y exige 201 en todos, respuesta idéntica y una sola fila. Limpia sus filas al terminar. Referencia local (informativa, sin SLA): ~570 escrituras/s, p95 ≈ 22 ms.
- Más rutas: la misma disciplina sobre el catálogo académico (`POST …/academic/planning/subjects` y `…/teachers`, 8 conexiones, 1 s cada una): solo 201, cero 5xx y una fila por escritura aceptada. Referencia local (informativa): ~640 escrituras/s, p95 ≈ 22 ms.
- Contención: 10 ediciones simultáneas de un borrador que nombran la **misma revisión esperada** (`PATCH`/`POST …/versions/:id/edits`): exactamente una gana (201), las otras nueve reciben 409 y la revisión avanza exactamente una vez, con una sola entrada en la bitácora. El validador del planificador está simulado en esa prueba: se verifica la concurrencia del servidor y la base de datos, no el solucionador.
- Límite: tres rutas de creación y una de edición, base de datos local y un solo proceso de API; no es una prueba de capacidad ni sustituye medir contra un entorno real.

## 4. Cuota por institución (candidato)
- `apps/api/src/security/tenant-quota.ts`: una cuota por institución para que una no deje sin servicio a las demás (SECURITY_SPECIFICATION "rate limits por actor/tenant/IP"). Usa el mismo almacén que los límites por llamante (Redis compartido si `RATE_LIMIT_REDIS_URL`; si falla, local) mediante `peek` (mira sin contar) y `hit`.
- **El id de institución de la URL lo elige el cliente**, así que no se cuenta antes de autorizar: un desconocido que nombrara otra institución podría agotar su cuota. Se cuenta solo cuando la base de datos autorizó la petición (`outcome: ok`) y se consulta antes de ejecutar el trabajo; sin sesión, 403 o 422 no consumen. Aplica a las lecturas y escrituras de `InstitutionStructureController` (`read`/`mutate`); responde 429 con `retryAfterSeconds` en el cuerpo (sin cabecera `Retry-After`).
- Valor por defecto **candidato**: 6000 peticiones autorizadas por minuto por institución; ajustable con `API_TENANT_RATE_LIMIT` (y escalado por `API_RATE_LIMIT_SCALE` o por la opción `scale` de las pruebas de carga, igual que todos los demás límites). Métrica: `vinclea_rate_limited_total{policy="tenant"}`.
- Límites conocidos: peticiones simultáneas ya en curso pueden rebasar el tope un poco; no cubre los controladores de plataforma, invitaciones ni sesión (no son por institución).
- Pruebas: `tenant-quota.test.ts` (peek gratis, aislamiento entre instituciones, almacén caído no bloquea, script Redis en modo consulta); prueba HTTP (4 peticiones sin sesión no cuentan, 3 autorizadas pasan, la cuarta da 429, otra institución no se ve afectada); `rate-limit-redis.test.mjs` sigue en verde con el script modificado.

## 5. Carga contra un entorno real (preparada, sin ejecutar)
- No existe aún un entorno desplegado: **no se midió nada contra un entorno real**. Se dejó la herramienta y el procedimiento: `tests/performance/staging-load.mjs` y `docs/runbooks/LOAD_TEST.md`.
- Guardas: exige `LOAD_TARGET_CONFIRM` igual al host, https fuera de localhost, sin credenciales en la URL, tope de 50 conexiones y 10 minutos (`LOAD_ALLOW_HEAVY=1` para superarlo), escrituras solo con `WRITES=1` y usuario sintético; se detiene sola ante 5xx, conexiones caídas o más de 5 % de 429. Mide y informa: sin SLA no hay umbral de latencia.
- Pruebas: `staging-load.test.ts` (guardas, criterios de parada, una corrida rechazada no envía ninguna petición) y un paso de CI que verifica la negativa (código 2) y una corrida corta contra la API local.

## Diferido
Ejecutar la carga contra un entorno real (herramienta lista, falta el entorno) y escrituras sobre el resto de rutas (se miden edificios, materias y docentes, y la contención de ediciones de horarios), nonce para estilos (React/Tailwind emiten atributos `style`), Redis Cluster/Sentinel probados, SLA, valor definitivo de la cuota por institución (requiere datos reales de uso).
