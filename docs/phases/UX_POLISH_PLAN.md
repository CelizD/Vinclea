# Pulido de pantallas y flujos (plan, candidato)

Origen: `UI_UX_DESIGN_SYSTEM.md` (objetivo WCAG 2.2 AA propuesto; pruebas de teclado, lector y contraste; estados loading/empty/error/forbidden; prevención de doble envío). No es una fase del plan maestro ni depende de datos de una escuela. Todo es candidato hasta aprobación expresa del propietario.

## Método
Auditoría automática con axe sobre **todas** las pantallas (26 rutas) en tema claro y oscuro, en estado vacío (una institución y nada más), más pantallas de error (sesión cerrada, servicio no disponible) y una pasada a 360 px. Los hallazgos se corrigieron en la interfaz; las pruebas quedaron como barrera.

## Hallazgos corregidos
1. **Ninguna página tenía `<title>`** (WCAG 2.4.2): título por defecto y plantilla «%s · VINCLEA» en el layout raíz y un título por ruta.
2. **Contraste insuficiente** del texto de las alertas de error en tema claro (WCAG 1.4.3): token `--destructive` más oscuro y sin transparencia en el texto de la alerta.
3. **Sin enlace para saltar la navegación** (WCAG 2.4.1): «Saltar al contenido» como primer punto de tabulación, visible al enfocarse, que lleva al `main`.
4. **La navegación no indicaba la página actual**: `aria-current="page"` y subrayado (no solo color).

## Pruebas (`tests/e2e/`)
- `a11y.spec.ts`: 26 rutas × 2 temas sin violaciones WCAG 2.2 AA; pantallas de error; sin desbordamiento horizontal a 360 px, un solo `h1`, `lang="es"` y título no vacío.
- `ux.spec.ts`: salto de navegación con teclado (configuración y plataforma), marca de página actual, exportación solo con teclado y sin envío doble mientras corre, y llegada al inicio de sesión desde el mensaje de error con teclado.
- Dependencia nueva (solo desarrollo): `@axe-core/playwright` (motor estándar de accesibilidad; la especificación pide WCAG 2.2 AA y no había forma automática de comprobarlo).

## Límites
Axe cubre una parte de WCAG (≈ 30–40 % de los criterios): no sustituye una revisión manual con lector de pantalla ni pruebas con usuarios. Las pantallas se auditaron en estado vacío/error con la API simulada; los estados con datos (tablas, calendario, formularios largos) solo los cubren las pruebas funcionales existentes. ### Sesiones pendientes con nombre (candidato)

El detalle de una versión (`GET …/versions/:id`) trae ahora `pending`: migración `20261212010000_schedule_pending` (función de solo lectura `schedule_pending_json`, enganchada a `read_schedule_version`; sin cambios de datos). Una sesión está pendiente si el snapshot de la versión la exige y no tiene asignación; también se listan las materias de grupos sin docente (`unscheduled`, motivo `unassigned`), que nunca llegan a ser requisito y hacen el horario incompleto. Máximo 200 elementos con el total exacto. El calendario las muestra («Sesiones por colocar»: materia · grupo · docente · número de sesión · bloques; «Sin asignación»). Quitar una sesión la devuelve a la lista; colocarla de vuelta la saca. Pruebas: `schedule-versions.sql`, prueba HTTP y e2e del calendario.

### Colocar sesiones pendientes desde el calendario (candidato)

Cada sesión de «Sesiones por colocar» tiene el botón «Colocar» (o se arrastra con el puntero). Con el teclado: «Colocar» la toma y devuelve el foco a la rejilla, las flechas eligen la celda destino, Enter la suelta y Escape cancela; el clic en la celda también la suelta. Se envía una edición `place` (ya existente en la API) con `expectedRevision`, los bloques consecutivos del mismo turno que empiezan en esa celda y el **espacio elegido** en el selector «Espacio para las sesiones que coloques» (por defecto el primero activo): el cliente solo propone, el validador del servidor decide (tipo, capacidad, disponibilidad, traslapes) y su rechazo se muestra sin perder contexto. Con el puntero, una celda donde no caben los bloques no acepta el soltar (cursor «no permitido») y no se envía nada. No hay sugerencia automática de celda ni de espacio. Pruebas: e2e del calendario (teclado y puntero, axe).

Pendiente: revisión manual con lector de pantalla, estados con datos bajo axe, calendario semanal con alternativa de teclado (arrastrar y soltar), paleta y logo definitivos.

## Calendario semanal con alternativa de teclado (candidato)

`apps/web/app/configuracion/versiones/week-calendar.tsx` añade a la versión abierta un calendario semanal (rejilla `role="grid"`, filtro por grupo/docente/espacio, leyenda). Es la alternativa de teclado que pide la especificación UI ("arrastrar y soltar con alternativa teclado/formulario"):

- Flechas/Inicio/Fin mueven el foco (tabindex itinerante: una sola celda en el orden de tabulación).
- Enter o Espacio sobre una sesión la toma; flechas eligen la celda destino; Enter o Espacio la suelta; Escape cancela sin enviar nada. El clic hace lo mismo (sin arrastre con puntero).
- Una sesión bloqueada no se toma; un destino donde no caben los bloques consecutivos del mismo turno se rechaza en el cliente con un aviso.
- El movimiento se envía como una edición `move` con `expectedRevision`; el validador del servidor decide, y su rechazo se muestra sin perder el contexto. El espacio se conserva (el cambio de espacio sigue en el formulario «Mover»).
- Los anuncios van en una región `role="status"` `aria-live="polite"`.

### Conflictos y pendientes sobre la rejilla (candidato)

Al abrir un borrador (y cada vez que cambia su revisión) la página consulta la validación existente (`GET …/versions/:id/validation`, sin cambios de API) y la dibuja en el calendario:

- Cada sesión nombrada por una violación (`entity`, o `first`/`second` en traslapes de docente, grupo o espacio) se marca con «⚠», borde destacado y el motivo en texto (no solo color); el motivo también va en el `aria-label` de la celda.
- Un resumen indica cuántas sesiones tienen conflicto y cuántas faltan por colocar (`expected − placed`); no se afirma cuáles faltan porque el validador solo informa la cantidad.
- El validador devuelve como máximo 50 violaciones: con más, algunas sesiones en conflicto podrían no marcarse; el botón «Validar» sigue siendo la verificación explícita y la publicación sigue bloqueada por el servidor.
- Si la consulta falla, el calendario no muestra marcas ni error (el botón «Validar» explica el fallo).

### Arrastre con puntero (candidato)

Las sesiones libres de un borrador son arrastrables (HTML5 drag and drop) hacia cualquier celda del calendario; las bloqueadas no (`draggable="false"`). Al arrastrar, la celda destino se resalta (sólida si caben los bloques consecutivos del mismo turno, discontinua con cursor «no permitido» si no). Soltar usa el mismo camino que el teclado: una edición `move` con `expectedRevision` que el validador del servidor decide; soltar en la propia celda no envía nada. Las pantallas táctiles usan el flujo de clic (tomar y soltar), porque HTML5 DnD no es fiable en táctil. Prueba: `structure.spec.ts` (arrastre a otra celda; sesión bloqueada no arrastrable).

Pendiente: revisión manual con lector de pantalla, lista de sesiones sin colocar por nombre (requiere ampliar la API). Todo candidato hasta aprobación expresa.

## Lector de pantalla
Ver `docs/accessibility/SCREEN_READER_TEST_PLAN.md`: hallazgos del árbol de accesibilidad ya corregidos y protocolo manual. **No se ha probado con un lector real.**
