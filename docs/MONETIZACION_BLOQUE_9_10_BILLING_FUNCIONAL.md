# Bloque 9.10. Cercly funcional con Google Play Billing

## Base y compatibilidad

La rama `feat/monetizacion-planes-derechos` partió de `12e49873bf11826cabb5a5e541d95fd0e31dd9f0`. El código que generó Alpha 1.0.1 (28), `37d3da569f563e1174259f67de4d385210e71716`, es la referencia funcional. La integración previa `ec8c04492570c038c1d5be083f661e7755bb2f56` conserva la pantalla, el servicio de estadísticas y la migración `20261125180000_admin_usuarios_activos_detalle.sql`. La comparación con el árbol Alpha muestra un único cambio anterior en el directorio de administración. Su diálogo de moderación queda en el navegador del modo mediante `useRootNavigator: false`. El Bloque 9.10 deja intactos esos archivos y el historial de los Bloques 1–9.7.

| Área | Comportamiento del perfil funcional |
| --- | --- |
| Usuario | Mantiene Explorar, Mapa, búsqueda por distancia, detalles, rutas, fotos, promociones orgánicas y Mi cuenta. |
| Propietario | Usa **Mi negocio**, como Alpha. Incluye gestión ordinaria de establecimientos, horarios, fotos, solicitudes y promociones orgánicas. El panel comercial queda fuera del recorrido. |
| Administrador | Mantiene el panel, los seis indicadores, la paginación, las consultas por lotes, el detalle que se cierra al revocarse permisos y la moderación UGC. El modo exige las capacidades vigentes del servidor. |
| Autenticación | Conserva Auth, el esquema `com.cercly.cercly://auth-callback`, el almacén seguro de sesión, la recuperación de cuenta y las comprobaciones de identidad y rol. Mantener las mismas opciones de proveedores de Alpha al configurar el release real. |
| Radar gratuito | Mantiene el Radar visible y su consulta de promociones orgánicas de Alpha. Las preferencias específicas del Radar permanecen locales en este perfil. Se vuelve a comprobar la promoción y su elegibilidad pública cuando se abre el aviso. |
| Billing y difusión | El SDK y el permiso están presentes. Quedan fuera del recorrido el catálogo comercial, el inicio de compras, la concesión de beneficios, el carrusel patrocinado, la difusión FCM y el geofencing público. |
| Identificación visual | La app funcional muestra **PRUEBA INTERNA**. |

## Perfil y destinos

`CERCLY_ANDROID_BILLING_FUNCTIONAL=true` selecciona `lib/main.dart` en Android release, con paquete `com.cercly.cercly` y versión provisional `1.0.3 (30)`. Gradle fija `com.android.billingclient:billing:9.1.0`, exige el certificado de carga **Cercly Upload** para empaquetar y verifica la configuración pública permitida. El SDK está en los binarios compilados y el puente nativo de compras queda fuera de este perfil. Dart comprueba el perfil antes de abrir una sesión de Supabase.

El perfil funcional necesita las operaciones ordinarias de Alpha contra `https://aimubazregckmjchnszf.supabase.co`. Usa la clave publicable de ese proyecto y deja la autenticación efectiva, los permisos y RLS a cargo del servidor. `AlphaSupabaseClient` valida destino HTTPS, método y ruta, y desactiva redirecciones. La lista incluye Auth, REST para las tablas ordinarias, las RPC de Alpha, las funciones `calcular-ruta` y `eliminar-cuenta`, y los dos buckets de imágenes usados por Alpha. Las imágenes con autorización temporal de Storage, la suscripción existente de establecimientos por Realtime, la autenticación OAuth en navegador, el mapa OpenStreetMap y los enlaces legales conservan sus recorridos de Alpha. El endpoint de Staging, las RPC comerciales, Developer API, RTDN y las operaciones de registro o envío FCM quedan fuera de la configuración y del flujo operativo. No se necesita aplicar migraciones ni disponer del backend aislado de compras para este perfil.

La lista de rutas es una barrera adicional del cliente. Las operaciones de escritura que existían en Alpha, por ejemplo editar un local o moderar una denuncia, seguirían actuando sobre datos reales si se usaran en una futura instalación. En la primera comprobación interna con la cuenta del titular, verificar las funciones mediante lecturas y reservar las pruebas de escritura para un entorno local sintético. En el Bloque 9.10 las pruebas usan dobles y PostgreSQL local.

## Reproducción de las comprobaciones locales

