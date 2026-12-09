# FASE 04 — Configuración institucional (plan y avance)

Issue de seguimiento: #5. Alcance: RF-01.02 a RF-01.05, BR-01, BR-23. Estado: **en curso** (no cerrada; el cierre requiere autorización expresa del propietario).

## Rebanadas

| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Esquema SQL: niveles, programas opcionales, grados, unidades académicas jerárquicas, turnos, bloques semanales, excepciones fechadas, funciones de calendario efectivo y fecha local | **Hecha** (migración `20261209010000_institution_calendar_structure`, prueba `tests/integration/institution-calendar-structure.sql`, en CI) |
| 2 | Operaciones de servidor (funciones SECURITY DEFINER con permisos por capacidad, MFA, origen, idempotencia, auditoría) para campus, edificios, pisos | Pendiente |
| 3 | Operaciones de servidor para niveles/grados/programas y unidades académicas | Pendiente |
| 4 | Operaciones de servidor para turnos, bloques y excepciones | Pendiente |
| 5 | API HTTP + contrato OpenAPI F04 | Pendiente |
| 6 | Pantallas web de configuración institucional + e2e | Pendiente |
| 7 | Criterios de aceptación F04 y trazabilidad | Pendiente |

## Rebanada 1: reglas cubiertas

- Códigos únicos por alcance (institución, nivel, campus).
- Claves compuestas `(tenant_id, campus_id, …)`: un turno, bloque, excepción o unidad padre de otro campus o institución se rechaza (BR-01).
- Jerarquía de unidades académicas sin ciclos ni auto-referencia (trigger) y con padre en el mismo campus.
- Programas opcionales; un grado solo puede usar un programa de su mismo nivel.
- Bloques semanales: día ISO 1–7, intervalo semiabierto `[inicio, fin)`, inicio < fin, sin traslape dentro del mismo turno/día (exclusion constraint). Bloques de 50 minutos verificados en prueba.
- Excepciones fechadas (BR-23): `NO_CLASSES` o `REPLACE` con bloques propios; una por turno/día y una por campus/día; la consistencia tipo↔bloques se valida al confirmar la transacción. `effective_schedule_blocks` aplica: excepción del turno > cierre del campus > patrón semanal.
- `institution_local_date` resuelve la fecha con la zona horaria de la institución.
- RLS forzado y sin permisos directos para `vinclea_runtime` (probado): el acceso llega con las operaciones de las rebanadas 2–4.

## Decisiones candidatas (NO aprobadas; marcadas en la migración)

1. Toda unidad académica pertenece a un campus (una facultad multi-campus requeriría otro modelo).
2. Una excepción de todo el campus solo puede cerrar el día (`NO_CLASSES`); los bloques sustitutos se definen por turno.
3. El traslape se prohíbe solo dentro de un mismo turno y día; turnos distintos pueden coincidir en horario.
4. Semestre y grado comparten tabla (`academic_grades`), con la nomenclatura como etiqueta; `position` ordena niveles y grados.
5. Un solo calendario semanal por turno (sin vigencias por periodo académico); pendiente de decidir si el patrón debe versionarse por periodo.

## Riesgos y pendientes

- Sin operaciones de escritura ni API aún: el esquema no es utilizable desde la aplicación.
- Prisma no modela las claves compuestas opcionales (`program_id`, `parent_id`, `shift_id`); existen en SQL y se prueban ahí.
- Cierre de fase, aprobación de decisiones candidatas y configuración de protección de `main` siguen pendientes del propietario.
