# Matriz de trazabilidad v1.0
Estado: plan de pruebas, no evidencia ejecutada.
| RF | BR | Fase | Prueba de aceptación |
|---|---|---|---|
| RF-01 | 01,02 | 04 | primaria/universidad, campus ajeno rechazado |
| RF-02 | 02,03 | 05 | catálogo válido, baja conserva historial |
| RF-03 | 04,05,06 | 05,07 | disponibilidad, sesión conjunta explícita, bloques |
| RF-04 | 07,08,09,10 | 06,07 | capacidad, reserva, accesibilidad, laboratorio bloqueado |
| RF-05 | 05–11 | 07 | validador independiente, inviabilidad y timeout |
| RF-06 | 12,14 | 08 | conflicto manual y revisión concurrente |
| RF-07 | 13,14 | 08,10 | publicación autorizada y borrador oculto |
| RF-08 | 15 | 09 | errores por fila, lote atómico, reintento |
| RF-09 | 16 | 09 | PDF/Excel coincide con versión |
| RF-10 | 17,18 | 03,11 | renovación idempotente, suspensión sin borrado |
| RF-11 | 01,19 | 02,12 | acceso cruzado y escalamiento rechazados |
| RF-12 | 02,03,20 | 05,08 | copia selectiva, histórico inmutable |
Cada subrequisito RF-xx.yy debe recibir caso individual y evidencia en su fase. Ningún caso se marca aprobado sin ejecución.
## Ampliación v1.1
| Regla | Requisito | Fase | Caso pendiente |
|---|---|---|---|
| BR-21 | RF-03.04 | 05,07 | currículo común sin simultaneidad; sesión conjunta explícita |
| BR-22 | RF-07.01 | 08 | rechazar publicación parcial |
| BR-23 | RF-01.04, RF-05.03 | 04,07 | excepción fechada y conflicto efectivo |
| BR-24 | RF-08.03 | 09 | lote inválido no modifica datos; revisión obsoleta rechazada |
| BR-01 | RF-01.05 | 04 | jerarquía sin ciclos y alcance autorizado |

## Avance F03 (fase cerrada con alcance diferido; ver FASE_03_ACCEPTANCE.md)
Estado a 2026-12-09. «Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. La evidencia ejecutada es el CI de `main` en verde (commit 0a10d87, ejecución 48192599242). Los bloques de planes, auditoría (denegaciones y consulta), suscripciones, derechos, BR-19 y panel entraron en `main` con el PR #32, y la reemisión y revocación de invitaciones, junto con su auditoría, con el PR #33.

| Requisito | Estado | Evidencia | Pendiente |
|---|---|---|---|
| RF-10.01 alta, edición y estado | Implementado: alta con invitación y aceptación, edición de nombre, suspensión y reactivación, y panel web `/plataforma` (e2e con API simulada); permisos independientes, MFA, origen e idempotencia | `tests/integration/platform-catalogs.sql`, `tests/integration/browser-session.test.mjs` | Envío de correo y aprovisionamiento en Keycloak |
| RF-10.01 acciones privilegiadas auditadas | Implementado: historiales idempotentes, registro de denegaciones 403 y consulta paginada `GET /platform/audit-events` con permiso independiente | ídem | Política de retención; inicio y cierre de sesión e invitaciones no se auditan como denegación |
| RF-10.02 planes y capacidades | Implementado: lectura y publicación de versiones inmutables, asignación manual y verificación de derechos en servidor (`resolve_tenant_entitlement`, política candidata: solo `trial` y `active` otorgan derechos) | ídem, con pruebas de concurrencia e idempotencia | Aprobar la política de estados; aplicar el límite numérico en cada recurso (aún no hay recursos limitados); sin precios |
| RF-10.03 suscripción | Mínimo: solo creación en `pending_activation`, una vigente por institución | ídem | Activación, renovación, cancelación y cambio de plan (F11) |
| RF-10.04, RF-10.05 | No iniciado | — | F11 |
| BR-17 | Parcial: una suscripción vigente, estado inicial `pending_activation`, sin borrar datos | ídem | Impago, gracia y cobro (F11) |
| BR-18 | Implementado como función de servidor con política candidata | `tests/integration/platform-catalogs.sql` | Aprobación de la política; conectar los límites a recursos concretos |
| BR-19 | Parcial: acceso por defecto nulo, verificado para todos los roles de plataforma | `tests/integration/platform-catalogs.sql` | Acceso excepcional, temporal y auditado (falta aprobar quién lo autoriza, duración y alcance) |

