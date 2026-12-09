# FASE 07 — Motor de asignación (plan)

<<<<<<< HEAD
Issue de seguimiento: #8. Alcance: RF-05.01 a RF-05.07; BR-05, BR-06, BR-07, BR-08, BR-09, BR-11, BR-21, BR-23; `SCHEDULING_ENGINE.md` (v1.0 más adenda v1.1 candidata). Estado: **cerrada por instrucción expresa del propietario (2026-12-09)** (ver `FASE_07_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar. Depende de F04 (turnos, bloques), F05 (grupos, currículo, asignaciones docentes, disponibilidad, requisitos de sesión) y F06 (espacios, reglas de uso, asignaciones de laboratorio, reservas).
=======
Issue de seguimiento: #8. Alcance: RF-05.01 a RF-05.07; BR-05, BR-06, BR-07, BR-08, BR-09, BR-11, BR-21, BR-23; `SCHEDULING_ENGINE.md` (v1.0 más adenda v1.1 candidata). Estado: **en curso** (no cerrada; el cierre y la aprobación de las decisiones candidatas requieren autorización expresa del propietario; las especificaciones F00 son borradores). Depende de F04 (turnos, bloques), F05 (grupos, currículo, asignaciones docentes, disponibilidad, requisitos de sesión) y F06 (espacios, reglas de uso, asignaciones de laboratorio, reservas).
>>>>>>> 867d28e873498936a75034da57b98eaea9a425df

## Reglas que no se negocian
- Reglas duras (docente, grupo y espacio sin solapamiento; disponibilidad; turno; capacidad; equipamiento; tipo; accesibilidad; reservas y bloqueos; bloques consecutivos; laboratorios bloqueados) **no se relajan por puntuación** (BR-11).
- Un **validador independiente** (módulo sin código compartido con el solver) verifica toda propuesta; el solver nunca se valida a sí mismo.
- **Estados honestos**: `jobStatus` (queued/running/completed/cancelled/failed), `solverStatus` (optimal/feasible/infeasible/unknown) y `completeness` (complete/partial/none). Un timeout es motivo de terminación, **no** prueba de inviabilidad; una solución parcial nunca se presenta como completa.
- **Nada se publica automáticamente**: F07 produce propuestas con trazabilidad; la publicación es de F08.

## Decisiones candidatas (sin aprobar)
- Granularidad: el tiempo se normaliza a minutos locales de la institución; los candidatos son (día, bloque de inicio, espacio) y una sesión de N bloques consecutivos ocupa N bloques contiguos del mismo turno y día sin hueco (BR-06).
- Los grupos no tienen turno propio en el modelo: se consideran todos los turnos activos del campus (la restricción de turno por grupo queda pendiente).
- Las excepciones fechadas del calendario (BR-23) **no** se resuelven en v1: el snapshot las lista y el solver declara `unsupported_exceptions` en vez de ignorarlas en silencio.
- Objetivo lexicográfico propuesto: 1) maximizar sesiones asignadas, 2) minimizar penalizaciones de preferencias (piso preferido BR-10, compactación de días del grupo/docente) con pesos fijos y versionados; el score se registra por componente.
- Las asignaciones de laboratorio bloqueadas (F06) se fijan antes de resolver si son válidas; las inválidas se reportan sin fijar.
- Presupuesto de tiempo y semilla son parámetros del trabajo; la reproducibilidad exacta no se garantiza con paralelismo (el trabajo usa 1 hilo por defecto).
- Asignación automática de docentes (RF-03.05): no entra; el solver usa la asignación previa.
- Sin SLA: la calidad, el tiempo y la memoria se miden en el benchmark antes de fijar ninguno.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Snapshot de entrada versionado y con hash (`build_scheduling_snapshot`, tabla `scheduling_snapshots`; RF-05.01, RF-05.06) | Implementada (candidata) |
| 2 | Validador independiente (Python, sin OR-Tools) de propuestas contra un snapshot (RF-05.03, BR-05..BR-09) | Implementada (candidata) |
| 3 | Solver CP-SAT: candidatos, restricciones duras, objetivo, estados honestos y explicaciones (RF-05.03..05.05) | Implementada (candidata) |
| 4 | Trabajos de generación: cola, estados, cancelación, idempotencia, resultados obsoletos (RF-05.02, RF-05.06, RF-05.07) | Implementada (candidata) |
| 5 | Benchmark (caso 131 grupos / 69 espacios y escenarios pequeños) y pantalla de resultados | Implementada (candidata) |

