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

### M11-B — Historial administrativo del piloto

- Aplicar `20270102000100_m11_test_payment_history.sql` después de las migraciones previas M11. El dueño de la única clínica de prueba puede ver las últimas 50 órdenes, estado, importe, comisión solicitada y recepción real de webhook. No muestra credenciales, enlace de checkout ni datos clínicos. No confirma cobros ni demuestra liquidación de comisiones.

### M11-A — Piloto Mercado Pago, solo en ambiente de prueba

Checkout Pro (API de Orders) con reparto 1:1 (OAuth del vendedor + marketplace_fee en ARS). Se mantiene separado de la atención: la aprobación de un pago de prueba **no confirma turnos, no habilita videollamadas ni modifica historias**. La configuración está deshabilitada por defecto. El piloto opera en **una única clínica de prueba** sobre su portal gratuito canónico; no usar datos ni cuentas reales.

- El dueño conecta un vendedor de prueba con OAuth y PKCE (activar PKCE en la aplicación de Mercado Pago). El servidor exige `live_mode=false` y solicita `test_token=true`; rechaza tokens de producción y no almacena el secreto ni los tokens en el frontend.
- El dueño configura un importe de prueba único para los turnos confirmados; la familia lo ve antes de preparar Checkout. SQL verifica el importe esperado y conserva el importe y la comisión al crear la orden. El porcentaje del marketplace lo configura el operador de plataforma, no la clínica.
- Se emite como máximo una orden de prueba por turno, con identificador ORDTST y vencimiento máximo de 20 minutos. Si se pierde la respuesta al crearla no se reintenta automáticamente; queda para revisión. Se reutiliza el enlace publicado.
- El webhook verifica HMAC, ID de orden de prueba y marca temporal; consulta al proveedor con el token de la clínica y valida vendedor, referencia, moneda, importe, comisión, total pagado, aplicación y estado. El navegador no puede aprobar pagos. Los eventos son idempotentes y preservan el evento más reciente; reembolsos, contracargos o estados inconsistentes requieren revisión. No se envía el perfil clínico al proveedor.
- Por ahora la conexión vence con el token; reconectar el mismo vendedor de prueba. No hay renovación automática, conciliación periódica, reembolsos automáticos ni soporte de cobros reales. Antes de pasar a producción, implementar estas operaciones, control de cancelaciones/pagos vencidos, catálogo de precios y política de cobro obligatoria según clínica, además de pruebas de proveedor con cuentas de prueba.

#### Activar el piloto (solo después de CI y revisión, usando una clínica dedicada)

1. Crear integración de **Checkout Pro / API de Orders / Split 1:1** en Mercado Pago Developers; habilitar OAuth/PKCE. Callback: `https://veterinarias-app.onrender.com/api/payments/mercadopago/callback`. Configurar webhook en modo de prueba, evento Order (Mercado Pago): `https://veterinarias-app.onrender.com/api/payments/mercadopago/webhook` (firma secreta de la integración).
2. Aplicar la migración M11-A después de M10. Generar un proof independiente de al menos 40 caracteres aleatorios y una clave AES aleatoria de 32 bytes en base64. Guardar solo el SHA-256 hexadecimal del proof, el UUID de la clínica de prueba y la comisión acordada (en puntos básicos) en `payment_test_config`. Sin fila no se permite ningún RPC M11. No guardar los secretos en Git o en logs.
3. Configurar en Render: `Payments__Mode=test`, `Payments__TestClinicId`, `Payments__Origin=https://veterinarias-app.onrender.com`, `Payments__ClientId`, `Payments__ClientSecret`, `Payments__WebhookSecret`, `Payments__BackendProof` y `Payments__EncryptionKey`. No existe un modo live. La zona de prueba permanece invisible en cualquier otra clínica.
4. En Agenda, el dueño conecta una cuenta de vendedor de prueba y configura un precio. En otra sesión usar un comprador de prueba, una mascota ficticia y un turno confirmado futuro. Preparar Checkout y pagar según la documentación de pruebas del proveedor; verificar el estado únicamente desde el webhook. Probar rechazo, reintentos, notificación duplicada, firma inválida y cuenta cruzada. No habilitar dinero real.
5. Revisar la configuración de correo, ejecutar el flujo M09-M10 con dos clínicas y documentar los bloqueos de producción.

