# M04 · Administración central y alta de veterinarias

API para el panel interno de los responsables de la plataforma, no para dueños de clínicas. No se crea otra instancia de Supabase ni de Render por cliente. No hay frontend nuevo en este PR. Tanto la API .NET como el RPC requieren superadmin; PostgreSQL verifica en vivo el correo confirmado, el rol de Auth y el estado de la cuenta. No se cambian roles globales, credenciales ni asignaciones anteriores.

## Contrato para frontend

Todas las rutas requieren `Authorization: Bearer <access_token>`. El panel debe consultar `GET /api/account/context` (M03) y mostrar esta interfaz sólo si `globalRole === "superadmin"`. No confiar en el frontend como control de acceso.

| Método | Ruta | Respuesta |
|---|---|---|
| GET | `/api/platform/clinics?status=all&q=texto&limit=25&offset=0` | 200, `{ items, total, limit, offset }`; filtra por estado (all/active/inactive) y nombre, marca o dominio |
| GET | `/api/platform/clinics/{clinicId}` | 200, detalle (incluye inactivas), 404 si no existe |
| POST | `/api/platform/clinics` | 201, detalle de la clínica creada o el resultado vigente de un reintento idéntico |
| PUT | `/api/platform/clinics/{clinicId}/status` | 200, detalle actualizado |

Ejemplo de POST (generar UUID nuevo para cada alta; conservarlo al reintentar una solicitud idéntica):

```json
{
  "requestId": "10000000-0000-0000-0000-000000000001",
  "clinic": {
    "name": "Veterinaria del Parque",
    "address": "Dirección comercial",
    "phone": "+54 11 0000-0000",
    "email": "contacto@example.invalid",
    "depositAmount": 0
  },
  "ownerEmail": "dueno@example.invalid",
  "hostname": "portal.example.invalid",
  "branding": {
    "displayName": "Veterinaria del Parque",
    "primaryColor": "#146C60",
    "secondaryColor": "#D8F0EA",
    "logoUrl": "https://example.invalid/logo.png"
  }
}
```

`clinic.name`, `clinic.address`, al menos un contacto, `ownerEmail` y `requestId` son obligatorios. Branding y hostname son opcionales. El UUID es una clave de idempotencia por superadmin; mismo UUID y mismos datos devuelven el detalle actual sin repetir el alta; datos distintos devuelven 409. Si el dominio ya pertenece a otra clínica o algún dato es inválido se revierten todos los cambios. No se envía correo automáticamente.

Cada item del directorio contiene id, name, address, phone, email, isActive, createdAt, configuración de reserva M02, displayName, logoUrl, ownerCount (cuentas verificadas y habilitadas con rol dueño), pendingOwnerCount (invitaciones aún utilizables), staffCount, clientCount, activeDomainCount y pendingDomainCount. Los conteos son de membresías habilitadas, no de pacientes ni sesiones; una clínica inactiva puede conservar membresías.

El detalle añade branding, owners (userId, email, fullName, isActive), ownerInvitations (id, email, status, createdAt, expiresAt), domains (hostname, status, verifiedAt, createdAt) y events (últimos 25 eventos M04: actorId, action, reason, createdAt). No son datos públicos. No se listan otros usuarios ni historiales clínicos.

## Flujo comercial MVP

1. El superadmin completa los datos de clínica y correo del propietario. POST crea la clínica activa, configuración de marca (si se proporciona), reserva de dominio **pending** (si se proporciona), e invitación owner M03 en una única operación atómica.
2. El propietario debe registrarse con el correo exacto y confirmarlo. El contexto devuelve la invitación; acepta mediante M03. Si SMTP no está listo, no habilitar onboarding comercial ni desactivar la confirmación de correo.
3. Si necesita otro dueño o reenviar una invitación, usar las rutas M03 de invitaciones/equipo. Si hace falta editar datos de la clínica activa, usar PUT /api/clinics/{id} (M02); modificar marca y dominios por WL. No hay alta automática al contratar un plan ni integración de pagos en este bloque.
4. Configurar el dominio real en Render, confirmar DNS y HTTPS, y recién después activar mediante WL (confirmación explícita). El alta **no** compra dominios ni configura Render automáticamente.
5. Suspender: PUT status con `{"isActive":false,"reason":"Motivo operativo"}`. Deshabilita la clínica para las rutas existentes que comprueban is_active (M02, M03, WL). Conserva los datos y las membresías; revoca invitaciones pendientes, y pasa dominios activos a pending sin verificación para evitar reactivar automáticamente un dominio que dejó de estar bajo control del cliente. No borra usuarios, archivos ni elimina dominios en Render.
6. Reactivar: PUT status con `{"isActive":true,"reason":"Motivo operativo"}`. Las membresías previamente activas vuelven a tener acceso a esa clínica, las deshabilitadas no. Las invitaciones revocadas se deben emitir nuevamente y los dominios se verifican nuevamente. Una clínica archivada previamente por M02 también puede reactivarse por un superadmin. No existe borrado físico de clínicas.
7. Eventos M04 registran altas y cambios de estado con actor y motivo. No son un registro exhaustivo de todos los cambios M02/WL/M03. No repetir eventos cuando se solicita el mismo estado.

Errores: 400 validación; 401 sesión ausente/inválida; 403 rol vigente insuficiente, cuenta inactiva o correo no verificado; 404 id no encontrado; 409 conflicto (dominio duplicado, solicitud idempotente con otros datos); 503 dependencia no disponible.

## Despliegue y verificación

Aplicar la migración 20261230000400_m04_platform.sql únicamente después de M03. Antes de aplicar a producción, ejecutar las pruebas de CI y la prueba transaccional en Supabase real. No ejecutar una migración dos veces. No requiere secretos adicionales. Las pruebas HTTP usan un proveedor simulado; las pruebas SQL usan PostgreSQL desechable, con fixtures revertidos. Los módulos futuros deben verificar clínica activa y autorización propia en cada operación; no basta con comprobar el dominio ni con ocultar pantallas.
