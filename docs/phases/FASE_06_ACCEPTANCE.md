# FASE 06 — Espacios y disponibilidad: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-09)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #7. RF-04.01 a RF-04.04, BR-05, BR-07, BR-08, BR-09, BR-10. Plan: `FASE_06_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Espacios (salón, laboratorio, especial) con capacidad, tipo, piso, accesibilidad y equipamiento; baja sin borrado (BR-03); claves compuestas e RLS impiden referencias entre instituciones o campus.
- Disponibilidad semanal, reservas y bloqueos con exclusión de intervalos (adyacencia permitida, BR-05) y disparador `space_reservation_guard`; reservas parciales por asientos en laboratorios.
- Reglas de uso por currículo (tipo, equipamiento, piso preferido solo como preferencia, BR-10) y necesidad de accesibilidad por grupo sin diagnósticos (BR-08).
- Asignación manual con validación (`space_fit_issues`: capacidad, tipo, equipo, accesibilidad), bloqueo de laboratorios y `read_space_plan` con asignaciones inválidas y faltantes visibles (BR-07, BR-09).
- Pantallas `/configuracion/espacios` y `/configuracion/uso-espacios`; permiso candidato `spaces:manage`.

## Pruebas
Suite `spaces.sql` e `institution-admin-permissions.sql`, bloque F06 de `browser-session.test.mjs`, unitarias de parsers, e2e simulados. PR #43 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Permiso `spaces:manage` solo para `institution-admin`; sin pantalla para otorgarlo.
- Significado de la reserva parcial de Informática y piso preferido: solo se guardan; la conservación y el uso los aplica el motor (F07).
- Sin paginación en lecturas ni importación de espacios (F09).

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 06 el 2026-12-09, con el CI de `main` en verde (ver «Evidencia de CI» al final). La fase queda cerrada con el alcance diferido y las decisiones candidatas indicadas arriba. El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida: cada punto debe aprobarse o planificarse por separado. No es apto para producción y la protección de `main` sigue pendiente.


## Evidencia de CI
CI de `main` en verde en `eb3ba62` (ejecución 48304104199), tras los PR #41, #42, #43 y #44.
