# Bloque 7 · Difusión patrocinada de Cercly

Base `61d740fed1e69edf968dad5992288f8f7a3d81ab`, rama `feat/monetizacion-planes-derechos`. El titular aplazó la validación Android pendiente del Bloque 6.1 para la validación final.

## Auditoría y reutilización de Firebase

| Componente | Hallazgo en la rama |
| --- | --- |
| Flutter y Android | El gateway histórico registra Firebase Installation IDs mediante `register()` y `onRegistered`. Los manifiestos existentes habilitan FID. Su servicio maneja consentimiento para ubicación, permisos, rotación, cambio de usuario, retirada antes del cierre de sesión y revocación. El parser histórico exige `type=promotion` e identificadores de oferta y negocio. |
| Persistencia y emisión gratuita | `public.push_preferences`, `public.fcm_installations`, `public.promotion_push_reservations` y sus funciones contienen radio, ubicación fresca, cupos del radar y deduplicación propios. `fcm_session_guard.mjs` exige la sesión vigente y revalida la reserva antes de enviar. |
| Divergencia histórica | La auditoría del 25/11/2026 registró la función alojada `evaluar-promocion-push` v2 como activa con `verify_jwt=true`, sin la barrera `senderEnabled=false` presente en Git. La evidencia observada entonces fue cero instalaciones activas y cero reservas enviadas en Producción. Esta ejecución usó la evidencia existente y la copia local. |
| Reutilización comercial | Contrato FID y HTTP v1, expedición OAuth de tiempo limitado, verificación de sesión antes de contactar al proveedor y retiro de instalaciones solo si la generación coincide. El motor comercial reutiliza asignaciones, derechos, revisión creativa, autorización y bloqueos UGC. Su cola y sus preferencias tienen persistencia propia. |

