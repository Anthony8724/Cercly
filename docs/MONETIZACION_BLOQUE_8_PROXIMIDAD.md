# Bloque 8 · Proximidad gratuita

Base `d751ec8c035313011803bfb7a83abdecf4032cb4`. Rama `feat/monetizacion-planes-derechos`. La validación física restante del Bloque 6.1 continúa aplazada por decisión del titular.

## Auditoría y recuperación

| Origen | Hallazgo y cambio |
| --- | --- |
| Radar Flutter | Se conservan `RadarCerclyPanel`, el muestreo cada tres minutos con Mapa visible, `GeolocatorUbicacionService`, avisos locales, ajustes e historial por cuenta. La consulta usa PostGIS y aplica elegibilidad e intereses en el servidor. |
| Geofencing nativo | `feat/geofencing-staging-0.1.9` termina en `2326ee8`. La rama `candidate/production-geofencing-private` contiene `b040c76`. Se recuperan registro GMS, receptores de transición y restauración, retirada de zonas, custodia cifrada del JWT y apertura. La lectura anónima previa del receptor se sustituye por reserva y preautorización autenticadas. El camino Staging legado carecía de esa autorización y queda cerrado en esta rama. |
| FCM histórico | Se conservan FID, retirada de sesiones y guardas por generación de la instalación. El emisor Git tiene `senderEnabled=false`. La auditoría del 25/11/2026 documentó que la función alojada v2 figuraba `ACTIVE` y `verify_jwt=true`, sin esa barrera. La observación es histórica. Se revisó esa evidencia y se modificaron solo los RPC locales. |

