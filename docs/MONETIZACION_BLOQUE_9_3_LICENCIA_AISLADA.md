# Bloque 9.3 · Billing interno con un único tester

El código candidato es 29 para `com.cercly.cercly`. La versión activa de Alpha es 1.0.1 (28), según el titular. Se conservan los archivos AAB 27 y 28. El perfil de licencia conserva cerradas las barreras de conexión oficial en Android y en Edge. Esta guía no autoriza generar el AAB definitivo ni cargar un artefacto.

## Android, código y firma

| Configuración | Build type y paquete | Billing y destino |
| --- | --- | --- |
| Normal | `debug`, `profile` o `release`, `com.cercly.cercly` | Sin SDK ni permiso Billing |
| QA sintético | `debug`, `com.cercly.cercly.localqa` | Billing 9.1.0, Supabase en loopback y conexión Play cerrada |
| Licencia APK privado | `debug`, `com.cercly.cercly` | Billing 9.1.0 y permiso `com.android.vending.BILLING`, backend dedicado |
| Licencia track interno | `release`, `com.cercly.cercly` | Billing 9.1.0 y mismo permiso, backend dedicado y firma de carga |

Gradle selecciona perfiles mediante parámetros de compilación y source sets. El proyecto carece de product flavors. El perfil de licencia fuerza HTTPS, limita la API a la referencia dedicada, excluye los receptores Firebase de mensajería y mantiene deshabilitado el geofencing público. La lectura del precio utiliza `formattedPrice` del SDK y la opción se vuelve a consultar antes de iniciar el diálogo.

