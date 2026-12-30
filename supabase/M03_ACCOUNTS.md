# M03 · Alta de cuentas, invitaciones y roles por veterinaria

## Modelo

Supabase Auth sigue gestionando las credenciales. La API .NET valida el token contra Auth y PostgreSQL vuelve a consultar la identidad y permisos vigentes. Para el nuevo flujo, sólo `superadmin` es un privilegio global; los demás usuarios son globalmente `user`. Los roles de cada clínica están en `clinic_memberships.role`: `owner`, `manager`, `veterinarian`, `receptionist`, `client`. Se conserva `operator` para las asignaciones M02 anteriores, **sin promoverlas a dueños**. El índice antiguo de un operador activo se conserva sólo para ese rol. Una cuenta puede tener distintas membresías por clínica. En el MVP hay un rol activo por cuenta y clínica; una invitación autorizada puede promover un cliente, pero no sobrescribir otro rol activo de personal. Para cambiar un rol de personal se revoca y se emite una nueva invitación.

La API antigua `/api/me` y sus roles `admin/client/superadmin` siguen funcionando para compatibilidad; **las pantallas nuevas deben usar `/api/account/context`** en lugar de interpretar el rol global como permiso de una veterinaria. El M02 de clínicas conserva el acceso del operador anterior; los módulos nuevos usarán membresía y autorización de acción. No se ha concedido acceso a historias clínicas, pagos, citas ni datos de otras veterinarias.

## Contrato REST para Maga

Todas las rutas M03 requieren `Authorization: Bearer <access_token>` y cuenta activa con correo confirmado en Supabase. Las respuestas son JSON camelCase (salvo 204 sin cuerpo). No enviar identificadores de usuario para reclamar permisos; el backend obtiene el usuario autenticado. La interfaz no decide los permisos reales.

| Método | Ruta | Cuerpo | Éxito |
|---|---|---|---|
| GET | `/api/account/context` | — | 200, contexto de cuenta y membresías e invitaciones |
| POST | `/api/account/join-clinic` | — | 200, `{clinicId,role}`; usa el Host de la petición, dominio activo |
| POST | `/api/account/invitations/{id}/accept` | — | 200, `{clinicId,role}`; acepta sólo correo confirmado coincidente |
| GET | `/api/clinics/{clinicId}/invitations` | — | 200, array |
| POST | `/api/clinics/{clinicId}/invitations` | `{email,role}` | 201, invitación pendiente |
| DELETE | `/api/clinics/{clinicId}/invitations/{id}` | — | 204, revoca invitación pendiente |
| GET | `/api/clinics/{clinicId}/team` | — | 200, array de integrantes no clientes |
| DELETE | `/api/clinics/{clinicId}/team/{userId}` | — | 204, desactiva membresía de personal |

Ejemplo de contexto:

```json
{
  "userId":"UUID",
  "email":"usuario@example.invalid",
  "globalRole":"user",
  "memberships":[{"clinicId":"UUID-A","clinicName":"Clínica A","role":"veterinarian"},
                 {"clinicId":"UUID-B","clinicName":"Clínica B","role":"owner"}],
  "invitations":[{"id":"UUID-C","clinicId":"UUID-D","clinicName":"Clínica D","role":"manager","expiresAt":"2027-01-06T00:00:00Z"}]
}
```

El cliente usa el contexto para presentar el selector de clínicas, no como autorización de datos. Un superadministrador accede al panel global. Una cuenta sin membresías ve sus invitaciones o una pantalla de espera. Cualquier operación de negocio futura debe revalidar membresía activa, clínica y permiso de acción en backend/SQL.

Respuesta de invitación: `{id,clinicId,email,role,status,createdAt,expiresAt}`. Equipo: `{userId,role,isActive,email,fullName}`. Errores: 400 entrada inválida, 401 sin sesión, 403 sin autorización o correo no confirmado, 404 recurso fuera de alcance/inexistente, 409 estado incompatible o duplicado, 503 dependencia no disponible.

## Flujos

1. **Superadmin**: alta interna con rol de Auth gestionado sólo de forma privilegiada. No hay endpoint público para adquirirlo.
2. **Dueño**: superadmin crea clínica por M02; invita su correo con rol `owner`. El destinatario se registra o inicia sesión, verifica su email y acepta desde el contexto. No hay pago ni contratación automática aún.
3. **Personal**: owner invita manager, veterinarian o receptionist; manager sólo receptionist. Superadmin puede invitar cualquiera de estos roles. La invitación vence en siete días, no se comparte entre destinatarios, no concede acceso antes de la aceptación, se puede revocar. Si el emisor pierde autorización antes de la aceptación, no puede aceptarse. Al revocar una membresía, las invitaciones pendientes emitidas por o dirigidas a esa cuenta dentro de la clínica se revocan; el usuario conserva sus demás membresías.
4. **Cliente**: después de registro y confirmación de correo, el frontend llama a join-clinic desde el dominio activo confirmado de la clínica. Se crea sólo rol cliente; no permite elevar privilegios, reactivar un miembro suspendido ni degradar un miembro existente. El host central sin marca no permite enrolamiento automático. El RPC público a usuarios autenticados acepta un hostname de clínica conocido porque el registro cliente es intencionalmente público; no otorga ningún rol de personal.
5. **Entrega de invitaciones MVP**: no se envía correo automáticamente en esta fase. El administrador debe compartir el acceso central por el canal acordado; al entrar con el correo destinatario confirmado, la API devuelve su invitación. La futura interfaz permitirá aceptarla. El ID no es un token secreto; el correo verificado y la autorización vigente son obligatorios. Envíos SMTP, plantilla, reenvío controlado y enlaces de recuperación son un siguiente paso.

## Despliegue y pruebas

Aplicar `20261230000300_m03_memberships.sql` antes de desplegar la API. Es una migración sobre M02 y marca blanca. No ejecutar dos veces. Se conserva la interfaz anterior; la nueva UI y la vinculación de cuentas reales se realizan en otra entrega.

`tests/test_accounts.py`: API HTTP con proveedor simulado. `supabase/tests/m03_memberships.sql`: prueba transaccional de roles por clínica, verificación de correo, alta cliente, expiración, revocación, compatibilidad M02 y permisos. CI incorpora PostgreSQL 17 desechable con un contrato Auth mínimo; no es una prueba de GoTrue o de mails reales. Antes de producción probar la migración y flujos sobre Supabase. **Requisito de seguridad para activar invitaciones de personal:** Supabase debe tener activada la confirmación real de correo y entrega de emails funcional. Si se desactiva la confirmación, el proveedor puede dar por confirmado un correo sin comprobar que el usuario lo controla; no habilitar este flujo en ese estado.
