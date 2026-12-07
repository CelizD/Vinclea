# Fase 03 — Base del catálogo de plataforma

Candidato ligado al issue #4 y a RF-10.01 y RF-10.02. La migración incorpora el nombre institucional y conserva instituciones existentes usando su slug como valor inicial. Los planes se identifican por clave y versión. Los derechos pertenecen a una versión específica. Un límite nulo representa un derecho sin límite cuantitativo. Los roles institucional y de autenticación carecen de acceso directo al catálogo.

El [contrato OpenAPI](../contracts/F03_PLATFORM.openapi.yaml) describe el alta institucional idempotente y la gestión inicial de estados y planes. La siguiente entrega incorpora el permiso de plataforma con MFA verificado, auditoría, repositorios de administración, invitación institucional y panel. El catálogo no establece precios ni incluye integración de pagos.

## Validación de entradas

El módulo `apps/api/src/platform/input.ts` valida la paginación, identificadores, clave de idempotencia, datos de alta, estados y derechos de planes. Rechaza propiedades inesperadas, derechos duplicados y límites fuera del rango integer de PostgreSQL. `tests/unit/platform-input.test.ts` incluye casos positivos y negativos. Los analizadores todavía no publican rutas ni conceden permisos: deben conectarse a los futuros controladores que verifiquen sesión, MFA, permiso explícito y origen de mutaciones, y a transacciones auditadas. La invitación y el panel todavía están pendientes.