Prueba de aceptación de F03 «el administrador institucional recibe denegación en el panel»: cubierta en la interfaz con una API simulada que responde 403 (`tests/e2e/platform.spec.ts`, cuatro secciones) y en la API real por la separación de permisos de plataforma y membresías; falta una prueba e2e de punta a punta contra la API real con una cuenta institucional. El cierre de F03 lo registra `FASE_03_ACCEPTANCE.md`; no implica aprobar las políticas candidatas ni resolver los pendientes de esta tabla.

## Avance F04 (fase cerrada con alcance diferido; ver FASE_04_ACCEPTANCE.md)
Estado a 2026-12-09, rama `ccr-e0dca64b-f4h5rj`, sin integrar en `main`. «Implementado» significa código y pruebas locales, no aprobación del propietario.

| Requisito | Estado | Evidencia | Pendiente |
|---|---|---|---|
| RF-01.02 campus, edificios y pisos | Parcial: crear campus (concesión al creador, límite del plan; 402 sin derecho comercial), crear y leer edificios y pisos; clave compuesta impide asociar espacios de otro campus | `campus-structure-operations.sql`, `structure-reads.sql`, `campus-creation.sql`, `institution-academics-spaces.sql`, HTTP | Editar y desactivar campus y los demás elementos |
| RF-01.03 niveles, grados, programas, semestres, nomenclaturas | Parcial: niveles, programas opcionales y grados/semestres; primaria sin programas y universidad con programas | `academic-structure-operations.sql`, `institution-calendar-structure.sql`, HTTP, e2e | Nomenclaturas configurables; editar y desactivar |
| RF-01.04 turnos, días lectivos, festivos y bloques | Parcial: turnos, bloques semanales (50 min y otras duraciones), excepciones fechadas, rechazo de invertidos y solapamientos | `calendar-operations.sql`, `institution-calendar-structure.sql`, HTTP, e2e | Calendario anual y festivos; vigencia por periodo; editar |
| RF-01.05 unidades académicas jerárquicas | Implementado para crear/leer/desactivar: sin ciclos, mismo campus; desactivar y reactivar con reglas de dependencia (`structure-activation.sql`); editar código y nombre (`structure-edit.sql`); auditoría de operaciones y denegaciones (`structure-audit.sql`) | `academic-structure-operations.sql`, `institution-calendar-structure.sql` | Reubicar y desactivar |
| BR-01 alcance de institución y campus | Implementado en todas las operaciones y lecturas F04 (403 sin detalle) | todas las suites F04, HTTP | Prueba e2e contra API real |
| BR-23 excepción fechada prevalece | Implementado en `effective_schedule_blocks` y creación atómica de excepciones | `calendar-operations.sql`, `institution-calendar-structure.sql` | Revalidación de horarios afectados (fases 05 y 07) |

El cierre de F04 requiere autorización expresa del propietario; este avance no aprueba las decisiones candidatas ni resuelve los pendientes de la tabla.


## Avance F05 (fase cerrada con alcance diferido; ver FASE_05_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-02.01/.02, BR-02, BR-03 (periodos, materias, docentes) | migración `20261209120000_academic_planning_catalogs`, `tests/integration/academic-planning.sql`, HTTP, e2e `/configuracion/planificacion` | Rebanada 1 hecha; decisiones candidatas sin aprobar |
| RF-02.03/.04 (grupos, currículo), BR-02, BR-03 | migración `20261209130000_academic_groups_curriculum`, `academic-groups-curriculum.sql`, HTTP, e2e `/configuracion/grupos` y `/configuracion/curriculo` | Rebanada 2 hecha; decisiones candidatas sin aprobar |
| RF-03.01, RF-03.04, BR-21 (asignación y sesión conjunta explícita) | migración `20261209140000_teaching_assignments_joint_sessions`, `teaching-assignments.sql`, HTTP, e2e `/configuracion/asignaciones` | Rebanada 3 hecha; decisiones candidatas sin aprobar |
| RF-03.02 (disponibilidad recurrente y excepciones) | migración `20261209150000_teacher_availability`, `teacher-availability.sql`, HTTP, e2e `/configuracion/disponibilidad` | Rebanada 4 hecha; decisiones candidatas sin aprobar |
| RF-03.03, BR-04/05/06 (bloques consecutivos, requisitos de sesión, informe de preparación) | migración `20261209160000_session_requirements`, `session-requirements.sql`, HTTP, e2e simulado y real | Rebanada 5 hecha; decisiones candidatas sin aprobar |
| RF-03.05 (asignación automática) | `suggest_teaching_assignments`, `GET ./requirements/:periodId/suggestions`, `tests/integration/assignment-suggestions.sql` | Solo sugerencia de lectura (candidata pendiente de aprobación); usa disponibilidad, no competencias ni choques de horario |