Referencias oficiales: [Split 1:1](https://www.mercadopago.com.ar/developers/es/docs/split-payments/split-1-1/integration-configuration/integrate-marketplace), [OAuth token](https://www.mercadopago.com.ar/developers/es/reference/authentication/oauth/_oauth_token/post), [webhooks](https://www.mercadopago.com.ar/developers/es/docs/checkout-pro/payment-notifications).


### M12 — Catálogo de tienda por veterinaria

- Dueños y administradores de clínica gestionan productos con nombre, categoría, descripción, precio ARS en centavos, stock manual y publicación. Los productos nuevos son borradores por defecto en la interfaz.
- Clientes registrados en el portal de su clínica consultan únicamente productos publicados; no se exponen cantidades exactas, revisiones internas ni catálogos de otras clínicas. El portal central no permite catálogo de clientes.
- Las tablas tienen RLS y no se acceden directamente desde el cliente. Una RPC verifica usuario activo, dominio, membresía y rol. Ediciones con revisión optimista para evitar pisar cambios simultáneos.
- No se habilita compra, carrito, pago, descuento automático de stock, facturación ni imágenes en esta etapa. El catálogo es informativo. Dejar el piloto M11 inactivo hasta verificar OAuth, firma de Webhook y reparto en ambiente de prueba.
- Aplicar `20261231000500_m12_store_catalog.sql` después de M11. Desplegar frontend/backend juntos y probar con dos clínicas antes de habilitar uso real.

### M13 — Carrito y pedidos para retirar

- El cliente registrado agrega hasta 20 productos distintos (1–99 unidades por línea) en su portal y confirma un pedido para retirar. El carrito se guarda en la pestaña del navegador, separado por usuario y clínica. No hay cobro online ni confirmación de pago.
- La base revalida precio y stock, guarda el precio histórico y descuenta existencias de forma atómica. Un identificador por solicitud permite reintentar sin duplicar un pedido tras una respuesta perdida. Las revisiones del catálogo se incrementan al cambiar el stock.
- El dueño/administrador de cada clínica consulta los pedidos, marca listo para retirar, entregado o cancela antes de la entrega. El cliente puede cancelar un pedido pendiente. Cancelar devuelve el stock una sola vez; si superaría el límite de stock, requiere ajuste administrativo previo. No se revierten pedidos entregados automáticamente.
- Los clientes solo ven su historial en la clínica correspondiente; el personal sin rol de administración no tiene acceso. No hay entrega a domicilio, facturación, automatización de caducidad, reembolsos, pago ni notificaciones. Revisar pedidos pendientes periódicamente para liberar stock.
- Aplicar `20261231000600_m13_store_orders.sql` después de M12 y desplegar ambos servicios juntos. Probar aislamiento, concurrencia y reintentos con datos ficticios; mantener pagos reales deshabilitados.

### M14-A — Piloto real de consultas y planes en borrador
No habilita producción en general. Separado de M11, con una clínica, un comprador autorizado, un vendedor real verificado y una única orden de hasta ARS 1.000. Los tres planes (nombres provisionales Esencial, Profesional y Premium) permiten editar precio mensual, prestaciones y comisión por consultas/productos desde el panel de plataforma; todos siguen desactivados, no se crean suscripciones en Mercado Pago. Los pedidos M13 siguen sin cobro online.

**Activación controlada únicamente tras CI, revisión de seguridad y autorización del operador:**
- Aplicar `20270102000100_m14_live_payments.sql`; no crea ninguna configuración de piloto ni precio activo.
- Registrar un callback OAuth adicional `https://veterinarias-app.onrender.com/api/live-payments/mercadopago/callback` y configurar evento Order de **producción** en `https://veterinarias-app.onrender.com/api/live-payments/mercadopago/webhook`. Mantener las URLs de sandbox sin cambios.
- Insertar solo mediante operador SQL una fila en `payment_live_config`: clinic_id de la clínica dedicada, buyer_id del usuario autorizado, expected_seller del vendedor real verificado, proof_hash SHA256 hexadecimal del proof nuevo y fee_bps acordado (500 = 5% en el piloto). No copiar secretos a Git. No modificar esta fila tras crear un cobro; el piloto no admite reset.
- Render requiere `LivePayments__Mode=live-pilot`, `LivePayments__PilotClinicId`, `LivePayments__ExpectedSellerId`, `LivePayments__Origin`, `LivePayments__ClientId`, `LivePayments__ClientSecret`, `LivePayments__WebhookSecret`, `LivePayments__BackendProof` (aleatorio, 40–128 caracteres) y `LivePayments__EncryptionKey` (base64 de 32 bytes aleatorios). Mantener variables independientes del sandbox. Sin configuración no se crea ningún cobro.
- Conectar el vendedor real como dueño, guardar importe y preparar un turno futuro con el comprador autorizado. El comprador confirma explícitamente que es dinero real, abre el checkout y paga personalmente. Verificar por API, webhook y liquidación en las dos cuentas. La orden es única e inmutable; si falla la creación, no reintentar automáticamente. Una cita con pago real pendiente o aprobado no se puede cancelar sin conciliación.
- Antes de abrir a clientes: verificar compatibilidad del ID de orden de producción, rotación/renovación OAuth, cancelaciones/reembolsos, reintentos seguros, conciliación programada y política de cobro. Integrar tienda con el total congelado de M13 y comisiones del plan contratado, y suscripciones usando credenciales de plataforma, estados y cobros recurrentes verificados. Los planes no implican una suscripción activa.

Documentación: [Orders Checkout Pro](https://www.mercadopago.com.ar/developers/es/docs/checkout-pro-orders/create-order), [Suscripciones con plan](https://www.mercadopago.com.ar/developers/es/docs/subscriptions/integration-configuration/subscription-associated-plan).
