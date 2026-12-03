# Bloque 4 · Panel del propietario

Base revisada: `542a71015b5c6b3204e2a68d7b105c6784318ec6`, rama `feat/monetizacion-planes-derechos`. La candidata cerrada se verifica en su worktree independiente en `07ec958`. Su AAB conserva SHA-256 `8a0ae136227958ccc44ab9741adc21976e5f645b5e6ea62b3f73f26bb0c6c0c3`.

## Navegación y auditoría

| Experiencia | Pantallas y contratos reutilizados | Punto de acceso |
| --- | --- | --- |
| Usuario | `NavegacionPrincipalScreen`, `MiCuentaScreen`, exploración, mapa y perfil existentes | Mi cuenta → Cambiar modo de Cercly |
| Propietario | `MisNegociosScreen` para registros, reclamos y solicitudes. `PanelEstablecimientoScreen` para ficha, fotos, horarios, correcciones, preferencias, seguridad de cuenta y cierre de sesión | Inicio → Mi negocio |
| Promociones | `PromocionesEstablecimientoScreen` y sus flujos de alta, edición, pausa y eliminación, con los permisos y el ciclo UGC existentes | Promociones → Gestionar promociones |
| Administración | `PanelAdministradorScreen` y pantallas existentes de solicitudes y moderación. Estadísticas interactivas del PR #42, acotadas al modelo, vista y servicio de estadísticas | Modo Administración |
| Sesión y temas | `AuthGate`, `AccountModeSelector`, `AccountCapabilities`, `ProfileService.loadCapabilities`, `SkyPalette` | Sesión Supabase y tema Cercly Sky en los tres modos |

