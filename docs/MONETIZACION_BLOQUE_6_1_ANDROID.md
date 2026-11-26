# Bloque 6.1 · Recuperación y validación Android

**25 de noviembre de 2026 · NO-GO para cerrar la validación Android del Bloque 6.** Se ejecutaron en Pixel_7 el acceso, los cambios de modo, la compra simulada y la reserva y el rechazo de un patrocinio. El dispositivo se perdió antes de aprobar y medir la campaña en Android.

## Diagnóstico

| Comprobación | Resultado observado |
| --- | --- |
| Flutter y SDK | Flutter 3.47.5, Dart 3.13.4, Android SDK y Build Tools 36.0.0, ADB 37.0.1 y Emulator 37.1.11. El diagnóstico de Flutter aprobó Android. |
| Hardware y Linux | Fedora 44, kernel 7.2.5, AMD-V y KVM v12 disponibles en el host. El entorno restringido no exponía `/dev/kvm` ni `/dev/dri`. El renderizador del host usó Radeon RX 6600. |
| Fallo original y reproducción | `qemu-system-x86_64-headless` recibió SIGSEGV antes de iniciar Cercly. El arranque sin ventana con KVM, GPU por software y Vulkan deshabilitado volvió a fallar con código 139. El volcado carecía de símbolos suficientes para atribuir el fallo a un componente concreto. |
| Arranque utilizable | Pixel_7 con ventana, aceleración KVM, GPU del host y Vulkan deshabilitado. Arrancó en 26,58 s. ADB registró `emulator-5580 device`, `sys.boot_completed=1` y Android API 37. Se instaló y ejecutó `com.cercly.cercly.localqa` en 1080 × 2400 a 420 dpi. |
| Pérdida del dispositivo | El kernel terminó QEMU, PID 373416, por falta de memoria a las 20:44:17, con 3 943 900 kB de RSS anónimo. Es un incidente posterior al arranque. |
| Segundo arranque | Reducir a 1536 MB y tres núcleos permitió completar otro arranque en 25,77 s. El emulador registró hilos QEMU bloqueados y volvió a desaparecer antes de reanudar la aprobación. No se confirmó la causa de este segundo cierre. |
| Inventario y ADB final | Pixel_7 era el único AVD instalado. `adb devices -l` en el host respondió con lista vacía. No había teléfono USB autorizado ni otro AVD para continuar. |

