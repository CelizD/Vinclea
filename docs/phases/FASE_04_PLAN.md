# FASE 04 — Configuración institucional (plan y avance)

Issue de seguimiento: #5. Alcance: RF-01.02 a RF-01.05, BR-01, BR-23. Estado: **en curso** (no cerrada; el cierre requiere autorización expresa del propietario).

## Rebanadas

| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Esquema SQL: niveles, programas opcionales, grados, unidades académicas jerárquicas, turnos, bloques semanales, excepciones fechadas, funciones de calendario efectivo y fecha local | **Hecha** (migración `20261209010000_institution_calendar_structure`, prueba `tests/integration/institution-calendar-structure.sql`, en CI) |
| 2 | Operaciones de servidor para edificios y pisos (`create_campus_building`, `create_campus_floor`): sesión, membresía activa, permiso `structure:manage`, concesión de campus, MFA, idempotencia | **Hecha** (migración `20261209020000_campus_structure_operations`, prueba `campus-structure-operations.sql`, wrappers en `@vinclea/database`). Pendiente: crear campus, editar/desactivar, auditoría de denegaciones |
| 3 | Operaciones de servidor para niveles, programas, grados y unidades académicas (`create_academic_level/program/grade/unit`) | **Hecha** (migración `20261209030000_academic_structure_operations`, prueba `academic-structure-operations.sql`, wrappers). Pendiente: editar/desactivar |
| 4 | Operaciones de servidor para turnos, bloques semanales y excepciones fechadas (`create_campus_shift`, `create_schedule_block`, `create_calendar_exception`) | **Hecha** (migración `20261209040000_calendar_operations`, prueba `calendar-operations.sql`, wrappers). Pendiente: editar/eliminar, vigencias por periodo |
| 5 | API HTTP de creación (`InstitutionStructureController`, 9 rutas) + contrato `docs/contracts/F04_STRUCTURE.openapi.yaml` | **Hecha** (parsers en `apps/api/src/structure/input.ts`, pruebas unitarias y HTTP). Pendiente: lecturas (GET), edición y desactivación |
| 6 | Rutas de lectura (`GET /me/structure-scope`, `…/campuses/{id}/structure`, `…/academic/catalog`) y pantallas `/configuracion/campus` y `/configuracion/catalogo` | **Hecha** (migración `20261209050000_structure_reads`, pruebas `structure-reads.sql`, HTTP y 7 e2e con API simulada). Pendiente: edición/desactivación, paginación de listas grandes |
| 7 | Criterios de aceptación F04 y trazabilidad | **Hecha como borrador** (`FASE_04_ACCEPTANCE.md`, "Avance F04" en la matriz). La fase sigue abierta: cierre solo con autorización del propietario |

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

## Rebanada 2: notas

- La autorización se resuelve en PostgreSQL con un rol propietario dedicado (`vinclea_structure`) con columnas mínimas y políticas RLS por institución; `vinclea_auth` solo ejecuta las funciones. Cualquier fallo de autorización responde `forbidden` sin detalle.
- Repetir la misma llave con los mismos datos devuelve el resultado original; con datos o tipo de operación distintos responde `conflict`.
- Candidatas (no aprobadas): permiso `structure:manage` (ningún rol lo recibe automáticamente; asignarlo a `institution-admin` en el alta requiere decisión del propietario); rango de piso -10..200; códigos ≤ 40 y nombres ≤ 200 caracteres.
- Crear campus requiere definir quién tiene autoridad a nivel institución (hoy las concesiones son por campus) y el límite de campus del plan (`resolve_tenant_entitlement`); queda pendiente.

## Rebanada 3: notas

- Nivel, programa y grado son del catálogo de la institución y usan el permiso independiente `academic-catalog:manage` sin concesión de campus; las unidades académicas son de campus y usan `structure:manage` más la concesión (candidatas, no aprobadas; ningún rol los recibe automáticamente).
- Un grado solo acepta un programa de su mismo nivel y una unidad solo un padre de su mismo campus (`not_found` si no existe en ese alcance). Los ciclos son imposibles al crear y el trigger de la rebanada 1 los rechaza al reubicar.
- Límites candidatos: posición 0..1000, códigos ≤ 40, nombres ≤ 200.
- Reutiliza autorización, bloqueo por llave e idempotencia comunes (`structure_begin`), con la misma tabla `structure_operations`.

## Rebanada 4: notas

