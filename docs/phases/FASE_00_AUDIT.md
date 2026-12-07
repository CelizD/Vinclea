# Auditoría FASE 00 — candidata
Se revisaron los 16 documentos de main. Resultado: coherencia general de alcance, pero no cierre definitivo.
| Hallazgo | Resolución propuesta | Bloquea |
|---|---|---|
| Tronco común no implica necesariamente sesión conjunta | distinguir currículo compartido de sesión conjunta explícita | F05 |
| No existe entidad facultad explícita | unidad académica jerárquica opcional por campus | F04 |
| Solapamiento por día no representa excepciones de fechas | patrón semanal con excepciones fechadas y validación de ocurrencias | F07 |
| Campus y periodo no garantizados por todas las FK | FK compuestas adicionales según entidad | F02/F04 |
| Estado del solver mezcla ejecución y calidad | separar estado de job, factibilidad y completitud | F07 |
| Publicación parcial indefinida | prohibir por defecto | F08 |
| Suscripción suspendida sin política de acceso | lectura/exportación autorizada, bloquear mutaciones ordinarias; sujeto a contrato | F11 |
| OpenAPI y DDL no ejecutables | exigir contratos y migraciones por fase antes de implementar | F02+ |
| Falta política de importación | lote atómico con prevalidación y revisión | F09 |
| Métricas, RPO/RTO, retención y proveedor no definidos | medir y aprobar antes de producción | F13 |
| Piloto no confirmado | validar con institución real | F14 |
No se ejecutaron pruebas de software. Las resoluciones son propuestas, no aprobación del propietario. Protección de rama y milestones requieren configuración externa si no hay herramienta disponible.