[Controlador Radar](../lib/features/notificaciones/controllers/monitor_proximidad_controller.dart) · [Receptor Kotlin](../android/app/src/productionCandidate/kotlin/com/cercly/cercly/proximity/ProductionGeofencing.kt) · [Auditoría del emisor alojado](MONETIZACION_BLOQUES_1_2.md#emisor-fcm)

## Arquitectura

**Radar visible.** Mapa activo y app en primer plano → permiso y muestra reciente → `proximidad_candidatas` → lista de ofertas cercanas → permiso y consentimiento de aviso → reserva → preautorización → aviso local. Apagar los avisos conserva el Radar visual. El cambio de sesión o de pantalla invalida una evaluación pendiente.

**Segundo plano.** Consentimiento específico → ubicación precisa, notificaciones y permiso de segundo plano → hasta 20 zonas registradas desde primer plano → evento ENTER de Google Play Services → validación monotónica de la muestra → reserva → preautorización → aviso local. EXIT no avisa. Se procesa un candidato por transición para limitar el tiempo de trabajo del receptor. Tras reinicio o sustitución del paquete se intentan restaurar las zonas vigentes si la sesión, permisos y consentimiento siguen activos. Cuando vence el JWT, hay que volver a abrir Cercly para renovarlo. El receptor conserva un JWT corto en Android Keystore y no ejecuta un servicio permanente de ubicación.

**Precisión.** Se usa el menor radio entre la oferta, la configuración del usuario y el máximo de 1.500 m para el aviso. El mínimo de geocerca es 100 m y la referencia de campo es 150 m. Se exige muestra de hasta dos minutos, precisión positiva de hasta 100 m y distancia más incertidumbre dentro del radio. El servidor aplica también un máximo de incertidumbre equivalente a la mitad del radio de la oferta. Android puede retrasar o perder transiciones. [Geofencing API](https://developer.android.com/develop/sensors-and-location/location/geofencing)

## Seguridad, frecuencia y entornos

- Candidatos, reserva, preautorización y apertura aplican vigencia, publicación, retiradas UGC, bloqueos en ambos sentidos y categorías elegidas. La comprobación excluye las excepciones administrativas del catálogo normal. La preautorización usa la sesión original, dura como máximo 25 segundos y se consume una sola vez. La app vuelve a comprobar permisos antes de mostrar el aviso y comprueba la promoción al tocarlo.
- Radar, geofencing y FCM de proximidad comparten la reserva por cuenta. Se conserva una reserva por promoción, 15 minutos entre avisos, cuatro horas por establecimiento y 3, 6 o 10 por cada 24 horas según preferencia. También se respeta el descanso. Una respuesta incierta no permite duplicar el aviso. La reserva guarda un umbral de radio derivado y la huella de la ubicación pública del negocio para detectar cambios, sin almacenar las coordenadas del usuario.
- El Sistema A usa `push_preferences` y `promotion_push_reservations`. El Sistema B mantiene su esquema, consentimiento, historial y límites independientes. A funciona con negocio gratuito, Premium, derecho vencido o patrocinio cancelado. B no recibe coordenadas de proximidad.
- La migración deja los tres interruptores SQL apagados. Segundo plano requiere `CERCLY_ANDROID_LOCAL_QA=true`, `CERCLY_ANDROID_PROXIMITY_QA=true`, Android debug, URL `http://127.0.0.1:54321` y clave publicable local. La superposición QA añade los receptores y permisos de segundo plano. El manifiesto público deja los receptores deshabilitados. Firebase permanece inactivo.
- Persiste una ventana entre la preautorización y la presentación del aviso por Android. Revalidar al abrir protege frente a una retirada posterior. El tráfico de ubicación es transitorio y se limita a la consulta o reserva. Las zonas persistidas pertenecen a establecimientos públicos.

[Migración de proximidad](../supabase/migrations/20261126024942_proximidad_validacion_entrega.sql) · [Manifiesto QA](../android/app/src/localProximityQa/AndroidManifest.xml)

## Permisos y Google Play · Consulta 25–26/11/2026

1. Solicitar los permisos en contexto, con aproximada disponible para los usos que la admitan. Si se necesita precisa, Android 12+ requiere solicitar `ACCESS_FINE_LOCATION` y `ACCESS_COARSE_LOCATION` juntas. En esta función, una muestra aproximada no activa avisos. Geofencing de fondo requiere `ACCESS_BACKGROUND_LOCATION` desde API 29 y en Android 11+ se concede por separado en Ajustes. Desde API 33, `POST_NOTIFICATIONS` tiene su propio permiso. El MVP no añade un servicio de ubicación en primer plano. [Permisos en ejecución](https://developer.android.com/develop/sensors-and-location/location/permissions/runtime) · [Segundo plano](https://developer.android.com/develop/sensors-and-location/location/background) · [Notificaciones](https://developer.android.com/develop/ui/views/notifications/notification-permission) · [Restricciones de servicios](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)
2. Para revisión, preparar declaración destacada que explique el uso de ubicación cuando Cercly no está en uso, política de privacidad accesible, formulario, video, acceso a revisión y actualización de Seguridad de los datos. Hay que justificar que el beneficio de proximidad es esencial y requiere segundo plano. La gratuidad de una oferta no garantiza aprobación de un caso relacionado con promociones. [Requisitos de Play para ubicación de fondo](https://support.google.com/googleplay/android-developer/answer/9799150)
3. La declaración de ubicación precisa comienza en noviembre de 2026. La fecha oficial de cumplimiento es **27 de enero de 2027**. Para apps que apuntan a API 37+, el botón de ubicación se exige cuando el acceso es puntual o infrecuente. Documentar por qué aproximada y el botón serían insuficientes para el Radar activo. Revisar por separado los demás usos puntuales antes de elevar el target. [Alcance mínimo y botón de ubicación](https://support.google.com/googleplay/android-developer/answer/17033915)

## Repetición en Android físico

1. Sigue la preparación local del [Bloque 6.1](MONETIZACION_BLOQUE_6_1_ANDROID.md) y aplica la migración solo al Supabase desechable. Guarda su estado y las credenciales de prueba en archivos privados. Genera una ficha nueva para cada ensayo del arnés HTTP.
2. Autoriza la depuración USB. Usa modo avión con Wi-Fi apagado para la prueba inicial. Para el ensayo de GMS que necesite Wi-Fi o señal real, conserva el backend en loopback y controla el tráfico del dispositivo. Crea una oferta sintética con un establecimiento ubicado en el recorrido de pruebas de la base local. La ficha HTTP de ejemplo usa `0,0`.
3. En el JSON de compilación usa `SUPABASE_URL=http://127.0.0.1:54321`, la clave publicable local, `CERCLY_ANDROID_LOCAL_QA=true` y `CERCLY_ANDROID_PROXIMITY_QA=true`. Mantén las banderas FCM y de difusión comercial apagadas.
4. Antes del ensayo físico activa solo Radar y geofencing en el contenedor aislado. En **Configuración → Alertas de proximidad**, prueba aproximada, precisa, notificaciones, consentimiento y luego permiso de fondo. Abre Mapa e inicia Radar. Comprueba que al salir del mapa se detiene el Radar y que la geocerca consentida sigue gestionada por Android. Prueba entradas y salidas, dos dispositivos, cambio de cuenta, reinicio, revocación, bloqueo, retirada y apertura del aviso. Para perder y recuperar la red de la app, quita y reinstala el reverse. Restaura los interruptores y retira el reverse al terminar.

```bash
adb devices -l
adb -s "$SERIAL" reverse tcp:54321 tcp:54321
flutter run --debug -d "$SERIAL" --dart-define-from-file=/tmp/cercly-b8-defines.json
node scripts/test_cercly_monetizacion_integral_local.mjs "$ESTADO" --preparar-android "$FICHA"
node scripts/test_cercly_proximidad_local.mjs "$ESTADO" "$FICHA"
```

El comando para el ensayo físico, únicamente en el contenedor aislado, es el siguiente. Al cerrar se ejecuta la misma consulta con ambos valores en `false`.

```bash
podman exec supabase_db_cercly_b6_aislado psql -X -U postgres -d postgres -v ON_ERROR_STOP=1 \
  -c 'update cercly_notification_private.proximidad_controles set radar=true, geofencing=true, fcm=false'
```

## Evidencia de esta ejecución

- **PostgreSQL local.** 1.064 aserciones aprobadas, de las cuales 42 cubren proximidad. Pasaron las regresiones de concurrencia de compras y patrocinios y los 23 escenarios de Play simulado. El ensayo Play de reembolso habilitó geofencing solo en su base sintética para verificar la independencia del derecho.
- **HTTP con Auth y PostgREST locales.** Radar y geofencing concurrentes obtuvieron un solo recibo. Dos solicitudes de preautorización obtuvieron una sola autorización. Otra cuenta y otra sesión recibieron rechazo. El bloqueo impidió la apertura y la baja eliminó las reservas nuevas, con difusión comercial apagada.
- **Flutter.** 511 pruebas aprobadas, 22 omitidas y análisis sin incidencias. Se comprobaron la ubicación aproximada y su revocación durante la entrega, la retirada entre reserva y aviso, el cambio de sesión y la recuperación de conexión con dobles controlados.
- **Android JVM.** 33 pruebas Kotlin aprobadas. Gradle fusionó ambos manifiestos. QA incluyó permiso de segundo plano y arranque con receptores no exportados. El manifiesto normal dejó los receptores desactivados y excluyó ambos permisos.
- **FCM simulado.** Se ejecutaron seis pruebas del flujo histórico de proximidad y seis del adaptador comercial. La candidata conserva su commit `07ec95865d1506d1d475931b45c2823ce6390898` y SHA-256 del AAB `8a0ae136227958ccc44ab9741adc21976e5f645b5e6ea62b3f73f26bb0c6c0c3`.

## Pendientes de publicación

ADB carecía de dispositivos durante esta ejecución. Quedan pendientes Geofencing API en dispositivo, restablecimiento tras reinicio, permisos de Android, consumo de batería, latencia real y apertura desde el aviso. Antes de publicar queda pendiente la revisión autorizada del emisor alojado y la aprobación de permisos y declaraciones. El siguiente paso recomendado es una validación conjunta por USB con el recorrido aplazado del Bloque 6.1.
