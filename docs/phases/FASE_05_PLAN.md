# FASE 05 — Gestión académica (plan y avance)

Issue de seguimiento: #6. Alcance: RF-02.01 a RF-02.04, RF-03.01 a RF-03.05; BR-02 (periodos borrador/activo/archivado, archivado no editable), BR-03 (baja, no borrado), BR-04, BR-05, BR-06, BR-21. Estado: **cerrada por instrucción expresa del propietario (2026-12-09)** (ver `FASE_05_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar.

Las tablas base (`academic_periods`, `academic_subjects`, `academic_teachers`, `academic_groups`) vienen de `20261207062000_academic_catalogs`: RLS activada y forzada, sin permisos para el rol de ejecución; solo se tocan mediante funciones `SECURITY DEFINER` con la misma ruta de autorización que F04 (`structure_begin`, idempotencia, auditoría).

## Rebanadas

| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Periodos, materias y docentes: crear, editar, baja/alta, transición de estado del periodo; API, pantalla `/configuracion/planificacion`, pruebas | **Hecha** (migración `20261209120000_academic_planning_catalogs`) |
| 2 | Grupos (campus + periodo + grado), currículo (materia–grado con sesiones y duración); pantallas `/configuracion/grupos` y `/configuracion/curriculo` | **Hecha** (migración `20261209130000_academic_groups_curriculum`) |
| 3 | Asignación docente y sesiones conjuntas explícitas (RF-03.01, RF-03.04, BR-21); pantalla `/configuracion/asignaciones` | **Hecha** (migración `20261209140000_teaching_assignments_joint_sessions`) |
| 4 | Disponibilidad docente recurrente y excepciones (RF-03.02); pantalla `/configuracion/disponibilidad` | **Hecha** (migración `20261209150000_teacher_availability`) |
| 5 | Bloques consecutivos, requisitos de sesión derivados e informe de preparación (RF-03.03, BR-04/05/06, BR-21); pantalla `/configuracion/preparacion` | **Hecha** (migración `20261209160000_session_requirements`). RF-03.05 pasa a la rebanada 6 |

## Rebanada 1

Decisiones **candidatas** (sin aprobar): permiso institucional `academic-planning:manage` (se asigna a `institution-admin` como los de F04; sirve para leer y para escribir); el estado del periodo solo avanza BORRADOR → ACTIVO → ARCHIVADO (o BORRADOR → ARCHIVADO), repetir el estado actual no hace nada y el resto es conflicto; puede haber varios periodos activos y fechas traslapadas; fechas 2000-01-01 a 2200-12-31 con inicio ≤ fin; códigos únicos por tipo e institución; los docentes solo tienen código y nombre (sin datos personales).

- Funciones: `create_planning_item`, `update_planning_item`, `set_planning_active` (materias y docentes), `set_period_status`, `read_academic_planning`; todas con idempotencia por clave, operaciones en `structure_operations` (`planning.*`) y denegaciones auditables en F04.
- API: `GET …/academic/planning`, `POST …/academic/planning/{periods|subjects|teachers}`, `PATCH …/{kind}/{id}`, `POST …/{kind}/{id}/activation`, `POST …/periods/{id}/status` (contrato en `docs/contracts/F04_STRUCTURE.openapi.yaml`).
- Pantalla con alta, edición, baja/alta y avance de estado; el periodo archivado no ofrece acciones.
- Pruebas: `academic-planning.sql` (positivas y negativas, replays, aislamiento entre instituciones, rol de ejecución sin acceso directo), HTTP real, unitarias de parsers y e2e de la pantalla (API simulada).
- Pendiente/riesgo: aún no hay vínculos con grupos ni currículo, por lo que archivar un periodo no bloquea nada más (se resolverá en la rebanada 2); no hay paginación de lecturas.

## Rebanada 2

Decisiones **candidatas** (sin aprobar): los grupos se administran con `academic-planning:manage` y exigen la concesión del campus (un grupo pertenece a un campus); el currículo es institucional (sin campus); un grupo solo se crea en un periodo borrador o activo, con grado activo, tamaño 1–1000, y no se edita (ni se desactiva) cuando su periodo está archivado (BR-02); una entrada de currículo por grado y materia (volver a definirla la actualiza y la reactiva), 1–20 sesiones por semana de 15–240 minutos; todo se desactiva, nunca se borra (BR-03).

- Migración: columna `grade_id` en `academic_groups` con FK compuesta, tabla `curriculum_entries` (RLS forzada, FKs compuestas, sin acceso para el rol de ejecución), funciones `create/update_academic_group`, `set_academic_group_active`, `read_academic_groups`, `set_curriculum_entry`, `set_curriculum_active`, `read_curriculum`; la lectura de planificación incluye ahora los grados para los selectores.
- Las rutas nuevas van bajo `…/academic/planning/campuses/{campus}/groups` y `…/academic/planning/curriculum` (contrato OpenAPI actualizado).
- Pruebas: `academic-groups-curriculum.sql`, HTTP real, unitarias de parsers, e2e de ambas pantallas (API simulada).
- Pendiente/riesgo: los grupos aún no se vinculan a docentes ni a materias (rebanada 3); no se valida que el currículo cubra un grado antes de generar horarios; sin paginación.

## Rebanada 3

Decisiones **candidatas** (sin aprobar): un docente por grupo y materia (el mismo docente puede atender varios grupos; la no simultaneidad se exigirá al haber sesiones, en rebanadas posteriores y en el solver); la asignación exige grupo, materia y docente activos, entrada de currículo activa del grado del grupo y periodo no archivado; una sesión conjunta vincula 2–20 grupos del mismo campus y periodo que ya comparten materia y docente por asignación, cada grupo-materia está en una sola sesión conjunta activa, el currículo común nunca vincula grupos (BR-21) y se informa la capacidad conjunta (suma de tamaños) para verificarla contra espacios en F06; un miembro de una sesión conjunta no cambia de docente ni se desactiva mientras exista el vínculo (y el historial conserva el docente).

