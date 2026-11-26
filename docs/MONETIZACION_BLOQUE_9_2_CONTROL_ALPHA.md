# Bloque 9.2 · Compatibilidad del panel Alpha con Billing interno

## Procedencia de Cercly 1.0.1 (28)

El AAB local de Alpha se generó a las 22:25 del 25/11/2026 en el worktree `Cercly-consolidado`. El reflog identifica el HEAD `37d3da569f563e1174259f67de4d385210e71716`. La copia conservada en Descargas coincide byte a byte con `build/app/outputs/bundle/release/app-release.aab` de ese worktree. El SHA-256 de ambas copias es `f91c297373989eb882a1c358bf03f1eb6d6010d2272255674b220a2450bffbcb`. El metadato VCS interno del AAB informa `NO_SUPPORTED_VCS_FOUND`, por lo que la atribución se basa en la salida de compilación original, la copia y el reflog. El commit de consolidación en `origin/develop` `ec0649a6b645d66cf2321271c234111f14319355` apunta al mismo árbol `c2933ee4329e39ee06746ec71df491c1758f760e`.

La publicación de 28 en Alpha es la que confirmó el titular. La comprobación de hash se hizo sobre los archivos locales y no sobre una descarga nueva de Console.

## Qué se conserva

| En Alpha 28 | En el punto inicial `d4247df` | Resultado de la integración local |
| --- | --- | --- |
| Seis indicadores con detalle, incluidos usuarios activos según el inicio de sesión registrado | Existían los indicadores. Faltaba el detalle de usuarios activos con el mismo criterio del resumen | Se integraron el servicio de Alpha y el RPC de detalle restringido al administrador |
| Paginación estable, paginado hasta el final, cruces por lotes y rechazo de páginas parciales | Servicio anterior | Se conservó el servicio exacto de 28 |
| Detalle de solicitudes pendientes que incluye registros y reclamaciones, con solicitante cuando existe | Gestión y estadísticas anteriores | Se conservó la resolución del servicio de 28 |
| Una consulta de detalle por apertura, estado vacío y mensajes de error sin detalles internos | La consulta de detalle se creaba dentro de la construcción del panel inferior | Se integró la pantalla exacta y las pruebas de Alpha |
| Entrada al panel, moderación UGC y estadísticas | Ya presentes | Se conservaron, junto con el navegador por modo que retira las rutas al perder autorización |

El modelo de estadísticas ya coincidía. La única diferencia del panel principal con Alpha es que el diálogo de moderación pertenece al navegador del modo de administración. El modo del propietario, la moderación de patrocinios, la proximidad gratuita y las barreras de Billing de 9.1 permanecen en la rama. La migración de Alpha se conserva con el mismo nombre y contenido para evitar crear una doble historia. El arnés local comprueba que al aplicarla no cambian los datos de `Auth/public`.

## Evidencia de pruebas

- Auth y PostgREST locales verificaron el resumen y el detalle de los seis indicadores. La prueba recorrió 1.007 usuarios registrados y activos, 209 establecimientos y 207 solicitudes y promociones activas con datos sintéticos. Este proyecto local se utilizó exclusivamente para validar estadísticas.
- PostgreSQL aislado sin red aprobó 1.082 aserciones, incluidas 7 nuevas del RPC administrativo sobre permisos, paginación, orden y vigencia. Se verificó la conservación de datos y pasaron las regresiones de Auth, permisos de administrador, UGC, monetización y 23 escenarios de Google Play simulados.
- El intento de ejecutar el guion histórico completo `scripts/qa/admin_estadisticas_test.sql` en el contenedor antiguo quedó incompleto porque a su esquema le faltaba `public.miembros_establecimiento`. El arnés reproducible con todas las migraciones y la prueba HTTP son la evidencia SQL y funcional de esta ejecución.
- Gradle verificó cuatro manifiestos y siete rechazos de configuración. El manifiesto release fusionado mostró `com.cercly.cercly`, código sintético 29, permiso Billing y SDK 9.1.0, receptores de geocercas públicos deshabilitados y componentes de recepción de Firebase excluidos. Pasaron 33 pruebas JVM Kotlin y 8 pruebas del transporte con dobles.
- Flutter aprobó 541 pruebas y omitió 23 en la ejecución general. La prueba HTTP anterior se ejecutó aparte. La nueva prueba de widgets confirmó que, al revocar el modo administrador, se cierra el detalle abierto y sus datos dejan de estar visibles. El análisis estático pasó sin incidencias.