## Avance F06 (fase cerrada con alcance diferido; ver FASE_06_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-04.01 salones, laboratorios y especiales, capacidad, tipo, piso y equipamiento | `create_space`, `update_space`, `set_space_active`, equipamiento y `/configuracion/espacios`; `spaces.sql`, HTTP, unitarias, e2e | Implementado (candidato): capacidad > 0 y claves compuestas impiden referencias cruzadas |
| RF-04.02 disponibilidad, reservas parciales y bloqueos | ventanas semanales, reservas, bloqueos, parciales en laboratorios; exclusión de intervalos y disparador | Implementado (candidato); significado de reserva parcial de Informática pendiente |
| RF-04.03 restricciones por materia, carrera, tipo y accesibilidad | regla de uso por currículo (tipo, equipamiento, piso preferido) y necesidad de accesibilidad por grupo, sin diagnósticos | Implementado (candidato); el piso preferido solo se guarda |
| RF-04.04 asignación manual y bloqueo de laboratorios | `set_space_assignment`, bloqueo, `read_space_plan` con asignaciones inválidas y faltantes | Implementado (candidato); la conservación por el motor corresponde a F07 |
| BR-07, BR-08, BR-09 | `space_fit_issues` valida capacidad, tipo, equipo y accesibilidad; una asignación bloqueada no se reemplaza ni desactiva | Implementado (candidato) |

## Avance F07 (fase cerrada con alcance diferido; ver FASE_07_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-05.01, RF-05.06 entrada versionada y reproducible | `create_scheduling_snapshot` (hash sha256, inmutable, idempotente); `scheduling-snapshots.sql`, HTTP | Implementado (candidato) |
| RF-05.02, RF-05.07 trabajos, cancelación, obsolescencia | `scheduling_jobs`, `create/cancel/read_scheduling_job(s)`, límite de 3 activos; `scheduling-jobs.sql`, HTTP, e2e | Implementado (candidato); sin expiración de trabajos colgados |
| RF-05.03 reglas duras y validador independiente | `apps/scheduler/validator.py`, `solver.py`; `test_engine.py` | Implementado (candidato); excepciones fechadas no resueltas |
| RF-05.04, RF-05.05 estados honestos y explicaciones | `jobStatus`/`solverStatus`/`completeness`, `unplaced` con causa; el resultado solo se guarda si el validador lo aprueba | Implementado (candidato) |
| BR-11 reglas duras no se relajan | el solver nunca coloca fuera de candidatos; pruebas de piso preferido como preferencia | Implementado (candidato) |
| RF-05 benchmark | `apps/scheduler/benchmark.py`, `FASE_07_PLAN.md` | Medido en sintético; sin SLA |

## Avance F08 (fase cerrada con alcance diferido; ver FASE_08_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-06.01 borrador desde un trabajo validado | `create_schedule_version`; `schedule-versions.sql`, HTTP | Implementado (candidato) |
| RF-06.02, RF-06.03 edición manual validada y concurrencia | `edit_schedule_version` con `expectedRevision`, validador independiente, bitácora; pruebas SQL, HTTP, unitarias, e2e | Implementado (candidato) |
| RF-06.04 bloqueo de asignaciones | edición `lock`; una asignación bloqueada no se mueve ni se elimina (BR-09) | Implementado (candidato) |
| RF-06.05 comparar versiones | `compare_schedule_versions`; la regeneración parcial queda diferida | Parcial (comparación); regeneración diferida |
| RF-07.01, RF-07.02 publicación y consulta | `publish_schedule_version`, `read_published_schedule` (filtros grupo/docente/espacio/turno/carrera); solo la versión publicada | Implementado (candidato) |
| BR-12 mismo validador | el API valida con `/v1/validate` antes de persistir | Implementado (candidato) |
| BR-13, BR-22 publicación nunca parcial | la base recuenta asignaciones = Σ sesiones/semana, exige snapshot sin pendientes y sin instantánea más nueva | Implementado (candidato) |
| BR-14 inmutabilidad | disparadores en versiones publicadas/reemplazadas; un cambio bifurca | Implementado (candidato) |

