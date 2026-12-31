# Veterinarias App

Base v0.2 (M01). Next.js, React, TypeScript y ASP.NET Core / C#.

## Estado

- Demo pública adaptable a celulares con tres áreas: cliente, administrador de veterinaria, superadministrador de plataforma.
- Registro de clientes por correo, confirmación, inicio/cierre de sesión, restauración de sesión y recuperación de contraseña en modo real, sujetos a configurar Supabase y el envío de correo.
- El backend verifica el token consultando Supabase Auth. Los endpoints protegidos emplean políticas de rol: cada rol solo accede a su propio endpoint de comprobación.
- El rol procede exclusivamente de app_metadata validado por el servidor. Una cuenta de registro público es cliente; asignar otros roles es una operación manual de un administrador autorizado.
- Los módulos clínicos y comerciales aún son pantallas preparatorias. La pertenencia a una clínica y el aislamiento por recurso se implementarán antes de guardar datos clínicos.
- GitHub Pages siempre compila en modo demostración; no acepta contraseñas reales ni se conecta al proveedor Auth.

## Ejecutar localmente

Requiere Node.js 24 y .NET 10 SDK.

```bash
cd frontend
npm ci
NEXT_PUBLIC_DEMO_ONLY=true npm run dev
```

Para probar el modo real, crear primero el proyecto Supabase. Iniciar la API desde la raíz, con variables de entorno privadas en la terminal:

```bash
export Supabase__Url="https://<project-ref>.supabase.co"
export Supabase__PublishableKey="sb_publishable_..."
dotnet run --project backend/Veterinarias.Api --urls http://localhost:5000
```

En otra terminal, desde frontend, copiar .env.example a .env.local, mantener NEXT_PUBLIC_DEMO_ONLY=false y ejecutar npm run dev. Se usa la API de C# para consultar configuración y validar usuarios.

## Configuración del proyecto Supabase

1. Crear un proyecto gratuito de prueba. Mantener email/password habilitado y confirmación de correo activada.
2. Configurar un Site URL que apunte a la web real (nunca GitHub Pages). Permitir las rutas exactas `/?auth=confirm` y `/?auth=recovery` de ese origen; para desarrollo permitir también localhost:3000.
3. La URL y la clave **Publishable** son públicas. Configurar solo esas dos variables en el backend. La API rechaza claves secretas en su endpoint público.
4. Para pruebas, crear cuentas controladas en Authentication > Users. La confirmación y recuperación por correo requieren configurar SMTP: el correo predeterminado de Supabase tiene límites y solo entrega al equipo autorizado del proyecto.
5. Para promocionar una cuenta existente, primero verificar su UUID en Authentication > Users. Desde un entorno administrativo privado, asignar las variables SUPABASE_URL y SUPABASE_ADMIN_KEY (clave secret/service_role sin guardar en GitHub ni en .env.local del frontend) y ejecutar:
   `cd frontend && node scripts/set-role.mjs <UUID> admin`
   Para administrar la plataforma usar superadmin. Para volver a una cuenta normal usar client. El usuario debe iniciar sesión de nuevo. No asignar roles usando user_metadata ni habilitar un selector de rol en producción.

## Desplegar el modo real

Se incluye Dockerfile multietapa y un ejemplo de Render Blueprint (render.yaml, plan free de prueba), que alojan la exportación estática y ASP.NET Core bajo el mismo origen HTTPS. Crear una web service Docker en Render conectada a este repositorio, configurar las dos variables Supabase__Url y Supabase__PublishableKey, y usar /health como health check. Tras el despliegue, configurar el Site URL y las URLs permitidas en Supabase según el dominio asignado. El plan gratuito puede suspenderse por inactividad y no es adecuado para uso clínico real.

El frontend no necesita claves en el build. En Docker obtiene la configuración pública de /api/config. La URL de GitHub Pages permanece como muestra separada.

Nunca publicar contraseñas, service_role, claves secretas o datos clínicos en GitHub. No usar el despliegue de prueba para historias reales ni cobros; falta validar requisitos de privacidad, aislamiento de clínicas y operaciones.

## Validación

```bash
cd frontend
npm ci
NEXT_PUBLIC_DEMO_ONLY=true PAGES_BASE_PATH=/veterinarias-app npm run build
cd ..
dotnet build backend/Veterinarias.Api/Veterinarias.Api.csproj -c Release
python3 tests/test_auth.py
```

Las pruebas de backend usan un proveedor Auth de prueba local y verifican 401, 403, los tres roles, metadata manipulable y no exposición de claves privadas. La verificación final con el proyecto Supabase real sigue siendo necesaria.

## Demo

https://lazaroamiel.github.io/veterinarias-app/

El workflow publica automáticamente desde main. Probar las tres vistas de demostración.

## Próximos módulos

1. M02 — Veterinarias, profesionales y membresías por clínica.
2. M03 — Mascotas.
3. M04 — Historia clínica y vacunas.
4. M05 — Agenda propia con FullCalendar.
5. M06 — Google Meet.
6. M07 — Mercado Pago.
7. M08 — Notificaciones.
8. M09 — Tienda.

Mantener el backend como monolito modular. Evitar dependencias hasta que la funcionalidad las requiera.

### M09 — Datos independientes por veterinaria (marca blanca)

- La sesión usa Supabase Auth compartido; el cliente se registra expresamente en el dominio verificado de cada clínica. La ficha de contacto, las mascotas, historias y turnos son exclusivos de ese tenant.
- El dominio central se reserva para plataforma/personal; no lista clínicas a clientes. Las RPC verifican membresía activa, y el backend valida el dominio real en las rutas clínicas.
- Antes de aplicar la migración M09, comprobar con una consulta de solo lectura que no haya mascotas asociadas a múltiples clínicas. La migración aborta ante esa situación para no trasladar ni duplicar datos sin revisión. Las fichas históricas sin clínica se conservan sin exposición en los portales.
- Tras la migración, desplegar el backend y frontend juntos. Configurar los dominios personalizados, HTTPS y URLs de redirección autorizadas de Supabase para cada portal. Verificar alta de un cliente con dos clínicas y la agenda/Meet antes de habilitar atención real.

### M10 — Portales gratuitos por enlace

Cada clínica recibe un `portalSlug` único, inmutable aunque cambie de nombre. En el panel de superadministración, la ficha general muestra el enlace `https://veterinarias-app.onrender.com/v/<portalSlug>`. No requiere registrar o comprar un dominio. Los dominios personalizados verificados siguen resolviendo la misma clínica.

- Las peticiones API del portal se enrutan bajo `/v/<slug>/api/...`. El identificador del camino nunca sustituye la autorización: Supabase exige la membresía activa y el backend bloquea rutas de otras clínicas o de plataforma.
- El portal central permanece reservado para el personal y los superadministradores. El alta del cliente se completa explícitamente dentro de cada portal. Suspender una clínica deshabilita su enlace.
- Configurar en Supabase Authentication → URL Configuration los destinos de correo/recuperación del dominio central y del patrón `https://veterinarias-app.onrender.com/v/**`. Mantener también los dominios personalizados autorizados cuando se incorporen.
- Desplegar M09 y M10 en orden y el backend/frontend de forma coordinada; no publicar M09 aislado si aún no hay dominios de clientes activos.
