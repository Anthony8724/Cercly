# Bloque 9 · Preparación de Google Play Billing

Base `9af07bb86b85f6289138f4bc6632a48e20ea5160`, rama `feat/monetizacion-planes-derechos`. La integración oficial permanece cerrada por código tanto en Android como en el servidor. La variante de este bloque es debug local con paquete `com.cercly.cercly.localqa`. Puede compilarse y revisarse sin credenciales ni cuenta de cobro. La candidata 1.0.0 (27) permanece en su worktree separado.

## Catálogo y diseño provisional

| Plan | Identificador de la versión 1 | Precio de referencia | Derecho Cercly |
| --- | --- | --- | --- |
| Impulso | `cercly_impulso_8d` | USD 4 | 8 días, 1 promoción patrocinada |
| Estándar | `cercly_estandar_30d` | USD 8 | 30 días, hasta 6 promociones |
| Premium | `cercly_premium_30d` | USD 15 | 30 días, hasta 9 promociones |

Los tres identificadores coinciden con `monetizacion_play_productos`. Se propone compra única **Buy** de una unidad, con consumo desde el servidor para permitir una compra posterior cuando proceda. El plazo pertenece al derecho Cercly, calculado por el backend existente. Se mantienen los beneficios y controles de moderación, incluidas las prestaciones FCM previstas con entrega pública deshabilitada. Los precios anteriores son referencias. El flujo de compra muestra `formattedPrice` de Play y la pantalla nativa vuelve a verificar la oferta antes de abrir el diálogo. [Productos de compra única](https://support.google.com/googleplay/android-developer/answer/16430488) · [Ciclo de compra única](https://developer.android.com/google/play/billing/lifecycle/one-time)

### Clasificación y fiscalidad antes de crear productos

La regla general de Play cubre funciones y servicios digitales adquiridos dentro de una app distribuida en Play. Cercly vende visibilidad dentro de la app al propietario del establecimiento. El consumidor podrá comprar bienes físicos en ese establecimiento, pero el objeto de estos tres SKU es la colocación digital. La política consultada no contiene una excepción general por tratarse de un cliente B2B. La lectura preliminar favorece Google Play Billing si Google admite este modelo. Antes de configurar productos, presenta a soporte el flujo y los tres beneficios, especifica dónde se muestra el patrocinio, confirma que se excluye la difusión FCM activa y pide respuesta escrita sobre admisibilidad, tipo Buy consumible y condiciones de precio y distribución. [Política de Pagos](https://support.google.com/googleplay/android-developer/answer/9858738) · [Preguntas frecuentes](https://support.google.com/googleplay/android-developer/answer/10281818)

Ecuador figura como país admitido para comerciantes y desarrolladores, con USD predeterminado. Esto no confirma el tratamiento fiscal concreto de la venta B2B. Antes de cobrar, el titular y su asesor deben determinar quién factura, RUC y actividad aplicables, IVA, retenciones, tratamiento de la comisión de Play y de reembolsos y notas de crédito. Comparar precio al comprador, importe cobrado, impuestos, comisiones y liquidación con `orders.get` y los reportes de Play. El catálogo de Cercly contiene importes nominales de referencia y no actúa como comprobante fiscal. [Países admitidos](https://support.google.com/googleplay/android-developer/answer/9306917?hl=es-EC) · [Impuestos de Play](https://support.google.com/googleplay/android-developer/answer/138000) · [Facturador SRI](https://facturadorsri.sri.gob.ec/portal-facturadorsri-internet/publico/faq.html) · [Orders API](https://developers.google.com/android-publisher/api-ref/rest/v3/orders/get)

## Arquitectura y límites

- **Flutter y Kotlin.** El panel conserva el establecimiento seleccionado, obtiene el SKU y la intención en Supabase, solicita el precio localizado y pasa los identificadores opacos de cuenta y contexto al SDK 9.1.0. Los eventos PENDING se muestran sin activar el derecho. Al reabrir se consultan compras de una unidad, se resuelve el contexto original con autorización de propietario y se consulta el estado del servidor. Flutter no conserva el token en disco ni consume compras. Una nueva sesión invalida la preparación previa y una compra se recupera desde su titular y negocio originales. La variante normal conserva su manifiesto sin permiso Billing.
- **Servidor.** El puerto de Google implementa ProductPurchaseV2, consume y Voided Purchases. Admite solo `testPurchaseContext.fopType=TEST` y la opción de compra `cercly-licencia`, sin variantes de renta, preventa u oferta. El simulador y el servicio del Bloque 3 conservan su contrato. El trabajador adjudica en PostgreSQL, mantiene idempotencia, reintenta consumo incierto y reconcilia anulaciones. La revocación afecta el derecho correspondiente.
- **Ingreso y recuperación.** La nueva función separa rutas `estado` y `recibir` con sesión Supabase, `rtdn` con OIDC de Pub/Sub, y `procesar` y `conciliar` con secreto interno. El acuse RTDN sigue a la persistencia o al reconocimiento del mismo mensaje. Las notificaciones son señales para consultar al proveedor. Los trabajadores usan el rol privado `cercly_play_worker`, sin LOGIN, sin `BYPASSRLS` y con ejecución limitada al despachador tipado. La llamada usa parámetros SQL enlazados. Los tokens se custodian con la huella y el sobre cifrado del Bloque 3.
- **Barrera de licencia.** Las constantes `CONEXION_OFICIAL_APROBADA` y `conexionOficialAprobada` son falsas. El cliente `.localqa` tampoco coincide con el paquete oficial. Para pasar a una prueba oficial hace falta una revisión que autorice un debug privado con el paquete configurado en Play, un dispositivo dedicado, una instancia de Supabase de licencia separada y un HTTPS autorizado para RTDN. Durante este bloque no se usó la API remota ni se cambió un entorno alojado.

[SDK 9.1.0](https://developer.android.com/google/play/billing/release-notes) · [Identificadores y recuperación](https://developer.android.com/google/play/billing/developer-payload) · [ProductPurchaseV2](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.productsv2) · [Consumo](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.products/consume) · [Voided Purchases](https://developers.google.com/android-publisher/voided-purchases)

## Guía manual para el titular

### Obligatorio antes de una prueba oficial autorizada

1. **Confirmar clasificación.** Guarda la respuesta de Play sobre el patrocinio B2B. Define el alcance realmente vendible, precios y condiciones que verá el tester. Reserva un entorno de licencia y cuentas Supabase sintéticas dedicadas. La consulta de precios puede mostrar moneda regional distinta de USD.
2. **Perfil comercial.** Como titular, abre **Gestionar cuenta → Configuración de las apps de Play → Configuración de monetización → Perfil de pagos**. Crea o comprueba el perfil comercial vinculado, titular legal, dirección registrada y país Ecuador. La variante multientidad puede mostrar **Google Play billing**. En **Cómo recibes los pagos**, consulta el estado de verificación y completa, cuando Google lo exija, depósito de verificación o documentación. En el centro de pagos completa los formularios fiscales que aparezcan para la entidad. Esta configuración es administrativa, separada de los instrumentos de prueba. [Perfil de pagos](https://support.google.com/googleplay/android-developer/answer/7161426) · [Identidad y cuenta bancaria](https://support.google.com/googleplay/android-developer/answer/13628312)
3. **Verificar paquete y permiso.** Abre el manifiesto fusionado o revisa el APK privado con `apkanalyzer manifest application-id APK` y `apkanalyzer manifest permissions APK`. Comprueba coincidencia con el paquete registrado, `com.android.vending.BILLING` y metadato `com.google.android.play.billingclient.version=9.1.0`. El paquete `.localqa` actual es solo local. La guía oficial permite sideload debug para testers de licencia cuando el paquete coincide. Si Console exige una compilación con Billing para configurar el catálogo, solicita autorización para un artefacto separado en un track interno. El AAB 1.0.0 (27) queda fuera de este recorrido. [Pruebas de Play Billing](https://developer.android.com/google/play/billing/test) · [Permiso para productos](https://support.google.com/googleplay/android-developer/answer/1153481)
4. **Productos.** Tras la autorización, abre **Monetizar con Play → Productos → Productos de compra única → Crear producto**. Usa los tres SKU exactos de la tabla. Añade nombre, descripción, condiciones e información fiscal. Crea para cada uno la opción `cercly-licencia` de tipo **Buy**. Empieza con una unidad, sin descuentos, preventas, renta ni compra de múltiples unidades. Configura disponibilidad y precio por región, verifica la vista en Ecuador y guarda. La activación de una opción en la ficha de una app distribuida puede volverla visible. Comprueba previamente el alcance de esa configuración con soporte y mantén los interruptores cerrados hasta el ensayo autorizado. [Administración de productos y opciones](https://support.google.com/googleplay/android-developer/answer/16430488)
5. **Testers de licencia.** Ve a **Configuración → Pruebas de licencia**. Añade cuentas Google dedicadas por lista o grupo. Si se usa un track interno, autoriza también a sus testers en el track y acepta el enlace de adhesión. Ambas listas cumplen funciones diferentes. En un dispositivo dedicado inicia Google Play con la cuenta de licencia. Antes de confirmar, comprueba la indicación de compra de prueba y selecciona exclusivamente un instrumento de prueba. Ante tarjeta real, cuenta equivocada o falta de la indicación, cancela el diálogo. [Configurar licencia](https://support.google.com/googleplay/android-developer/answer/6062777) · [Track interno](https://support.google.com/googleplay/android-developer/answer/9845334)
6. **Acceso servidor a Android Publisher.** En Google Cloud habilita **Google Play Android Developer API** para el proyecto autorizado. Crea una identidad de servicio exclusiva para Billing. Invita su correo en **Play Console → Usuarios y permisos**, limita a la app Cercly y concede únicamente los permisos que la guía exige para consultar datos financieros y gestionar pedidos y suscripciones. Usar el alcance OAuth `https://www.googleapis.com/auth/androidpublisher`. Evita rol de propietario de cuenta y permisos de publicación. Prefiere una identidad adjunta o federada si el entorno elegido la admite. Si el entorno Edge necesita PEM, cargarlo en su gestor de secretos con acceso restringido. [Habilitar la Developer API](https://developers.google.com/android-publisher/getting_started) · [Permisos de Play Console](https://support.google.com/googleplay/android-developer/answer/9844686)
7. **Pub/Sub y RTDN.** Habilita Pub/Sub en el proyecto autorizado. Crea un tema de prueba. Concede `roles/pubsub.publisher` solo en ese tema a `google-play-developer-notifications@system.gserviceaccount.com`. Crea suscripción **push autenticada** con otra cuenta de servicio, entrega envuelta y audiencia HTTPS exacta de `/functions/v1/play-billing/rtdn`. Configura el agente de servicio Pub/Sub con `roles/iam.serviceAccountTokenCreator` sobre esa identidad si no lo tiene. El operador que crea la suscripción necesita `iam.serviceAccounts.actAs` sobre ella. Apunta la configuración de **Monetizar con Play → Configuración de monetización → Notificaciones en tiempo real** al nombre completo `projects/PROYECTO/topics/TEMA`. Selecciona todos los eventos que incluyan productos de compra única y anulaciones. La identidad de envío no necesita permisos de Android Publisher. Verifica el envío de prueba y el acuse en la suscripción. [Configurar RTDN](https://developer.android.com/google/play/billing/getting-ready#configure-real-time-developer-notifications) · [Push autenticado y roles](https://docs.cloud.google.com/pubsub/docs/authenticate-push-subscriptions) · [Formatos RTDN](https://developer.android.com/google/play/billing/rtdn-reference)
8. **Backend de licencia.** En la instancia dedicada aplica la migración y provisiona un LOGIN exclusivo `cercly_play_license_login` miembro de `cercly_play_worker` con herencia limitada a ese rol. Usa TLS verificado. Define de forma privada el conjunto de usuarios Supabase para licencias. Configura la función para reconocer el nombre de suscripción, el correo y `sub` de su cuenta de servicio y la audiencia exacta. Protege el disparador de `procesar` y `conciliar` con su secreto interno y mantén cadencia de conciliación compatible con cuotas y la ventana de Voided Purchases. Las dos barreras de código solo se levantan en el entorno autorizado mediante una revisión posterior.
9. **Matriz de ensayo.** Prueba primero catálogo/moneda y cancelación. Después usa el instrumento de aprobación y el de rechazo o demora de Play Billing Lab si están disponibles. Verifica compra pendiente, reanudación tras cierre, reintento y replay de RTDN, una sola adjudicación, consumo y posterior reembolso de licencia. Prueba también intento con otro comercio o sesión. Valida Inicio, Promociones, cupos y estadísticas con un derecho de prueba. Tras la revocación valida la oferta orgánica y proximidad gratuita. Observa tiempos de reconocimiento. Play acorta el plazo para compras de licencia. Los informes no deben incluir tokens, JWT ni datos de pago. [Escenarios e instrumentos de prueba](https://developer.android.com/google/play/billing/test)

Variables de servidor para la futura configuración privada. En este bloque no se definieron con valores reales.

| Propósito | Nombres |
| --- | --- |
| Modo y Auth aislado | `CERCLY_PLAY_MODO=licencia`, `CERCLY_PLAY_AUTH_URL`, `CERCLY_PLAY_AUTH_PUBLICABLE`, `CERCLY_PLAY_TESTERS_SUPABASE` |
| PostgreSQL y custodia | `CERCLY_PLAY_WORKER_DB_URL`, `CERCLY_PLAY_CUSTODIA_BASE64` de 32 bytes aleatorios, `CERCLY_PLAY_WORKER_SECRET` |
| OAuth servidor | `CERCLY_PLAY_GOOGLE_SA` y `CERCLY_PLAY_GOOGLE_PEM` cuando se use la alternativa PEM |
| Identidad de Pub/Sub | `CERCLY_PLAY_PUBSUB_SUBSCRIPTION`, `CERCLY_PLAY_PUBSUB_AUDIENCE`, `CERCLY_PLAY_PUBSUB_SA`, `CERCLY_PLAY_PUBSUB_SUB` |

### Opcional o posterior

- Play Billing Lab para variar país, métodos de prueba o tiempos. Usar siempre cuentas de licencia e instrumentos sintéticos. El modo Lab con método real queda fuera del ensayo.
- Track interno o sideload de paquete coincidente cuando Console lo permita y el titular lo autorice. La validación física pendiente de los Bloques 6.1 y 8 sigue separada de la integración simulada de Billing.
- Ofertas, descuentos y venta en otros mercados después de confirmar clasificación y liquidación. La publicación comercial requiere tratamiento de pagos tardíos o incompatibles, atención a reembolsos parciales, conciliar `orders.get`, rotar la clave de custodia con reanudación de trabajos y alertas operativas.

## Reproducción local

Compilar con `CERCLY_ANDROID_LOCAL_QA=true`, `CERCLY_ANDROID_BILLING_QA=true`, URL `http://127.0.0.1:54321` y clave publicable sintética. La configuración se rechaza si se combina con proximidad QA, simulación del propietario o difusión patrocinada. El perfil normal se verifica sin el permiso. El paquete queda en debug local con la barrera de conexión cerrada.

```bash
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
node supabase/functions/_shared/play_billing/google.test.mjs
python3 scripts/test_supabase_security_local.py --postgres-17-6
```

El recorrido Deno reutiliza la instancia desechable del [Bloque 6.1](MONETIZACION_BLOQUE_6_1_ANDROID.md). Aplica la migración solo ahí y usa estado JSON y ficha sintética nuevos. Para representar la conexión de mínimo privilegio en ese contenedor, se concede temporalmente `SET` sin herencia desde `postgres`. Se revoca al terminar sin eliminar el rol preparado por la migración.

```bash
podman exec supabase_db_cercly_b6_aislado psql -X -U supabase_admin -d postgres -v ON_ERROR_STOP=1 \
  -c 'grant cercly_play_worker to postgres with inherit false, set true'
node scripts/test_cercly_monetizacion_integral_local.mjs "$ESTADO" --preparar-android "$FICHA"
deno run --no-lock --node-modules-dir=none --allow-read="$ESTADO,$FICHA" \
  --allow-net=127.0.0.1:54321,127.0.0.1:54322 --allow-env \
  scripts/test_cercly_play_licencia_local.ts "$ESTADO" "$FICHA"
```

[Puente Android y manifiesto](../android/app/src/localBillingQa/) · [Flutter](../lib/features/propietario/billing/) · [Adaptador y OIDC](../supabase/functions/_shared/play_billing/) · [Edge Function](../supabase/functions/play-billing/index.ts) · [Migración](../supabase/migrations/20261126122041_monetizacion_play_puerta_licencia.sql)

Documentos oficiales consultados el 26/11/2026.

## Evidencia de esta ejecución

- **Android QA.** Kotlin compilado con Play Billing 9.1.0 y 33 pruebas JVM históricas aprobadas. El manifiesto fusionado de `.localqa` contiene `BILLING` y el metadato de versión. La variante normal compiló y excluyó el permiso, el metadato y el puente activo.
- **Flutter.** 518 pruebas aprobadas, 22 omitidas y análisis estático sin incidencias. Siete casos nuevos cubren catálogo localizado, barreras, selección, intención idempotente, cancelación, pendiente, recuperación y cambio de sesión.
- **PostgreSQL.** 1.075 aserciones aprobadas, 11 del Bloque 9. Los 23 escenarios del simulador de Play aprobaron, incluida la conservación de proximidad tras un reembolso. Las carreras de compras y patrocinios también aprobaron.
- **Google y HTTP.** Siete pruebas de transporte, identidad y handler con respuestas sintéticas. El recorrido con Auth, PostgREST y PostgreSQL locales verificó PENDING sin derecho, RTDN repetida, un consumo, una adjudicación y revocación con oferta orgánica vigente. El handler Edge respondió bloqueado en sus cinco rutas sin permiso de red ni secretos.
- **Candidata.** Worktree de distribución limpio. SHA-256 del AAB `8a0ae136227958ccc44ab9741adc21976e5f645b5e6ea62b3f73f26bb0c6c0c3`.

**NO-GO para conectar Google Play en este punto.** Quedan la clasificación escrita, el control de exposición de productos, el perfil y las identidades de licencia, el artefacto privado con paquete autorizado, RTDN y las regresiones sobre un dispositivo de prueba. La validez de los pormenores de precio, contexto y estados cancelados de Google se debe comprobar con esos instrumentos de licencia. Las compras oficiales y los cobros reales quedaron fuera de la ejecución.
