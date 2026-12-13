# Revisión con lector de pantalla — protocolo y estado (candidato)

Origen: `UI_UX_DESIGN_SYSTEM.md` (objetivo WCAG 2.2 AA propuesto; pruebas de teclado y lector de pantalla). Todo es candidato hasta aprobación expresa del propietario.

## Estado honesto
- **No se ha ejecutado ninguna prueba con un lector de pantalla real** (NVDA, JAWS, VoiceOver, TalkBack u Orca): el entorno de desarrollo no los tiene. Este documento **no** es un resultado de esa revisión.
- Lo que sí se hizo, y es automático y parcial: revisión del **árbol de accesibilidad** (roles, nombres, estructura) con Playwright sobre el calendario semanal, axe-core WCAG 2.2 AA en 26 rutas × 2 temas, y la prueba de estructura de encabezados (`tests/e2e/a11y.spec.ts`). Esto detecta fallos estructurales; **no** sustituye escuchar cómo se anuncia cada pantalla.

## Hallazgos del árbol de accesibilidad (corregidos)
1. Los títulos de tarjeta eran `div`: ninguna pantalla tenía encabezados de segundo nivel, así que un usuario de lector no podía saltar entre secciones por encabezado. `CardTitle` ahora es `h2`; prueba nueva: un solo `h1` por ruta y sin niveles saltados.
2. El portal público (padres/docentes) no tenía `h1` en los estados «cargando», «enlace no válido» y «no disponible». Se añadió «Horario escolar».
3. Cada fila del calendario tenía como nombre la concatenación de todas sus celdas. Ahora la fila se llama «Hora HH:MM».
4. El resumen de conflictos y pendientes del calendario no se anunciaba al cambiar tras una edición. Ahora es una región `role="status"` `aria-live="polite"`.

## Puntos a verificar con lector real (sin verificar)
- El calendario es una rejilla `role="grid"` con celdas que repiten «día hora: contenido» en su nombre. Verificar que no resulte redundante con los encabezados de columna/fila que el lector anuncia en modo rejilla, y que las flechas se comporten como se espera (NVDA/JAWS pasan a modo foco dentro de una rejilla).
- Los anuncios de tomar/soltar/cancelar y de rechazo del validador (región `status`) llegan sin interrumpir y no se repiten.
- Las sesiones dentro de la celda son `aria-hidden` (el nombre de la celda las describe): confirmar que el lector no pierde información cuando hay varias sesiones en una celda.
- Mensajes de error (`role="alert"`) tras un fallo de guardado.

## Protocolo manual
Guía paso a paso de la sesión (preparación, guion de 16 flujos, qué debería oírse): `SCREEN_READER_SESSION_GUIDE.md`.

Combinaciones mínimas sugeridas: NVDA + Firefox (Windows), VoiceOver + Safari (macOS), TalkBack + Chrome (Android; portal). Para cada flujo, anotar lo que se oye, si fue posible completarlo solo con teclado/lector y la gravedad.

| # | Flujo | Pasos | Esperado |
|---|-------|-------|----------|
| 1 | Entrar y navegar | Abrir `/configuracion`; usar la lista de encabezados del lector | Un `h1`; secciones por `h2`; enlace «Saltar al contenido» funciona; la sección actual se anuncia como actual |
| 2 | Crear un borrador | `/configuracion/versiones`: elegir trabajo, nombrar, crear | Campos con nombre; el resultado o error se anuncia |
| 3 | Mover una sesión en el calendario | Ubicarse en una sesión con las flechas; Enter; flechas al destino; Enter | Se anuncia «Tomaste…», el destino, y la propuesta; si el validador rechaza, se anuncia el motivo |
| 4 | Cancelar | Tomar una sesión y pulsar Escape | «Cancelaste el movimiento; nada cambió.» |
| 5 | Sesión bloqueada | Enter sobre una sesión bloqueada | Se anuncia que está bloqueada |
| 6 | Conflictos | Abrir un borrador con conflictos | Cada celda con conflicto lo dice, con el motivo; el resumen cuenta conflictos y pendientes |
| 7 | Colocar una pendiente | Botón «Colocar»; elegir celda; soltar | El foco vuelve a la rejilla; se anuncia lo tomado; la edición se propone |
| 8 | Portal público | Abrir un enlace válido, uno inválido y uno vencido | `h1`; días como encabezados; estados anunciados |
| 9 | Exportar / descargar | `/configuracion/exportacion` | Botón con nombre; el estado se anuncia; sin doble envío |

## Resultados
| Fecha | Lector + navegador | Flujos | Hallazgos | Responsable |
|-------|--------------------|--------|-----------|-------------|
| _sin ejecutar_ | | | | |
