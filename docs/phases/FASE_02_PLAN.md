# FASE 02 — Multiinstitución, autenticación y seguridad
Estado: **cerrada por instrucción expresa del propietario (2026-12-14)** con alcance diferido (ver `FASE_02_ACCEPTANCE.md`). Issue #3.
Base: especificaciones DATABASE_ARCHITECTURE, MULTI_TENANT_ARCHITECTURE, SECURITY_SPECIFICATION y ADR_REGISTER.
## Secuencia
1. DDL de identidad global, instituciones, membresías, roles, permisos, campus y grants; UUID, restricciones e índices.
2. RLS, rol runtime separado sin BYPASSRLS, contexto transaccional y pruebas PostgreSQL con dos tenants.
3. Decisión documentada de proveedor/biblioteca de autenticación, sesiones revocables, recuperación y MFA privilegiado.
4. Guards API deny-by-default, selección de tenant validada por membresía, alcance campus, auditoría y pruebas negativas.
5. Integración web, flujos de sesión, pruebas E2E y revisión de seguridad.
## Aceptación
Migraciones reproducibles; cero acceso cruzado en suite; rechazo de sesión inválida, membresía suspendida y permisos insuficientes; auditoría sin secretos; CI aprobado.
No implementar facturación ni módulos académicos. No usar datos reales. Protección de main temporalmente exceptuada por propietario; resolver antes de producción.
