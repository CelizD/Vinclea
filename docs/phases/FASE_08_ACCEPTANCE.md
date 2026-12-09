# FASE 08 — Programación y publicación: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-09)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #9. RF-06.01 a RF-06.05 (RF-06.05 solo comparación), RF-07.01, RF-07.02, BR-09, BR-12, BR-13, BR-14, BR-22, BR-23. Plan: `FASE_08_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Versiones de horario (borrador, publicada, reemplazada, descartada) con asignaciones y exclusión GiST por docente, grupo y espacio; un borrador solo nace de un trabajo completado, validado y no obsoleto, o por bifurcación (máx. 20 por campus y periodo).
- Edición manual (place, move, remove, lock) validada por el mismo validador independiente del motor (BR-12), con revisión esperada (409 si está desactualizada), idempotencia y bitácora; una asignación bloqueada no se mueve ni se elimina (BR-09).
- Publicación nunca parcial (BR-13, BR-22): la base recuenta asignaciones contra las sesiones requeridas y exige veredicto válido y completo, sin instantánea más nueva y periodo no archivado; una sola versión publicada por campus y periodo; reemplazo atómico.
- Inmutabilidad (BR-14): una versión publicada o reemplazada no cambia (disparadores); un cambio posterior bifurca.
- Consulta del horario publicado por grupo, docente, espacio, turno y carrera (RF-07.01, RF-07.02); los borradores no son visibles para quien solo consulta; comparación de versiones.
- API `scheduling/.../versions`, contrato OpenAPI y pantalla `/configuracion/versiones`.

## Pruebas
Suite `schedule-versions.sql` (positivas y negativas, como `vinclea_auth` y `vinclea_structure`), bloque F08 de `browser-session.test.mjs`, pruebas unitarias de parser y de edición, e2e simulado. PR #46 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Permisos `scheduling:publish` y `schedule:view`, estados de versión, límite de 20 borradores y las demás decisiones candidatas del plan, sin aprobar.
- Regeneración parcial preservando bloqueos (RF-06.05) diferida; excepciones fechadas sin resolver (heredado de F07).
- Publicar exige el servicio de horarios disponible (503 si no); sin e2e contra un servicio real; sin notificaciones de publicación (F10).

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 08 el 2026-12-09, con el CI de `main` en verde (ver «Evidencia de CI»). El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida: cada punto debe aprobarse o planificarse por separado. No es apto para producción.

## Evidencia de CI
CI de `main` en verde en `38278f6` (ejecución 48311949190), tras el PR #46.