Las estadísticas administrativas corresponden a los tres archivos revisados del commit `93caf8e85f8a9a6ba898997263bf4af06c40f541`. Se mantuvo el panel administrativo como punto de entrada y se acotó a su navegación el diálogo de moderación. [PR #42](https://github.com/Anthony8724/Cercly/pull/42)

`mis_capacidades()` decide qué modos están disponibles. La preferencia se guarda por UUID en el dispositivo y se aplica después de verificarla. El cambio se hace en la raíz, con un navegador de gestión propio en los modos propietario y administrador. Las rutas, los diálogos en ese navegador y sus mensajes se descartan al salir de un modo o cambiar de sesión. Atrás vuelve a Inicio desde las otras pestañas del propietario. El monitor gratuito de proximidad sigue en la raíz común.

La verificación se ejecuta al entrar, reanudar, cambiar de modo o elegir «Actualizar permisos». En primer plano se consultan las capacidades cada 15 segundos y el panel revalida el negocio y su estado comercial cada 20 segundos. La aplicación retira el acceso cuando el servidor confirma la revocación. Sin una señal remota de cambios, la latencia visual puede alcanzar un intervalo más el tiempo de respuesta. Los permisos efectivos en la base se aplican a cada operación. Si se revoca el último vínculo, la cuenta pasa a un modo autorizado y puede seguir registrando negocios desde Mi cuenta. El estado vacío del panel cubre una cartera sin filas disponibles durante una sesión autorizada.

## Contratos comerciales

| Superficie | Contrato |
| --- | --- |
| Selector de negocios | `EstablecimientoService.listarEstablecimientosDelUsuario` usa relaciones directas y membresías activas. `verificado_en` sustenta el estado de verificación. |
| Promociones activas | `PromocionService.listarPorEstablecimiento` y `PromocionModel.estaVigente`. Estado administrativo de vigencia, distinto de una métrica de impresiones. |
| Catálogo | `monetizacion_planes()` trae nombre, precio de referencia, duración, cupos, carrusel, principal, nivel de estadísticas y difusión prevista. |
| Resumen | `monetizacion_panel_resumen(p_establecimiento)` agrega último período real y promociones patrocinadas vigentes al resumen existente, dentro de una lectura del servidor. Supabase verifica sesión y autorización comercial antes de responder. |
| Compatibilidad | Si falta la RPC consolidada se consultan `monetizacion_resumen` y `monetizacion_promociones_vigentes`. Si también falta el backend base, se informa que el módulo no está disponible y queda accesible la gestión de promociones. |
| Preparación de prueba | `monetizacion_play_productos()` resuelve planes y versiones. `monetizacion_play_preparar` recibe el establecimiento, el plan y una clave UUID reutilizada al reintentar una solicitud incierta. |
| Recuperación y estados | `historial_propio` restaura las intenciones por establecimiento al abrir o recargar. `monetizacion_play_estado` consulta una intención del propio comprador. Las fechas de inicio y fin se leen de los campos de Ecuador calculados por PostgreSQL. |

La migración `20261125215900_monetizacion_panel_resumen.sql` añade una RPC de solo lectura al backend local. La interfaz solo puede preparar intenciones si la compilación no es release, declara `CERCLY_OWNER_LOCAL_SIMULATION=true` y su client Supabase apunta a loopback. La prueba de formulario y transporte usa datos sintéticos de prueba. La verificación, adjudicación, efectos financieros y consumo siguen a cargo del simulador de servidor existente. Flutter no recibe ni transmite tokens de compra en este bloque.

La difusión patrocinada permanece visible como prestación prevista, con disponibilidad pendiente de Google Play. Firebase, FCM y geofencing están fuera de este flujo.

## Estadísticas del negocio

`PanelPropietarioRepository.estadisticas` entrega por establecimiento un mapa de métricas medidas. Una clave ausente significa «Sin datos todavía». Cero queda reservado para una medición real igual a cero. El contrato permanece separado del servicio de estadísticas generales del administrador.

| Métrica | Evento que debería proporcionar la fuente |
| --- | --- |
| Visualizaciones de ficha | Apertura registrada del detalle del establecimiento |
| Aperturas de promociones | Apertura registrada del detalle de una promoción |
| Interacciones | Acción definida y medible sobre una promoción |
| Contactos | Pulsación en un canal de contacto |
| Solicitudes de ruta | Acción para abrir indicaciones |

La cobertura muestra actividad gratuita, resumen de promoción en Impulso, vistas por promoción en Estándar y comparativas y evolución en Premium cuando haya series reales. Las acciones de contacto o ruta carecen de confirmación de resultado comercial o visita. Este bloque carece de instrumentación, gráficos con datos ficticios o captura de GPS para analítica.

## Reproducción

- `flutter test --no-pub`
- `flutter test --no-pub --dart-define=CERCLY_OWNER_LOCAL_SIMULATION=true test/panel_propietario_repository_test.dart` para ejercitar la escritura simulada a través del transporte de prueba.
- `CERCLY_OWNER_CAPTURES=/tmp/cercly-b4-capturas CERCLY_UI_FONT=/ruta/a/fuente.ttf flutter test --no-pub test/panel_propietario_test.dart` para renderizar el panel de día y de noche.
- `python3 scripts/test_supabase_security_local.py --postgres-17-6` para cubrir los permisos PostgreSQL, el aislamiento comercial, las compras simuladas, la concurrencia y las regresiones UGC, FCM y geofencing en datos sintéticos.

La revisión visual corresponde a widgets Flutter renderizados localmente. Las pruebas de contrato HTTP y las pruebas del simulador PostgreSQL se ejecutan por capas.

## Resultado de la validación local

| Comprobación | Resultado |
| --- | --- |
| Análisis estático Flutter | Sin incidencias |
| Suite Flutter con capturas habilitadas | 494 aprobadas y 21 omitidas por condiciones de las suites |
| Adaptador Flutter con simulación explícita | 4 aprobadas. Se verificó la solicitud al transporte de prueba y el bloqueo fuera de loopback. |
| PostgreSQL aislado | 906 aserciones aprobadas, incluidas 64 comerciales y la comprobación adicional de compras concurrentes |
| Play simulado con PostgreSQL | 23 escenarios aprobados, con un único derecho en los casos duplicados |
| Regresiones complementarias | 37 pruebas Node y 21 Deno aprobadas |
| Candidata cerrada | Commit y SHA-256 del AAB coinciden con la verificación de origen |

Las capturas muestran establecimientos y operaciones sintéticas. La validación en Android con una instancia Supabase local completa sigue pendiente. Antes de avanzar a publicación comercial, verificar ese flujo, definir la fuente de cada métrica y decidir si se necesita propagación de revocaciones en tiempo real. El siguiente bloque recomendado conecta las promociones patrocinadas a sus cupos, estados UGC y reglas de publicación.
