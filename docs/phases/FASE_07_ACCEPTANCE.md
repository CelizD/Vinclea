# FASE 07 — Motor de asignación: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-09)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #8. RF-05.01 a RF-05.07, BR-05 a BR-09, BR-11, BR-21, BR-23. Plan: `FASE_07_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Instantáneas de planificación inmutables, con hash sha256 e idempotentes (`create_scheduling_snapshot`).
- Trabajos de generación con `jobStatus`, `solverStatus` y `completeness` separados, límite de 3 activos, cancelación sin resultado posterior y marca de obsolescencia; las funciones del ejecutor no son accesibles por HTTP.
- Validador independiente (`validator.py`, sin código del solver) y solver CP-SAT con fase constructiva; un resultado solo se guarda si el validador lo aprobó, si no el trabajo queda `failed` con motivo. Un timeout nunca se presenta como inviabilidad ni una heurística como óptima (BR-11).
- Servicio `/v1/solve` y `/v1/validate` con token; API `scheduling/...`; pantalla `/configuracion/horarios`. Nada se publica (F08).
- Benchmark sintético sin SLA (ver `FASE_07_PLAN.md`).

## Pruebas
Suites `scheduling-snapshots.sql` y `scheduling-jobs.sql`, bloque F07 de `browser-session.test.mjs` con scheduler simulado, 38 pruebas pytest, unitarias, e2e simulado. PR #44 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Permiso `scheduling:manage` y las decisiones candidatas del plan (granularidad, turnos, objetivo lexicográfico, pesos) sin aprobar.
- Excepciones fechadas no resueltas (`unsupported_exceptions`); sin restricción de turno por grupo.
- Trabajos `running` colgados sin expiración; ejecutor dentro del proceso de la API.
- A escala (131 grupos / 69 espacios) el modelo exacto no cabe: se entrega respuesta constructiva `feasible`; sin benchmark con datos reales ni SLA.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 07 el 2026-12-09, con el CI de `main` en verde (ver «Evidencia de CI» al final). La fase queda cerrada con el alcance diferido y las decisiones candidatas indicadas arriba. El cierre no autoriza publicar horarios: eso es F08. El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida: cada punto debe aprobarse o planificarse por separado. No es apto para producción y la protección de `main` sigue pendiente.


## Evidencia de CI
CI de `main` en verde en `eb3ba62` (ejecución 48304104199), tras los PR #41, #42, #43 y #44.
