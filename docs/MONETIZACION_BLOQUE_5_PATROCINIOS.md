# Bloque 5 · Gestión y publicación de patrocinios

El trabajo parte de `8eac38f63bdeb2babcaa79639e7c5d32b95da9cc` en `feat/monetizacion-planes-derechos`.

## Componentes reutilizados

| Componente revisado | Uso en el ciclo de patrocinio |
| --- | --- |
| `PromocionService` y `PromocionesEstablecimientoScreen` | Alta, edición, pausa, eliminación, permisos y carga de imágenes de la promoción orgánica. El propietario puede abrir el editor desde Promociones del panel. |
| `PromocionPublicaService` y `PromocionesScreen` | Catálogo gratuito, filtros, distancia y orden existentes. Los momentos de consulta patrocinada quedan separados del catálogo orgánico. Se comparte la generación de URLs firmadas. |
| `PromocionesExplorar`, `PromocionDestacadaModel` y `PromocionesDestacadasPublicasService` | Se reutilizan el carrusel, las tarjetas «Patrocinado» y el modelo público. El repositorio del carrusel pasa a una única RPC con selección PostGIS. El filtrado de hasta 500 candidatos queda fuera de la ruta de ejecución. |
| `DetalleEstablecimientoScreen` | Revalida la ficha y abre la promoción concreta dentro del detalle existente. |
| `PanelPropietarioScreen` y `monetizacion_panel_resumen` | Selección por establecimiento, cupos, plan e historial. El propietario solicita patrocinio desde Promociones. |
| `PanelAdministradorScreen` y `UgcScreen` | La cola comercial se incorpora a «Denuncias y moderación» y comparte el diálogo de motivo. La cola histórica de denuncias y la moderación UGC conservan sus operaciones. |
| `cercly_comercial_privado` | Catálogo, autorizaciones, derechos, asignaciones, exclusión temporal, bloqueo transaccional y auditoría existentes. |
| `cercly_ugc_privado` y `establecimientos.ubicacion` | Retiradas, bloqueos por lector, sesión efectiva y punto geográfico con índice GiST de la consulta pública previa. |

