# Fase 03 — Base del catálogo de plataforma

Candidato ligado al issue #4 y a RF-10.01 y RF-10.02. La migración incorpora el nombre institucional y conserva instituciones existentes usando su slug como valor inicial. Los planes se identifican por clave y versión. Los derechos pertenecen a una versión específica. Un límite nulo representa un derecho sin límite cuantitativo. Los roles institucional y de autenticación carecen de acceso directo al catálogo.

El [contrato OpenAPI](../contracts/F03_PLATFORM.openapi.yaml) describe el alta institucional idempotente y la gestión inicial de estados y planes. La siguiente entrega incorpora el permiso de plataforma con MFA verificado, auditoría, repositorios de administración, invitación institucional y panel. El catálogo no establece precios ni incluye integración de pagos.

## Validación de entradas

El módulo `apps/api/src/platform/input.ts` valida la paginación, identificadores, clave de idempotencia, datos de alta, estados y derechos de planes. Rechaza propiedades inesperadas, derechos duplicados y límites fuera del rango integer de PostgreSQL. `tests/unit/platform-input.test.ts` incluye casos positivos y negativos. Los analizadores todavía no publican rutas ni conceden permisos: deben conectarse a los futuros controladores que verifiquen sesión, MFA, permiso explícito y origen de mutaciones, y a transacciones auditadas. La invitación y el panel todavía están pendientes.

## Consultas de catálogo (candidato)

GET /api/v1/platform/tenants y GET /api/v1/platform/plans utilizan paginación por UUID (cursor exclusivo, límite 1–100). Solo una sesión activa con MFA verificado y un permiso explícito en platform_catalog_readers puede consultar los catálogos globales. El permiso se aprovisiona por un administrador de base de datos autorizado; no se otorga por pertenencia institucional ni existe un endpoint de autoasignación. La función de base de datos verifica sesión y permiso en cada consulta; los roles runtime y auth no reciben acceso directo a los catálogos. No se devuelven datos personales de usuarios. Los endpoints de escritura, auditoría de mutaciones, invitaciones, panel y validación operativa del proveedor siguen pendientes. No constituye cierre de F03.

## Edición institucional (candidato)
PATCH /api/v1/platform/tenants/{id} modifica exclusivamente el nombre visible; no modifica slug, zona horaria, estado ni datos académicos. Requiere origen válido, MFA y un permiso independiente de edición, aprovisionado explícitamente en platform_institution_editors. El historial transaccional platform_institution_edits conserva actor, institución, nombre anterior, resultado y clave de idempotencia. Repetir la misma clave y datos devuelve el resultado original; un cambio de datos con esa clave devuelve 409. No se otorgan privilegios directos al runtime ni al rol de autenticación. Alta/invitación, transiciones de estado, entrega de correo, panel y auditoría integral de denegaciones siguen pendientes; no se cierra F03.
