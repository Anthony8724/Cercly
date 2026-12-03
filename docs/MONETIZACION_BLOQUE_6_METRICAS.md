# Bloque 6 · Validación local y métricas de patrocinio

Base `905a8d5c79d30a537d30ca5138535f0b7526c865` en `feat/monetizacion-planes-derechos`.

## Entorno y alcance de la validación

Se inició el proyecto desechable `cercly_b6_aislado` en una copia de `supabase/config.toml`, migraciones y plantillas bajo `/tmp/cercly-b6-local`. Se usaron Supabase CLI 2.119.0 y un socket dedicado de Podman. El entorno tuvo PostgreSQL con PostGIS, Auth, PostgREST, Kong y Storage reales. Las funciones Edge, Realtime y servicios auxiliares se excluyeron del arranque. Los clientes del ensayo apuntaron exclusivamente a `127.0.0.1:54321` y el arnés SQL complementario usó un contenedor aparte sin red. [Desarrollo local de Supabase](https://supabase.com/docs/guides/local-development)

| Capa | Resultado comprobado |
| --- | --- |
| API local de extremo a extremo | Inicio de sesión real y capacidades por rol. Intención, compra con el proveedor Play simulado, derecho Premium y cupos reales del backend local. Carga, firma y descarga de una imagen desde Storage. Rechazo y cancelación con liberación, aprobación con un consumo, publicación en ambas superficies, eventos y consulta del titular, retirada y supervivencia orgánica. |
| Seguridad vía HTTP | Firma alterada y credencial de otra cuenta rechazadas. Dos sesiones autenticadas de una misma cuenta comparten la deduplicación. Dos solicitudes simultáneas producen un solo registro. Se verificó el bloqueo UGC, la retirada entre lectura y escritura, el vencimiento, la revocación de autorización y la denegación HTTP 403 al titular ajeno. |
| Recuperación vía HTTP | Solicitud abortada seguida de una consulta real exitosa desde otra sesión del mismo propietario. |
| Widgets Flutter | Se verificaron por separado la navegación por modos y sesión, selector, tamaños, tema, recorte visible, continuidad de un segundo, cobertura por otra ruta, apertura efectiva y representación de los agregados. |
| Android de extremo a extremo | Bloqueado. ADB quedó sin dispositivos. Pixel_7 terminó con código 139 en dos arranques de solo lectura sin aceleración, uno con SwiftShader y otro con GPU desactivada. El host carecía de `/dev/kvm` y `/dev/dri`. Las capturas reales, el rendimiento en dispositivo y el recorrido completo dentro de Android quedan pendientes. |

La muestra local del recorrido HTTP registró medianas de 9,0 ms en nueve consultas de catálogo y 8,6 ms en ocho envíos de eventos. Son observaciones del ensayo en loopback. La carga representativa y el rendimiento Android quedan pendientes.

## Métricas admitidas

**Impresión válida.** Flutter mide el área pintada que queda dentro de los límites de pantalla y de los recortes de los contenedores de scroll. Exige al menos el 50 % durante un segundo, comprueba las transiciones de ruta y toma una muestra cada 125 ms mientras la tarjeta siga elegible y la pestaña esté activa. Una muestra por debajo del umbral o una pausa excesiva reinicia la ventana. Abrir otra ruta, abandonar la pestaña o pasar a segundo plano interrumpe la medición. La admisión también exige que haya transcurrido un segundo desde la emisión de la credencial del servidor. [Estado de rutas en Flutter](https://api.flutter.dev/flutter/widgets/ModalRoute/isCurrentOf.html)

**Apertura de detalle.** Se conserva la revalidación patrocinada previa al acceso y se confirma que la promoción sigue presente en la ficha. Flutter emite el evento en el primer frame del detalle activo con la promoción objetivo montada. El callback se ejecuta una vez durante la inicialización de la ruta. La métrica representa una apertura en la aplicación.

`patrocinio_catalogo` adjunta una prueba HMAC ligada a sesión, cuenta, asignación, versión y superficie. Las visitas anónimas y las cuentas vinculadas comercialmente a la campaña carecen de prueba de medición. `patrocinio_registrar_evento` verifica sesión actual, firma, antigüedad máxima de 60 segundos, derecho, versión, publicación, superficie, autorización del solicitante y bloqueos del lector. Persiste un recibo y modifica el agregado en la misma transacción. La autoridad sobre las métricas se mantiene en el servidor.

Cada cuenta aporta como máximo un evento de cada tipo por día de Ecuador, asignación y superficie, incluso con varias sesiones. El tope general es 100 aceptaciones diarias por cuenta y tipo. Un bloqueo transaccional por seudónimo protege el límite frente a carreras. Flutter puede reintentar una vez ante un fallo de transporte y conserva la misma prueba. El servidor valida que la exposición sea elegible. Un cliente modificado autenticado aún puede falsear el comportamiento visual para una prueba auténtica, dentro de los límites y verificaciones. La detección de cuentas coordinadas requeriría una etapa adicional.

## Reportes y retención

`patrocinio_estadisticas` aplica la autorización comercial del negocio y el derecho vigente.

- Gratuito conserva la gestión operativa de ficha y promociones.
- Impulso presenta los totales de su promoción patrocinada.
- Estándar añade el rendimiento por promoción.
- Premium añade comparación, superficies y evolución cuando hay al menos dos días medidos.

Los totales son nulos si falta actividad medida. Una fila con actividad puede contener cero para el otro tipo de evento. Los reportes corresponden al derecho vigente y a la instrumentación disponible. Solicitudes de ruta, contactos, ventas y visitas físicas quedan fuera de estas dos métricas.

Los recibos guardan día comercial, seudónimo HMAC diario, asignación, superficie y tipo. El registro conserva el día actual y el anterior, con purga horaria. Los agregados conservan hasta 90 fechas comerciales. La migración registra el job cuando el PostgreSQL dispone de `pg_cron` precargado. En la instancia aislada se verificó un job activo y en la suite SQL se comprobó la purga. El entorno de distribución deberá verificar la disponibilidad y ejecución del job. El evento carece de campos para GPS, correo, IP o identificadores físicos de dispositivo.

## Retirada, frecuencia y sistemas de notificación

El carrusel conserva la revalidación cada 30 segundos en la pestaña visible, antes si vence la campaña, y se limpia ante invalidez local o al reanudar. En una pantalla remota ya abierta, la retirada puede verse al llegar esa revalidación. Al consultar, abrir el detalle o registrar un evento, la elegibilidad se comprueba en el servidor. Las respuestas que llegan después de una invalidación local se descartan. Para esta fase se mantiene la actualización periódica. Suscribir a cada espectador a cambios de campañas añadiría fan-out, integridad de autorización y consumo de conexión.

La proximidad gratuita sigue operando aparte del plan. El beneficio futuro de segmentación y difusión FCM queda en el catálogo y en los contratos comerciales. Este bloque se concentra en superficies y métricas. La siguiente etapa puede implementar el motor de segmentación, programación y deduplicación FCM con simulador y datos sintéticos, una vez validada su revisión de políticas.

## Reproducción

1. Copiar configuración, migraciones y plantillas reales a un directorio local nuevo. Usar `project_id = "cercly_b6_aislado"` y los puertos 54321 y 54322 en una máquina de pruebas. Iniciar Podman con un socket privado y exportar `DOCKER_HOST` solo para la CLI de ese ensayo.
2. Iniciar Supabase en ese directorio excluyendo `realtime,imgproxy,mailpit,postgres-meta,studio,edge-runtime,logflare,vector,supavisor`. Guardar la salida JSON de `supabase start` en un archivo local protegido porque contiene claves sintéticas. Ejecutar `node scripts/test_cercly_monetizacion_integral_local.mjs /ruta/salida-local`.
3. Ejecutar `python3 scripts/test_supabase_security_local.py --postgres-17-6`, `flutter test --no-pub --reporter expanded` y `flutter analyze --no-pub`.
4. En un Android de pruebas disponible, conectar una compilación debug de la rama a ese mismo entorno local mediante transporte autorizado solo para desarrollo. Reproducir autenticación, cambio de modo, simulación de compra y moderación. En modo Usuario, exponer una tarjeta patrocinada con clip horizontal y vertical, abrir el detalle, pasar a segundo plano y volver, cortar la red y restaurarla. Desde el propietario, comprobar ambos contadores. En una segunda sesión, retirar y medir el tiempo hasta el próximo refresco sin perder la promoción orgánica.
5. Detener el proyecto local identificado por `cercly_b6_aislado`. Mantener el registro de pruebas separado de la salida que contiene claves sintéticas.

La candidata sigue en su worktree independiente. La huella del AAB 1.0.0 (27) se verificó contra el valor del Bloque 5.

## Resultados de regresión

- Flutter registró 501 aprobadas y 22 omitidas. Las cuatro nuevas pruebas cubren recorte y continuidad, cambio de ruta, apertura montada y presentación de datos Premium.
- PostgreSQL registró 984 aserciones aprobadas, incluidas 29 nuevas de métricas, y las carreras independientes de compra, reserva y aprobación.
- La integración del proveedor Play simulado conservó sus 23 escenarios aprobados.
- La verificación local de Storage incluyó la descarga firmada. Las cuentas y sesiones de prueba se crearon en Auth local.
- Durante el desarrollo se corrigió la ventana de visibilidad para que descarte las transiciones de ruta y se verificó de nuevo su prueba.

## Archivos del bloque

- `docs/MONETIZACION_BLOQUE_6_METRICAS.md`
- `lib/features/explorar/screens/detalle_establecimiento_screen.dart`
- `lib/features/explorar/screens/explorar_screen.dart`
- `lib/features/explorar/widgets/promociones_explorar.dart`
- `lib/features/promociones/models/promocion_destacada_model.dart`
- `lib/features/promociones/screens/promociones_screen.dart`
- `lib/features/promociones/services/promociones_destacadas_publicas_service.dart`
- `lib/features/promociones/widgets/medidor_impresion_patrocinada.dart`
- `lib/features/propietario/models/panel_propietario.dart`
- `lib/features/propietario/screens/panel_propietario_screen.dart`
- `lib/features/propietario/screens/panel_propietario_secciones.dart`
- `lib/features/propietario/services/panel_propietario_repository.dart`
- `scripts/test_cercly_monetizacion_integral_local.mjs`
- `scripts/test_supabase_security_local.py`
- `supabase/migrations/20261126005705_monetizacion_metricas_patrocinio.sql`
- `supabase/tests/monetizacion_metricas_test.sql`
- `test/medidor_impresion_patrocinada_test.dart`
- `test/panel_propietario_test.dart`
- `test/promocion_navegacion_test.dart`
