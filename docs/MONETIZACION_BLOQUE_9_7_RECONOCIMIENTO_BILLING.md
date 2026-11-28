# Cercly · Reconocimiento de Billing 1.0.2 (29)

El release de reconocimiento muestra una pantalla informativa sin sesión, catálogo ni controles de compra. Su manifiesto declara exclusivamente `com.android.vending.BILLING`, retira `INTERNET`, bloquea HTTP en claro y deja una sola actividad de lanzamiento. El canal de diagnóstico informa disponibilidad falsa y rechaza cualquier otro método. El punto de entrada de Flutter y la actividad Android son exclusivos de esta variante. La actividad no registra los plugins generales. Gradle fija Billing Library 9.1.0, y R8 conserva el SDK para que siga presente en el artefacto.

| Perfil | Alcance |
|---|---|
| Alpha 28 | Aplicación normal. Conserva su panel, su release y sus 19 participantes registrados. |
| APK debug USB | Diagnóstico local con `adb reverse`, CA privada de ensayo y backend sintético. |
| Release de reconocimiento | `com.cercly.cercly`, `1.0.2 (29)` provisional, sin backend, sin compra y sin RTDN, FCM comercial o geofencing público. |
| Futura licencia oficial | Variante separada, sujeta al proyecto QA dedicado, firma y autorización propias. Sus guardas siguen aplicando. |

## Verificar antes de generar

