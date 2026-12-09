# FASE 08 — Programación y publicación (plan)

Issue de seguimiento: #9. Alcance: RF-06.01 a RF-06.05 (RF-06.05 solo comparación de versiones; la regeneración parcial queda diferida), RF-07.01 y RF-07.02 (el portal RF-07.03 es de F10); BR-09, BR-12, BR-13, BR-14, BR-22, BR-23. Estado: **cerrada por instrucción expresa del propietario (2026-12-09)** con alcance diferido (ver `FASE_08_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar y las especificaciones F00 son borradores. Depende de F07 (instantáneas, trabajos, validador).

## Reglas que no se negocian
- La edición manual usa **el mismo validador** que el motor (BR-12): se valida antes de persistir y el rechazo se explica con sus causas.
- **Concurrencia optimista** (RF-06.03): toda edición, publicación o descarte lleva la revisión esperada; si no coincide, se rechaza (409) y nunca se sobrescribe en silencio.
- **Versiones publicadas inmutables** (BR-14): ni filas ni asignaciones de una versión publicada o reemplazada pueden cambiar (disparadores); un cambio posterior se hace sobre un borrador nuevo (bifurcación).
- **Publicación**: permiso explícito y separado, validación integral previa, y **nunca parcial** (BR-13, BR-22): solo si todas las sesiones requeridas están colocadas, el validador aprueba y no hay requisitos sin docente. Los borradores no son visibles para quien solo consulta.
- Una sola versión publicada vigente por campus y periodo (índice único parcial); publicar reemplaza la anterior en la misma transacción.
- Defensa en profundidad: exclusión GiST por recurso (docente, grupo, espacio) en la base de datos además del validador.

## Decisiones candidatas (sin aprobar)
- Permisos nuevos, asignados a `institution-admin`: `scheduling:publish` (publicar) y `schedule:view` (consultar el horario publicado). Editar borradores usa `scheduling:manage`.
- Un borrador nace de un trabajo **completado, validado y no obsoleto**, o por bifurcación de otra versión (máx. 20 borradores por campus y periodo).
- Publicar exige que no exista una instantánea más nueva que la de la versión (si no, el horario se generó con datos viejos): conflicto.
- Se valida en el servicio de horarios (Python); el API pasa el veredicto a la base de datos, que además comprueba por su cuenta la completitud (número de asignaciones = sesiones requeridas) y la revisión.
- Una asignación bloqueada no se mueve ni se elimina hasta desbloquearla (BR-09); el bloqueo es una edición más, con revisión.
- Las excepciones fechadas siguen sin resolverse (heredado de F07).
- La regeneración parcial preservando bloqueos (RF-06.05) queda diferida: requiere ampliar el solver.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Versiones y asignaciones (tablas, exclusión por recurso, inmutabilidad, crear desde trabajo, bifurcar, descartar) | Implementada (candidata) |
| 2 | Edición manual validada con revisión esperada, bloqueo y bitácora de cambios (RF-06.02..06.04) | Implementada (candidata) |
| 3 | Publicación y consulta del horario publicado por grupo, docente, espacio, carrera y turno (RF-07.01, RF-07.02) y comparación de versiones | Implementada (candidata) |
| 4 | API y orquestación de validación contra el servicio de horarios | Implementada (candidata) |
| 5 | Pantalla de versiones, edición y publicación, pruebas y documentación | Implementada (candidata) |

Cada rebanada incluye migración o módulo reproducible, pruebas positivas y negativas, trazabilidad y paso en CI.

## Fuera de F08
Importación, PDF/Excel y reportes (F09), portales de alumno y docente (F10), regeneración parcial.

## Estado de la fase
Las cinco rebanadas están implementadas y verificadas localmente (suite SQL `schedule-versions.sql`, prueba HTTP, pruebas unitarias, pytest, e2e simulado). La fase fue cerrada formalmente (ver `FASE_08_ACCEPTANCE.md`); el cierre no aprueba las decisiones candidatas.

## Riesgos y pendientes
- Publicar depende de que el servicio de horarios esté disponible para validar (503 si no); no hay validación diferida.
- Las excepciones fechadas siguen sin resolverse (heredado de F07).
- Regeneración parcial (RF-06.05) diferida; sin notificaciones de publicación (portales en F10).
- Sin prueba e2e real contra el servicio de horarios; el e2e usa API simulada y la prueba HTTP un servicio simulado.
