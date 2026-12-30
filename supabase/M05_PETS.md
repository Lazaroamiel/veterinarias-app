# M05 · Mascotas y pacientes

La mascota es una ficha familiar perteneciente a su titular de Auth (no a una clínica). Se registra con nombre, especie, raza opcional, edad declarada (meses/años) e indicador de enfermedades preexistentes. La edad es la declarada; no se calcula automáticamente. Las fotos privadas y la historia clínica/vacunas se implementarán después, sin URLs públicas ni archivos locales ficticios.

La clínica sólo ve una ficha si el titular comparte explícitamente el animal y es cliente activo de esa clínica. El titular puede revocar la vinculación y conservar su perfil. No se vinculan mascotas automáticamente al registrarse ni se permite asociar a una cuenta ajena. Los permisos de clínica vienen de M03, no del rol global ni de parámetros manipulables. El personal autorizado puede leer los pacientes de su clínica, no modificar la ficha familiar. Recepción y manager no reciben el indicador de salud; propietario de clínica, veterinario y operador sí. El superadmin no tiene acceso clínico global por defecto. Suspensión, revocación de membresía e inhabilitación de cuenta quitan acceso; el archivo de una mascota es lógico, no destruye datos. Los registros clínicos futuros serán propios de cada clínica; deberán tener su propia autorización, conservación y auditoría, y no depender solamente de este enlace.

## API REST

Todas las rutas requieren Bearer token y una cuenta activa con correo confirmado. IDs UUID. Sin claves privadas adicionales.

| Método | Ruta | Resultado |
|---|---|---|
| GET | /api/pets?limit=20&offset=0 | 200, página de mascotas activas del usuario |
| POST | /api/pets | 201, mascota |
| GET | /api/pets/{petId} | 200, mascota propia activa |
| PUT | /api/pets/{petId} | 200, mascota actualizada |
| DELETE | /api/pets/{petId} | 204, archivo lógico |
| PUT | /api/pets/{petId}/clinics/{clinicId} | 200, mascota con vínculo activo |
| DELETE | /api/pets/{petId}/clinics/{clinicId} | 200, mascota con vínculo revocado |
| GET | /api/clinics/{clinicId}/patients?q=Luna&limit=20&offset=0 | 200, página de mascotas compartidas |
| GET | /api/clinics/{clinicId}/patients/{petId} | 200, ficha de paciente |

POST/PUT: `{"name":"Luna","species":"Perro","breed":"Mestiza","age":4,"ageUnit":"years","preexistingConditions":false}`. Raza opcional. Nombre 100 caracteres, especie 80, raza 100, edad 0–100 años o 0–1200 meses. Usuario/propietario no se recibe como parámetro: se deriva del token. La ficha familiar contiene id, los datos, createdAt, updatedAt y clinics[{clinicId,clinicName,isAvailable}]. La proyección de paciente contiene id, datos básicos, updatedAt y owner{id,email,fullName,phone}, nunca la lista de otras clínicas. Para manager/recepción preexistingConditions=null. Páginas {items,total,limit,offset}, máximo 100 registros por petición. Errores comunes 400, 401, 403, 404, 503.

## Integración web

La demo GitHub Pages continúa sin credenciales y con datos locales. En el portal real, el contexto M03 muestra invitaciones aceptables y membresías: el personal ve Pacientes sólo cuando tiene una membresía de personal; una misma cuenta puede administrar su ficha familiar y trabajar en distintas clínicas. Ingreso como cliente por dominio activo (botón Vincular mi cuenta); después, compartir cada mascota explícitamente. No activar dominios ficticios; el host central no permite enrolamiento arbitrario. No se automatiza correo SMTP ni invitación de clientes por fuera del dominio. Se preserva panel M04.

## Despliegue y pruebas

Aplicar 20261230000500_m05_pets.sql después de M04, una vez. La migración es aditiva. Pruebas `supabase/tests/m05_pets.sql` transaccionales con fixtures revertidos; pruebas API `tests/test_pets.py` con proveedor simulado y navegador `tests/test_pets_frontend.py` con API simulada. Antes del despliegue de producción validar la migración y SQL en Supabase real. No habilitar uso clínico real hasta completar envío, privacidad, almacenamiento, pruebas de extremo a extremo con cuentas verificadas y operación.
