# VINCLEA — Master Specification v1.0
Estado: borrador para aprobación, FASE 00. Propietario: VORANTHEUS.

## 1. Objetivo y alcance
SaaS de planificación académica y asignación de horarios y espacios para primarias, secundarias, bachilleratos, universidades e institutos. Suscripción mensual por institución; precios y límites comerciales pendientes. No incluye inicialmente calificaciones, asistencia, inscripciones, nómina ni colegiaturas. No reutiliza código ni datos del anterior producto de conductores.

## 2. Actores y aislamiento
Administrador de plataforma VORANTHEUS: gestiona instituciones, planes, estado de servicio y soporte auditado. Administrador institucional y operadores: permisos configurables por institución y campus. Docentes: consulta de asignaciones y disponibilidad según permisos. Alumnos: consulta de horarios publicados; sin edición. Toda operación debe verificar identidad, pertenencia, alcance y permiso en servidor; denegación por defecto. Datos de clientes aislados, incluso en archivos, cachés, trabajos asíncronos y exportaciones.

## 3. Requisitos funcionales
| ID | Requisito | Aceptación |
|---|---|---|
| RF-01 | Instituciones, campus, edificios, pisos, niveles, carreras opcionales, grados, turnos y calendarios configurables | Dos instituciones con estructuras distintas operan sin cambios de código |
| RF-02 | Catálogos de docentes, grupos, materias, planes de estudio y periodos | Alta, edición, validación, historial y reutilización selectiva |
| RF-03 | Carga académica, disponibilidad y asignación previa de docentes y materias a grupos | Docente puede atender varios grupos sin solapamiento |
| RF-04 | Salones, laboratorios y espacios especiales con capacidad, tipo, disponibilidad y reservas | Bloqueos y reservas impiden asignaciones incompatibles |
| RF-05 | Motor automático de horarios y espacios con prioridades configurables | Devuelve propuesta válida o pendientes explicados; no publica automáticamente |
| RF-06 | Ajustes manuales, bloqueo de asignaciones, borradores y versiones | Valida antes de guardar y registra cambios |
| RF-07 | Publicación y consulta de horarios por grupo, docente, espacio, carrera y turno | Solo versiones publicadas visibles a usuarios de consulta |
| RF-08 | Importación Excel con previsualización y errores por fila | No se aceptan silenciosamente datos inválidos |
| RF-09 | Exportación PDF/Excel e impresión individual y general | Reportes coherentes con versión y permisos |
| RF-10 | Panel SaaS, planes, suscripciones mensuales, renovaciones y estado de servicio | Activación y cambios auditados; precios pendientes |
| RF-11 | Autenticación, roles y auditoría | Pruebas negativas de acceso cruzado y privilegios |
| RF-12 | Historial de periodos y copia selectiva | Copiar no altera el periodo original |

## 4. Reglas del motor
Restricciones obligatorias: no solapar docente, grupo o espacio; respetar disponibilidad, capacidad, turno, tipo de espacio, reservas, accesibilidad y bloques consecutivos requeridos. Materias compartidas deben modelarse como sesiones vinculadas cuando corresponda. Laboratorios pueden asignarse manualmente y quedar bloqueados; el motor respeta esas asignaciones. Preferencias configurables: distribución por pisos, compactación de horarios, utilización de espacios y otras prioridades institucionales. Las reglas de accesibilidad obligatorias prevalecen sobre preferencias. No relajar restricciones obligatorias sin cambio explícito de configuración autorizado. Identificar pendientes y causas comprobables; distinguir inviabilidad demostrada de tiempo de búsqueda agotado. Guardar versión de entradas, reglas y resultado para trazabilidad.

## 5. Caso inicial de referencia
Una facultad, cuatro carreras, tres turnos, 131 grupos, 61 salones y ocho laboratorios o espacios especiales, cuatro pisos. Bloques de 50 minutos y sesiones de dos o tres bloques consecutivos. Tronco común en primeros dos semestres; reservas parciales de laboratorios, especialmente para Informática; asignación manual validada de laboratorios. Preferencia de primeros semestres en pisos superiores y posteriores en inferiores; accesibilidad en primer piso para embarazo o discapacidad, incluyendo ambos grupos cuando corresponda. Un jefe y tres administradores; alumnos consultan. Estas cifras y reglas son configuración de referencia, no límites universales. Datos sensibles de accesibilidad deben minimizarse: registrar necesidad operativa, no diagnóstico.