## Avance F09 (fase cerrada con alcance diferido; ver FASE_09_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-08.01 plantillas | `imports/templates/:kind` (CSV) y `/xlsx`; columnas `codigo,nombre` documentadas; la plantilla pasa por el mismo lector | Implementado (candidato); solo materias y docentes |
| RF-08.02 cargar, previsualizar, validar | lector CSV seguro (`apps/api/src/imports/csv.ts`), `preview_import_batch`; errores con fila y campo; `import-csv.test.ts`, `import-batches.sql`, HTTP, e2e | Implementado (candidato); `.xlsx` no se lee (diferido) |
| RF-08.03, BR-24 confirmación atómica y vista previa obsoleta | `confirm_import_batch` con huella del catálogo; todo o nada; nada antes de confirmar | Implementado (candidato) |
| RF-08.04 historial y reintentos | `import_batches`, `read_import_batches`, idempotencia por clave, un solo lote aplicado por archivo idéntico; sin acceso cruzado | Implementado (candidato) |
| RF-09.01 horarios por grupo/docente/espacio/carrera/turno | `published/export` con versión y filtros declarados | Implementado (candidato) |
| RF-09.02 asignación, ubicación y ocupación | `read_space_occupancy`; totales reconciliables con las asignaciones de la versión publicada | Parcial: los pendientes de F06 siguen en la pantalla de uso de espacios |
| RF-09.03 exportar e imprimir | CSV, XLSX y PDF sin dependencias nuevas; fórmulas neutralizadas; impresión con navegación oculta | Implementado (candidato); PDF básico (Helvetica, sin logotipo) |

## Avance F10 (fase cerrada con alcance diferido; ver FASE_10_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-07.03 portal estudiantil de solo lectura, responsive y minimizado | enlace secreto por grupo (`portal_shares`, `read_public_schedule`); `/portal/<token>`; solo GET, versión publicada, sin datos de alumnos; SQL, HTTP, e2e | Implementado (candidato); sin cuentas personales (requiere ADR de identidad) |
| Consulta del docente a su horario | enlace secreto por docente con sus grupos; mismas garantías | Implementado (candidato) |
| RF-11.03 aislamiento | RLS FORCE, FK compuestas, enlace nunca cruza grupo/docente/periodo/institución; desconocido, caducado, revocado e institución inactiva responden igual (404) | Implementado (candidato) |
| Administración auditada | `portal:manage`, `portalshare.create`/`portalshare.revoke`, límites 10 por objetivo y 500 por institución, vigencia 1–180 días | Implementado (candidato) |
| Límite de tasa de la ruta pública | — | Diferido a F12 |

## Avance F11 (fase cerrada con alcance diferido; ver FASE_11_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-10.03 activación, renovación y cancelación | `transition_subscription` (tabla de movimientos, aceptación operativa antes de activar, cancelar conserva historial); `subscription-billing.sql`, HTTP, e2e | Implementado (candidato); renovación = pago con `coversTo` o `reactivate`, sin planificador |
| RF-10.04 pagos, gracia y suspensión | `record_subscription_payment` (idempotente por proveedor + evento, desorden tolerado), `start_grace` acotada, `apply_subscription_lapse` | Implementado (candidato); sin proveedor ni webhook; notificaciones fuera |
| BR-17 impago no borra datos; piloto cobra tras aceptación | suspendida/cancelada → 402 en mutaciones, lectura y reproducciones intactas; `activate` exige aceptación | Implementado (candidato) |
| BR-18 derechos verificados en servidor | `resolve_tenant_entitlement` por estado; bloqueo en `structure_begin` y en las dos funciones F04 previas | Implementado (candidato); política candidata distinta a la de F03 |
| RF-10.02/RF-10.03 vista de la institución | `GET institutions/:id/subscription` con `subscription:view`; nunca pagos ni otras instituciones | Implementado (candidato) |
| RF-11.04 auditoría | `subscription_events` y `subscription_payments` append-only, sin claves de idempotencia | Parcial: sin integración con `/plataforma/auditoria` |
| BR-19 | el rol de facturación no tiene privilegios académicos (`subscription-billing.sql`, `platform-catalogs.sql`) | Implementado (candidato) |
| RF-10.05 exportación al terminar el servicio | — | Diferido (política de retención pendiente) |
| Proveedor de pagos, precios, impuestos, CFDI, prorrateo, zona de facturación | — | Diferido (ADR/política pendientes) |

