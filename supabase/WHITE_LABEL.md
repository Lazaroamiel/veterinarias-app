# Marca blanca (M02-WL) — contrato frontend/backend

Una única app ASP.NET + Next.js en Render y una base Supabase. No se crea un servidor por veterinaria. `clinic_domains` asocia hostnames exactos y únicos a `clinics`; `clinic_branding` guarda la configuración pública. El dominio **sólo controla presentación**, no identidad, rol, membresía ni acceso a pacientes. Sigue siendo obligatorio filtrar operaciones de negocio por las reglas de autorización del backend.

## Integración frontend (Maga)

En modo real, antes de montar el portal/login, hacer `GET /api/branding` en el mismo origen, sin parámetros, sin token, sin guardar la configuración global entre hostnames. Respuesta neutral: `{"isWhiteLabel":false}`. Si existe un dominio activo confirmado para una clínica activa:

```json
{"isWhiteLabel":true,"clinicId":"UUID","hostname":"turnos.cliente.com.ar","displayName":"Veterinaria Cliente","logoUrl":null,"faviconUrl":null,"primaryColor":"#146B5C","secondaryColor":null}
```

Usar `displayName` para título y textos de marca, logo/favicon si existen, y CSS custom properties para colores. Los valores nulos conservan el diseño base; no insertar HTML ni eval. Si falla el servicio, mostrar aviso y no mezclar datos/marca de otro hostname. En GitHub Pages conservar el modo demo, sin llamar al backend del dominio de Pages. El endpoint toma `Request.Host.Host` de la petición, no un parámetro ni `X-Forwarded-Host` arbitrario. `clinicId` sólo da contexto visual; nunca usarlo como prueba de autorización. El portal de superadmin se mantiene en el dominio central de la plataforma.

## Administración (token superadmin)

| Método | Ruta | Resultado |
|---|---|---|
| GET | `/api/clinics/{clinicId}/branding` | Configuración de marca (si no existe, nombre de clínica) |
| PUT | `/api/clinics/{clinicId}/branding` | Guarda `displayName`, `logoUrl`, `faviconUrl`, `primaryColor`, `secondaryColor`; null limpia el override |
| GET | `/api/clinics/{clinicId}/domains` | Dominios de esa clínica |
| POST | `/api/clinics/{clinicId}/domains` | Cuerpo `{"hostname":"turnos.cliente.com.ar"}`; nuevo dominio `pending` |
| POST | `/api/clinics/{clinicId}/domains/{hostname}/activate` | Cuerpo `{"confirmedInRender":true}` tras verificación manual; estado `active` |
| DELETE | `/api/clinics/{clinicId}/domains/{hostname}` | Desactiva sin borrar; 204 |

Las escrituras requieren superadmin y se revalidan en PostgreSQL. Los operadores/clientes no pueden asignar dominios o alterar marcas. Un hostname deshabilitado sigue reservado para su clínica; reasignarlo a otra es un proceso explícito futuro. No hay acceso directo a tablas desde `anon` o `authenticated`. Sólo la función `wl_resolve_branding` expone la configuración pública de dominios exactos activos. Los logos y favicons deben ser URLs HTTPS públicas sin parámetros/credenciales (preferir assets propios); no guardar enlaces clínicos privados en branding. Se aceptan colores hex #RRGGBB.

## Alta real de un dominio (sin comprar dominio ni servidor extra)

1. Registrar hostname pendiente y branding en la clínica.
2. En Render → veterinarias-app → Settings → Custom Domains, agregar ese hostname.
3. Pedir a su propietario el CNAME indicado por Render, sin interferir con su web previa. Para dominio raíz seguir los registros específicos indicados por Render.
4. Esperar confirmación de DNS y certificado TLS en Render. Confirmar la activación en la plataforma sólo entonces. `verifiedAt` representa esta confirmación administrativa, no una prueba DNS automática del backend.
5. Agregar las URLs exactas de redirección de Supabase Auth para confirmación y recuperación de contraseña. No usar comodines generales en dominios ajenos. Revisar emails/SMTP, enlaces de recuperación, app_metadata y permisos reales desde el dominio nuevo.
6. Probar `/api/branding`, login/registros, aislamiento de clínicas y mostrar logo/colores en el frontend conectado.
7. Al dar de baja, desactivar en la plataforma, retirar dominio en Render y los redirect URLs de Auth, y coordinar la eliminación del CNAME con el propietario.

Por ahora no se registra ningún dominio de cliente real: no tenemos uno confirmado. Un dominio propio de plataforma o wildcard se evaluará cuando sepamos el nombre definitivo. No se automatiza DNS/Render ni se agrega una clave API de administración. El flujo de redirección de Auth de la app deberá usar el origen verificado y las rutas correspondientes, no un host suministrado por un tercero. La rama M02-WL no modifica la interfaz de Maga.
