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
5. Para probar un vencimiento, creá otra solicitud y usá **Simular vencimiento** antes de confirmar o verificar el pago. La solicitud queda en el historial y el horario vuelve a estar disponible si todavía es futuro. También podés reducir los plazos en **Configurar plazos (demo)** y esperar a que se cumplan.

## Alcance de la demo

- Los horarios puntuales duran 30 minutos y se muestran en la hora local del dispositivo. El frontend comprueba el cruce entre turnos del mismo veterinario para cualquier modalidad.
- El plazo de atención se inicia al solicitar. Enviar el link lo reemplaza por el plazo de pago. Ambos se acortan si el horario empieza antes. Un pago verificado detiene el vencimiento. La seña se conserva con el importe aceptado en la solicitud.
- Se simulan publicación, reservas, vencimiento, envío del link y verificación de pago. **Pagar seña** abre una pantalla local de prueba y no envía dinero ni navega a un proveedor externo.
- Quedan para el backend los datos persistentes de clínicas, veterinarios, mascotas y horarios, los permisos por paciente y clínica, el bloqueo atómico frente a solicitudes simultáneas, los vencimientos del servidor y la integración con el proveedor de pagos. El modo real mantiene la autenticación existente.

## Alta y asignación de una veterinaria

1. Entrá como **Administrador** y abrí **Veterinarias → Agregar veterinaria**.
2. Guardá **Clínica Los Álamos** con una dirección y un teléfono o correo ficticio. La fila indica **Sin operador asignado**.
3. En **Usuarios → Crear operador**, ingresá un nombre y un correo ficticio. Podés dejar la veterinaria sin elegir. El correo se compara sin distinguir mayúsculas.
4. Volvé a la ficha de la veterinaria y elegí **Asignar operador**, seleccioná el operador recién creado y guardá. La asignación aparece en Veterinarias y Usuarios.
5. Para verla desde el panel público en la misma pestaña, asigná la clínica al **Operador de la demo**, usá **Cambiar perfil → Soy operador** y elegí la clínica en **Mi veterinaria**.

La demo comparte el listado y las asignaciones entre perfiles de la misma pestaña. Al recargar, vuelve a las clínicas y cuentas ficticias iniciales. El operador habitual conserva el acceso a las dos clínicas que traen horarios de ejemplo. Una clínica nueva empieza sin profesionales ni horarios. El alta, el catálogo de operadores y las asignaciones requieren API y persistencia antes de habilitarse para cuentas reales.

## Bajas y cancelación

- En **Mis mascotas**, **Veterinarias**, **Usuarios**, **Equipo** y la agenda del operador, las bajas requieren confirmar el registro por nombre. Para eliminar una clínica o una cuenta de operador, primero quitá su asignación desde la ficha de la clínica. Elegí **Sin operador asignado** y guardá.
- Las mascotas, clínicas y profesionales con turnos activos se pueden eliminar cuando sus turnos se completan o se cancelan. Para cancelar, usá **Cancelar turno** en Solicitudes pendientes o en la agenda de la clínica. Al cancelar, el turno se conserva en el historial y el horario vuelve a estar disponible si sigue publicado y es futuro. Podés eliminar el horario disponible desde la agenda.
- Las bajas y la cancelación se simulan en memoria. Los pagos simulados no generan cobros ni reembolsos.

## Configuración desde Operador

1. Abrí **Mi veterinaria**, elegí la clínica asignada y guardá la **Seña mínima para turnos**. El valor 0 se muestra como **Sin seña**. Las solicitudes existentes conservan su importe.
2. En **Equipo**, usá **Agregar veterinario** y elegí presencial, virtual o ambas modalidades. Podés editar el nombre y la modalidad del profesional desde su fila.
3. En **Mis turnos → Publicar horarios**, elegí ese profesional. El formulario solo ofrece sus modalidades habilitadas. Publicá un horario virtual futuro.
4. Usá **Cambiar perfil** en la misma pestaña. Como **Paciente**, elegí **Solicitar turno → Virtual**, seleccioná al profesional por nombre y elegí su horario. El resumen muestra la seña vigente de esa clínica.

La seña y el equipo también quedan en memoria y se reinician al recargar. Si deshabilitás una modalidad, se retiran sus horarios futuros. Las reservas y los turnos confirmados se conservan y siguen ocupando su horario. Si volvés a habilitar la modalidad, podés publicar horarios nuevos. La gestión de profesionales, sus modalidades y la configuración de clínicas todavía requiere backend para funcionar con datos reales.
