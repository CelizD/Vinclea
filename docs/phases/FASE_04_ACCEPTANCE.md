# FASE 04 — Evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-09)**, con alcance diferido y decisiones candidatas sin aprobar. Issue #5. RF-01.02 a RF-01.05, BR-01, BR-23. Plan por rebanadas: `FASE_04_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio (rama `ccr-e0dca64b-f4h5rj`), no aprobación del propietario. Evidencia ejecutada localmente; el CI remoto de la rama no se ha ejecutado a la fecha de este borrador.

## Pruebas de aceptación de la fase
| Criterio (docs) | Evidencia |
|---|---|
| Primaria sin programas y universidad con programas, sin cambios de código (RF-01.03) | `institution-calendar-structure.sql` (esquema) y `academic-structure-operations.sql` (operaciones): grados sin programa, programa por nivel, rechazo de programa de otro nivel o institución |
| Universidad con bloques de 50 minutos (RF-01.04) | `institution-calendar-structure.sql` (15 bloques de 50 min), `calendar-operations.sql` y HTTP (`browser-session.test.mjs`) |
| Rechazo de intervalos invertidos y solapamientos (RF-01.04) | restricciones de base de datos, respuesta `overlap`/`invalid`, parsers (`tests/unit/structure-input.test.ts`) y HTTP (409/422) |
| Dos campus y dos instituciones; campus externo fuera de alcance aunque se conozca su ID (BR-01) | `campus-structure-operations.sql`, `academic-structure-operations.sql`, `calendar-operations.sql`, `structure-reads.sql` y HTTP: todo intento responde `forbidden`/403 sin detalle |
| Jerarquía de unidades sin ciclos, en el mismo campus (RF-01.05) | trigger y clave compuesta (`institution-calendar-structure.sql`); `not_found` al crear con padre de otro campus |
| Excepción fechada prevalece sobre el patrón semanal (BR-23) | `effective_schedule_blocks` (excepción del turno > cierre del campus > patrón) probada en `institution-calendar-structure.sql` y `calendar-operations.sql` |
| Fechas con la zona horaria de la institución | `institution_local_date` probada; las pantallas muestran la zona de la institución |
| Espacio no asociable a edificio de otro campus o institución (RF-01.02) | clave compuesta, `institution-academics-spaces.sql` (tabla de espacios previa a F04) |

## Evidencia verificada (local)
- Esquema: niveles, programas opcionales, grados, unidades jerárquicas, turnos, bloques semanales (exclusion constraint), excepciones fechadas con consistencia tipo↔bloques al confirmar; RLS forzado.
- Operaciones de servidor idempotentes (sesión, membresía activa, permiso, concesión de campus, MFA) para edificios, pisos, niveles, programas, grados, unidades, turnos, bloques y excepciones; lecturas con la misma autorización.
- API HTTP (`docs/contracts/F04_STRUCTURE.openapi.yaml`): 9 rutas de creación y 3 de lectura; origen confiable, `Idempotency-Key` y cuerpo sin propiedades desconocidas.
- Pantallas `/configuracion/campus` y `/configuracion/catalogo` con 7 pruebas e2e (API simulada).
- BR-19: la prueba estructural cubre también las tablas F04 y exime solo a los roles del lado de la institución (`vinclea_structure`, `vinclea_structure_discovery`).
- Un defecto real (trigger diferido de excepciones con el rol de quien llama) lo encontró la prueba HTTP y quedó corregido y cubierto.

## Alcance diferido (deuda abierta, no resuelta)
- **Administrar campus** (RF-01.02): crear campus está implementado (permiso `campus:manage` para `institution-admin`, concesión automática al creador y límite `campuses` del plan, `campus-creation.sql`); faltan editar y desactivar. El primer campus se puede crear sin suscripción (gracia aprobada por el propietario); desde el segundo se exige una suscripción `trial`/`active` con el derecho `campuses` (402 en caso contrario), que depende de la activación de F11 o de aprovisionamiento manual.
- **Editar, desactivar y eliminar** cualquier elemento; hoy solo se crea.
- **Nomenclaturas** configurables (RF-01.03): el nombre del grado o semestre es una etiqueta libre; no existe catálogo de nomenclaturas ni plantillas por tipo de institución.
- **Días lectivos y festivos** (RF-01.04): se expresan con el patrón semanal y excepciones `NO_CLASSES`; no hay calendario anual ni importación de festivos.
- Vigencia del patrón semanal por periodo académico (hoy un patrón por turno).
- Auditoría de operaciones y denegaciones de estructura (hoy solo queda el historial idempotente; no hay consulta).
- Paginación de las lecturas de estructura y catálogo (la auditoría sí pagina); sin prueba con lector de pantalla. Las pantallas tienen además una e2e contra la API y la base reales (`tests/e2e-real`), con sesión sembrada y sin denegaciones desde la interfaz.
- Asignación de permisos a roles personalizados: solo `institution-admin` los recibe automáticamente; no existe interfaz para asignarlos a otros roles. Un administrador necesita además concesión sobre cada campus (`campus_grants`), que el alta no crea; no hay interfaz para otorgarla.
- Espacios (salas, laboratorios) y su administración: corresponde a la fase 5.

## Decisiones candidatas pendientes de aprobación expresa
1. ~~Permisos `structure:manage` y `academic-catalog:manage`~~ **Aprobados por el propietario (2026-12-09) y asignados al rol `institution-admin`** (al dar de alta o aceptar la invitación, y por relleno de los existentes; migración `20261209060000_institution_admin_permissions`). `campus:manage` se agregó con la misma asignación (candidato hasta confirmación). Siguen siendo candidatos: la lectura con el mismo permiso que la gestión y que `structure:manage` exija concesión de campus.
2. Toda unidad académica pertenece a un campus.
3. Una excepción de todo el campus solo cierra el día; los horarios sustitutos son por turno.
4. El traslape solo se prohíbe dentro del mismo turno y día.
5. Grado y semestre comparten tabla; `position` ordena niveles y grados.
6. Un calendario semanal por turno, sin vigencias por periodo.
7. Límites: piso −10..200, posición 0..1000, códigos ≤ 40, nombres ≤ 200, motivo ≤ 300, ≤ 30 bloques por excepción; fechas 2000-01-01 a 2200-12-31.
8. Códigos únicos por alcance: nivel y programa por institución; grado por nivel; edificio, unidad y turno por campus.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01). El cierre no aprueba las decisiones candidatas ni la deuda anterior.

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 4 el 2026-12-09, con el CI de `main` en verde (ver «Evidencia de CI» al final). La fase queda cerrada con el alcance diferido y las decisiones candidatas indicadas arriba. El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida: cada punto debe aprobarse o planificarse por separado. No es apto para producción y la protección de `main` sigue pendiente.

## Evidencia de CI
CI de `main` en verde en `eb3ba62` (ejecución 48304104199), tras los PR #41, #42, #43 y #44.