## Estado de la fase
<<<<<<< HEAD
Rebanadas 1 a 5 implementadas como **candidatas**. Fase **cerrada** por instrucción expresa del propietario el 2026-12-09; el cierre no aprueba las decisiones candidatas.
=======
Rebanadas 1 a 5 implementadas como **candidatas**, sin cerrar la fase ni aprobar decisiones (corresponde al propietario).
>>>>>>> 867d28e873498936a75034da57b98eaea9a425df
- Datos: migraciones `20261209190000_scheduling_snapshots` y `20261209200000_scheduling_jobs`; permiso candidato `scheduling:manage` (rol `institution-admin`); suites `scheduling-snapshots.sql` y `scheduling-jobs.sql`.
- Motor: `apps/scheduler/validator.py` (independiente, sin OR-Tools ni código del solver), `solver.py` (CP-SAT más una fase constructiva) y `benchmark.py`; pruebas `test_engine.py`.
- Servicio: `POST /v1/solve` y `POST /v1/validate` protegidos con `SCHEDULER_TOKEN` (503 sin token configurado, 401 con token incorrecto).
- API: rutas `institutions/:tenantId/scheduling/campuses/:campusId/...` (instantáneas, trabajos, cancelación). El ejecutor reclama el trabajo, llama al servicio y **solo guarda el resultado si el validador independiente lo aprobó**; si no, el trabajo queda `failed` con un motivo honesto (`scheduler_not_configured`, `scheduler_unreachable`, `scheduler_http_N`, `scheduler_malformed_response`, `validator_rejected_solution`).
- Pantalla `/configuracion/horarios`: instantáneas, trabajos con los tres estados por separado, obsolescencia, cancelación y resultado; no publica nada.

## Motor: comportamiento medido
- Instancias que caben en el modelo exacto (`MAX_MODEL_SIZE`): CP-SAT con pista de la fase constructiva; `optimal` solo cuando lo demuestra el solver.
- Instancias mayores: respuesta **constructiva** válida, marcada `feasible` (nunca `optimal`), con `stats.engine = "constructive"`. Si se exige horario completo y la heurística no lo alcanza, el estado es `unknown`, **no** `infeasible`.
- Si CP-SAT termina sin solución, se devuelve la constructiva como `feasible`; solo `infeasible` demostrado por CP-SAT o por los filtros duros se informa como tal.
- El límite de tiempo acota la búsqueda; la construcción del modelo no cuenta en él.

## Benchmark (instancias sintéticas, semilla 1, 1 hilo, 4 CPU, Python 3.13, límite 30 s; cada escenario en proceso aparte)
| Escenario | Grupos | Espacios | Docentes | Sesiones | Colocadas | Estado solver | Completitud | Tiempo (s) | Memoria pico (MB) |
|-----------|--------|----------|----------|----------|-----------|---------------|-------------|------------|-------------------|
| small | 8 | 5 | 8 | 144 | 144 (100 %) | optimal | complete | 10.6 | 185 |
| medium | 40 | 24 | 48 | 957 | 957 (100 %) | feasible | complete | 32.7 | 747 |
| large (131 grupos / 69 espacios) | 131 | 69 | 159 | 3173 | 3173 (100 %) | feasible | complete | 4.3 | 131 |

Sin SLA: son mediciones de una máquina y datos sintéticos (sin docentes con restricciones reales, sin laboratorios, sin reservas), válidas solo para comparar. Hallazgo: el modelo exacto monolítico con 131 grupos no cabe (con 20 s no devolvió solución y pasó de 3 GB); por eso existe la fase constructiva. Calidad de las preferencias (piso preferido) no se mide en el caso grande.

## Riesgos y pendientes
- Las decisiones candidatas de este documento y el permiso `scheduling:manage` no están aprobados.
- Las excepciones fechadas no se resuelven (se cuentan en `unsupported` y el validador avisa `unsupported_exceptions`).
- Los grupos no tienen turno propio: se consideran todos los turnos; falta la restricción de turno por grupo.
- Un trabajo `running` cuyo proceso API muere queda en ese estado (no hay reanudación ni expiración): pendiente de decisión.
- El ejecutor corre en el proceso de la API; mover a la cola (worker) es una decisión de despliegue pendiente.
- El benchmark real con datos de la institución de referencia no se ha ejecutado.

Cada rebanada incluye migración o módulo reproducible, pruebas positivas y negativas, trazabilidad y paso en CI.

## Fuera de F07
Edición manual y publicación de horarios (F08), importación y reportes (F09), portales (F10).