1. Abrir **Probar y lanzar → Últimos lanzamientos y paquetes → Todas las versiones de la app → Explorador de app bundles**. Revisar artefactos activos, inactivos y retenidos. Revisar borradores de Prueba interna, Alpha, otros tracks y cambios pendientes en **Resumen de publicación**. Confirmar además que ninguna otra compilación que prepara el equipo reservó ese código. Registrar fecha, tracks y código libre. Si 29 está ocupado, elegir un código superior al máximo utilizado o reservado. [Explorador de app bundles](https://support.google.com/googleplay/android-developer/answer/9844279) · [Versionado Android](https://developer.android.com/studio/publish/versioning)
2. En **Integridad de la app → Firma de apps**, comparar **Certificado de la clave de carga** con el SHA-256 de **Cercly Upload** que comparten 27 y 28. Huella local `F0:49:86:57:B1:F4:C7:B7:4C:9F:88:9F:44:B7:2A:57:60:98:8F:BD:64:0A:94:D1:D9:A1:E2:F1:C4:85:66:D5`. Usar `keytool -printcert -jarfile "$AAB"` para el AAB. El certificado de firma de la app corresponde a lo que Play firma para distribuir. Compararlo luego con `apksigner verify --print-certs "$APK_DE_PLAY"` en el APK del dispositivo apropiado. Adjuntar solo las huellas públicas. [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)
3. Preparar la clave de carga en el mecanismo privado del titular. Después de una autorización para generar, verificar el manifiesto del propio AAB, firma, SHA-256, versión, permiso, SDK, bandera de conexión cerrada y endpoint de licencia. La inspección del manifiesto fusionado se puede repetir sin artefacto mediante `python3 scripts/test_android_billing_perfiles.py /ruta/nueva/de/evidencia`.

## Entorno y seguridad del backend

Android consulta el catálogo de Cercly y la preparación del servidor. Play devuelve la oferta localizada. El UID de prueba de Supabase crea una intención de un establecimiento que administra. El dispositivo recupera el token y el contexto opaco. El servidor resuelve el token por Publisher v2 y acepta solo una compra marcada `TEST` con `cercly-licencia`, cantidad uno, producto y comprador vinculados a la intención. PostgreSQL adjudica el derecho una sola vez. El trabajador consume la compra con reintentos. RTDN autenticada solicita una revalidación y la conciliación consulta Voided Purchases. Reembolso, expiración, cancelación y revocación afectan el derecho comercial correspondiente. La promoción orgánica y las alertas gratuitas se rigen por su propia elegibilidad. [Ciclo de compra única](https://developer.android.com/google/play/billing/lifecycle/one-time) · [Publisher v2](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.productsv2)

El servidor valida en frío la coincidencia entre Auth, la URL de ejecución de Edge, la conexión directa a PostgreSQL y la referencia autorizada. Comprueba la clave publicable de Auth contra el catálogo que Supabase inyecta en Edge. Publisher y el emisor de Pub/Sub usan identidades distintas del proyecto Cloud de licencia. La audiencia OIDC es la ruta RTDN exacta de ese Edge. Después de autenticar al único usuario QA, `/estado` exige un LOGIN PostgreSQL que pueda ejecutar la puerta sin acceso directo a las tablas protegidas. Con la conexión oficial autorizada, exige también que Google acepte el par de credencial e identidad mediante OAuth. Un error mantiene el perfil indisponible. La concesión de permisos en Play Console se valida luego con Publisher en la prueba oficial. [Variables de Supabase Edge](https://supabase.com/docs/guides/functions/secrets) · [Conexión directa](https://supabase.com/docs/guides/database/connecting-to-postgres)

### Variables del perfil Android

| Variable | Uso |
| --- | --- |
| `CERCLY_ANDROID_BILLING_LICENSE_QA=true` | Perfil de licencia |
| `CERCLY_ANDROID_BILLING_LICENSE_RELEASE=true` | Selecciona release para el futuro AAB interno. Para APK debug se omite |
| `CERCLY_ANDROID_BILLING_LICENSE_PROJECT_REF` | Referencia pública del proyecto dedicado |
| `CERCLY_ANDROID_BILLING_LICENSE_VERSION_CODE` | Código reservado, idéntico a `--build-number` |
| `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | URL HTTPS canónica y clave publicable de ese proyecto |

### Variables de Edge

| Clasificación | Variables y validaciones |
| --- | --- |
| Inyectadas por Supabase | `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEYS`. La segunda es el mapa JSON de las claves publicables del despliegue |
| Configuración y datos operativos | `CERCLY_PLAY_MODO=licencia`, `CERCLY_PLAY_LICENSE_PROJECT_REF`, `CERCLY_PLAY_AUTH_URL`, `CERCLY_PLAY_AUTH_PUBLICABLE`. `CERCLY_PLAY_TESTERS_SUPABASE` debe contener un único UUID de Auth y se guarda en configuración privada |
| Identidades y destino | `CERCLY_PLAY_GOOGLE_PROJECT_ID`, `CERCLY_PLAY_GOOGLE_SA`, `CERCLY_PLAY_PUBSUB_SA`, `CERCLY_PLAY_PUBSUB_SUB`, `CERCLY_PLAY_PUBSUB_SUBSCRIPTION`, `CERCLY_PLAY_PUBSUB_AUDIENCE`. La suscripción usa el nombre completo en el proyecto Cloud autorizado. La audiencia termina en `/functions/v1/play-billing/rtdn` |
| Secretos | `CERCLY_PLAY_WORKER_DB_URL` con contraseña del LOGIN `cercly_play_license_login`, destino `db.<ref>.supabase.co:5432/postgres` y verificación TLS completa. `CERCLY_PLAY_CUSTODIA_BASE64` son 32 bytes aleatorios en Base64 canónica. `CERCLY_PLAY_WORKER_SECRET` usa 43–128 caracteres Base64URL sin relleno. `CERCLY_PLAY_GOOGLE_PEM` es la clave privada de Publisher para el adaptador actual |

### Configuración futura, en orden

1. Tras la autorización, crear un proyecto Supabase dedicado. Aplicar las migraciones de la rama exclusivamente allí, incluidas las estadísticas de Alpha. Cerrar registro público y proveedores externos. Crear un único usuario Auth de prueba mediante administración, establecimientos y permisos sintéticos. Conservar RLS y limitar la custodia de tokens a la base y al entorno Edge.
2. Aprovisionar el LOGIN de PostgreSQL sin privilegios administrativos y con herencia de `cercly_play_worker`. Confirmar un certificado TLS válido y conectividad directa desde Edge. El proyecto no debe depender de variables, claves ni datos de Producción o Staging.
3. Habilitar **Google Play Android Developer API** en un proyecto Cloud de licencia. Crear una cuenta de servicio para Publisher e invitarla desde **Usuarios y permisos** limitada a Cercly con los permisos de lectura de datos financieros y gestión de pedidos que documenta Google. Usar el scope `androidpublisher`. Conservar secretos únicamente en el gestor del entorno. Si se exige identidad sin llave, adaptar y validar el puerto de identidad antes de activarlo. [Developer API](https://developers.google.com/android-publisher/getting_started)
4. Crear tema Pub/Sub. Dar `roles/pubsub.publisher` a `google-play-developer-notifications@system.gserviceaccount.com` sobre ese tema. Crear una cuenta de servicio distinta para el push autenticado y dar al agente de Pub/Sub permiso para emitir su OIDC. El operador requiere `iam.serviceAccounts.actAs` para la identidad push. Configurar mensajes envueltos, la audiencia exacta y el `sub` de la identidad. En Play, comprobar qué tema RTDN está asociado a la app antes de modificarlo. El enrutamiento RTDN es de la app. Ejecutar envío de prueba, deduplicación y conciliación solo tras autorización. [RTDN](https://developer.android.com/google/play/billing/getting-ready#configure-real-time-developer-notifications) · [Pub/Sub autenticado](https://docs.cloud.google.com/pubsub/docs/authenticate-push-subscriptions)
5. Validar el inicio cerrado y los controles de aislamiento, Auth, permisos, paquete y SKU. Documentar si hay un programador para `procesar` y `conciliar`. Mantener las dos barreras de conexión cerradas hasta autorización específica para probar Play.

### Repetición local

Crear un directorio nuevo con la configuración local, migraciones y plantillas de Cercly y usar `project_id = "cercly_b93_aislado"`, clientes en loopback a los puertos 54321 y 54322 y un socket Podman local. Deshabilitar seeds y excluir los servicios auxiliares descritos en el Bloque 6. Guardar `supabase status -o json` con permisos 0600 fuera de Git. Ejecutar `python3 scripts/test_play_licencia_aislada.py "$ESTADO_LOCAL"`. El arnés verifica la etiqueta Podman, la cola vacía y los puertos, crea un LOGIN sintético temporal, revoca su acceso al terminar y ejecuta el recorrido con Google y Pub/Sub inyectados. Mantener una cola desechable por ensayo para evitar mezclar sobres cifrados con otra clave. Usar otro proyecto local nuevo, `cercly_b93_comercial`, para el recorrido integral de patrocinios. [Entorno local previo](MONETIZACION_BLOQUE_6_METRICAS.md#reproducción)

## Alpha y cuenta única

| Modalidad | Resultado esperado |
| --- | --- |
| APK debug instalado manualmente | El titular puede seguir inscrito en Alpha. Usar otro dispositivo, perfil Android independiente probado o dispositivo dedicado limpio. Usar su cuenta Google de licencia y el mismo paquete. La firma debug generalmente impide instalar encima de Alpha |
| Prueba interna de Play | Único tester, la cuenta del titular. El APK se distribuye por Play App Signing. Su opt-in interno excluye su acceso a Alpha para el mismo paquete |
| Alpha | La versión 28 continúa asignada a sus participantes. Los 19 inscritos son el dato del titular |
| Billing sintético | Se ejecuta localmente con Google y Pub/Sub sustituidos por dobles. El simulador sigue identificado como tal |
| Licencia oficial | Requiere catálogo de prueba autorizado y un instrumento de prueba visible en el diálogo de Play |

1. Ver **Panel → Acceso a producción** y el estado de **Pruebas cerradas → Alpha**. Registrar versión, contador de inscritos y progreso de continuidad. Confirmar con la sesión Google del titular en el enlace de Alpha si ya figura inscrito. La lista que autoriza accesos y las 31 direcciones de licencia no prueban inscripción. Si el titular participa, 19 pasarían a 18 al salir. Mantener el estado actual hasta acreditar, sin contar al titular, al menos 12 durante 14 días continuos. Si Console solo muestra agregados y esa continuidad no se puede demostrar, esperar o usar la ruta de APK privado cuando sea autorizada. [Requisito de 12 testers](https://support.google.com/googleplay/android-developer/answer/14151465)
2. Cuando se autorice la ruta interna, crear en **Pruebas internas → Testers** una lista solo con la cuenta del titular. No mover las demás cuentas. En el dispositivo dedicado, si el titular está inscrito, abrir el enlace de Alpha con esa cuenta y elegir salir. Abrir el enlace privado de Prueba interna con la misma cuenta y aceptar. Si el titular no participa en Alpha, usar solo el opt-in interno. Verificar versión descargada, contador de Alpha y que el resto mantiene su inscripción. [Pruebas por track](https://support.google.com/googleplay/android-developer/answer/9845334)
3. Mantener al titular como verificador de licencia y comprobar `RESPOND_NORMALLY` sin editar la lista de 31. En el dispositivo usar esa cuenta en Play Store. Antes de confirmar, expandir el diálogo para verificar la cuenta, el aviso de compra de prueba y un instrumento explícitamente de prueba. Salir del diálogo si aparece un medio real. Verificar el contexto `TEST` al conciliar. Ese control del servidor ocurre después del diálogo y solo gobierna la adjudicación. [Pruebas con licencia](https://developer.android.com/google/play/billing/test) · [Licensing en Console](https://support.google.com/googleplay/android-developer/answer/6062777)
4. Si hay un problema, cerrar el flujo, suspender el ensayo y comprobar el estado de las pruebas. Con permiso del titular, salir de la prueba interna y reinscribirse en Alpha si corresponde. La continuidad anterior de esa cuenta no se presume recuperada. Si Android rechaza volver al código 28 por ser inferior, usar un dispositivo dedicado limpio o reinstalar allí con autorización. Esto no modifica el track ni las demás inscripciones. [Pruebas por track](https://support.google.com/googleplay/android-developer/answer/9845334)

## Catálogo, exposición y política comercial

Los SKU `cercly_impulso_8d`, `cercly_estandar_30d` y `cercly_premium_30d` conservan la opción propuesta `cercly-licencia` de tipo **Buy**, consumida tras adjudicar un derecho temporal. Referencias USD 4, 8 y 15. Los términos siguen siendo 8 o 30 días y 1, 6 o 9 promociones patrocinadas respectivamente. Los precios de compra deben venir de Play. La estructura está preparada para el SDK 9.1.0 y requiere confirmar en Console la configuración real. Una opción en borrador no se devuelve al SDK. Una activa tiene disponibilidad regional. El track interno no aísla por sí solo la exposición del catálogo. [Productos de compra única](https://support.google.com/googleplay/android-developer/answer/16430488) · [SDK 9.1.0](https://developer.android.com/google/play/billing/release-notes)

Para una compra iniciada en Android, la regla general cubre la visibilidad digital que Cercly entrega dentro de la app. Las excepciones dependen del producto y del programa aplicable. Carecemos de una resolución escrita de Google sobre este caso B2B. La publicidad pagada mediante notificaciones del sistema entra en una zona restrictiva de las políticas de anuncios y funciones integrales. El consentimiento explícito, permiso Android, preferencia independiente y facilidad de baja son controles de usuario. La entrega pública por FCM sigue cerrada hasta resolver la admisibilidad. Las alertas gratuitas de proximidad conservan su configuración independiente. [Pagos](https://support.google.com/googleplay/android-developer/answer/9858738) · [Anuncios](https://support.google.com/googleplay/android-developer/answer/9857753) · [Funciones del sistema](https://support.google.com/googleplay/android-developer/answer/9969861) · [Permiso de notificaciones de Android](https://developer.android.com/develop/ui/views/notifications/notification-permission)

El titular ya tiene perfil de pagos y banco registrado. Antes de operar, verificar en Play su elegibilidad, estado fiscal y liquidación. Con el asesor de Ecuador, confirmar RUC, actividad, emisor del comprobante electrónico B2B, IVA, retenciones, comisiones y notas de crédito de reembolsos. Los ensayos de licencia no generan la evidencia fiscal de una venta. [Impuestos de Play](https://support.google.com/googleplay/android-developer/answer/138000) · [Facturador SRI](https://facturadorsri.sri.gob.ec/portal-facturadorsri-internet/publico/faq.html)

### Consulta para enviar a Google Play

> Cercly (com.cercly.cercly) opera en Ecuador. Los titulares de establecimientos podrán comprar dentro de Android visibilidad digital durante 8 o 30 días con cupos limitados de promociones y estadísticas. Los bienes y servicios del comercio se adquieren por separado y el paquete no paga esa transacción. ¿Aplica Play Billing a este servicio B2B y es admisible venderlo como una compra única Buy consumible con vigencia concedida por el servidor?
>
> El único tester será el titular de la cuenta. Alpha distribuye una versión con participantes continuamente inscritos. ¿Cómo podemos hacer una compra de licencia sin que las opciones activas estén disponibles para compradores reales del mismo paquete? ¿Qué estado de la compilación interna requiere Console para reconocer Billing y habilitar borradores de los productos?
>
> Cercly también contempla avisos claramente marcados de promociones pagadas de terceros, con permiso Android, consentimiento separado y baja inmediata. Esa entrega está apagada. ¿Puede usarse una notificación del sistema para ese caso o debe limitarse la visibilidad patrocinada a las pantallas de Cercly? Indiquen las políticas y declaraciones aplicables y las condiciones específicas para Ecuador.

## Evidencia local y límites

- Origen del panel `37d3da569f563e1174259f67de4d385210e71716`. Los archivos de estadísticas y su migración conservan el contenido de Alpha 28. El único cambio preexistente del panel principal usa el navegador del modo para el diálogo de moderación. El Bloque 9.3 conserva los tres modos y la revocación rastreados en el [control de Alpha 28](MONETIZACION_BLOQUE_9_2_CONTROL_ALPHA.md).
- Flutter ejecutó 542 pruebas aprobadas y omitió 23 en la suite general, con 0 fallos finales y análisis limpio. Se ejecutó aparte la prueba de seis indicadores con Auth y PostgREST locales. La prueba de reinstalación recrea el flujo cliente con dobles y un corte de conexión simulado.
- PostgreSQL sin red ejecutó 1.082 aserciones, incluidos RLS, Auth, estadísticas, alertas gratuitas y carreras de compra y patrocinio. Aprobaron 23 escenarios de Play simulado y 10 pruebas Node de transporte y configuración. Deno comprobó tipos y la función real devolvió 503 en las cinco rutas con la conexión oficial cerrada.
- Gradle comprobó 4 manifiestos y 7 rechazos de configuración. Ejecutó de nuevo 33 pruebas JVM Kotlin con 0 fallos. ADB no enumeró dispositivos. La instalación, la reinstalación real, la oferta desde la tienda, la firma de distribución del artefacto 29 y las compras oficiales quedan pendientes.
- Supabase local con datos sintéticos verificó el LOGIN de mínimo privilegio, la compra pendiente sin derecho, RTDN duplicada, derecho y consumo únicos y revocación preservando la oferta orgánica. Un segundo entorno local validó patrocinio, Storage, métricas, retirada y vigencia. Las primeras repeticiones cruzaron colas con distintas claves sintéticas y dieron `custodia_invalida`. El ensayo final usó proyectos separados. El asesor local arrojó 42 avisos históricos de rendimiento de RLS y ninguno sobre la puerta Play examinada.
- AAB 27 SHA-256 `8a0ae136227958ccc44ab9741adc21976e5f645b5e6ea62b3f73f26bb0c6c0c3`. AAB 28 SHA-256 `f91c297373989eb882a1c358bf03f1eb6d6010d2272255674b220a2450bffbcb`. Ambos coinciden con el control anterior.

Fuentes oficiales consultadas el 26/11/2026.
