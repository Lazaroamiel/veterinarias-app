# M02 · Veterinarias

Migración inicial `20261226000100_m02_clinics.sql` aplicada manualmente al proyecto de Supabase el 26/12/2026. No ejecutarla dos veces; reconciliar el historial antes de usar `supabase db push`.

La migración `20261230000100_m02_clinics_rpc.sql` fue aplicada manualmente y verificada el 30/12/2026 en el mismo proyecto (ignorar al volver a aplicar y reconciliar el historial). Crea una función RPC con operaciones fijas. La API C# usa la URL y la clave publicable existentes de Supabase, más el token del usuario. **No requiere clave de servicio ni contraseña de PostgreSQL.** Las tablas siguen cerradas a `anon` y `authenticated`. La función valida el rol vigente en Auth, el perfil no desactivado y la membresía de los operadores. La API .NET valida las entradas y los permisos; la función los vuelve a validar para que un acceso directo al RPC no eluda las restricciones. No guardar secretos en GitHub.

La prueba transaccional `tests/m02_clinics_rpc.sql` pasó en Supabase: operaciones, permisos, aislamiento, validación y revocación de rol; fixtures revertidos al finalizar.

## Contrato REST

Todas las rutas requieren `Authorization: Bearer <access_token>`. JSON camelCase.

| Método | Ruta | Alcance | Éxito |
|---|---|---|---|
| GET | `/api/clinics` | Superadmin: activas; operador: activas asignadas | 200, array |
| GET | `/api/clinics/{id}` | Mismo alcance | 200, objeto |
| POST | `/api/clinics` | Superadmin | 201, objeto + Location |
| PUT | `/api/clinics/{id}` | Superadmin | 200, objeto |
| DELETE | `/api/clinics/{id}` | Superadmin, sin operador activo | 204 (desactivación lógica) |

Cuerpo para POST y PUT: `name`, `address` (obligatorios), `phone` y/o `email` (al menos uno); opcionales `depositAmount` en ARS (predeterminado 0), `reviewMinutes` (30), `paymentMinutes` (60). PUT reemplaza los datos de contacto y conserva los campos de configuración omitidos. La respuesta añade `id` UUID, `logoPath`, `isActive`, `createdAt`, `operatorId` nullable. Un cliente no puede acceder por ahora. Un operador no puede modificar los datos de clínica; su edición de seña/plazos será un endpoint dedicado en el siguiente bloque. Las asignaciones y reservas tendrán sus propias reglas transaccionales, incluido el bloqueo de la clínica al publicar/archivar y la verificación de reservas vigentes.

Errores: 400 entrada inválida; 401 sin sesión; 403 rol no autorizado; 404 inexistente o fuera del alcance; 409 operador activo al archivar; 503 datos no disponibles. El frontend de GitHub Pages sigue siendo demo; conectar los componentes al contrato en Render es una tarea separada.
