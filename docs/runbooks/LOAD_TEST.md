# Prueba de carga contra un entorno real (candidato; sin ejecutar)

**Estado honesto:** hoy **no existe un entorno desplegado** (hosting sin decidir, ver `FASE_14_PLAN.md`/`FASE_15_PLAN.md`), así que **no se ha medido nada contra un entorno real**. Lo que hay es la herramienta y este procedimiento, listos para cuando exista un entorno de preproducción. Las cifras locales de `HARDENING_PLAN.md` (una máquina, una base local, un proceso) son informativas y no sirven como capacidad.

## Reglas (no negociables)
1. **Nunca contra producción ni contra un entorno con datos reales.** Solo preproducción con datos sintéticos. Requiere autorización expresa del propietario.
2. La herramienta se niega a correr sin `LOAD_TARGET_CONFIRM=<host>` igual al host de `BASE_URL`: es la confirmación consciente de que ese entorno es de preproducción. Exige https fuera de localhost, no admite credenciales en la URL y limita a 50 conexiones y 10 minutos salvo `LOAD_ALLOW_HEAVY=1`.
3. Antes de empezar: respaldo del entorno (`scripts/backup.sh`, ver RESTORE), aviso a quien comparta el entorno (proveedor, otros equipos) y confirmación de que ningún servicio de terceros cobrado o con límites se ve afectado.
4. Cookie de sesión: solo de un usuario **sintético**, pasada por variable de entorno (`HEADERS`), nunca en Git, logs ni capturas. La herramienta no imprime cabeceras.
5. Se detiene sola ante cualquier 5xx, conexión caída o más de 5 % de respuestas 429 (el entorno pide parar). **No hay umbral de latencia: no existe SLA** (ver «Decisiones»).

## Cómo correrla
```bash
# Solo lectura (salud y readiness; añade rutas autenticadas con HEADERS)
BASE_URL=https://<preproduccion> LOAD_TARGET_CONFIRM=<host-preproduccion> \
  STEPS=2,5,10,20 STEP_MS=30000 PATHS=/health,/ready OUT=carga-lectura.json \
  node tests/performance/staging-load.mjs

# Con escrituras (crea edificios con código LOADTEST…; requiere usuario sintético con permiso sobre ese campus)
WRITES=1 TENANT_ID=<uuid> CAMPUS_ID=<uuid> ORIGIN=https://<web-preproduccion> HEADERS='{"cookie":"vinclea_session=…"}' …
```
Cada escalón sube las conexiones (`STEPS`) durante `STEP_MS`. Salida: por ruta y escalón, peticiones, rps, p50/p95/p99, códigos de estado y errores; código de salida 0 (completó), 1 (se detuvo por criterio), 2 (se negó a correr).

## Qué vigilar mientras corre
- `/internal/metrics` (con `METRICS_TOKEN`): `vinclea_http_requests_total` por clase de estado, `vinclea_rate_limited_total{policy}` (incluye `tenant`) y `vinclea_rate_limit_store_fallbacks_total` (Redis).
- La base de datos: conexiones usadas, CPU, bloqueos y latencia de consultas; Redis y el scheduler si el escenario los toca. `[PROVEEDOR]`
- Con `RATE_LIMIT_REDIS_URL` en el entorno, los límites son compartidos; sin él, cada instancia limita por su cuenta. Probar ambos casos es parte del valor de la prueba.
- Nota: los límites por llamante y la cuota por institución pueden devolver 429 antes que el servicio sature. Eso es información (¿el límite candidato es razonable?), no un fallo; el criterio de parada lo señala.

## Limpieza (solo preproducción, con autorización)
Las escrituras dejan edificios con código `LOADTEST…`. Se borran con un SQL revisado y aprobado, acotado a la institución sintética (por ejemplo `DELETE FROM public.buildings WHERE tenant_id = '<uuid>' AND code LIKE 'LOADTEST%'`), o se restaura el respaldo previo. **No ejecutar operaciones destructivas sin autorización.**

## Informe
Anotar: fecha, entorno (sin credenciales), versión/commit, perfil (`STEPS`, `STEP_MS`, rutas, con/sin escrituras, con/sin Redis), tabla por escalón, criterio de parada si hubo, observaciones de la base de datos y de Redis, y qué se concluye. Adjuntar el JSON de `OUT` (no contiene secretos).

| Fecha | Entorno | Commit | Perfil | Resultado | Responsable |
|-------|---------|--------|--------|-----------|-------------|
| _sin ejecutar_ | | | | | |

## Decisiones que necesita el propietario
- Cuál es el entorno de preproducción y quién lo autoriza para pruebas de carga.
- Objetivos de servicio (SLA/SLO: latencia, disponibilidad, concurrencia esperada por institución): sin ellos la prueba solo mide. Los valores por defecto de los límites (`API_RATE_LIMIT…`, cuota por institución 6000/min) son candidatos hasta tener datos reales.
- Si habrá pruebas periódicas y quién revisa los resultados.