- Migración: tablas `teaching_assignments`, `joint_sessions`, `joint_session_members` (RLS forzada, claves compuestas: el miembro repite materia y docente y la base de datos rechaza un grupo cuya asignación difiera), funciones `set_teaching_assignment`, `set_assignment_active`, `create_joint_session`, `set_joint_session_active`, `read_teaching_plan`.
- Pruebas: `teaching-assignments.sql` (incluye inserción directa que viola la FK compuesta), HTTP real, unitarias de parsers, e2e de la pantalla.
- Pendiente/riesgo: la capacidad conjunta se informa pero aún no se compara con ningún espacio; no hay edición del vínculo (se desactiva y se crea otro); sin paginación.

## Rebanada 4

Decisiones **candidatas** (sin aprobar): la disponibilidad se declara por docente y periodo (ventanas por día ISO, intervalos [inicio, fin), sin traslape entre ventanas activas); una excepción por fecha deja el día **no disponible** o **reemplaza** las ventanas semanales por las suyas (la excepción prevalece, estilo BR-23); una excepción activa por docente, periodo y fecha, dentro de las fechas del periodo; un docente **sin disponibilidad declarada no se considera disponible** (`teacher_is_available` devuelve falso: un dato ausente nunca vuelve válida una sesión); una sesión está disponible solo si su intervalo queda cubierto por completo por las ventanas de ese día (ventanas adyacentes se suman); periodo archivado no se edita (BR-02); se desactiva, no se borra (BR-03).

- Migración: tablas `teacher_availability_windows` (exclusión por traslape solo entre activas), `teacher_availability_exceptions` (única activa por fecha), `teacher_exception_windows`; funciones `add_teacher_window`, `add_teacher_exception`, `set_teacher_availability_active`, `read_teacher_availability` y el ayudante interno `teacher_is_available` (sin permiso para la API; lo usarán el validador y el solver).
- Pruebas: `teacher-availability.sql` (incluye el ayudante: dentro, fuera, hueco entre ventanas, día de excepción, reemplazo, docente sin datos, otro tenant), HTTP real, unitarias de parsers y e2e de la pantalla.
- Pendiente/riesgo: el ayudante aún no se invoca desde ninguna sesión (no existen sesiones hasta el solver/validador); la zona horaria de la institución se aplica al interpretar las horas fuera de esta capa; sin paginación.

## Rebanada 5

Decisiones **candidatas** (sin aprobar): bloques consecutivos por entrada de currículo de 1 a 3 (una sesión de N bloques exige N bloques seguidos sin interrupciones incompatibles; duración = bloques × minutos por bloque); un requisito de sesión semanal por grupo-materia, o uno por sesión conjunta (los ocupantes se suman y los grupos no se duplican, BR-04/BR-21); el informe de preparación **lista pendientes en lugar de ocultarlos**: `unassigned`, `teacher_without_availability`, `insufficient_availability` (minutos semanales disponibles menores que los requeridos) y `joint_curriculum_mismatch`; solo está «lista» si hay requisitos y ningún pendiente. Si los turnos de un campus pueden alojar una sesión de N bloques seguidos lo decidirán el validador y el solver, no esta capa.

- RF-03.05 (asignación automática de docentes): ver rebanada 6.

## Rebanada 6 — Sugerencia de docentes (RF-03.05, CANDIDATA)
Migración `20261209170000_teacher_assignment_suggestions`; `GET .../requirements/:periodId/suggestions`; sección en `/configuracion/preparacion`. Es **solo lectura**: no asigna, no guarda ni publica nada, y la asignación manual sigue siendo la única vía de escritura (la especificación indica que no sustituye la asignación previa). Candidatas sin aprobar: reparte por disponibilidad semanal declarada menos minutos ya requeridos (mayor holgura primero, desempate por id) y declara `unmatched` si nadie cabe. **No** considera competencia docente-materia (no existe ese dato en el modelo) ni choque de día/hora (validador/solver, F06).
- Migración: `consecutive_blocks` en `curriculum_entries`, funciones `set_curriculum_blocks` y `read_session_requirements` (más el ayudante interno `session_requirement_rows`, sin permiso para la API); la lectura del currículo informa los bloques.
- API: `POST …/curriculum/{entry}/blocks` y `GET …/campuses/{campus}/requirements/{period}`; las lecturas ahora responden 404 cuando el periodo no existe.
- Pruebas: `session-requirements.sql`, HTTP real, unitarias, e2e (API simulada) de currículo y preparación, y e2e **real** (`tests/e2e-real/planning.real.spec.ts`) del flujo de periodos, materias y docentes contra la API y la base reales.
- Pendiente/riesgo: el informe no considera la no simultaneidad (no hay sesiones aún) ni espacios (F06); sin paginación.

## Estado de la fase

Las cinco rebanadas están implementadas y probadas; la fase **quedó cerrada** por instrucción expresa del propietario el 2026-12-09. Quedan diferidos, fuera de este plan: aprobación de todas las decisiones candidatas por el propietario, un modelo de competencias docente-materia (hoy la sugerencia RF-03.05 solo usa disponibilidad), la edición de grupos entre periodos (copiar/avanzar un periodo), la paginación de lecturas y los permisos para roles distintos de `institution-admin`. Evidencias en `FASE_05_ACCEPTANCE.md`.