1. Abrir **Explorador de app bundles** y revisar versiones activas, retenidas e inactivas. Revisar también todos los borradores y **Resumen de publicación**. Confirmar que ningún otro trabajo reservó 29 y que Alpha sigue usando 28. Si 29 está ocupado, detenerse y acordar el nuevo número antes de actualizar la configuración que lo fija. [Explorador de app bundles](https://support.google.com/googleplay/android-developer/answer/9844279)
2. Comparar la huella pública de la **clave de carga** en **Integridad de la app → Firma de apps** con `F0:49:86:57:B1:F4:C7:B7:4C:9F:88:9F:44:B7:2A:57:60:98:8F:BD:64:0A:94:D1:D9:A1:E2:F1:C4:85:66:D5`. Es la firma de carga de los AAB históricos 27 y 28. Usar la configuración privada `android/key.properties` con el alias autorizado. Gradle verifica el certificado antes de empaquetar o firmar y el verificador inspecciona el firmante del AAB completo. [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)
3. Ejecutar las comprobaciones sin artefactos de distribución.

```bash
python3 scripts/test_android_billing_perfiles.py /tmp/cercly-b97-evidencia-nueva
python3 -m unittest discover -s scripts -p test_validar_aab_recognition.py -v
flutter analyze --no-pub
flutter test --no-pub test/billing_recognition_test.dart test/play_billing_qa_test.dart \
  test/account_modes_test.dart test/auth_roles_test.dart test/features/administracion/estadisticas_administrador_test.dart
```

Para la **generación futura autorizada** desde el worktree de monetización, el único `dart-define` de Cercly es `CERCLY_ANDROID_BILLING_RECOGNITION=true`. El perfil rechaza URLs y claves de Supabase incluso si son locales, flags de compras o publicidad, credenciales y `dart-defines` duplicados. La versión y el archivo de entrada son obligatorios.

```bash
flutter build appbundle --release --no-pub --target=lib/billing_recognition.dart \
  --build-name=1.0.2 --build-number=29 --dart-define=CERCLY_ANDROID_BILLING_RECOGNITION=true
python3 scripts/qa/validar_aab_recognition.py build/app/outputs/bundle/release/app-release.aab \
  --bundletool-jar "$BUNDLETOOL_JAR"
```

Usar `bundletool` de confianza ya instalado. El verificador comprueba manifiesto final, componentes, permisos, versión, política TLS, firma JAR y huella de carga, clases Billing y de reconocimiento, y marcas de entornos y secretos. Devuelve el SHA-256 para la revisión. Conservar commit y salida del verificador con el artefacto. La autorización para generar y la autorización para subir son independientes.

## Reconocer Billing en Console

1. Una vez autorizada la subida, abrir Cercly y crear o usar un borrador explícito de **Probar y lanzar → Prueba interna → Crear versión**. Cargar únicamente el AAB validado. Confirmar en pantalla `com.cercly.cercly`, versión `1.0.2 (29)` y track interno. Guardar en borrador. Mantener Alpha y su lista actual. Si se llega a autorizar distribución, usar una lista interna separada para una sola cuenta y verificar antes su efecto sobre la inscripción en Alpha. [Pruebas de Play](https://support.google.com/googleplay/android-developer/answer/9845334)
2. Revisar **Monetizar con Play → Productos → Productos de compra única**. Registrar si aparece **Crear producto** y qué mensajes o requisitos muestra Console. La documentación oficial exige el permiso Billing y un perfil de pagos cuando corresponda. La documentación consultada no permite asegurar si el borrador satisface el requisito en esta cuenta. Si Console pide publicar la prueba interna, activar la release o completar otro requisito, registrar el mensaje y detenerse antes de hacer ese cambio. [Requisitos de productos integrados](https://support.google.com/googleplay/android-developer/answer/1153481)
3. Solo después de recibir autorización específica para crear productos, usar **Crear producto de compra única** para cada ID. Los IDs son definitivos una vez creados. Revisar título, descripción, tratamiento fiscal, clasificación aplicable a la visibilidad comercial, regiones y precio antes de guardarlos. Seleccionar opción `Buy` de una unidad, sin ofertas ni compra múltiple, con `cercly-licencia` como identificador dentro de cada producto. Guardar cada opción en **Borrador**. [Catálogo de compra única](https://support.google.com/googleplay/android-developer/answer/16430488?hl=en) · [Formato de identificadores](https://developers.google.com/android-publisher/api-ref/rest/v3/monetization.onetimeproducts)

| ID | Título propuesto | Derecho comercial |
|---|---|---|
| `cercly_impulso_8d` | Impulso Cercly | 8 días y una promoción patrocinada |
| `cercly_estandar_30d` | Estándar Cercly | 30 días y hasta seis promociones patrocinadas |
| `cercly_premium_30d` | Premium Cercly | 30 días y hasta nueve promociones patrocinadas |

Los precios finales de compra deben venir de `formattedPrice` en un release de licencia futuro. La opción activa puede estar disponible a usuarios elegibles por app y región. La lista de verificadores de licencia habilita métodos de prueba para esas cuentas. Otros usuarios elegibles pueden recibir cargos. Antes de activar una opción hace falta verificar la exposición en Console, incluidos canales de compra externos a la app. Mantener el catálogo en borrador durante el reconocimiento. [Compras de prueba](https://developer.android.com/google/play/billing/test) · [Requisitos de disponibilidad](https://support.google.com/googleplay/android-developer/answer/1153481)

Si Console exige un release activo, consultar a soporte antes de distribuir el perfil informativo. Su alcance se diseñó para reconocimiento en borrador, y Google aplica requisitos de funcionalidad a las apps que se distribuyen. [Requisitos de funcionalidad de Play](https://support.google.com/googleplay/android-developer/answer/9898783?hl=en)

## Renovar la CA, el servidor y el APK USB

La CA y el certificado de 9.6 vencen el **30 de noviembre de 2026 a las 04:21:36 de Ecuador**. Son independientes de Cercly Upload. La renovación utiliza la misma ruta de emisión del laboratorio anterior. No vuelve a firmar el AAB ni cambia Android globalmente. El perfil de reconocimiento puede prepararse sin renovar el APK USB.

Cuando se autorice una nueva prueba USB, detener el laboratorio anterior y su gateway para liberar los puertos de loopback. Crear una instancia local con nombre nuevo y usar los certificados, claves y cuentas sintéticas de esa instancia. Verificar ambas fechas, cadena TLS y SAN `127.0.0.1`, además de comprobar que el cliente Dart rechaza un origen o certificado incorrecto.

```bash
lab=/tmp/cercly-usb-renovacion-01
python3 scripts/qa/billing_usb_lab.py iniciar "$lab"
openssl x509 -checkend 0 -noout -in "$lab/ca.pem"
openssl x509 -checkend 0 -noout -in "$lab/servidor.pem"
openssl verify -CAfile "$lab/ca.pem" -verify_ip 127.0.0.1 "$lab/servidor.pem"
CERCLY_USB_LAB="$lab" flutter test scripts/qa/billing_usb_tls_test.dart --no-pub
flutter build apk --debug --no-pub --build-name=1.0.1-usbqa --build-number=1 \
  --dart-define-from-file="$lab/android.json"
sha256sum build/app/outputs/flutter-apk/app-debug.apk
```

Copiar a una ruta privada nueva y repetir `apksigner verify --verbose --print-certs` y la revisión del manifiesto, paquete, certificado y origen. La CA anterior no autoriza al servidor nuevo. Mantener la validación TLS y la confianza exclusiva del cliente. Para una futura instalación autorizada, elegir un Android distinto del HONOR y sin el paquete existente. [Procedimiento USB y red local](MONETIZACION_BLOQUE_9_5_BILLING_USB.md)

## Evidencia local del 28 de noviembre de 2026

- Base `cdfe64cc075363c6e46f2e3d13101686ebbd5f4d`. El panel y la migración de estadísticas coinciden con la integración de Alpha 28. Los hashes originales de los AAB 27 y 28 y del APK USB 9.6 se conservaron.
- Análisis Flutter sin incidencias y 53 pruebas focalizadas aprobadas. Las 35 pruebas JVM incluyen dos de reconocimiento y 33 de regresión. El verificador de artefactos aprobó cuatro pruebas con fixtures.
- 34 comprobaciones del arnés Android aprobadas. Gradle resolvió `com.android.billingclient:billing:9.1.0`. Se inspeccionó el manifiesto fusionado, un DEX generado por R8 y tres binarios Flutter AOT antes de empaquetar. El arnés rechazó URLs, claves, flags incompatibles, debug, código y nombre incorrectos, firma ausente y un firmante ajeno.
- Los dos AAB históricos aprobaron la comprobación criptográfica de Cercly Upload. Bundletool permitió leer Alpha 28 y el verificador de reconocimiento la rechazó por versión incompatible.
- Quedan pendientes la comprobación del código 29 en Console, la disponibilidad local de la configuración privada de firma y la verificación del AAB final tras una autorización separada. La compilación intermedia, las pruebas y el manifiesto se ejecutaron sin generar un AAB. No se instaló ni se distribuyó una compilación.
