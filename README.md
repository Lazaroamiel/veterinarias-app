# Veterinarias App

Base v0.1 para el emprendimiento. Frontend Next.js, React, TypeScript y backend ASP.NET Core en C#. El objetivo inicial es probar el recorrido y los permisos antes de desarrollar turnos, fichas clínicas y cobros.

## Estado

- Frontend adaptable a celulares con dos áreas de navegación: cliente y administrador.
- Demo pública sin datos reales. La selección de rol en modo demo no constituye autenticación.
- La integración opcional con Supabase Auth utiliza email y contraseña, y verifica el rol en el backend.
- Backend mínimo con /health, /api/me y dos rutas de comprobación de rol.
- Sin registros clínicos, pagos, turnos reales ni cuentas de producción.

## Desarrollo local

Requiere Node.js 24 y .NET 10 SDK.

```bash
cd frontend
npm ci
npm run dev
```

Para ejecutar el backend:

```bash
dotnet run --project backend/Veterinarias.Api
```

## Configurar la autenticación real

1. Crear proyecto Supabase e inicializar cuentas de prueba mediante Auth.
2. Asignar exclusivamente desde un entorno administrativo de confianza el valor `app_metadata.role = "admin"` a la cuenta de administrador. Los usuarios sin este valor reciben rol cliente. Nunca usar metadata editable por el usuario para autorizaciones.
3. Crear `frontend/.env.local` basándose en `frontend/.env.example`: URL de Supabase, clave publicable y URL de la API.
4. Configurar el backend mediante `Supabase__Url`, `Supabase__PublishableKey` y `Cors__Origins__0` (origen de la web). Mantener el backend detrás de HTTPS en producción.
5. Verificar inicio/cierre de sesión y que un token cliente reciba HTTP 403 en /api/admin/access. Probar también sin token y con token inválido. Los módulos posteriores deberán verificar además la clínica, el propietario y el recurso correspondiente en cada operación.

Nunca publicar claves privadas, service_role, contraseñas, datos personales ni historias clínicas en GitHub.

## Publicación de la demo

Activar GitHub Pages en Settings > Pages > Source > GitHub Actions. El workflow `pages.yml` compila la exportación estática del frontend al publicar cambios en main.
URL prevista: https://lazaroamiel.github.io/veterinarias-app/

GitHub Pages aloja la demo estática, no ejecuta el backend C#. Desplegar API y frontend en un alojamiento apto para aplicaciones comerciales antes de usar datos reales o cobrar.

## Próximos módulos

1. Cuentas y permisos por clínica.
2. Mascotas e historia clínica.
3. Agenda propia con FullCalendar.
4. Google Meet y notificaciones.
5. Mercado Pago y comisiones.

Mantener el backend como monolito modular. Evitar nuevas dependencias hasta que la funcionalidad las requiera.
