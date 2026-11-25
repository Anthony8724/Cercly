# Cercly — Planes y derechos comerciales

## Base y alcance

Rama local `feat/monetizacion-planes-derechos`, basada en `aeda3907509f57937d600a83b43cc06f76528d15`, fuente del AAB 1.0.0 (27). La base conserva la aceptación de normas, las denuncias, los bloqueos, la retirada de contenido y las guardas de geocercas. El worktree de la candidata permanece en `release/cercly-1.0-cerrada`.

| Referencia revisada | Decisión |
| --- | --- |
| `develop` alojado `93caf8e8`, PR #42 | El detalle interactivo de estadísticas y solicitudes sirve de referencia para el futuro panel. Las estadísticas comerciales necesitan medidas propias. |
| `candidate/production-geofencing-private` en `44f703b` | El receptor Kotlin y la reserva autenticada sirven para una futura validación de proximidad. La candidata 27 conserva las guardas Gradle y de manifiesto. |
| `promociones_destacadas`, `confirmar_pago_destacada` y `auditoria_pagos_destacadas` | Se mantienen sus contratos. El motor de planes utiliza sus propias órdenes, estados y auditoría. |
| `promociones`, UGC y proximidad | Conservan sus tablas, políticas, RPC y funciones. La proyección patrocinada lee el catálogo y la moderación. El Radar gratuito sigue consultando promociones orgánicas. |

