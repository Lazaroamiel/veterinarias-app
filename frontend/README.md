# Probar el flujo de turnos de Vetra

Ejecutá el frontend con `NEXT_PUBLIC_DEMO_ONLY=true`. Usá estos comandos en PowerShell desde `frontend`.

```powershell
npm ci
$env:NEXT_PUBLIC_DEMO_ONLY = 'true'
npm run dev
```

Usá **Cambiar perfil** en la misma pestaña. Los perfiles comparten las mascotas, los horarios, las solicitudes y la configuración en memoria. Una recarga reinicia la demo.

## Recorrido con y sin seña

1. Entrá como Operador y abrí **Mis turnos → Publicar horarios**. Elegí **Veterinaria Vetra** (seña de $4500) o **Veterinaria del Parque** (sin seña). Publicá un horario futuro. También hay horarios de ejemplo al día siguiente para ambas clínicas.
2. Como Paciente, agregá una mascota en **Mis mascotas**. En **Mis turnos → Solicitar turno**, elegí la modalidad, el veterinario y un horario verde. Revisá el importe y enviá la solicitud. El horario pasa a reservado y queda deshabilitado para nuevas solicitudes.
3. Como Operador, volvés a la misma clínica en **Mis turnos → Solicitudes pendientes**. Sin seña, usá **Confirmar turno** directamente. Con seña, escribí un link de prueba como `https://example.com/pago-demo` y elegí **Enviar link de demo**.
4. Para el caso con seña, como Paciente abrí el turno, elegí **Pagar seña → Simular pago** y volvé como Operador para **Verificar pago de demo → Confirmar turno**. Al regresar al Paciente, el turno muestra **Confirmado** con la tilde.
5. Para probar un vencimiento, creá otra solicitud y usá **Simular vencimiento** antes de confirmar o verificar el pago. La solicitud queda en el historial y el horario vuelve a estar disponible si todavía es futuro. También podés reducir los plazos en **Configurar seña y plazos (demo)** y esperar a que se cumplan.

## Alcance de la demo

- Los horarios puntuales duran 30 minutos y se muestran en la hora local del dispositivo. El frontend comprueba el cruce entre turnos del mismo veterinario para cualquier modalidad.
- El plazo de atención se inicia al solicitar. Enviar el link lo reemplaza por el plazo de pago. Ambos se acortan si el horario empieza antes. Un pago verificado detiene el vencimiento. La seña se conserva con el importe aceptado en la solicitud.
- Se simulan publicación, reservas, vencimiento, envío del link y verificación de pago. **Pagar seña** abre una pantalla local de prueba y no envía dinero ni navega a un proveedor externo.
- Quedan para el backend los datos persistentes de clínicas, veterinarios, mascotas y horarios, los permisos por paciente y clínica, el bloqueo atómico frente a solicitudes simultáneas, los vencimientos del servidor y la integración con el proveedor de pagos. El modo real mantiene la autenticación existente.
