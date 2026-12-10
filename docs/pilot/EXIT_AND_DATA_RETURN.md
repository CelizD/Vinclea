# Fin del piloto y datos (candidato)

La política de retención y exportación **no está definida**; este documento solo fija el procedimiento mínimo, sujeto a aprobación.

1. Decisión del propietario con la institución: continuar, pausar o terminar.
2. Terminar no borra datos automáticamente: la suspensión/cancelación conserva el historial (ADR 016).
3. Exportación de los datos de la institución: el administrador la descarga en `/configuracion/exportacion` (JSON único, auditado; ver `docs/phases/RF_10_05_EXPORT_PLAN.md`). **Candidato**: formato, cifrado y política de entrega por aprobar; no hay exportación asistida por la plataforma si el tenant está inactivo.
4. Borrado definitivo solo con solicitud escrita de la institución y autorización expresa del propietario; se verifica en un respaldo restaurado de ensayo y se registra.
5. Respaldos que contengan datos de la institución siguen la retención que se acuerde; se documenta su fecha de expiración.