El registro del AAB está en `Cercly-release-1.0/docs/google-play/RELEASE_1.0.0_27.md`, dentro del worktree de cierre. [PR #42](https://github.com/Anthony8724/Cercly/pull/42)

### Emisor FCM

En la auditoría de solo lectura del 25 de noviembre de 2026, `evaluar-promocion-push` v2 en Supabase Producción `aimubazregckmjchnszf` constaba como `ACTIVE` y con `verify_jwt=true`. Su código alojado tiene la huella `d68ad827538faa77650d00bf5f20271d6850e4e21fa4f846ab3a1ed00b27081b`. La copia alojada carece de la guarda explícita `senderEnabled = false` de la copia en Git. La ruta alojada depende de configuración de servidor, sesión y reserva. En Producción se observaron cero instalaciones FCM activas y cero reservas FCM marcadas como enviadas. La credencial efectiva, la capacidad de envío y la entrega en dispositivos quedan pendientes de verificación autorizada. Esta rama conserva tanto el código local del emisor como los contratos de proximidad. La auditoría detectó además que el RPC privilegiado legado de reserva compartida no comprueba explícitamente las retiradas y los bloqueos UGC. Resolver esa deuda corresponde a la futura validación de A, antes de habilitar avisos de segundo plano.

El futuro mecanismo de difusión interna queda representado en el catálogo con `difusion_interna_prevista`. No genera entregas ni reserva un cupo de FCM. La exposición comercial de ese beneficio requiere reglas, una superficie interna aprobada y revisión de política para cualquier aviso del sistema.

[Emisor en Git](../supabase/functions/evaluar-promocion-push/index.ts) · [Barrera Flutter](../lib/features/notificaciones/push/fcm_environment_policy.dart) · [Funciones de Producción](https://supabase.com/dashboard/project/aimubazregckmjchnszf/functions)

## Datos y estados

El esquema `cercly_comercial_privado` tiene RLS con acceso directo revocado a `anon`, `authenticated` y `service_role` en esta fase. Las operaciones de cliente pasan por RPC acotadas con grants explícitos. Los comandos internos requieren una conexión de base confiable. Estas migraciones se prueban con datos sintéticos y conservan el acceso de prueba dentro del contenedor.

| Tabla | Regla |
| --- | --- |
| `planes` | Clave `(codigo, version)`. Una versión vigente por código. Cambiar términos exige una nueva versión. Las compras y derechos referencian sus términos originales. |
| `autorizaciones` | Permiso explícito por cuenta y establecimiento. Al usarlo se exige vínculo actual como titular o miembro activo. El permiso editorial por sí solo no concede derechos comerciales. |
| `intenciones` | Comprador, beneficiario, versión y UUID idempotente del cliente. Una intención pendiente por establecimiento. Vence a los 30 minutos, decisión local ajustable antes de integrar el proveedor. La primera petición válida fija los parámetros. |
| `compras` | Referencia única por canal. Estados `pendiente`, `rechazada`, `incompatible`, `aplicada`, `revocada`, `reembolsada`. Reutilizar una referencia en otra intención devuelve `duplicada`. |
| `derechos` | Un derecho por compra aplicada y exclusión GiST de períodos efectivos solapados en el mismo establecimiento. El intervalo es `[inicio, fin)`, con inicio en la validación en servidor y 192 o 720 horas exactas. La revocación trunca la vigencia efectiva. |
| `asignaciones` | Reserva por derecho y promoción. El rechazo antes de publicar libera el cupo. Publicar consume el cupo hasta terminar el período, aunque la promoción se desactive, se retire o se elimine. La reserva conserva la versión revisada. Se admite una principal activa por período solo en Premium. |
| `auditoria` | Registro de cambios de autorización, intención, compra, reserva, revisión y reversión, con entidad, momento, identidad del solicitante cuando aplica y motivo. Las llamadas repetidas sin transición no escriben otro evento. |

| Versión inicial | Importe de referencia | Período | Promociones | Carrusel | Estadísticas |
| --- | ---: | ---: | ---: | --- | --- |
| Impulso v1 | USD 4 | 8 días | 1 | Rotación | Básicas |
| Estándar v1 | USD 8 | 30 días | 6 | Sin prioridad | Por promoción |
| Premium v1 | USD 15 | 30 días | 9 | Rotación prioritaria, admite una principal | Avanzadas |

Los importes están en centavos y sirven para validar simulaciones. La etiqueta de carrusel expresa un derecho de plan. El inventario real de superficies, sus pesos y la rotación quedan para el bloque de publicación. Las fechas se almacenan como instantes. El resumen incluye representación de Ecuador en `America/Guayaquil`.

## Operaciones

| Operación | Quién y contrato |
| --- | --- |
| `public.monetizacion_planes()` | Cliente autenticado consulta versiones vigentes y condiciones preliminares. |
| `public.monetizacion_crear_intencion(establecimiento, plan, solicitud)` | Cuenta comercial con sesión vigente. Devuelve un UUID. Repetir la misma petición devuelve el UUID original. Un cambio en parámetros o una intención o derecho incompatibles devuelve conflicto. |
| `public.monetizacion_reservar_promocion(establecimiento, promocion, solicitud, principal)` | Cuenta autorizada con normas UGC aceptadas. Requiere derecho activo, cupo y oferta del mismo establecimiento elegible. Repetir una solicitud devuelve la reserva existente. |
| `public.monetizacion_resumen(establecimiento)` | Cuenta comercial con sesión vigente. Devuelve derecho activo, cupos reservados, consumidos y disponibles, publicaciones vigentes, y las últimas 50 intenciones propias de ese establecimiento. Omite referencias de pago e identidades ajenas. |
| `public.monetizacion_promociones_vigentes(establecimiento)` | Proyección de identificadores, principal, carrusel y vencimiento. Exige derecho vigente, creatividad revisada y vigente, comercio publicable y ausencia de retirada o bloqueo del lector. Aún no tiene consumidor Flutter. |
| `cercly_comercial_privado.fijar_autorizacion(…)` | Operador confiable en base establece la autorización comercial. |
| `cercly_comercial_privado.registrar_resultado_compra(…)` | Comando interno para un resultado ya validado. Comprueba monto, moneda, intención, autorización y ausencia de derecho simultáneo antes de otorgar beneficios. Los ensayos usan el canal `simulado`. |
| `cercly_comercial_privado.resolver_asignacion(…)` | Revisión interna. Vuelve a evaluar vigencia, estado del derecho y coincidencia con la creatividad reservada. Una edición exige rechazar la versión anterior y hacer una reserva nueva. |
| `cercly_comercial_privado.revertir_compra(…)` | Reversión de prueba o conciliación interna. Evita revivir el derecho por una aprobación atrasada y conserva la sucesión de revocación y reembolso. |

Los comandos financieros y de cupos serializan por establecimiento mediante un bloqueo transaccional. Las restricciones únicas y de exclusión protegen el estado persistido. Un resultado tardío, una referencia duplicada o un intento incompatible queda sin derecho. Los intentos incompatibles necesitan resolución humana si un proveedor futuro informa dinero capturado. El modelo permite que un adaptador futuro de Billing verifique el paquete, producto, comprador, precio contractual y estado, y aplique la transición privada de forma idempotente. La referencia real, el ingreso de RTDN, los reembolsos parciales, las notificaciones fuera de orden y el tratamiento tributario se precisarán con ese adaptador.

## Cuenta única y panel futuro

La misma cuenta de Supabase Auth puede cambiar de experiencia entre usuario, propietario y administrador según capacidades vigentes. El cambio es una selección de navegación y no escribe el rol. La comprobación de miembro o titular se combina en el servidor con la autorización comercial explícita. La experiencia de administrador requiere capacidades administrativas reales y sus futuras acciones privilegiadas tendrán permisos propios. El panel del propietario podrá consultar sus establecimientos autorizados, promociones, planes, historial propio y estadísticas. En esta fase, las estadísticas preparadas son cifras de inventario. Las impresiones, eventos de usuario, informes por superficie y las pantallas quedan pendientes.

Antes de cualquier uso alojado, decidir la retención de los UUID pseudónimos de comprador y operador, la supresión o minimización del historial y la representación tras un cambio de titular. La pérdida del vínculo efectivo corta el acceso comercial. Esta fase no modifica el contrato actual de supresión ni conecta datos financieros reales.

## Prueba local

Ejecutar `python3 scripts/test_supabase_security_local.py --postgres-17-6`. El arnés crea un contenedor nuevo sin red con la imagen local fijada. Aplica las migraciones sobre datos sintéticos, ejecuta la regresión histórica, UGC y la suite comercial en el orden de sus contratos, y observa la espera real entre dos transacciones de compra. No usa credenciales de servidores alojados. Los resultados TAP y las consultas de comprobación se conservan en el directorio temporal que imprime el arnés.

[Modelo de datos SQL](../supabase/migrations/20261125213337_monetizacion_planes_derechos.sql) · [Operaciones SQL](../supabase/migrations/20261125213338_monetizacion_operaciones_locales.sql) · [Pruebas comerciales](../supabase/tests/monetizacion_planes_test.sql)

### Evidencia de esta ejecución

PostgreSQL local 17.6, contenedor sin red. Resultado final de 900 aserciones TAP, con 842 de regresión histórica y 58 de la suite comercial aplicada después de UGC. La carrera adicional observó espera `advisory` y el resultado `1|1|1`, que representa un derecho, una compra aplicada y una incompatible.

| Comprobación | Resultado |
| --- | --- |
| Doble compra concurrente | PASS. Dos transacciones observadas y un solo derecho. |
| Duplicación, pago pendiente o incompatible y pago tardío | PASS. Sin derechos adicionales. |
| Cupos, rechazo, publicación, eliminación y principal | PASS. Se libera el cupo antes de publicar y se conserva el consumo después. |
| Establecimiento ajeno y rol de colaborador | PASS. Acciones comerciales rechazadas sin permiso comercial. |
| Vencimiento, retirada y bloqueo | PASS. El contenido queda fuera de la proyección según el derecho y el lector. |
| Revocación y reembolso | PASS. Repetir la operación preserva el historial y un aviso atrasado no reactiva el derecho. |
| Compatibilidad con catálogo orgánico y proximidad | PASS. La huella de Auth/public coincidió antes y después de las migraciones comerciales y de la suite. El RPC de geocerca reservó un aviso gratuito después de revocar el derecho. |

Los logs de esta ejecución están en `/tmp/cercly-security-results-a3538vyk`. El SHA-256 de `monetizacion_planes_test.log` es `078df1b2c5e1813b96e14a55490f98e3e4234820a34e3437a6f82564b14365f1`. El de `commercial-race-result.log` es `81a1fbf13a75cbeab2fed48f0581327e2ac7b7521a5a769d78d3edb11cf20df9`.
