# FASE 05 — Gestión académica (plan y avance)

Issue de seguimiento: #6. Alcance: RF-02.01 a RF-02.04, RF-03.01 a RF-03.05; BR-02 (periodos borrador/activo/archivado, archivado no editable), BR-03 (baja, no borrado), BR-04, BR-05, BR-06, BR-21. Estado: **en curso** (no cerrada; el cierre y la aprobación de las decisiones candidatas requieren autorización expresa del propietario; las especificaciones F00 son borradores).

Las tablas base (`academic_periods`, `academic_subjects`, `academic_teachers`, `academic_groups`) vienen de `20261207062000_academic_catalogs`: RLS activada y forzada, sin permisos para el rol de ejecución; solo se tocan mediante funciones `SECURITY DEFINER` con la misma ruta de autorización que F04 (`structure_begin`, idempotencia, auditoría).

## Rebanadas

| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Periodos, materias y docentes: crear, editar, baja/alta, transición de estado del periodo; API, pantalla `/configuracion/planificacion`, pruebas | **Hecha** (migración `20261209120000_academic_planning_catalogs`) |
| 2 | Grupos (campus + periodo + grado), currículo (materia–grado con sesiones y duración) | Pendiente |
| 3 | Asignación docente y sesiones conjuntas explícitas (RF-03.01, RF-03.04, BR-21) | Pendiente |
| 4 | Disponibilidad docente recurrente y excepciones (RF-03.02) | Pendiente |
| 5 | Bloques consecutivos y reglas de carga (RF-03.03, RF-03.05) | Pendiente |

## Rebanada 1

Decisiones **candidatas** (sin aprobar): permiso institucional `academic-planning:manage` (se asigna a `institution-admin` como los de F04; sirve para leer y para escribir); el estado del periodo solo avanza BORRADOR → ACTIVO → ARCHIVADO (o BORRADOR → ARCHIVADO), repetir el estado actual no hace nada y el resto es conflicto; puede haber varios periodos activos y fechas traslapadas; fechas 2000-01-01 a 2200-12-31 con inicio ≤ fin; códigos únicos por tipo e institución; los docentes solo tienen código y nombre (sin datos personales).

- Funciones: `create_planning_item`, `update_planning_item`, `set_planning_active` (materias y docentes), `set_period_status`, `read_academic_planning`; todas con idempotencia por clave, operaciones en `structure_operations` (`planning.*`) y denegaciones auditables en F04.
- API: `GET …/academic/planning`, `POST …/academic/planning/{periods|subjects|teachers}`, `PATCH …/{kind}/{id}`, `POST …/{kind}/{id}/activation`, `POST …/periods/{id}/status` (contrato en `docs/contracts/F04_STRUCTURE.openapi.yaml`).
- Pantalla con alta, edición, baja/alta y avance de estado; el periodo archivado no ofrece acciones.
- Pruebas: `academic-planning.sql` (positivas y negativas, replays, aislamiento entre instituciones, rol de ejecución sin acceso directo), HTTP real, unitarias de parsers y e2e de la pantalla (API simulada).
- Pendiente/riesgo: aún no hay vínculos con grupos ni currículo, por lo que archivar un periodo no bloquea nada más (se resolverá en la rebanada 2); no hay paginación de lecturas.
