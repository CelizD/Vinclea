# FASE 05 — Evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-09)**, con alcance diferido y decisiones candidatas sin aprobar. Issue #6. RF-02.01 a RF-02.04, RF-03.01 a RF-03.05 (RF-03.05 como sugerencia candidata), BR-02, BR-03, BR-04, BR-05, BR-06, BR-21. Plan: `FASE_05_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. La evidencia se ejecutó localmente; el CI remoto es la referencia.

## Criterios (docs) y evidencia
| Criterio | Evidencia |
|---|---|
| Catálogo válido (RF-02.01/.02): periodos, materias, docentes con códigos únicos y fechas válidas | `academic-planning.sql`, HTTP, parsers (`structure-input.test.ts`), e2e |
| La baja conserva historial (BR-03) | materias, docentes, grupos, asignaciones, sesiones conjuntas, currículo y disponibilidad se desactivan; las lecturas siguen mostrándolos; sin DELETE concedido |
| Periodo borrador/activo/archivado; el archivado no se edita (BR-02) | `set_period_status` (solo hacia adelante), conflicto al editar o crear grupos, asignaciones, sesiones conjuntas o disponibilidad de un periodo archivado, en `academic-planning.sql`, `academic-groups-curriculum.sql`, `teaching-assignments.sql`, `teacher-availability.sql` |
| Grupos por campus, periodo y grado (RF-02.03) y currículo por grado (RF-02.04) | `academic-groups-curriculum.sql`; alcance de campus con concesión (BR-01) |
| Docente en varios grupos, sin simultaneidad salvo sesión compartida explícita (RF-03.01) | `teaching-assignments.sql`; la no simultaneidad se exigirá al existir sesiones (validador/solver, fases posteriores) |
| Disponibilidad recurrente y excepciones; sesión fuera de disponibilidad inválida (RF-03.02) | `teacher-availability.sql` y `teacher_is_available`; un docente sin disponibilidad declarada no está disponible |
| Bloques consecutivos (RF-03.03) | `consecutive_blocks` 1–3 y requisitos de sesión (`session-requirements.sql`); la colocación sin huecos la valida el solver |
| Tronco común y sesión compartida con capacidad conjunta (RF-03.04, BR-21) | sesiones conjuntas explícitas con claves compuestas, capacidad conjunta informada (`teaching-assignments.sql`, incluida una inserción directa rechazada); el currículo común no vincula grupos |
| Asignación automática (RF-03.05) | Implementada como **sugerencia de solo lectura**, candidata pendiente de aprobación (rebanada 6); sin competencias ni choques de horario |
| Intervalos semiabiertos, adyacencia permitida, solapamiento prohibido (BR-05) | ventanas de disponibilidad con restricción de exclusión (adyacentes permitidas) en `teacher-availability.sql` |

## Pruebas ejecutadas localmente
SQL: `academic-planning`, `academic-groups-curriculum`, `teaching-assignments`, `teacher-availability`, `session-requirements`, `institution-admin-permissions`. HTTP real: `browser-session.test.mjs`. Unitarias (vitest) de parsers. e2e con API simulada y e2e real contra API y base de datos. Lint y typecheck.

## Riesgos y pendientes
- Todas las decisiones de las rebanadas 1 a 5 son **candidatas** (permiso `academic-planning:manage`, transiciones de periodo, reglas de grupos/currículo/asignación/sesión conjunta, semántica de disponibilidad, bloques 1–3, informe de preparación).
- Solo `institution-admin` recibe el permiso nuevo; no hay pantalla para otorgarlo a otros roles.
- Sin paginación en las lecturas; sin copia/avance de planificación entre periodos.
- No se generan ni publican horarios: esta fase solo deja los datos y el informe de preparación.
- `main` sigue sin protección de rama configurada; el sistema no está listo para producción.

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 5 el 2026-12-09, con el CI de `main` en verde (ver «Evidencia de CI» al final). La fase queda cerrada con el alcance diferido y las decisiones candidatas indicadas arriba. RF-03.05 queda cerrado solo como sugerencia de lectura. El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida: cada punto debe aprobarse o planificarse por separado. No es apto para producción y la protección de `main` sigue pendiente.

## Evidencia de CI
CI de `main` en verde en `eb3ba62` (ejecución 48304104199), tras los PR #41, #42, #43 y #44.