ADB llegó a instalar y operar la aplicación. El fallo nativo inicial se reprodujo sin ejecutar Flutter ni Cercly. La recuperación usó arranque en frío y modo de solo lectura del AVD, conservando sus datos y configuración persistente. [Aceleración de Android Emulator](https://developer.android.com/studio/run/emulator-acceleration) · [Android Debug Bridge](https://developer.android.com/studio/command-line/adb)

## Evidencia de ejecución

| Prueba | Resultado |
| --- | --- |
| Android · Autenticación y navegación | PASS. La cuenta sintética pasó de Administración a Usuario y Propietario en la misma sesión. Se comprobó el selector con dos negocios y el botón Atrás dentro del panel. |
| Android · Planes, derechos y cupos | PASS. Se consultó el catálogo, se creó la intención Premium desde la app y se vio su estado pendiente. El simulador de servidor verificó y consumió la compra. El panel mostró Premium, vencimiento en hora de Ecuador, 9 de 9 cupos y el estado vacío de estadísticas. |
| Android · Solicitud y rechazo | PASS. La reserva redujo a 8 los cupos disponibles. Moderación rechazó la solicitud desde Android, devolvió el cupo y conservó la promoción orgánica. Se corrigió la imagen PNG sintética de la prueba y se abrió una nueva revisión en la app. |
| Android · Aprobación, publicación y métricas | Sin ejecutar. Supabase local conservó una solicitud pendiente y otra rechazada, 8 cupos disponibles, 0 consumidos y la promoción orgánica visible. Quedan por validar la aprobación, Inicio y Promociones, la impresión, la apertura, las estadísticas con datos y la retirada. |
| Android · UI y conectividad | Se observó el tema oscuro en la resolución nativa y se midió un arranque en frío de la app debug de 3906 ms con ADB. El cambio explícito de tema, el escalado, el cambio de identidad, la pérdida y recuperación de conexión y la revalidación en la pantalla de otro usuario quedaron pendientes. El tiempo de arranque es una observación, sin valor de referencia de rendimiento. |
| HTTP · Regresión real | PASS. Auth, PostgREST, PostgreSQL y Storage locales. Compra simulada, rechazo y cancelación, aprobación de versión, publicación en ambas superficies, bloqueo, deduplicación, métricas, retirada, persistencia orgánica, vencimiento y revocación. Medianas locales de 8,3 ms para 9 consultas de catálogo y 8,0 ms para 8 eventos. |
| Flutter | Compilación debug, análisis estático y suite de Flutter aprobados. 501 pruebas aprobadas y 22 omitidas. Las cifras SQL y Play del Bloque 6 corresponden a la ejecución previa. |

La app y el simulador trabajaron con la instancia `cercly_b6_aislado`. El transporte de Android fue `adb reverse` con modo avión activo. Auth autenticó la cuenta, PostgREST devolvió el derecho y la campaña, y la pantalla de moderación cargó la imagen sintética firmada de Storage. Las capturas reales se guardaron en `/tmp/cercly-b61-evidencias`. Los registros originales de esta sesión están en `/tmp/cercly-b61-doctor.log`, `/tmp/cercly-b61-emulator-kvm.log`, `/tmp/cercly-b61-emulator-host.log`, `/tmp/cercly-b61-emulator-reinicio.log` y `/tmp/cercly-b61-flutter.log`.

## Repetición con teléfono Android por USB

1. Usa este worktree y la instancia desechable `cercly_b6_aislado`. Si está detenida, arráncala siguiendo la preparación del [Bloque 6](MONETIZACION_BLOQUE_6_METRICAS.md). Con el socket Podman dedicado y el directorio de esa ejecución, los comandos exactos son los siguientes. El archivo de estado incluye claves sintéticas y debe quedarse en el host con permisos privados.

   ```bash
   cd /tmp/cercly-monetizacion-planes
   umask 077
   DOCKER_HOST=unix:///tmp/cercly-b6-podman.sock supabase --workdir /tmp/cercly-b6-local start \
     -x realtime,imgproxy,mailpit,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
   DOCKER_HOST=unix:///tmp/cercly-b6-podman.sock supabase --workdir /tmp/cercly-b6-local status \
     --output json > /tmp/cercly-b61-local-status.json
   curl --fail --silent --show-error http://127.0.0.1:54321/auth/v1/health
   ```

2. Crea las cuentas sintéticas y la oferta antes del ensayo. El arnés acepta solo la instancia local esperada. Guarda las credenciales en un archivo nuevo. Usa al titular para los modos Propietario y Administrador y al lector para las métricas. Un dueño que mira sus propias campañas queda excluido de la medición. Genera otro escenario si caducó la oferta sintética, de una hora de vigencia.

   ```bash
   ESTADO=/tmp/cercly-b61-local-status.json
   FICHA="$(mktemp -d /tmp/cercly-b61-ficha-XXXXXXXX)/cuentas.json"
   node scripts/test_cercly_monetizacion_integral_local.mjs "$ESTADO" --preparar-android "$FICHA"
   printf '%s\n' "$FICHA"
   ```

   Del estado de Supabase copia únicamente la clave `PUBLISHABLE_KEY` en un archivo privado de parámetros. El archivo puede tener esta estructura.

   ```json
   {
     "SUPABASE_URL": "http://127.0.0.1:54321",
     "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_...de_la_instancia_local...",
     "CERCLY_ANDROID_LOCAL_QA": true,
     "CERCLY_OWNER_LOCAL_SIMULATION": true
   }
   ```

3. En el teléfono, habilita Opciones para desarrolladores tocando siete veces Número de compilación. Activa Depuración USB, conecta un cable de datos y acepta la clave RSA de este equipo. Activa modo avión y comprueba que Wi-Fi esté apagado para aislar la prueba de Internet. Usa el serial que figure como `device`.

   ```bash
   adb devices -l
   SERIAL=tu_serial_usb
   adb -s "$SERIAL" reverse tcp:54321 tcp:54321
   adb -s "$SERIAL" reverse --list
   flutter run --debug -d "$SERIAL" --dart-define-from-file=/tmp/cercly-b61-defines.json
   ```

   La app QA se instala en otro identificador. Está limitada a Android debug y a la ruta loopback; el reverse lleva esa ruta al gateway local del host. Para la prueba se omite el monitor de proximidad y se excluye la configuración de Firebase. [Depuración en un dispositivo físico](https://developer.android.com/studio/run/device) · [Redirección de puertos por USB](https://developer.chrome.com/docs/devtools/remote-debugging/local-server/)

4. Entra como titular, verifica los tres modos, selecciona el comercio con oferta y, en **Planes**, crea la intención **Premium** de prueba. Confirma del lado del servidor con el simulador ya existente. Actualiza **Inicio** del propietario y comprueba 9 cupos y la fecha de vencimiento.

   ```bash
   node scripts/test_cercly_monetizacion_integral_local.mjs "$ESTADO" --confirmar-android "$FICHA"
   node scripts/test_cercly_monetizacion_integral_local.mjs "$ESTADO" --estado-android "$FICHA"
   ```

5. Solicita el patrocinio desde **Mis promociones**. Verifica que aparezca pendiente en **Administración → Denuncias y moderación → Moderación de patrocinios**. Abre la creatividad, confirma que su imagen carga y aprueba la revisión vigente. Repite la consulta de estado. Espera un solo cupo consumido y una campaña en cada superficie. La prueba negativa puede hacerse primero rechazando con motivo y comprobando la devolución del cupo, luego enviando una nueva revisión.

6. Cierra sesión e inicia como lector. En **Promociones**, mantén al menos la mitad de la tarjeta patrocinada visible durante un segundo continuo y abre su detalle. Comprueba el carrusel de **Inicio** mientras esa tarjeta esté visible. Vuelve al titular y comprueba ambos indicadores, la distribución por superficie y que reabrir desde la misma cuenta no multiplica la cuenta diaria. Guarda el JSON de estado y las capturas reales con `adb -s "$SERIAL" exec-out screencap -p > captura.png`.

7. Retira la campaña desde Administración. Comprueba con una nueva consulta que desaparece de Inicio y Promociones patrocinadas y que la promoción orgánica sigue vigente. Con un segundo dispositivo, deja una pantalla de lector abierta durante la retirada. Comprueba la revalidación al tocar la tarjeta, al volver del segundo plano y al completar el siguiente ciclo de aproximadamente 30 segundos. Ejecuta también cambio de cuenta, Atrás, tema claro/oscuro, escalado de pantalla y fuente, y carga y recuperación. Para cortar la red con las radios apagadas, usa `adb -s "$SERIAL" reverse --remove tcp:54321`; restaura con `adb -s "$SERIAL" reverse tcp:54321 tcp:54321` y reintenta. Quita la redirección al terminar.

El perfil que inició Pixel_7 fue `emulator -avd Pixel_7 -port 5580 -read-only -no-snapshot -no-audio -no-boot-anim -no-metrics -camera-back none -camera-front none -accel on -gpu host -feature -Vulkan`. El cierre queda condicionado a evidencia Android de aprobación, publicación, medición y retirada. La candidata 1.0.0 (27) quedó en `07ec95865d1506d1d475931b45c2823ce6390898` con SHA-256 del AAB `8a0ae136227958ccc44ab9741adc21976e5f645b5e6ea62b3f73f26bb0c6c0c3`.