## Avance F12 (fase cerrada con alcance diferido; ver FASE_12_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| SECURITY: rate limits por actor/IP | `security/rate-limit.ts` y `middleware.ts`; 429 con `Retry-After`; `security.test.ts`, bloque F12 HTTP | Implementado (candidato); por instancia |
| SECURITY: auditoría con request_id, sin tokens | `X-Request-Id`, bitácora de ruta sin secretos; pruebas unitarias y HTTP | Implementado (candidato); sin agregación (F13) |
| SECURITY: CSP/cabeceras, no exponer datos en portal público | `next.config.mjs`, cabeceras de la API; e2e de cabeceras | Implementado (candidato); `unsafe-inline`, HSTS en F13 |
| SECURITY/TESTING: pruebas de autorización negativas | barrido deny-by-default de todas las rutas (111) en `browser-session.test.mjs` | Implementado (candidato) |
| RF-11.04 auditoría de suscripciones | `read_platform_audit` incluye `subscription.transition`/`payment` sin detalles | Implementado (candidato) |
| SECURITY: CI de secretos y dependencias | `scripts/scan-secrets.mjs` + `pnpm audit` | Implementado (candidato); sin escaneo de imágenes |
| TESTING: rendimiento medido sin SLA | `tests/performance/load-baseline.mjs` (CI: `/health`) | Parcial: solo línea base |
| Revisión OWASP | tabla en FASE_12_PLAN.md | Parcial: autoevaluación, sin revisión externa |

## Avance F13 (fase cerrada con alcance diferido; ver FASE_13_ACCEPTANCE.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| DEPLOYMENT: artefactos reproducibles | `Dockerfile` (api/web/worker), `apps/scheduler/Dockerfile`, `.dockerignore`; job `images` de CI (construye, no publica; no root; arranque y `/health`) | Implementado (candidato); no construido localmente (sin daemon), solo en CI |
| DEPLOYMENT: configuración de producción segura | `apps/api/src/config.ts`; `tests/unit/ops.test.ts` | Implementado (candidato) |
| INFRASTRUCTURE: salud y preparación | `GET /ready` (200/503, solo booleanos); bloque F13 en `browser-session.test.mjs` | Implementado (candidato) |
| INFRASTRUCTURE: métricas | `GET /internal/metrics` (404 sin token, 401 con token erróneo; etiquetas = patrón de ruta y clase de estado) | Implementado (candidato); reglas de alerta pendientes |
| Respaldo cifrado y restauración verificada | `scripts/backup.sh`, `scripts/restore-verify.sh`; paso de CI | Implementado (candidato); RPO/RTO sin definir; no ensayado en infraestructura real |
| Migraciones seguras | `scripts/check-migrations.mjs`, `scripts/migrations-baseline.txt`; `check-migrations.test.ts`; paso de CI | Implementado (candidato) |
| Runbooks | `docs/runbooks/*` | Borrador (candidato); pasos de proveedor marcados |
| Proveedor, TLS/HSTS, Redis compartido, alertas, staging/producción reales | — | Diferido (ADR de hosting pendiente) |

## Avance F14 (preparación; ver FASE_14_PLAN.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| Piloto con datos autorizados | `docs/pilot/PILOT_PROTOCOL.md` | Borrador; puertas previas sin cumplir |
| Capacitación | `docs/pilot/TRAINING_GUIDE.md` | Borrador; no impartida |
| RF-10.03 / BR-17: cobro tras aceptación operativa | acción `accept` (F11) + `docs/pilot/OPERATIONAL_ACCEPTANCE.md` | Mecanismo implementado (candidato); aceptación real pendiente |
| Retroalimentación e incidencias | `docs/pilot/FEEDBACK_LOG.md` | Plantilla |
| Exportación y devolución de datos | `docs/pilot/EXIT_AND_DATA_RETURN.md` | Procedimiento borrador; exportación completa no implementada |
| Ejecución del piloto, aceptación firmada | — | Bloqueada (institución, hosting, base legal, retención) |

## Avance F15 (preparación; ver FASE_15_PLAN.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| Preparación de lanzamiento | `docs/launch/LAUNCH_READINESS.md` | Borrador; puertas sin cumplir |
| Soporte | `docs/launch/SUPPORT_MODEL.md` (BR-19 respetado) | Borrador; SLA y canales pendientes |
| Onboarding | `docs/launch/CUSTOMER_ONBOARDING.md` | Borrador |
| Decisiones comerciales/legales | `docs/launch/COMMERCIAL_PENDING_DECISIONS.md` | Registradas; ninguna tomada |
| Lanzamiento comercial real | — | Bloqueado (F14 real, hosting, precios, pasarela, legal) |