`promociones_destacadas`, confirmación manual de pagos y las pantallas históricas quedan como legado. La publicación del Bloque 5 utiliza las asignaciones de derechos. [Referencia de PostGIS](https://postgis.net/docs/ST_DWithin.html) · [Permisos de la Data API](https://supabase.com/docs/guides/api/securing-your-api)

## Operaciones

| Operación | Reglas |
| --- | --- |
| `patrocinio_elegibilidad` | Verifica sesión y autorización comercial por establecimiento. La respuesta propone acciones disponibles y la reserva las comprueba de nuevo. |
| `monetizacion_reservar_promocion` | Reutiliza la clave UUID del cliente, exige normas UGC y adquiere el bloqueo transaccional del establecimiento. La reserva ocupa cupo y entra en revisión. |
| `patrocinio_admin_pendientes` y `patrocinio_admin_decidir` | Acceso administrativo. Para decidir exige sesión reciente, motivo y el UUID de la versión revisada. La primera aprobación pasa la reserva a consumo. |
| `patrocinio_accion_propietario` | Permite cancelar, solicitar revisión y elegir principal de un derecho compatible. Revalida la autorización en cada operación. |
| `patrocinio_historial` | Primeras 100 asignaciones por negocio ordenadas por fecha, con cursor temporal en la RPC. La interfaz muestra la primera página. |
| `patrocinio_catalogo` y `patrocinio_publico_vigente` | Devuelven campañas publicadas con derecho vigente, versión moderada, responsable autorizado y contenido visible. El detalle revalida la campaña antes de abrirla. |

El plan y la promoción deben estar vigentes al consultar y al publicar. Suspensión y cancelación se registran aparte del estado contable. Rechazar o cancelar una reserva libera el cupo. Suspender, retirar o borrar una promoción publicada conserva el consumo. Borrar la oferta cierra la asignación para impedir que el mismo UUID la reactive. Una revisión posterior vuelve a autorizar la misma promoción y su mismo cupo, con un UUID de revisión nuevo. Un reembolso retira los beneficios mediante el rango efectivo del derecho.

La versión revisada incluye la fila de la promoción y la identidad y los metadatos del objeto de imagen. Las políticas de Storage impiden sobrescribir o borrar una ruta patrocinada mientras esté enlazada. El editor existente puede subir un objeto nuevo, cambiar la referencia de la oferta y eliminar el anterior. Los cambios de versión requieren revisión y las decisiones quedan en la auditoría con el identificador del moderador.

## Superficies y rotación

**Inicio** tiene hasta ocho tarjetas y una por establecimiento. Estándar se muestra en Promociones. Los establecimientos Premium e Impulso se ordenan en grupos independientes. En cada ventana de cinco minutos avanza un turno cíclico por grupo, a partir de un orden estable por UUID. Con inventario suficiente se intercalan dos posiciones Premium y una Impulso. Los espacios de un grupo sin candidatos se cubren con el otro. Para dos tarjetas se da una a cada grupo y para una tarjeta se alterna la ventaja dos ventanas Premium y una Impulso. Se elige primero la promoción principal vigente dentro de cada establecimiento Premium. Las posiciones y la entrega dependen del inventario y de la elegibilidad de cada consulta.

**Promociones** tiene un módulo patrocinado independiente, con hasta veinte ofertas. PostGIS aplica el radio geográfico, y la consulta aplica ciudad y provincia sin GPS, categoría, subcategoría y texto antes del límite. El catálogo orgánico conserva su orden por distancia y su carga independiente.

Las superficies mantienen resultados en memoria solo para la vista actual. Borran resultados al invalidarse la consulta, ignoran respuestas obsoletas, revalidan al volver a la vista y consultan de nuevo cada 30 segundos en primer plano o antes si vence una campaña. Un cambio UGC local invalida la vista inmediatamente. La retirada en servidor surte efecto en la próxima lectura y al tocar la tarjeta. Una vista abierta en otro dispositivo puede conservar los datos hasta su próxima revalidación. Las imágenes patrocinadas usan URLs de 60 segundos. Sigue pendiente medir la carga de este sondeo con tráfico representativo y validar las políticas contra una instancia local completa de Storage.

Los contratos FCM previstos permanecen disponibles en el modelo comercial. El catálogo patrocinado y las alertas gratuitas por proximidad tienen rutas independientes de consulta. Las pruebas FCM y geofencing se ejecutan con dobles y datos sintéticos.

## Contrato para métricas comerciales

El siguiente bloque puede recibir un evento con `evento_id` UUID, `tipo`, `superficie` (`inicio` o `promociones`), `asignacion_id` y una credencial de exposición emitida por el servidor para esa asignación, superficie y ventana. El servidor asignaría hora y resolvería promoción y establecimiento desde la asignación. Las etiquetas y conteos siguen vacíos hasta disponer de una fuente real.

| Tipo | Condición propuesta |
| --- | --- |
| `impresion` | Al menos 50 % de la tarjeta visible durante un segundo continuo, en primer plano y con la campaña elegible. |
| `abrir_detalle` | El acceso validado a la promoción llega a montar su detalle. |
| `interaccion` | Acción de contenido definida, como mostrar condiciones, dentro de un contexto de exposición válido. |
| `contacto` | Acción para abrir un canal de contacto sin guardar el destino personal. |
| `solicitar_ruta` | Acción para obtener indicaciones. Registra intención de ruta. |

La API debería validar vigencia y credencial, rechazar eventos fuera de su ventana, limitar frecuencia por sesión y deduplicar por `evento_id`. Para impresiones conviene deduplicar además por asignación, superficie, ventana y seudónimo efímero de sesión. Los agregados diarios permiten rendimiento por promoción, establecimiento y superficie sin almacenar GPS preciso. La instrumentación de eventos, consentimiento, retención, reporte y protección antifraude quedan para el bloque de métricas.

## Verificación local

- `python3 scripts/test_supabase_security_local.py --postgres-17-6` crea un contenedor aislado, ejecuta suites pgTAP y el adaptador simulado de Play y observa carreras con dos conexiones PostgreSQL.
- `flutter test --no-pub --reporter expanded` cubre widgets públicos, propietario, moderación, sesión, flujo orgánico y respuestas tardías a cambios UGC.
- `flutter analyze --no-pub` comprueba el análisis estático.

La migración es aditiva y queda preparada en la rama local. La verificación de Flutter y PostgreSQL se realiza por capas. Para el siguiente bloque conviene validar el recorrido completo con Android, PostgREST y Storage locales, e instrumentar impresiones e interacciones válidas.

| Evidencia | Resultado |
| --- | --- |
| PostgreSQL y pgTAP | 955 aserciones aprobadas, 49 nuevas de patrocinio. Se cubrieron los límites 1/6/9, el rechazo, la retirada, el consumo persistente, reembolso, vencimiento, principal, rotación, radio, UGC, Storage y aislamiento de establecimientos. |
| Carreras PostgreSQL | Compras, reservas y aprobaciones aprobadas. La carrera de patrocinio observó esperas sobre el bloqueo transaccional y un único consumo, aprobación y registro público. |
| Integración Node con Play simulado | 23 escenarios aprobados. |
| Flutter | 497 pruebas aprobadas y 22 omitidas por condiciones de las suites. Las cuatro pruebas nuevas cubren reserva desde el panel, moderación por revisión, orden orgánico e invalidación de respuestas previas a una retirada. |
| Análisis estático | Sin incidencias. |
| Regresión de rutas y funciones | 21 pruebas Deno y cinco archivos de prueba Node aprobados. |

Durante la verificación se corrigió la carga asíncrona de la cola dentro de `setState` y se adaptó la lectura de metadatos de imagen al perfil reducido de Storage del arnés. La fixture de Storage amplía sus metadatos dentro de una transacción con rollback.

El worktree independiente de la candidata continúa en `07ec95865d1506d1d475931b45c2823ce6390898`. El SHA-256 del AAB coincide con el registrado en el Bloque 4.

## Archivos del bloque

- `docs/MONETIZACION_BLOQUE_5_PATROCINIOS.md`
- `lib/features/auth/screens/auth_gate.dart`
- `lib/features/explorar/screens/detalle_establecimiento_screen.dart`
- `lib/features/explorar/screens/explorar_screen.dart`
- `lib/features/explorar/screens/navegacion_principal_screen.dart`
- `lib/features/explorar/widgets/promociones_explorar.dart`
- `lib/features/promociones/models/promocion_destacada_model.dart`
- `lib/features/promociones/screens/promociones_screen.dart`
- `lib/features/promociones/services/patrocinio_service.dart`
- `lib/features/promociones/services/promocion_publica_service.dart`
- `lib/features/promociones/services/promociones_destacadas_publicas_service.dart`
- `lib/features/promociones/widgets/patrocinios_admin.dart`
- `lib/features/promociones/widgets/patrocinios_propietario.dart`
- `lib/features/propietario/screens/panel_propietario_screen.dart`
- `lib/features/ugc/ugc_screen.dart`
- `lib/features/ugc/ugc_widgets.dart`
- `lib/shared/solicitud_comercial.dart`
- `scripts/test_supabase_security_local.py`
- `supabase/migrations/20261126001850_monetizacion_patrocinios.sql`
- `supabase/tests/monetizacion_patrocinios_test.sql`
- `test/patrocinios_ui_test.dart`