[Gateway FCM](../lib/features/notificaciones/push/fcm_messaging_gateway.dart) · [Emisor histórico](../supabase/functions/evaluar-promocion-push/index.ts) · [Auditoría anterior](MONETIZACION_BLOQUES_1_2.md#emisor-fcm) · [Gestión de FID](https://firebase.google.com/docs/cloud-messaging/manage-tokens) · [Contrato HTTP v1](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages)

## Flujo y decisiones

1. El propietario solicita difusión desde **Patrocinios**. El servidor exige autorización comercial, derecho activo, patrocinio publicado y creatividad aprobada. La asignación permite una sola campaña idempotente. El máximo se deriva del catálogo versionado, con 1, 6 y 9 para Impulso, Estándar y Premium respectivamente. La cancelación o el rechazo mantienen la asociación al mismo cupo de difusión para impedir solicitudes repetidas; el cupo de publicación sigue su propio ciclo.
2. El administrador aprueba, rechaza o suspende en **Denuncias y moderación**. Aprobar requiere una sesión reciente y fija el paso de solicitud pendiente a programada. La fecha solicitada usa hora continental de Ecuador. El planificador puede procesar a partir de ese momento y hasta 24 horas después, con tope por oferta y derecho. Una edición que cambia la revisión invalida la campaña anterior.
3. La audiencia se calcula por ciudad y provincia declaradas. La categoría sale del negocio patrocinado. Estándar y Premium pueden pedir adicionalmente `ofertas` o `novedades`. La principal Premium puede ampliar a la ciudad y provincia elegidas por el usuario, aunque sus categorías o etiquetas difieran. Se exige consentimiento explícito, publicidad habilitada, instalación reciente, sesión válida y ausencia de bloqueo. No hay campos GPS ni temas FCM de difusión masiva.
4. El planificador asigna como máximo 500 cuentas por campaña por defecto, en orden reproducible por campaña. El trabajador elige una sola instalación activa, la de vínculo actualizado más reciente. Las horas de descanso iniciales son 20:00–08:00 Ecuador continental. El máximo inicial es una por día y dos en 168 horas. Una aceptación, un contacto en curso o un resultado incierto ocupan la ventana de frecuencia. La tarea excesiva se cancela.
5. `FOR UPDATE SKIP LOCKED` reclama campañas o entregas, y un bloqueo transaccional por cuenta serializa el límite entre campañas. La preparación final revalida consentimiento, sesión, bloqueos, moderación, vigencia y derecho. Una caída antes de esa preparación permite reanudar. Si el trabajador ya habilitó la llamada, el estado pasa a incierto al expirar su arrendamiento y la entrega no se repite. Solo errores transitorios conocidos o fallos anteriores a la petición admiten hasta tres intentos en total, con espera exponencial y `Retry-After`. La unicidad por campaña y cuenta protege aun con dos instalaciones.
6. El adaptador HTTP v1 prepara un mensaje de datos con FID, un recibo opaco y TTL cero. El servidor vuelve a validar el recibo para recuperar la etiqueta **Promoción patrocinada** y el contenido autorizado. La apertura exige recibo previamente resuelto, la misma sesión e instalación y una confirmación de navegación del cliente. Se cuenta solo una. Las pruebas del receptor se hicieron a través de ese contrato HTTP. El manejo nativo de recepción y navegación comercial queda para la validación de publicación. El adaptador real se verificó con respuestas sintéticas. [Duración y aceptación FCM](https://firebase.google.com/docs/cloud-messaging/customize-messages/setting-message-lifespan) · [Errores y reintentos](https://firebase.google.com/docs/cloud-messaging/error-codes)

Los estados de campaña incluyen pendiente, programada, procesando, finalizada, sin audiencia, rechazada, suspendida, cancelada y vencida. Las entregas distinguen aceptada, fallida e incierta. Un resultado aceptado del simulador se etiqueta como tal en el panel. Las aperturas quedan vacías antes de que haya una aceptación y las aceptaciones quedan vacías antes del procesamiento. Los agregados comerciales son independientes de impresiones y aperturas del catálogo.

Los intentos conservan identificador interno, estado y tiempos. `difusion_purgar` elimina entregas por usuario 30 días después del vencimiento y registros de instalación inactivos a los 90 días. El histórico de auditoría y los agregados sin destinatarios se conservan. Los registros vinculados a cuentas tienen eliminación en cascada en Auth. El borrado del consentimiento vacía ciudad e intereses y desautoriza las instalaciones comerciales. En producción habría que configurar la ejecución periódica de mantenimiento y purga.

## Barreras y verificación reproducible

- `CERCLY_DIFUSION_PATROCINADA` es la bandera Flutter, apagada de forma predeterminada. Habilita el panel y las preferencias de prueba. La solicitud desde el panel solo aparece si el servidor declara modo simulado.
- PostgreSQL inicializa el único registro de configuración como `apagado`. Las tablas privadas tienen RLS y carecen de grants al cliente. Los RPC de trabajo requieren `service_role`. Las instalaciones sintéticas con prefijo `qa_` y las reales permanecen separadas.
- La Edge Function está preparada para invocación interna manual o periódica futura. Exige JWT en el gateway, secreto de trabajador y `CERCLY_DIFUSION_MODO=simulado`, y limita su backend a un destino local. El adaptador FCM real no se conecta al handler de este bloque. Las instalaciones de pruebas se vinculan con FIDs sintéticos desde el arnés.

En una copia de Supabase local, usa la guía del [Bloque 6.1](MONETIZACION_BLOQUE_6_1_ANDROID.md) para iniciar la instancia desechable y guardar su estado JSON con permisos privados. Aplica la migración 20261126022222 solo si el esquema comercial de difusión aún no existe en esa copia. Asegura que la configuración comience en `apagado`. El arnés se encarga de cambiar y restaurar el modo de la instancia local.

```bash
ESTADO=/tmp/cercly-b7-local-status.json
node scripts/test_cercly_difusion_local.mjs "$ESTADO"
node supabase/functions/_shared/difusion/transporte.test.mjs
deno run --cached-only --no-lock --allow-read="$ESTADO" --allow-net=127.0.0.1:54321 \
  --allow-env=SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY,CERCLY_DIFUSION_WORKER_SECRET,CERCLY_DIFUSION_MODO \
  scripts/test_cercly_difusion_edge_local.ts "$ESTADO"
python3 scripts/test_supabase_security_local.py --postgres-17-6
flutter test --no-pub --reporter expanded
flutter analyze --no-pub
```

[Esquema y RPC](../supabase/migrations/20261126022222_monetizacion_difusion_patrocinada.sql) · [Trabajador y adaptadores](../supabase/functions/_shared/difusion/) · [Integración HTTP](../scripts/test_cercly_difusion_local.mjs) · [Pruebas SQL](../supabase/tests/monetizacion_difusion_test.sql)

## Resultado de esta ejecución

- PostgreSQL 17.6 aislado pasó 1 022 aserciones, incluidas 38 de difusión, y las pruebas independientes de concurrencia de compras y patrocinios. El adaptador Play ejecutó 23 escenarios simulados. El asesor local no reportó alertas para el esquema o los RPC nuevos al nivel de advertencia.
- El flujo HTTP pasó con Auth y PostgREST locales, dos planificadores y dos trabajadores simultáneos, límites diario y semanal, dos instalaciones, cambio de sesión, recuperación, caducidad, retirada y audiencia vacía. Deno comprobó que el handler rechaza el modo FCM y que el interruptor de la base mantiene inactiva la cola.
- El adaptador comercial pasó seis pruebas con respuestas sintéticas. Los seis casos históricos de lógica FCM y sesión de proximidad pasaron también.
- Flutter cerró con 505 pruebas aprobadas, 22 omitidas y sin incidencias de análisis estático. La candidata conserva el commit `07ec95865d1506d1d475931b45c2823ce6390898` y la huella del AAB del Bloque 6.1.

## Pendientes para validación final

- Completar el recorrido Android aplazado del Bloque 6.1 y validar con una instalación sintética la interfaz de propietario y moderación del Bloque 7.
- Confirmar las condiciones de Google Play antes de aprobar recepción y presentación comercial en Android. Hace falta el vínculo FID de cliente con nueva generación tras volver a autorizar, la comprobación previa a presentar, la confirmación al navegar y un canal comercial separado. La arquitectura de Firebase debe conservar coexistencia con A, incluidos otorgamiento y retirada de permisos sin interrumpir el registro de la otra función.
- Probar credenciales OAuth y mensajería de extremo a extremo en un proyecto Firebase privado expresamente autorizado. Confirmar el comportamiento del gateway Edge y del planificador periódico con una carga representativa. Un cambio de elegibilidad puede coincidir con la frontera entre la última validación y FCM; el recibo opaco y la revalidación en lectura protegen el contenido durante esa carrera. La aceptación por FCM tampoco certifica entrega o visualización.
