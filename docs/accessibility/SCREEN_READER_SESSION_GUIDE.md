# Guía para la sesión de revisión con lector de pantalla (candidato)

Complementa `SCREEN_READER_TEST_PLAN.md` (protocolo y estado). **Esta guía no es un resultado**: nadie ha ejecutado aún la sesión. Todo es candidato hasta aprobación expresa del propietario. Los textos «esperado» salen del código (`week-calendar.tsx`, `layout.tsx`, `section-nav.tsx`) y pueden variar levemente según el lector; lo importante es el sentido, no la frase exacta.

## 1. Preparación (30 min antes)
- **Entorno**: usar un entorno con **datos sintéticos** (nunca datos reales de una escuela ni de menores). Con el entorno local de desarrollo basta (`pnpm dev` con la base de datos de pruebas) o una preproducción sintética si existe.
- **Combinaciones mínimas** (una por sesión; anotar versión): NVDA + Firefox (Windows), VoiceOver + Safari (macOS), TalkBack + Chrome (Android, solo portal).
- **Quién**: idealmente una persona usuaria habitual de lector de pantalla, no quien desarrolla. Si no hay, se anota «ejecutada por desarrollo» en la tabla de resultados (menor validez).
- **Antes de empezar**: apagar la pantalla o tapar el monitor (o cerrar los ojos) durante los flujos; el objetivo es completar la tarea **solo con audio y teclado**. Habilitar el visor de voz/subtítulos del lector para copiar lo que dice.
- **Datos necesarios**: un borrador con al menos una sesión movible, una bloqueada, una en conflicto y una pendiente; un enlace de portal válido, uno inválido y uno vencido.
- **Grabar**: permiso de la persona participante para anotar (no grabar audio de terceros). No capturar datos personales.

## 2. Guion (≈ 60–75 min)
Para cada flujo anotar: ¿se pudo completar?, ¿qué se oyó?, ¿qué faltó o sobró?, gravedad (bloqueante / grave / menor / sugerencia).

| # | Flujo | Qué hacer | Qué debería oírse (sentido) | Señales de fallo |
|---|-------|-----------|-----------------------------|------------------|
| 1 | Entrar y orientarse | Abrir `/configuracion`. Pulsar Tab una vez; luego abrir la lista de encabezados del lector (NVDA: Insert+F7; VO: rotor) | Primer Tab: «Saltar al contenido». Un `h1` «Configuración institucional»; `h2` por sección. En el menú, la sección actual se anuncia como «página actual» | Sin `h1`, saltos de nivel, menú sin indicar la actual, demasiados Tab para llegar al contenido |
| 2 | Navegar entre secciones | Con el menú «Secciones de configuración», ir a «Exportación de datos» y de vuelta | El nombre del enlace y «página actual»; el título de la página cambia | El foco se pierde al navegar; el título no cambia |
| 3 | Crear un borrador | `/configuracion/versiones`: elegir institución, campus y periodo; nombrar y crear | Cada campo con su nombre; el resultado o el error se anuncia sin buscarlo | Campos sin nombre; resultado mudo; error que solo se ve |
| 4 | Entrar al calendario | Llegar a la rejilla «Calendario semanal de sesiones» | Se anuncia rejilla; al moverse con flechas: «día hora: contenido» | Se oye todo repetido (encabezado + nombre); no se puede entrar con flechas |
| 5 | Resumen | Escuchar el estado del calendario | «El validador no reporta conflictos…» o «N sesión(es) con conflicto…», y «Faltan N sesión(es) por colocar…» | El resumen no se anuncia o se anuncia dos veces |
| 6 | Mover una sesión | Ubicarse en una sesión; Enter; flechas al destino; Enter | «Tomaste <sesión>. Usa las flechas para elegir el destino, Enter para soltar y Escape para cancelar.» Luego «Se propuso mover <sesión> a <día hora>; el validador decide si se guarda.» | Sin anuncio al tomar; anuncio al soltar ausente; el foco salta |
| 7 | Cancelar | Tomar y pulsar Escape | «Cancelaste el movimiento; nada cambió.» | Sin anuncio; queda «tomada» |
| 8 | Sesión bloqueada | Enter sobre una bloqueada | «<sesión> está bloqueada: desbloquéala para moverla.» | Se deja tomar |
| 9 | Destino que no cabe | Tomar una sesión de varios bloques y soltarla al final del día | «No cabe una sesión de N bloque(s) a partir de <día hora>. Elige otra celda o pulsa Escape.» | Sin mensaje |
| 10 | Rechazo del validador | Soltar en una celda que el validador rechaza | Se anuncia el motivo del rechazo; nada cambia | Silencio; el cambio parece guardado |
| 11 | Conflictos | Abrir un borrador con conflictos y recorrerlo | La celda con conflicto lo dice («⚠» y el motivo) en su nombre | El conflicto solo se ve (color/icono) |
| 12 | Varias sesiones en una celda | Ubicarse en una celda con 2+ sesiones | El nombre de la celda las describe todas; al tomar: «(hay varias sesiones en esta celda; se toma una movible, la que tiene conflicto primero)» | Se pierde información; no se sabe cuál se tomó |
| 13 | Colocar una pendiente | En «Sesiones por colocar», botón «Colocar …»; elegir celda; Enter | «Tomaste <materia grupo> sesión N (… bloque(s)). Se colocará en el espacio elegido…»; luego «Se propuso colocar … en <día hora>…»; el foco vuelve a la rejilla | Foco perdido; botón sin nombre claro; sin anuncio |
| 14 | Error de guardado | Provocar un fallo (p. ej. apagar la red de pruebas) y guardar | Alerta inmediata con qué falló y qué hacer | Error mudo |
| 15 | Exportar | `/configuracion/exportacion`, «Descargar exportación» | Botón con nombre; estado anunciado; no permite doble envío | Doble envío posible; descarga sin aviso |
| 16 | Portal público | Abrir enlace válido, inválido y vencido | `h1` «Horario escolar»; días como encabezados; estados («no válido», «venció») anunciados | Estados solo visuales; sin `h1` |

## 3. Después de la sesión
1. Rellenar la tabla «Resultados» de `SCREEN_READER_TEST_PLAN.md` (fecha, lector + navegador y versión, flujos, hallazgos, responsable). **No** reescribir «sin ejecutar» hasta que de verdad se haya hecho.
2. Abrir un issue por cada hallazgo bloqueante o grave, con: flujo, lo que se oyó, lo esperado, lector/navegador/versión.
3. Los arreglos siguen el flujo normal (issue → PR pequeño). Cada hallazgo corregido debe tener, cuando sea posible, una prueba automática de regresión (rol, nombre o región en vivo).
4. Cerrar la revisión solo con aprobación expresa del propietario; este documento no cierra ninguna fase.

## 4. Límites
- Una sola persona/lector no representa a toda la población usuaria; las combinaciones sin probar se declaran como tales.
- Lo automático (axe, árbol de accesibilidad, estructura de encabezados) no sustituye escuchar la pantalla.
- Pendiente de decisión del propietario: quién ejecuta la sesión (persona usuaria externa o interna), presupuesto y fecha.