- Autorización candidata: `structure:manage` más concesión del campus (un permiso de calendario propio requiere aprobación). Idempotencia y bloqueo comunes con las rebanadas 2–3.
- Los bloques se validan como `HH:MM[:SS]` en la zona de la institución; inicio < fin; traslape (`overlap`) solo dentro del mismo turno y día; el bloqueo por turno evita carreras entre el chequeo y la inserción.
- La excepción y sus bloques se crean en una sola operación; el resultado de una repetición no depende del orden de los bloques. Una excepción de todo el campus solo puede cerrar el día; una `REPLACE` exige turno y al menos un bloque (máximo 30).
- La prueba BR-19 (`platform-catalogs.sql`) ahora incluye las tablas F04 y exime explícitamente solo a `vinclea_structure`, rol del lado de la institución cuyas funciones autorizan sesión, membresía, permiso y campus antes de operar.

## Rebanada 5: notas

- Cada ruta exige cookie de sesión válida, origen confiable, `Idempotency-Key` y cuerpo sin propiedades desconocidas; el alcance (membresía, permiso, campus, MFA) lo decide PostgreSQL. Mapeo: `forbidden`→403, `not_found`→404, `conflict`/`duplicate`/`overlap`→409, `invalid`→422.
- La prueba HTTP real encontró un defecto que las pruebas SQL (con ROLLBACK) no detectaban: el trigger diferido de consistencia de excepciones se dispara al confirmar con el rol de quien llama. Ahora se ejecuta como `vinclea_structure` y restablece el ajuste de institución; está cubierto por `browser-session.test.mjs`.
- Aún no hay rutas de lectura: las pantallas (rebanada 6) las necesitarán, junto con la lista de campus accesibles; se diseñan en esa rebanada.

## Rebanada 6: notas

- La lectura exige el mismo permiso que la gestión (candidato; un permiso de lectura aparte requiere aprobación). La función de descubrimiento (`read_my_structure_scope`) usa un rol propio con lectura entre instituciones limitada a columnas mínimas y solo devuelve el alcance del usuario de la sesión; la prueba BR-19 lo exime explícitamente junto a `vinclea_structure`.
- Las pantallas solo ofrecen formularios cuando el servidor devuelve alcance; una denegación o sesión perdida se anuncia y no se muestran formularios. Reintentar tras un fallo reutiliza la llave de idempotencia; datos editados usan una nueva.
- Las e2e usan una API simulada: no prueban la integración real navegador–API (pendiente, como en F03). Las listas no están paginadas (se asume volumen pequeño por campus; pendiente si crece).

## Decisión del propietario (2026-12-09)

Los permisos `structure:manage` y `academic-catalog:manage` se aprueban y se asignan al rol `institution-admin` (trigger en `roles` más relleno de roles existentes). Los demás roles no los reciben. Pendiente detectado: el alta no otorga concesiones de campus, por lo que el administrador no ve campus en `/configuracion/campus` hasta que existan `campus_grants`.

## Crear campus (decisión del propietario, 2026-12-09)

Opción A aprobada: `create_institution_campus` crea el campus, concede el campus al creador y aplica el límite `campuses` del plan. Permiso institucional nuevo `campus:manage` (candidato; asignado a `institution-admin` por el mismo trigger y relleno). Solo una suscripción `trial`/`active` cuyo plan incluya `campuses` permite crear (política candidata de F03); sin ella responde 402 `not_entitled`, y al alcanzar el límite 409. **Gracia (decisión del propietario, 2026-12-09, migración `20261209080000_first_campus_grace`):** una institución sin campus puede crear el primero aunque no tenga derecho comercial (por ejemplo con la suscripción en `pending_activation`), para poder empezar a configurar; desde el segundo campus se exigen el derecho y su límite. Un plan con límite 0 rechaza incluso el primero. Candidato: la gracia cubre cualquier motivo por el que el derecho no esté otorgado y solo opera mientras hay cero campus. Pendiente: edición y desactivación de campus; prueba e2e contra la API real.

## Deuda de F04: rebanada 8, desactivar y reactivar (2026-12-09)

El propietario decidió cubrir la deuda de F04 antes de pasar a F05. Orden acordado: (8) desactivar/reactivar, (9) editar, (10) auditoría de estructura, (11) pantallas restantes.

Rebanada 8: `set_structure_active` (migración `20261209090000_structure_activation`) y dos rutas `POST …/{campuses/{campusId}|academic}/{kind}/{id}/activation` con cuerpo `{ "active": boolean }`.
- Tipos: edificio, piso, unidad, turno (permiso `structure:manage` + concesión del campus) y nivel, programa, grado (`academic-catalog:manage`, sin campus). Se añade `active` a edificios, pisos, niveles y grados; programas, unidades y turnos ya la tenían.
- Reglas (candidatas hasta aprobación): un padre con hijos activos no se desactiva (`conflict`, sin cascada); un hijo no se reactiva con el padre inactivo (`conflict`); no se crea nada bajo un padre inactivo (`not_found`); los códigos de elementos inactivos siguen reservados; repetir el mismo estado es idempotente; nada se borra.
- Desviación respecto a lo propuesto: **campus no se incluye**. Si un campus inactivo cuenta para el límite `campuses` del plan es una decisión comercial pendiente del propietario.
- Las lecturas devuelven `active`; las pantallas muestran lo inactivo atenuado con botón de reactivar y solo ofrecen elementos activos como padres al crear.
- Pruebas: `structure-activation.sql` (dependencias, creación bajo padre inactivo, idempotencia, denegaciones, rol de ejecución sin acceso directo), HTTP real en `browser-session.test.mjs`, 1 prueba unitaria y 2 e2e (API simulada).

