# Matriz de trazabilidad v1.0
Estado: plan de pruebas, no evidencia ejecutada.
| RF | BR | Fase | Prueba de aceptación |
|---|---|---|---|
| RF-01 | 01,02 | 04 | primaria/universidad, campus ajeno rechazado |
| RF-02 | 02,03 | 05 | catálogo válido, baja conserva historial |
| RF-03 | 04,05,06 | 05,07 | disponibilidad, sesión conjunta explícita, bloques |
| RF-04 | 07,08,09,10 | 06,07 | capacidad, reserva, accesibilidad, laboratorio bloqueado |
| RF-05 | 05–11 | 07 | validador independiente, inviabilidad y timeout |
| RF-06 | 12,14 | 08 | conflicto manual y revisión concurrente |
| RF-07 | 13,14 | 08,10 | publicación autorizada y borrador oculto |
| RF-08 | 15 | 09 | errores por fila, lote atómico, reintento |
| RF-09 | 16 | 09 | PDF/Excel coincide con versión |
| RF-10 | 17,18 | 03,11 | renovación idempotente, suspensión sin borrado |
| RF-11 | 01,19 | 02,12 | acceso cruzado y escalamiento rechazados |
| RF-12 | 02,03,20 | 05,08 | copia selectiva, histórico inmutable |
Cada subrequisito RF-xx.yy debe recibir caso individual y evidencia en su fase. Ningún caso se marca aprobado sin ejecución.