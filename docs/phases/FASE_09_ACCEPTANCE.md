# FASE 09 — Importación y reportes: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-09)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #10. RF-08.01 a RF-08.04, RF-09.01 a RF-09.03, BR-24. Plan: `FASE_09_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Importación de materias y docentes desde CSV UTF-8: lector con límites (512 KiB, 1000 filas), previsualización que no aplica nada, errores con fila y campo, confirmación atómica (todo o nada), vista previa invalidada si el catálogo cambió (huella), un solo lote aplicado por archivo idéntico, historial por institución sin exponer las filas (`import_batches`, `preview/confirm/read_import_batches`).
- Plantillas con las columnas documentadas en CSV y Excel.
- Exportación del horario publicado y de la ocupación de espacios en CSV, XLSX y PDF sin dependencias nuevas, con versión y filtros declarados, misma autorización que la pantalla y fórmulas neutralizadas; las cifras de ocupación reconcilian con las asignaciones de la versión publicada (`read_space_occupancy`). Impresión desde la pantalla.
- Pantallas `/configuracion/importacion` y exportar/imprimir en `/configuracion/versiones`.

## Pruebas
Suites `import-batches.sql` y la ocupación en `schedule-versions.sql`, pruebas unitarias del lector CSV y de los escritores, bloque F09 de `browser-session.test.mjs`, e2e simulado. PR #48 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Formato CSV como único de importación (no se lee `.xlsx`), solo altas, solo materias y docentes, límites de tamaño y filas, caducidad de 24 h, reutilización de `academic-planning:manage` y `schedule:view`, y el límite de cuerpo JSON de 1 MB para todo el API: sin aprobar.
- Importación de grupos, currículo, carga docente y espacios; actualización masiva; lectura de Excel: diferidos.
- La huella invalida también cambios ajenos al lote; los lotes caducados no se purgan.
- PDF básico (una fuente estándar), verificado solo con `pdftotext`; los pendientes de RF-09.02 siguen en la pantalla de uso de espacios; sin e2e real de la importación.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 09 el 2026-12-09, con el CI de `main` en verde (ver «Evidencia de CI»). El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida: cada punto debe aprobarse o planificarse por separado. No es apto para producción.

## Evidencia de CI
CI de `main` en verde en `f491a20` (ejecución 48355342015), tras el PR #48.