### Rebanada 9: editar nombres y códigos (2026-12-09)

`update_structure_element` (migración `20261209100000_structure_edit`) y rutas `PATCH` bajo las mismas rutas de campus y catálogo, más `PATCH …/campuses/{campusId}`.
- Editable (candidato): código y nombre de campus, edificio, unidad, turno, nivel, programa y grado; de un piso, etiqueta y accesibilidad (el número de nivel no cambia). Los identificadores nunca cambian, así que claves compuestas, concesiones y calendario siguen válidos.
- Permisos: campus con `campus:manage` (institucional); el resto como al crear. Lo inactivo también se puede editar. Las posiciones de niveles y grados aún no son editables.
- Unicidad como al crear (por campus, institución o nivel para grados): un código repetido responde 409; conservar el propio código no es duplicado; repetir la misma petición devuelve el resultado guardado, y la misma clave con otros datos responde 409.
- Pruebas: `structure-edit.sql`, HTTP real, 1 unitaria y 2 e2e (API simulada). La edición de campus se cubre en SQL y e2e de interfaz, no en la prueba HTTP real.

### Rebanada 10: auditoría de estructura (2026-12-09)

Migración `20261209110000_structure_audit`, ruta `GET /institutions/{tenantId}/structure-audit` y pantalla `/configuracion/auditoria`.
- Operaciones correctas: ya se guardaban en `structure_operations` (actor, operación, solicitud, resultado, hora). Ahora se pueden consultar.
- Denegaciones: nueva tabla `structure_denials`; se registran en las rutas de escritura (crear, editar, activar, campus) solo si la sesión es válida, cumple MFA y pertenece a un miembro activo de esa institución. Sesiones desconocidas, ajenas a la institución o entradas inválidas no se registran (no hay a quién atribuirlo o no se intentó nada). El campus de una denegación es el que nombró quien llamó, sin verificar y sin clave foránea.
- Lectura: permiso nuevo `structure:audit` (candidato; institucional, solo `institution-admin`, con trigger y relleno como los demás). Más reciente primero, paginada por cursor `(hora, id)`; el id de operación es un resumen (no expone llaves de idempotencia); solo se devuelven identificadores y el tipo de operación, no los datos capturados. El alcance (`me/structure-scope`) informa `canAudit`.
- Pendiente/riesgo: sin límite de frecuencia ni retención de denegaciones (decisión de F10); las lecturas de estructura no se auditan; el registro no es a prueba de manipulación por el propietario de la base de datos (inmutabilidad fuerte es F10); no se muestran correos, solo ids de usuario.
- Pruebas: `structure-audit.sql`, HTTP real (paginación, 401/403/422, denegación visible), e2e de la pantalla (API simulada).

### Rebanada 11: pruebas de pantallas contra la API real (2026-12-09)

Cierra el pendiente «las e2e usan una API simulada». `tests/e2e-real/structure.real.spec.ts` maneja las pantallas de configuración con un navegador real contra la web, la API y PostgreSQL reales (`playwright.real.config.ts`; semilla `tests/e2e-real/seed.sql`, paso nuevo en el job `infrastructure` de CI).
- Recorre: sesión ausente, crear el primer campus sin suscripción (gracia), edificio, piso, unidad, turno, bloque (y su rechazo por traslape), excepción, desactivar con conflicto y sin él, reactivar, editar, catálogo (nivel, grado, conflicto al desactivar) y la auditoría con paginación.
- Límites: el inicio de sesión se sustituye por una sesión de navegador sembrada (el inicio de sesión real está en `tests/integration/keycloak`). La API solo confía en un origen https, por lo que un proxy TLS desechable (`tests/e2e-real/tls-proxy.mjs`, certificado autofirmado de un día) antecede a la web; no se debilitó ninguna regla de origen. Los secretos de la sesión y de los roles de CI son constantes de CI sin valor fuera de ella.
- Aún no cubre: denegaciones desde la interfaz, varios usuarios, ni concesiones de campus a otros roles (no existe pantalla).

## Riesgos y pendientes

- Sin operaciones de escritura ni API aún: el esquema no es utilizable desde la aplicación.
- Prisma no modela las claves compuestas opcionales (`program_id`, `parent_id`, `shift_id`); existen en SQL y se prueban ahí.
- Cierre de fase, aprobación de decisiones candidatas y configuración de protección de `main` siguen pendientes del propietario.
