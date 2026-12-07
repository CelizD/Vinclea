# Criterios de implementación y aceptación de las fases 03 a 06

La planificación se basa en los requisitos funcionales y las reglas de negocio del proyecto. Cada módulo debe contar con su contrato OpenAPI detallado, migraciones verificadas y evidencias de aceptación antes de cierre.

## Fase 03 · Administración SaaS

Seguimiento en #4. RF-10.01 y RF-10.02, BR-17 a BR-19.

- Operaciones iniciales: consultar, crear y editar instituciones, gestionar su estado y consultar y versionar planes y derechos de uso. Separar los permisos de administración VORANTHEUS de las membresías institucionales.
- Alta transaccional: reservar el slug, crear la configuración inicial y registrar al administrador invitado. Repetir la misma solicitud de alta con su clave de idempotencia sin crear duplicados.
- Registrar actor, operación, institución y resultado de cambios privilegiados. El equipo de plataforma requiere autorización de soporte para acceder a datos académicos.
- Probar el panel con un administrador de plataforma y con un administrador institucional. Confirmar que el segundo recibe una denegación y que los cambios de estado conservan datos. Probar concurrencia, idempotencia y derechos aplicados en el servidor.
- Las transiciones de pago e integración fiscal se rigen por la fase 11.

## Fase 04 · Configuración institucional

Seguimiento en #5. RF-01.02 a RF-01.05, BR-01 y BR-23.

- Recursos: campus, edificios, pisos, niveles, grados, programas opcionales, unidades académicas, turnos, bloques recurrentes y excepciones fechadas.
- Modelar la pertenencia a institución y campus mediante claves compuestas. Validar la jerarquía académica contra ciclos y resolver fechas con la zona horaria institucional.
- Mantener códigos únicos por su alcance. Rechazar intervalos inválidos, solapamientos incompatibles y referencias de otro campus. Aplicar la excepción fechada al calendario recurrente correspondiente.
- Probar primaria sin carreras, universidad con carreras y bloques de 50 minutos, dos campus y dos instituciones. Confirmar que un campus externo queda fuera del alcance incluso si se conoce su identificador.

## Fase 05 · Gestión académica

Seguimiento en #6. RF-02, RF-03 y RF-12.01 a RF-12.03, BR-02 a BR-06 y BR-20 a BR-21.

- Recursos: periodos, docentes, grupos, materias, planes de estudio, cargas y disponibilidad docente. Borrador, activo y archivado son estados del periodo descritos en BR-02.
- Vincular la carga a los grupos del periodo, la materia y el docente asignado. Representar una sesión conjunta con vínculos explícitos. Mantener separado el currículo común.
- Registrar excepciones de disponibilidad con fechas y requisitos de bloques consecutivos. Conservar entidades históricas mediante baja lógica. Previsualizar la copia selectiva y preservar el periodo de origen.
- Probar el bloqueo de edición de un periodo archivado, la conservación de sus referencias y el rechazo de una carga con grupo de otro periodo o campus. Probar los requisitos de sesiones de dos y tres bloques.

## Fase 06 · Espacios y disponibilidad

Seguimiento en #7. RF-04.01 a RF-04.04, BR-07 a BR-10.

- Recursos: salones, laboratorios, espacios especiales, equipamiento, disponibilidad, reservas y requisitos operativos de accesibilidad. La capacidad es positiva y la pertenencia a piso y campus se verifica en servidor y base de datos.
- Usar intervalos semiabiertos para reservas y disponibilidad. Los bloqueos y reservas incompatibles se rechazan aunque las solicitudes lleguen en paralelo. Una reserva de laboratorio cubre solo el intervalo y el recurso indicados.
- Registrar la condición operativa de accesibilidad del grupo, como primer piso accesible. Mantener esa condición con prioridad sobre preferencias de distribución.
- Probar adyacencia de reservas, concurrencia, rechazo de recursos ajenos y el caso de laboratorio reservado parcialmente. La conservación de asignaciones manuales bloqueadas se verifica además con el motor de la fase 07.

## Dependencias de aceptación

- Fase 02 → Fase 03: inicio de sesión comprobado con el proveedor elegido, MFA privilegiado, sesión revocable y autorización por alcance.
- Fase 03 → Fase 04: institución creada y habilitada, administrador invitado y protección de operaciones privilegiadas.
- Fase 04 → Fase 05: institución, campus, calendario y estructura académica disponibles.
- Fases 04 y 05 → Fase 06: planta física y grupos o materias autorizadas para asociar restricciones y reservas.
