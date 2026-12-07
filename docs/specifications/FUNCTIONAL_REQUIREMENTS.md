# VINCLEA — Functional Requirements v1.0
Estado: borrador FASE 00. Complementa MASTER_SPECIFICATION v1.0. Propietario: VORANTHEUS.
## Convenciones
Cada requisito indica comportamiento y aceptación verificable. Los permisos se comprueban en servidor y se limitan a institución y campus autorizados. Las propuestas nuevas quedan sujetas a aprobación. Los identificadores RF de la especificación maestra se conservan como padres.
## RF-01 — Configuración institucional
- RF-01.01: Crear instituciones con identificador único, nombre, estado y zona horaria. Aceptación: dos instituciones independientes pueden configurarse sin compartir datos.
- RF-01.02: Administrar campus, edificios y pisos. Aceptación: no se permite asociar un espacio a un edificio de otro campus o institución.
- RF-01.03: Configurar niveles, grados, carreras opcionales, semestres y nomenclaturas. Aceptación: primaria sin carreras y universidad con carreras funcionan sin cambios de código.
- RF-01.04: Configurar turnos, días lectivos, festivos y bloques. Aceptación: rechazar intervalos invertidos o solapamientos incompatibles; admitir bloques de 50 minutos y otras duraciones.
## RF-02 — Catálogos académicos
- RF-02.01: CRUD de docentes, grupos, materias y planes de estudio. Aceptación: validar campos requeridos, referencias y unicidad dentro del alcance correspondiente.
- RF-02.02: Crear periodos con fechas y estado. Aceptación: no editar silenciosamente periodos archivados.
- RF-02.03: Vincular materias a planes, grados y grupos; definir sesiones y duración requerida. Aceptación: cada carga referencia entidades válidas del periodo.
- RF-02.04: Desactivar registros referenciados sin destruir historial. Aceptación: horarios históricos siguen siendo consultables.
## RF-03 — Carga y disponibilidad docente
- RF-03.01: Asignar previamente docentes y materias a grupos. Aceptación: un docente puede impartir a varios grupos, pero no simultáneamente salvo sesión compartida explícita.
- RF-03.02: Registrar disponibilidad recurrente y excepciones. Aceptación: una sesión fuera de disponibilidad es inválida.
- RF-03.03: Definir sesiones de bloques consecutivos. Aceptación: dos o tres bloques requeridos se asignan sin interrupciones incompatibles.
- RF-03.04: Modelar tronco común y sesiones compartidas. Aceptación: los grupos vinculados ocupan una única sesión y se verifica capacidad conjunta.
- RF-03.05: Asignación automática de docentes: candidata pendiente de aprobación; no sustituye la asignación previa obligatoria del alcance base.
## RF-04 — Espacios
- RF-04.01: Administrar salones, laboratorios y espacios especiales, capacidad, tipo, piso y equipamiento. Aceptación: impedir capacidades inválidas y referencias cruzadas.
- RF-04.02: Registrar disponibilidad, reservas parciales y bloqueos. Aceptación: una reserva de Informática excluye usos incompatibles durante su intervalo.
- RF-04.03: Configurar restricciones por materia, carrera, tipo y accesibilidad. Aceptación: una necesidad de primer piso prevalece sobre preferencias de distribución.
- RF-04.04: Asignar laboratorios manualmente y bloquear asignaciones. Aceptación: el motor conserva asignaciones válidas bloqueadas y reporta las inválidas.
## RF-05 — Generación automática
- RF-05.01: Validar entradas y mostrar errores antes de ejecutar. Aceptación: faltantes o referencias inválidas identificados por entidad.
- RF-05.02: Ejecutar generación asíncrona con estado consultable. Aceptación: solicitud devuelve identificador; usuario puede consultar progreso disponible, resultado o fallo.
- RF-05.03: Aplicar restricciones obligatorias de docente, grupo, espacio, turno, capacidad, disponibilidad, accesibilidad, tipo y continuidad. Aceptación: validador independiente verifica toda propuesta.
- RF-05.04: Optimizar preferencias con prioridades configurables. Aceptación: modificar prioridades afecta evaluación sin permitir violaciones obligatorias.
- RF-05.05: Informar sesiones pendientes y causas verificables; distinguir inviabilidad demostrada de límite de búsqueda. Aceptación: no presentar solución parcial como completa.
- RF-05.06: Guardar entradas, versión de reglas, parámetros, estado y resultado. Aceptación: cada propuesta tiene trazabilidad.
- RF-05.07: Cancelación y reintentos controlados (propuesta). Aceptación: reintento idempotente y cancelación no publican resultados.
## RF-06 — Edición y versiones
- RF-06.01: Consultar calendario por grupo, docente y espacio. Aceptación: filtros muestran asignaciones del periodo autorizado.
- RF-06.02: Crear, mover, eliminar o bloquear asignaciones en borrador. Aceptación: validar antes de persistir y explicar rechazo.
- RF-06.03: Controlar concurrencia. Aceptación: dos ediciones incompatibles no sobrescriben silenciosamente cambios.
- RF-06.04: Mantener versiones y auditoría de cambios. Aceptación: identificar actor, fecha, entidad y cambio sin registrar datos sensibles innecesarios.
- RF-06.05: Regeneración parcial y comparación de propuestas (propuesta). Aceptación: preservar asignaciones bloqueadas y mostrar diferencias.
## RF-07 — Publicación y consulta
- RF-07.01: Aprobar y publicar mediante permiso explícito. Aceptación: validación integral previa; borradores nunca visibles a alumnos.
- RF-07.02: Consultar horarios publicados por grupo, docente, salón, carrera y turno. Aceptación: ubicación y bloque coinciden con versión publicada.
- RF-07.03: Portal estudiantil de solo lectura, responsive. Aceptación: no admite mutaciones; exposición pública configurable y minimizada.
- RF-07.04: Portal docente con horarios propios y disponibilidad según permisos (propuesta). Aceptación: no acceder a información restringida de otros docentes.
- RF-07.05: Cambios posteriores mediante nueva versión. Aceptación: conservar historial de publicación y permitir identificar versión vigente.
## RF-08 — Importación
- RF-08.01: Descargar plantillas Excel para catálogos y carga académica. Aceptación: columnas y formatos documentados.
- RF-08.02: Cargar archivo, previsualizar, validar referencias, duplicados y tipos. Aceptación: errores incluyen fila y campo.
- RF-08.03: Confirmar importación autorizada. Aceptación: no aplicar cambios antes de confirmación; política de atomicidad definida antes de implementar.
- RF-08.04: Registrar resultado de importación y evitar duplicados por reintento. Aceptación: historial con totales y errores, sin acceso cruzado.
## RF-09 — Reportes
- RF-09.01: Reportes de horarios por grupo, docente, espacio, carrera y turno. Aceptación: filtros y versión explícitos.
- RF-09.02: Reportes de asignación de salones, ubicación, ocupación y pendientes. Aceptación: totales reconciliables con asignaciones.
- RF-09.03: Exportar PDF y Excel e imprimir individual o globalmente. Aceptación: contenido coincide con consulta autorizada; impresión legible.
## RF-10 — Administración SaaS
- RF-10.01: Panel VORANTHEUS para alta, edición y estado de instituciones. Aceptación: acciones privilegiadas auditadas.
- RF-10.02: Planes y capacidades configurables, sin precios definidos. Aceptación: derechos de uso verificados en servidor.
- RF-10.03: Suscripción mensual, activación, renovación y cancelación. Aceptación: transiciones válidas y auditadas; piloto cobra tras aceptación operativa.
- RF-10.04: Registro de pagos, gracia, suspensión y notificaciones (propuesta). Aceptación: eventos duplicados no duplican pagos; no borrar datos por impago.
- RF-10.05: Exportación de datos al terminar servicio (propuesta). Aceptación: entrega autorizada y aislada; retención y facturación fiscal pendientes de política.
## RF-11 — Identidad y permisos
- RF-11.01: Inicio/cierre de sesión, recuperación e invitaciones. Aceptación: tokens de recuperación expiran y no se reutilizan.
- RF-11.02: Roles de plataforma, jefe institucional, administrador, docente y alumno/consulta; permisos configurables. Aceptación: denegación por defecto y pruebas de escalamiento.
- RF-11.03: Aislamiento de datos, archivos, reportes y trabajos. Aceptación: identificadores ajenos no permiten lectura ni escritura.
- RF-11.04: Auditoría de operaciones sensibles. Aceptación: usuarios ordinarios no modifican registros de auditoría.
- RF-11.05: MFA para roles privilegiados (propuesta); proveedor y recuperación pendientes.
## RF-12 — Historial
- RF-12.01: Consultar periodos anteriores. Aceptación: datos históricos no cambian al editar catálogos actuales.
- RF-12.02: Copiar selectivamente catálogos y configuraciones a nuevo periodo. Aceptación: previsualizar selección y no modificar origen.
- RF-12.03: Archivar periodos. Aceptación: bloquear edición ordinaria y conservar consulta autorizada.
## Matriz de acceso inicial
| Acción | Plataforma | Jefe | Administrador | Docente | Alumno |
|---|---|---|---|---|---|
| Gestionar suscripciones | Sí | Consulta propia propuesta | No | No | No |
| Configurar institución | Soporte autorizado | Sí | Delegable | No | No |
| Editar catálogos y espacios | No por defecto | Sí | Delegable | No | No |
| Generar y editar borradores | No por defecto | Sí | Delegable | No | No |
| Publicar | No por defecto | Sí | Delegable explícitamente | No | No |
| Consultar publicados | Soporte autorizado | Sí | Sí | Alcance autorizado | Solo consulta autorizada |
| Exportar reportes internos | No por defecto | Sí | Delegable | Según permiso | No |
## Escenarios transversales de aceptación
1. Dos instituciones con estructuras distintas y usuarios aislados.
2. Caso universitario: 131 grupos, 61 salones, ocho espacios especiales, cuatro carreras, tres turnos, cuatro pisos, bloques de 50 minutos; reglas configurables, no límites.
3. Caso escolar sin carreras, con grados y duración distinta.
4. Conflicto docente, grupo o espacio rechazado en motor y edición manual.
5. Accesibilidad obligatoria de ambos grupos cuando corresponda; registrar necesidad operativa sin diagnóstico.
6. Laboratorio reservado parcialmente y asignación manual bloqueada respetados.
7. Periodo copiado sin alterar origen; publicación y exportación consistentes.
8. Suscripción cambia de estado sin mezclar datos ni borrar información.
## Pendientes de aprobación
Granularidad temporal, reglas exactas de sesiones compartidas, asignación docente automática, permisos delegables, publicación pública, política de importación, estados comerciales, facturación y retención. Los requisitos propuestos no se consideran aprobados por este borrador. No incluye precios, calificaciones, asistencia, inscripciones ni colegiaturas.

## Adenda de revisión FASE 00 — v1.1 candidata
RF-01.05: unidades académicas jerárquicas opcionales, sin ciclos y dentro del tenant/campus autorizado. RF-03.04: distinguir currículo común de sesión conjunta explícita. RF-01.04: patrón semanal con excepciones fechadas. RF-07.01: rechazar publicación incompleta por defecto. RF-08.03: importación atómica por lote con revisión de cambios desde prevalidación.