## 6. Flujo académico
Configurar institución y periodo → importar o registrar catálogos → definir carga, disponibilidad y restricciones → validar entradas → generar propuesta asíncrona → revisar pendientes y ajustar → aprobar y publicar → consultar/exportar → archivar periodo. Cambios posteriores generan versión trazable. Publicación requiere autorización y validación integral.

## 7. Modelo comercial
VORANTHEUS conserva propiedad intelectual; institución conserva titularidad de sus datos. Suscripción mensual; para el piloto inicial, inicio de cobro tras aceptación operativa. Propuesta: estados de prueba, activo, gracia, suspendido y cancelado; política de acceso, retención y exportación por definir antes de producción. No eliminar datos automáticamente por impago. Integración de pagos y facturación fiscal pendiente de selección.

## 8. Arquitectura propuesta, no aprobada
Monorepo GitHub privado, Next.js/React/TypeScript, API NestJS, PostgreSQL/Prisma, Python OR-Tools CP-SAT, FastAPI, Redis/BullMQ, almacenamiento S3 compatible, Docker/Linux, pnpm y GitHub Actions. Validar necesidad de cada componente, estrategia de aislamiento, contratos entre servicios, autenticación, alojamiento y costos operativos en ADR antes de implementación. API REST/OpenAPI. Trabajos del motor con cancelación, límites de recursos, idempotencia y seguimiento de estado.

## 9. Requisitos no funcionales
HTTPS, secretos fuera del repositorio, mínimo privilegio, auditoría protegida, copias automáticas y restauración probada, monitoreo, protección de datos, interfaz responsive y accesible, integridad transaccional, control de concurrencia y migraciones reproducibles. Objetivos cuantitativos de latencia, disponibilidad, RPO/RTO y capacidad se definirán mediante pruebas y aprobación; no se prometen valores sin medición. Evitar datos personales en logs y reportes públicos.

## 10. Roadmap
00 documentación; 01 arquitectura base; 02 multiinstitución y seguridad; 03 administración SaaS; 04 configuración institucional; 05 gestión académica; 06 espacios; 07 motor; 08 programación y publicación; 09 importación/reportes; 10 portales; 11 suscripciones/facturación; 12 auditoría y calidad; 13 producción; 14 piloto; 15 lanzamiento. Seguridad y pruebas son transversales desde la fase 01. Cada fase exige criterios de aceptación, evidencia de pruebas, documentación, revisión y aprobación antes del cierre.

## 11. Documentación complementaria requerida
FUNCTIONAL_REQUIREMENTS, DATABASE_ARCHITECTURE, BUSINESS_RULES, MULTI_TENANT_ARCHITECTURE, SECURITY_SPECIFICATION, SCHEDULING_ENGINE, SUBSCRIPTION_ENGINE, API_SPECIFICATION, UI_UX_DESIGN_SYSTEM, TESTING_SPECIFICATION, INFRASTRUCTURE_ARCHITECTURE, DEPLOYMENT_GUIDE, DEVELOPMENT_ROADMAP, DATA_PRIVACY y AGENTS.md.

## 12. Decisiones pendientes y cierre
Confirmar stack, granularidad temporal, modelo de materias compartidas, asignación automática de docentes opcional, prioridades y políticas de publicación, autenticación, datos personales, suscripciones, infraestructura y métricas. Validar requisitos con institución piloto real; si no participa la institución original, buscar otra. Cierre de FASE 00 requiere especificaciones complementarias coherentes, matriz de trazabilidad, ADR aprobadas y aceptación expresa del propietario. Este borrador no constituye cierre de fase ni compromiso de plazo o precio.

## Adenda de revisión FASE 00 — v1.1 candidata
La unidad académica (facultad, departamento o equivalente) es jerárquica y opcional. Tronco común significa currículo compartido, no necesariamente sesión simultánea. Publicación parcial prohibida por defecto. Consultar ADR_REGISTER y auditoría para decisiones candidatas.