## Avance RF-10.05 (exportación de datos; ver RF_10_05_EXPORT_PLAN.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| RF-10.05 exportación al terminar el servicio | `export_institution_data`, `POST /institutions/:tenantId/export`, `/configuracion/exportacion`; `institution-export.sql`, bloque HTTP y e2e | Implementado (candidato): JSON único, autorizado, aislado y auditado |
| Disponible con suscripción suspendida/cancelada | caso cancelado en `institution-export.sql` | Implementado (candidato) |
| Política de retención, formato definitivo, cifrado, exportación asistida por plataforma | — | Diferido (decisión del propietario pendiente) |

## Avance endurecimiento técnico (ver HARDENING_PLAN.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| SECURITY: límites de tasa compartidos entre instancias | `shared-limiter.ts`; `shared-limiter.test.ts`, `rate-limit-redis.test.mjs` (Redis real, CI) | Implementado (candidato); degrada a local si Redis falla |
| SECURITY: CSP sin `unsafe-inline` en scripts ni en elementos de estilo | `middleware.ts`, `lib/csp.ts`; `csp.test.ts`, e2e de cabeceras y «ninguna pantalla rompe la CSP» | Implementado (candidato); solo los atributos `style` conservan `unsafe-inline` (`style-src-attr`, CSP nivel 3) |
| TESTING: rendimiento de rutas con base de datos | `load-baseline.mjs` `measure` + bloque en `browser-session.test.mjs` | Parcial: mide y no impone SLA; solo lecturas |
| TESTING: escrituras concurrentes con base de datos | `load-baseline.mjs` (`method`/`body`) + bloque en `browser-session.test.mjs` (fila exacta por escritura, reintentos simultáneos de una clave, una sola edición gana con la misma revisión) | Parcial: edificios, materias, docentes y contención de ediciones de horarios (validador simulado); entorno local; mide e informa, sin SLA |
| TESTING: carga contra un entorno real | `staging-load.mjs`; `staging-load.test.ts`; paso de CI; `LOAD_TEST.md` | **Preparado, sin ejecutar**: no hay entorno desplegado; sin SLA no hay umbrales |
| SECURITY: rate limits por tenant | `tenant-quota.ts`; `tenant-quota.test.ts`; prueba HTTP | Implementado (candidato, valor por defecto sin datos reales); solo rutas de estructura/horarios por institución |

## Avance pulido de pantallas y flujos (ver UX_POLISH_PLAN.md)

| Requisito | Evidencia | Estado |
|-----------|-----------|--------|
| UI/UX: WCAG 2.2 AA propuesto, contraste, teclado | `a11y.spec.ts` (axe, 26 rutas × 2 temas), `ux.spec.ts` | Implementado (candidato); automático y parcial, sin revisión con lector de pantalla real |
| UI/UX: estados vacío/error/forbidden | pantallas de error en `a11y.spec.ts`; `structure.spec.ts` | Parcial: sin auditoría de estados con datos |
| UI/UX: prevención de doble envío | exportación en `ux.spec.ts`; formularios de creación con clave idempotente | Parcial |
| UI/UX: móvil sin desbordamiento | pasada a 360 px en `a11y.spec.ts` | Implementado (candidato) |
| UI/UX: lector de pantalla | revisión del árbol de accesibilidad (encabezados h2 en tarjetas, h1 en el portal, filas y regiones `status` del calendario); `a11y.spec.ts` (estructura de encabezados); protocolo en `docs/accessibility/SCREEN_READER_TEST_PLAN.md` | **Parcial: sin prueba con lector real** (protocolo listo, resultados sin ejecutar) |
| UI/UX: calendario semanal con alternativa de teclado a arrastrar y soltar | `week-calendar.tsx`; `structure.spec.ts` (flujo solo teclado, Escape, sesión bloqueada, rechazo del validador, axe); `week-calendar.test.ts` | Implementado (candidato); conflictos del validador y sesiones pendientes con nombre (materia, grupo, docente) que se colocan desde la rejilla (teclado y puntero); arrastre con puntero (HTML5; táctil usa clic); sin revisión con lector de pantalla |
