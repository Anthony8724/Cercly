# Cercly — Laboratorio Billing USB

El laboratorio usa Android físico, USB y un proyecto desechable de Supabase. El perfil `CERCLY_ANDROID_BILLING_USB_QA=true` es debug, lleva `com.cercly.cercly` y Billing Library 9.1.0. El backend `billing_usb_qa_sin_rtdn` usa compras sintéticas. El puente nativo conserva `CONEXION_USB_APROBADA=false`. El desarrollo sintético anterior conserva su sufijo `.localqa`. Licencia alojada y compilaciones normales conservan sus perfiles.

## Servicios y aislamiento

```mermaid
flowchart LR
    A[Android QA] -- ADB reverse TCP 9443 y HTTPS --> P[Gateway de loopback]
    P --> G[Supabase Auth]
    P --> R[PostgREST con RLS]
    P --> E[Edge Runtime local]
    G --> B[(PostgreSQL local)]
    R --> B
    E -- LOGIN restringido --> B
    H[Trabajador invocado desde el host] --> E
    E --> S[Proveedor sintético local]
```

El pod tiene red interna y los puertos de los tres servicios publicados se enlazan a `127.0.0.1` en el host. El único reenvío ADB es 9443. El gateway limita métodos y rutas. El teléfono tiene acceso al inicio y cierre de sesión, a las consultas del panel y a la recepción y estado de compras. Las rutas de Auth administrativo, trabajador, conciliación y RTDN quedan fuera del gateway. PostgreSQL y Storage viven dentro del pod. Studio queda fuera del laboratorio. Las cuentas, contraseñas, claves y certificados se generan para cada instancia en un directorio privado. La clave de firma de la CA se elimina una vez emitido el certificado, que dura dos días. El cliente Dart confía exclusivamente en esa CA para `https://127.0.0.1:9443`, valida el SAN IP y rechaza redirecciones y otros orígenes. [Dart SecurityContext](https://api.dart.dev/dart-io/SecurityContext/setTrustedCertificates.html)

El Edge Runtime inicia con Auth y PostgreSQL fijos al loopback del mismo pod. El modo USB rechaza configuración de Supabase alojado o credenciales de Google. El JWT se comprueba en GoTrue y el backend contrasta su sesión, intención y autorización comercial con PostgreSQL. El `LOGIN` solo hereda permiso de ejecutar `play_usb_puerta`. Esa puerta valida producto, cuenta y contexto de la intención, limita el acceso a un titular sintético y toma trabajos con `FOR UPDATE SKIP LOCKED`. La base persiste la cola, la relación con la intención, el recibo y el resultado de consumo. La revocación comercial conserva promociones orgánicas y proximidad gratuita.

La conciliación diaria futura deberá cubrir la ventana definida por Google. Voided Purchases consulta por paquete y devuelve datos de compras que pueden pertenecer a otros usuarios. El modo USB solo acepta una anulación si la huella ya está vinculada a una intención verificada del piloto. Para anulaciones ajenas solo se devuelve un total descartado. Si un recibo conocido todavía está en cola, la anulación queda registrada en el recibo y bloquea la adjudicación posterior. La recepción de RTDN queda cerrada incluso en la ruta interna. [Voided Purchases API](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.voidedpurchases/list)

## Reproducir el laboratorio

Desde el worktree de monetización, con Podman local, Python 3, OpenSSL, ADB y las imágenes indicadas en `scripts/qa/billing_usb_lab.py` ya en caché. El script usa el paquete `postgres@3.4.8` de la caché Deno local. Cambia `--deno-cache` si tu instalación usa otra ruta.

```bash
lab=/tmp/cercly-usb-piloto
python3 scripts/qa/billing_usb_lab.py iniciar "$lab"
python3 scripts/qa/test_billing_usb_lab.py "$lab"
CERCLY_USB_LAB="$lab" flutter test scripts/qa/billing_usb_tls_test.dart --no-pub
adb devices -l
```

Con el dispositivo seleccionado y la huella RSA de depuración USB aceptada, utiliza su serial en `SERIAL`. Si `reverse --list` muestra un reenvío previo para 9443, comprueba a qué laboratorio pertenece antes de tocarlo.

```bash
adb -s SERIAL reverse --list
adb -s SERIAL reverse --no-rebind tcp:9443 tcp:9443
adb -s SERIAL reverse --list
adb -s SERIAL shell -T 'set -e; f=$(mktemp /data/local/tmp/cercly-usb-ca.XXXXXX); trap "rm -f $f" EXIT; cat > "$f"; curl -fsS --noproxy "*" --max-time 8 --cacert "$f" https://127.0.0.1:9443/healthz' < "$lab/ca.pem"
```

La respuesta esperada es `cercly-billing-usb-qa`. La CA pública se usa como archivo temporal de `curl`. Android conserva su almacén de confianza habitual. El laboratorio puede detenerse con estos comandos una vez terminada la sesión.

```bash
adb -s SERIAL reverse --remove tcp:9443
python3 scripts/qa/billing_usb_lab.py detener "$lab"
```

Para una futura generación autorizada del APK privado usar `flutter build apk --debug --dart-define-from-file="$lab/android.json"`. El archivo `android.json` incluye la CA pública y una clave publicable específica del laboratorio. `ficha.json`, `*.env`, `gateway.json`, `play.json` y `servidor.key` son locales. Trátalos como archivos privados y exclúyelos del APK y de Git.

El paquete Android de Alpha y el APK privado es el mismo. Un debug con firma diferente normalmente falla como actualización. Si las firmas coinciden Android puede actualizar la app instalada y conservar sus datos, lo que también alteraría la instalación de Alpha. Para preservar el teléfono que aún tiene Alpha 28, prepara un segundo dispositivo físico sin el paquete instalado. La instalación y el recorrido de la aplicación requieren autorización separada. [Pruebas oficiales de Billing](https://developer.android.com/google/play/billing/test)

## Pendientes antes de una compra oficial

1. Verificar en Play Console que la cuenta titular es verificadora de licencia y que el proceso de Alpha sigue intacto. Google documenta el sideload debug con el mismo paquete para verificadores de licencia. La disponibilidad real del catálogo debe comprobarse por separado.
2. Confirmar la clasificación B2B y la creación controlada de los productos de compra única `cercly_impulso_8d`, `cercly_estandar_30d`, `cercly_premium_30d`. Cada opción `cercly-licencia` cumple el formato oficial. Usar una opción `buy`, cantidad uno, consumo en servidor tras adjudicación y `formattedPrice` de Play para la confirmación. Los precios de referencia permanecen separados del precio de compra. [Catálogo oficial y opciones](https://developers.google.com/android-publisher/api-ref/rest/v3/monetization.onetimeproducts)
3. Verificar si Console todavía exige una compilación con Billing para habilitar productos. Si la exige, detenerse para autorización de ese artefacto y volver a verificar la disponibilidad del código 29. Confirmar visibilidad de los productos y evitar habilitarlos a usuarios de Alpha.
4. Autorizar por separado la identidad de servicio limitada a Cercly, el acceso saliente del trabajador a Developer API y la activación del puente USB. Mantener secretos en el host o servidor, nunca en Dart. En esta etapa se conserva el filtro `TEST`, la cuenta del titular, la opción esperada y la conciliación acotada. Verificar que el checkout muestra un método de prueba antes de confirmar. RTDN queda para otro ensayo.

## Evidencia del ensayo local del 28 de noviembre de 2026

| Comprobación | Resultado |
|---|---|
| Flutter | 542 aprobadas, 23 omitidas y 0 fallidas. Análisis estático sin incidencias. |
| PostgreSQL | 1.082 aserciones aprobadas en 38 suites, incluidas siete específicas de Alpha. Las pruebas independientes de concurrencia de compra y patrocinio también aprobaron. |
| Billing con dobles | 23 escenarios PostgreSQL/Play y 10 del adaptador Google aprobados. |
| Android Gradle | 16 comprobaciones de perfiles y manifiestos fusionados. 33 pruebas JVM Kotlin sin fallos. |
| HTTPS y API local | Cinco grupos HTTP con GoTrue, PostgREST, PostgreSQL, Edge Runtime y proveedor sintético, más una prueba del cliente TLS de Dart. |
| Android físico | HONOR `LLY_LX3`, Android 14. HTTPS por ADB reverse con CA temporal, rechazo sin CA y con nombre incorrecto. PostgreSQL, Studio y los tres puertos upstream inaccesibles. Rutas privadas HTTP 404. Cercly 1.0.1 (28) instalada. |
| Reinstalación y compras | Recuperación verificada con una sesión nueva, contexto persistido y reinicio del trabajador. Instalación, recorrido de la app y compras oficiales pendientes. |

SHA-256 de los AAB históricos verificados en disco.

- 27 `8a0ae136227958ccc44ab9741adc21976e5f645b5e6ea62b3f73f26bb0c6c0c3`
- 28 `f91c297373989eb882a1c358bf03f1eb6d6010d2272255674b220a2450bffbcb`

Las mejoras administrativas se conservan respecto a Alpha 28 (`37d3da569f563e1174259f67de4d385210e71716`). El trabajo anterior incorpora dichas mejoras en `ec8c04492570c038c1d5be083f661e7755bb2f56`. Este bloque introduce cambios en el perfil del laboratorio y sus validaciones. Se comprobó por HTTP que un administrador válido puede consultar indicadores y que pierde ese acceso al revocar su rol, incluso con el JWT anterior.