```bash
flutter analyze --no-pub
flutter test --no-pub
flutter test --no-pub --dart-define=CERCLY_ANDROID_BILLING_FUNCTIONAL=true test/billing_functional_profile_test.dart
python3 scripts/test_android_billing_perfiles.py /tmp/cercly-b910-android
python3 scripts/test_supabase_security_local.py --evidence-dir /tmp/cercly-b910-postgres
```

El arnés Android valida los manifiestos fusionados y los binarios intermedios Dart AOT y DEX de R8 sin empaquetar ni firmar un AAB. La configuración sintética de estas tareas permite examinar el resultado de compilación. Las dos pruebas del modo funcional se ejecutan con su bandera y se omiten en la suite general.

| Validación | Resultado |
| --- | --- |
| Flutter | Análisis limpio. 545 pruebas aprobadas, 25 omitidas y cero fallos en la suite general. Las 2 pruebas específicas del perfil aprobaron al ejecutarse con la bandera. |
| Android | 49 comprobaciones Gradle aprobadas, 15 del perfil funcional. Manifiesto fusionado con `com.cercly.cercly`, `1.0.3 (30)` y permiso `com.android.vending.BILLING`. R8 conservó el SDK 9.1.0 y excluyó el puente de compras de Cercly. La barrera de firma rechazó la ausencia de configuración. |
| JVM | 33 pruebas debug y 2 release de los perfiles previos, sin fallos. |
| PostgreSQL | 1.082 aserciones aprobadas, incluidas las 7 de autorización y paginación administrativa. Dos comprobaciones adicionales de concurrencia aprobaron. |
| Adaptador Play | 23 escenarios con proveedor simulado y PostgreSQL local aprobados. |

Evidencia de esta ejecución en `/tmp/cercly-b910-gradle-todos`, `/tmp/cercly-b910-sql`, `/tmp/cercly-b910-analyze.log`, `/tmp/cercly-b910-flutter.log` y `/tmp/cercly-b910-profile-flutter.log`. La prueba HTTP dedicada del panel, el recorrido sobre un Android real y el reconocimiento de Google Play siguen pendientes para el candidato 30. Las copias locales de los AAB 27, 28 y 29 conservaron sus huellas SHA-256 registradas.

## Condiciones para generar y distribuir

1. Revisar en Console el explorador de paquetes, los borradores de todos los segmentos, los artefactos retenidos y los cambios pendientes. El código 30 es candidato hasta esa comprobación. Mantener el borrador 29 y Alpha 28 en sus estados actuales. [Explorador de app bundles](https://support.google.com/googleplay/android-developer/answer/9844279)
2. Con autorización separada para generar, usar el archivo local con la URL, la clave publicable y las opciones Auth de Alpha, junto con el mecanismo local de firma. El certificado de carga esperado tiene SHA-256 `F0:49:86:57:B1:F4:C7:B7:4C:9F:88:9F:44:B7:2A:57:60:98:8F:BD:64:0A:94:D1:D9:A1:E2:F1:C4:85:66:D5`. Después del empaquetado quedan la inspección del manifiesto final, los permisos, la firma, las rutas permitidas y la huella del archivo. [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)
3. Antes de autorizar la Prueba interna, revisar si la cuenta del titular está inscrita en Alpha y acreditar la continuidad de quien se quedará allí. Cuando aplique el requisito de acceso a Producción, comprobar al menos 12 inscritos durante 14 días continuos sin contar al titular. Google indica que una cuenta inscrita en Prueba interna pierde acceso a las pruebas abiertas y cerradas hasta salir del segmento interno. La misma aplicación instalada con un `versionCode` superior también puede impedir volver directamente a la 28. Usar únicamente la cuenta del titular y un Android dedicado, con autorización de distribución aparte. [Segmentos de prueba](https://support.google.com/googleplay/android-developer/answer/9845334) · [Requisitos de acceso a Producción](https://support.google.com/googleplay/android-developer/answer/14151465)
4. Evaluar la pantalla **Productos únicos** únicamente tras el lanzamiento interno que se autorice por separado. El titular observó que el borrador 29 no habilitó el catálogo. La ayuda de Google pide una app con el permiso `com.android.vending.BILLING` y el resultado de esta futura versión queda por comprobar. La creación de productos y las pruebas de compras requieren autorización y configuración independientes. [Requisito de facturación](https://support.google.com/googleplay/android-developer/answer/1153481) · [Billing Library](https://developer.android.com/google/play/billing/release-notes)
