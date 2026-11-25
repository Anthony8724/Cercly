# Cercly — Bloque 3 · Compras verificadas con Play simulado

## Base y alcance

La rama `feat/monetizacion-planes-derechos` conserva el núcleo aprobado en `c010298b5fc0d3bb3103e8df8f72189a8da90a70`. La referencia y el contenido de ese commit están en Git. El worktree está en `/tmp`, pero la rama, migraciones, arnés, dobles y pruebas pertenecen al repositorio. Los logs temporales solo son evidencia de ejecución. El arnés reconstruye la base con una imagen local fijada y un contenedor nuevo sin red.

Se conservan los contratos de promociones orgánicas, proximidad, cuentas y moderación UGC. La candidata 1.0.0 (27) conserva su rama y su AAB. Se agregan operaciones de base y un servicio de servidor inyectable. Todavía no hay endpoint desplegable ni cliente Flutter. El catálogo Play devuelve `compra_habilitada = false`.

| Plan | Producto de diseño | Tipo provisional |
| --- | --- | --- |
| Impulso | `cercly_impulso_8d` | Consumible de compra única |
| Estándar | `cercly_estandar_30d` | Consumible de compra única |
| Premium | `cercly_premium_30d` | Consumible de compra única |

El SKU se vincula a la versión del plan. La simulación usa importes nominales del catálogo en el núcleo, sin simular una liquidación fiscal real. La difusión publicitaria mediante notificaciones del sistema permanece bloqueada y está fuera del catálogo vendible.

## Arquitectura

```mermaid
flowchart LR
    C["Cliente autorizado futuro"] --> I["RPC preparar y consultar"]
    C --> V["Puerto privado de recepción"]
    R["Pub/Sub autenticado futuro"] --> V
    V --> Q["Cola PostgreSQL<br/>Huella, sobre cifrado y lease"]
    Q --> W["Trabajador reanudable"]
    W --> G["Puerto Play<br/>Obtener, consumir, listar anuladas"]
    G --> S["Doble local de Play"]
    W --> T["Transacción de adjudicación<br/>Compra, derecho, auditoría y consumo pendiente"]
    T --> Q
    W --> X["Revocación y conciliación"]
```

- `play_productos`, `play_cuentas` y `play_intenciones` fijan el SKU, la cuenta opaca y el contexto de compra generado por servidor. La cuenta opaca es estable para el comprador y el contexto identifica la intención. La interfaz real debe validar con pruebas de licencia la correlación mediante `setObfuscatedAccountId` y `setObfuscatedProfileId` y el uso de este último para el contexto. Se conservan la intención, el comprador, el establecimiento y su versión del plan del núcleo previo.
- `play_recibos` guarda la huella SHA-256 única del token, su estado y confirmación de consumo. `play_trabajos` guarda verificaciones, RTDN deduplicadas por mensaje en la suscripción autorizada y una tarea de consumo por huella. El token recuperable queda únicamente como sobre autenticado AES-256-GCM mientras haya trabajo por resolver. Se borra del trabajo finalizado. La clave se inyecta fuera de PostgreSQL. Los comandos del núcleo reciben la huella como referencia, y el cliente recibe UUID y códigos de estado.
- El trabajador usa `FOR UPDATE SKIP LOCKED` y un lease con caducidad. Al aplicar verifica que el lease siga vigente, serializa por token y establecimiento, y comprueba la vinculación oficial. En el flujo de cliente vuelve a comprobar la sesión original. El núcleo vuelve a comprobar la autorización comercial al adjudicar. Una RTDN autenticada puede recuperar la compra original si Play confirma sus vínculos y el comprador sigue autorizado para ese establecimiento.
- Un resultado `PURCHASED` válido registra la compra, concede el derecho y encola consumo en la misma transacción. La tarea vuelve a consultar Play antes de consumir. Si el proveedor ya lo consumió después de adjudicar, confirma el estado local sin repetir el consumo. Una compra ya consumida que carece de adjudicación local queda incompatible. Los plazos agotados y fallos de transporte reintentan con espera creciente. Ocho fallos temporales consecutivos dejan trabajo para revisión. En caso de cambio de sesión, el comprador original puede retomar la verificación con una nueva sesión válida.
- Una RTDN solo encola una comprobación. Los avisos autenticados de anulación frenan adjudicaciones nuevas del mismo token mientras se confirma el estado. Una cancelación verificada revoca un derecho existente. Voided Purchases puede registrar primero una anulación y evita que una confirmación tardía conceda beneficios. El barrido es paginado y repetible dentro de la ventana oficial. La reversión afecta el derecho comercial y conserva el historial de la promoción orgánica.
- Las nuevas tablas tienen RLS y acceso directo revocado para `anon`, `authenticated` y `service_role`. El transporte privado del arnés usa la conexión dentro del contenedor. La etapa real debe proporcionar una conexión de mínimo privilegio o un comando acotado de servidor, más validación de JWT de Supabase y OIDC de Pub/Sub. Los dobles de verificación de identidad pertenecen a la prueba.

