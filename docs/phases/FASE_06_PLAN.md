# FASE 06 — Espacios y disponibilidad (plan)

Issue de seguimiento: #7. Alcance: RF-04.01 a RF-04.04; BR-07 (capacidad, equipo y reservas obligatorios), BR-08 (accesibilidad prevalece sobre preferencias, sin registrar diagnóstico), BR-09 (laboratorios manuales bloqueados se preservan; reserva parcial de Informática configurable), BR-10 (pisos como preferencia configurable, salvo regla obligatoria aprobada), BR-05 (intervalos semiabiertos). Estado: **en curso: las 5 rebanadas están implementadas y probadas localmente en una sola migración** (no cerrada; el cierre y la aprobación de las decisiones candidatas requieren autorización expresa del propietario; las especificaciones F00 son borradores). Depende de F04 (campus, edificios, pisos) y F05 (grupos, currículo, informe de preparación).

## Punto de partida (ya en `main`)
- `20261207063000_spaces_and_reservations`: `spaces` (campus, piso, código, nombre, tipo CLASSROOM/LABORATORY/SPECIAL, capacidad > 0, activo) con FK compuesta y RLS forzada; `space_reservations` con rango semiabierto y exclusión gist que impide solapamiento y libera el intervalo al cancelar.
- **No existe** ninguna función, API ni pantalla de espacios: la tabla solo se probó con SQL directo (`institution-academics-spaces.sql`).

## Decisiones candidatas (sin aprobar)
- Permiso institucional nuevo `spaces:manage` (se asigna a `institution-admin`; las operaciones de campus exigen además la concesión del campus), con la misma ruta de F04/F05: `structure_begin`, idempotencia, auditoría y denegaciones.
- Equipamiento como catálogo por institución (código, nombre) y cantidad por espacio; accesibilidad del espacio como indicador booleano. **Nunca** se registran diagnósticos ni datos de personas: la necesidad de un grupo es solo «requiere ubicación accesible» (BR-08).
- La reserva parcial de Informática (BR-09) es configurable por espacio y queda candidata hasta que el propietario defina su significado exacto.
- Sin precios, límites comerciales ni ranking automático de espacios: el reparto automático pertenece a F07 (solver) y su validador.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Administrar espacios (RF-04.01): crear, editar, baja/alta, lecturas por campus; permiso `spaces:manage`; pantalla `/configuracion/espacios` | **Hecha** |
| 2 | Equipamiento y accesibilidad: catálogo de equipamiento, cantidad por espacio, indicador de accesibilidad (RF-04.01, BR-07, BR-08) | **Hecha** |
| 3 | Disponibilidad semanal, bloqueos y reservas con API (RF-04.02, BR-05, BR-09); la exclusión de intervalos ya existe en la base | **Hecha** |
| 4 | Restricciones de uso por materia, grado/programa y tipo de espacio; necesidad de ubicación accesible por grupo; preferencia de piso (RF-04.03, BR-08, BR-10) | **Hecha** |
| 5 | Asignación manual de laboratorios con bloqueo, validación de capacidad/equipo/tipo e informe de preparación ampliado (RF-04.04, BR-07, BR-09) | **Hecha** |

Cada rebanada incluye migración reproducible, funciones `SECURITY DEFINER` con RLS y FK compuestas, API, pantalla, pruebas positivas y negativas (SQL, HTTP, unitarias, e2e), contrato OpenAPI, trazabilidad y paso en CI.

## Fuera de F06
Generación automática de horarios, reparto automático de espacios y validador independiente (F07); edición y publicación (F08); importación (F09).

## Estado de la fase
Las cinco rebanadas se implementaron juntas (por indicación del propietario) en la migración `20261209180000_spaces_availability_reservations`; la fase **sigue abierta**.

- **Base de datos:** `spaces` gana `accessible`; `space_reservations` gana `kind` (RESERVATION/BLOCK) y `seats` (reserva parcial, solo laboratorios, con un disparador que impide exceder la capacidad y cruzarse con reservas completas); tablas nuevas `equipment_types`, `space_equipment`, `space_availability_windows`, `curriculum_space_rules`, `space_rule_equipment`, `group_space_needs`, `space_assignments`, todas con RLS forzada y claves compuestas. 15 funciones de escritura idempotentes (`create_space`, `update_space`, `set_space_active`, `create_equipment_type`, `set_equipment_active`, `set_space_equipment`, `add_space_window`, `set_space_window_active`, `create_space_reservation`, `cancel_space_reservation`, `set_curriculum_space_rule`, `set_group_space_need`, `set_space_assignment`, `set_space_assignment_lock`, `set_space_assignment_active`) y 3 de lectura (`read_spaces`, `read_space_rules`, `read_space_plan`); ayudante interno `space_fit_issues`.
- **API:** rutas bajo `institutions/:tenantId/spaces/...` (contrato en `docs/contracts/F04_STRUCTURE.openapi.yaml`).
- **Pantallas:** `/configuracion/espacios` y `/configuracion/uso-espacios`.
- **Pruebas:** `tests/integration/spaces.sql`, bloque F06 en `browser-session.test.mjs`, parsers en `structure-input.test.ts`, 2 e2e con API simulada, `institution-admin-permissions.sql` (6 permisos).
- **No hecho / riesgos:** sin e2e real de estas pantallas (la prueba HTTP real contra la base cubre la API); el significado exacto de la reserva parcial de Informática (BR-09) y la unidad de la suma de plazas (suma conservadora, no pico de concurrencia) están pendientes; la preferencia de piso (BR-10) solo se guarda, no se evalúa (la evalúa el solver, F07); la capacidad de una sesión conjunta se compara con el grupo, no con la suma de ocupantes; las reservas no se limitan a las ventanas semanales; sin paginación de lecturas ni permisos para roles distintos de `institution-admin`.
- Todas las decisiones de este documento son **candidatas**: el propietario debe aprobarlas y cerrar la fase.
