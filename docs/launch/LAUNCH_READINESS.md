# Preparación para el lanzamiento (candidato)

## Puertas (ninguna cumplida hoy)
1. F14 cerrada con un piloto real y aceptación firmada. `[PENDIENTE]`
2. Hosting/proveedor decidido, entorno desplegado y runbooks ensayados (`docs/runbooks/`). `[PENDIENTE]`
3. RPO/RTO y SLA aprobados. `[PENDIENTE]`
4. Precios, planes públicos, impuestos, pasarela de pagos y facturación fiscal (CFDI) decididos e integrados (F11 deja la integración con proveedor diferida). `[PENDIENTE]`
5. Términos de servicio, aviso de privacidad, contrato de tratamiento de datos y política de retención/exportación aprobados (la exportación JSON existe como candidato: `RF_10_05_EXPORT_PLAN.md`). `[PENDIENTE]`
6. Soporte operativo definido (`SUPPORT_MODEL.md`). `[PENDIENTE]`
7. Aprobación expresa del propietario. `[PENDIENTE]`

## Lista técnica (verificable hoy)
- [ ] CI de `main` en verde; `pnpm audit` sin hallazgos altos; escaneo de secretos limpio.
- [ ] `RELEASE_CHECKLIST.md` (runbooks) completa.
- [ ] Respaldo cifrado reciente y restauración verificada.
- [ ] Límites de tasa con almacén compartido si hay más de una instancia de API (hoy por instancia).
- [ ] Reglas de alerta y retención de logs configuradas. `[PROVEEDOR]`
- [ ] TLS/HSTS activos; API accesible solo por el proxy. `[PROVEEDOR]`
- [ ] Protección de `main` configurada (excepción administrativa abierta desde F01).
- [ ] Sin datos reales en Git, logs ni capturas de marketing; demos con datos sintéticos.

## Reglas
No se promete en materiales comerciales nada que no esté implementado y probado; no se anuncian precios ni SLA sin aprobación.
