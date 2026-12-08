# Fases 04 a 06 — Modelo de datos candidato

| Fase | Incluido | Pendiente para completar la fase |
|---|---|---|
| 04 | Edificios y pisos ligados a un campus, códigos únicos y atributo de accesibilidad del piso. | Calendario, turnos, grados, unidades académicas, API y pantallas. |
| 05 | Periodos de fechas locales, grupos por campus y periodo, catálogos de docentes y materias. | Carga, disponibilidad, currículo, copia de periodos, reglas de edición histórica, API y pantallas. |
| 06 | Salones, laboratorios y espacios especiales con capacidad positiva. Reservas fechadas con exclusión de intervalos y cancelación que libera el intervalo. | Disponibilidad recurrente, equipamiento, reglas operativas de accesibilidad de grupos, API y pantallas. |

Las tres migraciones usan claves foráneas compuestas para impedir referencias fuera de la institución o campus. Las nuevas tablas tienen RLS forzado y acceso de runtime pendiente hasta integrar las operaciones autorizadas. Los roles de migración y runtime siguen separados.

La prueba SQL usa dos instituciones y dos campus. Comprueba que un piso no pueda referenciar otro campus, que un grupo no pueda usar un periodo ajeno y que una reserva no se solape con otra activa. Acepta reservas contiguas mediante intervalos semiabiertos y recupera la disponibilidad tras cancelar.