## Preparación del AAB interno

1. Confirmar con el titular en **Probar y lanzar → Últimos lanzamientos y paquetes → Todas las versiones de la app**, y en los borradores de cada track, que el código sigue libre. 29 no aparece según la comprobación reportada por el titular y es el candidato elegido. No se reservó en este bloque. [Explorador de paquetes de Play](https://support.google.com/googleplay/android-developer/answer/9844279)
2. Confrontar **Integridad de la app → Certificado de clave de carga** con la huella local de 27 y 28 `F0:49:86:57:B1:F4:C7:B7:4C:9F:88:9F:44:B7:2A:57:60:98:8F:BD:64:0A:94:D1:D9:A1:E2:F1:C4:85:66:D5`. Preparar la firma de release del worktree de monetización por el canal privado del titular. La firma del APK distribuido se comprueba contra el certificado de firma de la app, que Play gestiona. [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)
3. Configurar el proyecto de licencia separado con Auth de prueba y usuarios sintéticos. Aportar al perfil solo el identificador, URL HTTPS canónica y clave publicable de ese proyecto. Preparar la migración administrativa y las comerciales allí cuando exista autorización. El perfil release exige `CERCLY_ANDROID_BILLING_LICENSE_QA` y `CERCLY_ANDROID_BILLING_LICENSE_RELEASE`, código explícito superior a 28 y excluye Producción, Staging, el simulador comercial del propietario y Firebase publicitario. [Perfil y configuración de licencia](MONETIZACION_BLOQUE_9_1_LICENCIA_PLAY.md)
4. Tras confirmar las dependencias, generar el AAB con paquete `com.cercly.cercly`, versión interna identificable y código libre. Verificar el manifiesto del **propio AAB**, el permiso `com.android.vending.BILLING`, versión SDK 9.1.0, firma de carga, SHA-256 y referencia de backend. Contrastar también que las barreras de conexión con Google, FCM comercial y geofencing público siguen cerradas.
5. Con autorización posterior para subirlo, en **Pruebas internas → Testers** crear una lista de dos o tres cuentas adicionales sin intersección con Alpha. Usar cuentas de licencia en un dispositivo dedicado y comparar ambos listados antes de compartir el enlace. La lista de 31 cuentas de licencia del titular no se incorpora al track por defecto. Crear la entrega en **Prueba interna → Crear versión**, comprobar en el borrador que reconoce Billing y verificar el estado de Alpha 28. Si Console exige desplegar la versión para reconocer el permiso, obtener autorización para ese paso. [Pruebas internas y cerradas](https://support.google.com/googleplay/android-developer/answer/9845334)
6. Antes de pruebas oficiales se mantienen pendientes la clasificación de los paquetes B2B, el control sobre disponibilidad de las opciones de compra, la identidad de Developer API, RTDN autenticada, el entorno de licencia y sus cuentas. Distinguir acceso al track de registro como tester de licencia. Usar instrumentos de prueba únicamente con autorización. [Guía de compras de licencia](https://developer.android.com/google/play/billing/test)

**Veredicto del código del panel: conserva las mejoras de Alpha 28. Veredicto del artefacto: NO-GO hasta verificar el entorno de licencia y el código de Play.** El perfil quedó inspeccionado a nivel de manifiesto Gradle. La verificación sobre un AAB 29 queda pendiente de su eventual generación.
