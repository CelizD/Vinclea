# FASE 09 — Importación y reportes (plan)

Issue de seguimiento: #10. Alcance: RF-08.01 a RF-08.04 (importación), RF-09.01 a RF-09.03 (reportes y exportación); BR-24 (importación atómica por lote, cambios concurrentes invalidan la previsualización), BR-03, BR-22. Estado: **cerrada por instrucción expresa del propietario (2026-12-09)** con alcance diferido (ver `FASE_09_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar y las especificaciones F00 son borradores. Depende de F05 (catálogos), F06 (espacios) y F08 (horario publicado).

## Reglas que no se negocian
- **Nada se aplica antes de confirmar** (RF-08.03). La previsualización guarda el lote y su huella; confirmar exige la huella y el lote vigente.
- **Atomicidad por lote** (BR-24): o se aplican todas las filas o ninguna. Un lote con errores no se puede confirmar.
- **Cambios concurrentes invalidan la previsualización**: la base recalcula la huella del estado relevante al confirmar; si cambió, rechaza (409) y hay que previsualizar de nuevo.
- Errores **con fila y campo** (RF-08.02); duplicados en el archivo y contra datos existentes se reportan, no se ignoran en silencio.
- Un reintento del mismo archivo no duplica: clave de idempotencia y huella de contenido única por lote aplicado (RF-08.04).
- Archivos **no confiables**: límite de tamaño y de filas, UTF-8 estricto, sin caracteres de control, sin ejecutar ni interpretar contenido; los valores se tratan como texto.
- **Inyección de fórmulas**: toda celda exportada que empiece con `=`, `+`, `-`, `@`, tabulador o retorno se neutraliza (CSV y XLSX).
- La exportación usa **la misma consulta autorizada** que la pantalla (mismo permiso, tenant y campus) y declara la versión y los filtros (RF-09.01, RF-09.03); no se exponen borradores.
- Sin datos personales de alumnos ni diagnósticos; los docentes solo llevan código y nombre (DATA_PRIVACY).

## Decisiones candidatas (sin aprobar)
- **Formato de importación: CSV UTF-8** (RFC 4180, con o sin BOM, separador coma). La lectura de `.xlsx` queda **diferida**: exige una dependencia de lectura de ZIP/XML y un análisis contra bombas de descompresión que no se justificó; el usuario puede guardar su hoja como CSV. Las plantillas se ofrecen en CSV y en XLSX.
- Tipos importables en F09: **materias** y **docentes** (catálogos de F05). Grupos, currículo y carga docente quedan diferidos.
- Solo **altas**: una fila cuyo código ya existe es un error de duplicado, no una actualización. Límites candidatos: 512 KiB y 1000 filas por archivo.
- Permiso: se reutiliza `academic-planning:manage` para importar y ver el historial; la exportación del horario publicado usa `schedule:view`.
- **Exportación sin dependencias nuevas**: CSV, XLSX (ZIP sin compresión escrito a mano) y PDF (texto con fuente estándar Helvetica) generados en el API. Impresión mediante la vista de la pantalla con estilos de impresión.
- Los lotes previsualizados caducan a las 24 h (candidato) y se conservan como historial; no se guarda el archivo original, solo filas normalizadas, huella y totales.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Lotes de importación (tablas, RLS, previsualización validada con fila y campo, huella, confirmación atómica, historial, idempotencia) | Implementada (candidata) |
| 2 | Lector CSV seguro, plantillas (CSV/XLSX) y API de importación | Implementada (candidata) |
| 3 | Escritores CSV/XLSX/PDF con neutralización de fórmulas y exportación del horario publicado y del plan de espacios | Implementada (candidata) |
| 4 | Pantallas de importación y de reportes/impresión, e2e | Implementada (candidata) |
| 5 | Pruebas, contrato OpenAPI, trazabilidad y CI | Implementada (candidata) |

Cada rebanada incluye pruebas positivas y negativas, trazabilidad y paso en CI.

## Fuera de F09
Lectura de `.xlsx`, importación de grupos/currículo/carga docente/espacios, actualización masiva, importación programada, portales (F10), reportes de facturación (F11).

## Estado de la fase
Las cinco rebanadas están implementadas y verificadas localmente (suite SQL `import-batches.sql`, ocupación en `schedule-versions.sql`, pruebas unitarias del lector CSV y de los escritores, prueba HTTP y e2e simulado). La fase fue cerrada formalmente (ver `FASE_09_ACCEPTANCE.md`); el cierre no aprueba las decisiones candidatas.

## Riesgos y pendientes
- El límite de cuerpo JSON del API sube a 1 MB para todas las rutas (candidato); un archivo CSV viaja como texto JSON.
- La huella del catálogo invalida cualquier cambio, también los no relacionados con el lote (conservador por BR-24).
- Las previsualizaciones caducadas no se purgan; solo dejan de contar y de poder confirmarse.
- El PDF es funcional pero básico (una fuente estándar, sin logotipo ni cuadrícula por día); no se probó con lectores distintos de `pdftotext`.
- Sin e2e real contra la importación; el e2e usa API simulada y la prueba HTTP usa la base real.