## Puertos implementados y referencia oficial

| Puerto | Contrato local | Contrato que implementará el proveedor real |
| --- | --- | --- |
| `obtener({ paquete, token, signal })` | Devuelve el recurso de prueba v2 como `{tipo, compra}`. `rechazada` es un resultado sintético con estado cancelado. `no_encontrada` conserva la incertidumbre y permite reconsulta. | `GET purchases.productsv2.getproductpurchasev2`. Verificar paquete en la ruta, estados, cuenta, contexto, SKU, cantidad y consumo. El recurso v2 no suministra el importe final. [ProductPurchaseV2](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.productsv2) · [Método](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.productsv2/getproductpurchasev2) |
| `consumir({ paquete, token, producto, signal })` | Cambia el estado de consumo del doble. Permite inyectar un fallo antes de consumir y una pérdida de respuesta después de consumir. | `POST purchases.products.consume`. En el producto consumible, consumir satisface el reconocimiento de Play. Verificar de nuevo tras respuesta incierta y monitorear el plazo de reconocimiento desde `PURCHASED`. [Método](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.products/consume) · [Ciclo de una compra única](https://developer.android.com/google/play/billing/lifecycle/one-time) |
| `recibirRTDN(credencial, entrega)` | Verifica un puerto de autenticación inyectado, suscripción y paquete. Acepta la estructura de Pub/Sub para compra única y anulada. Persiste antes de devolver recepción. | Autenticar el JWT OIDC de Pub/Sub según firma, emisor, audiencia e identidad esperada, además de la suscripción. Consultar Google después de recibir el evento. [RTDN](https://developer.android.com/google/play/billing/rtdn-reference) · [Pub/Sub autenticado](https://docs.cloud.google.com/pubsub/docs/authenticate-push-subscriptions) |
| `listarAnuladas({ paquete, pagina, signal })` | Devuelve páginas de anulaciones sintéticas. La reposición de una página es idempotente. Este flujo admite una unidad por compra. | `purchases.voidedpurchases.list`, paginación, conciliación de anulaciones de una unidad y observación de la ventana de 30 días. Acordar el tratamiento de reembolsos fiscales parciales y reconciliación posterior a la ventana. [Voided Purchases](https://developers.google.com/android-publisher/voided-purchases) |

Las interfaces se verificaron contra documentación oficial consultada el 25 de noviembre de 2026. El servicio actual exige `testPurchaseContext` y el repositorio carece de un transporte de red hacia Google. Para fijar importe, moneda e impuestos reales, cotejar el contrato del catálogo con el pedido y con contabilidad. El valor localizado mostrado en Flutter sirve para informar al comprador. [Orders API](https://developers.google.com/android-publisher/api-ref/rest/v3/orders/get)

## Contratos para Flutter

| Acción futura | Contrato |
| --- | --- |
| Mostrar planes y productos | `monetizacion_planes()` devuelve beneficios de diseño. `monetizacion_play_productos()` mapea códigos y versiones a SKU y devuelve `compra_habilitada = false`. El futuro cliente de compra consulta `ProductDetails` para obtener el precio localizado. |
| Seleccionar establecimiento | Usar el contexto de establecimientos del propietario. El servidor exige el vínculo activo y la autorización comercial aunque la UI muestre la ficha. |
| Crear intención | `monetizacion_play_preparar(establecimiento, plan, solicitud)` devuelve `intencion_id`, beneficiario, versión, SKU, `cuenta_opaca`, `contexto_opaco`, vencimiento y estado. La misma UUID de solicitud devuelve los datos originales. El límite ya aprobado de un derecho activo y una intención pendiente por establecimiento sigue vigente. |
| Iniciar y enviar compra | Al habilitar una etapa de prueba de Play, usar la intención previa para aportar los campos opacos. `launchBillingFlow()` inicia el diálogo. Enviar exclusivamente `intencion` y `token` al futuro endpoint de recepción autenticado. La recepción devuelve estado y UUID de solicitud. |
| Consultar y recuperar | `monetizacion_play_estado(intencion)` devuelve estados de intención, compras y verificaciones, sin referencias ni huellas. Reenviar el token con la intención original desde la cuenta original y consultar la misma solicitud. `monetizacion_resumen(establecimiento)` muestra el historial propio de intenciones y el derecho vigente con fecha de Ecuador. La ruta futura debe soportar recuperación cuando se pierde la correlación local, usando las intenciones propias y la confirmación de servidor. |
| Mostrar errores | Distinguir `pendiente`, `sesion_cambio`, `compra_no_coincide`, `proveedor_no_disponible`, `consumo_por_confirmar`, `vencida`, `incompatible` y estados terminales. Mostrar un identificador de soporte, sin token ni texto devuelto por el proveedor. Una verificación incierta solicita esperar o reintentar la misma operación. |

Los modos Usuario, Propietario y Administrador comparten Supabase Auth. Cambiar al modo Usuario no modifica roles ni cierra la sesión. El panel de Propietario consulta únicamente los establecimientos autorizados, con historial de su cuenta. Las acciones administrativas futuras tendrán permisos propios.

## Pendientes antes de integrar Play

1. Confirmar por escrito la clasificación de los tres paquetes B2B y cerrar condiciones, impuestos y alcance vendible. La publicidad del sistema sigue excluida.
2. Con autorización posterior, preparar producto consumible, perfil de pagos, cuentas de licencia y track de prueba compatible. Confirmar la correlación de compra real con los identificadores opacos, plazo de las intenciones y respuesta de casos cancelados que carezcan de contexto. [Pruebas de Play Billing](https://developer.android.com/google/play/billing/test) · [Correlación](https://developer.android.com/google/play/billing/developer-payload)
3. Aprobar autenticación de cuenta de servicio, Pub/Sub y transporte de base con mínimo privilegio, custodia y rotación de claves, caducidad o eliminación segura de sobres retenidos por incidencias, alertas de consumo y cola de revisión.
4. Acordar la resolución de fondos capturados con intención vencida, compra incompatible o débito en otra moneda. Definir conciliación y soporte para devoluciones parciales y para indisponibilidad que exceda la ventana de Voided Purchases.
5. Para el siguiente bloque, diseñar el panel de propietario y su navegación con un gateway sintético. La implementación de pantallas, el transporte real y los cambios de Play Console requieren autorización nueva.

## Verificación reproducible

Desde un checkout de la rama, ejecutar `python3 scripts/test_supabase_security_local.py --postgres-17-6` con Node y Podman locales. El arnés corre primero las pruebas históricas y comerciales, comprueba la huella de datos antes y después de la migración Play, y luego ejecuta la integración Node con PostgreSQL. El escenario de reinicio lanza otro proceso con la misma clave sintética, recupera la tarea de consumo y comprueba que el lease anterior ya no puede cerrar el trabajo. El script no lee evidencias anteriores para obtener un resultado.

[Suite de integración](../scripts/test_play_billing_local.mjs) · [Migración](../supabase/migrations/20261125214746_monetizacion_play_verificacion_local.sql) · [Servicio](../supabase/functions/_shared/play_billing/servicio.mjs) · [Simulador](../supabase/functions/_shared/play_billing/simulador.mjs)

### Resultado de la ejecución

- PostgreSQL 17.6. 842 aserciones históricas y 58 comerciales, 900 aprobadas en total.
- La carrera histórica observó espera por bloqueo y devolvió `1|1|1`, un derecho, una compra aplicada y una incompatible.
- Play simulado. 23 escenarios aprobados, más el contenedor de pruebas que cuenta Node. Dos verificadores se sincronizaron dentro de la consulta del proveedor y obtuvieron una sola adjudicación y un único consumo. La recuperación de consumo se ejecutó en otro proceso. Se comprobó el resultado de revocación, reembolso y una reserva de proximidad gratuita posterior.
- Regresiones de backend complementarias. 37 pruebas Node y 21 Deno aprobadas. La huella de Auth/public coincidió antes y después de aplicar la migración Play.
- Evidencia local en `/tmp/cercly-security-results-wtp7q8v9`. SHA-256 de `play-billing-local.log` `e250feb2838bf24b3a0f477e278080ca4c1aec7d719b2bb244fd0944082a7da1`.
