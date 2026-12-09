# FASE 07 — Motor de asignación (plan)

Issue de seguimiento: #8. Alcance: RF-05.01 a RF-05.07; BR-05, BR-06, BR-07, BR-08, BR-09, BR-11, BR-21, BR-23; `SCHEDULING_ENGINE.md` (v1.0 más adenda v1.1 candidata). Estado: **en curso** (no cerrada; el cierre y la aprobación de las decisiones candidatas requieren autorización expresa del propietario; las especificaciones F00 son borradores). Depende de F04 (turnos, bloques), F05 (grupos, currículo, asignaciones docentes, disponibilidad, requisitos de sesión) y F06 (espacios, reglas de uso, asignaciones de laboratorio, reservas).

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
| 1 | Snapshot de entrada versionado y con hash (`build_scheduling_snapshot`, tabla `scheduling_snapshots`; RF-05.01, RF-05.06) | Pendiente |
| 2 | Validador independiente (Python, sin OR-Tools) de propuestas contra un snapshot (RF-05.03, BR-05..BR-09) | Pendiente |
| 3 | Solver CP-SAT: candidatos, restricciones duras, objetivo, estados honestos y explicaciones (RF-05.03..05.05) | Pendiente |
| 4 | Trabajos de generación: cola, estados, cancelación, idempotencia, resultados obsoletos (RF-05.02, RF-05.06, RF-05.07) | Pendiente |
| 5 | Benchmark (caso 131 grupos / 69 espacios y escenarios pequeños) y pantalla de resultados | Pendiente |

Cada rebanada incluye migración o módulo reproducible, pruebas positivas y negativas, trazabilidad y paso en CI.

## Fuera de F07
Edición manual y publicación de horarios (F08), importación y reportes (F09), portales (F10).
