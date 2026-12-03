# Actualización: calificaciones y búsqueda inteligente

Registro persistente de progreso. Rama `feature/ratings-smart-search`, creada desde
`develop` en `ec0649a` (PR #45). Sin secretos. Actualizar al cerrar cada bloque.

## Estado por bloque

| Bloque | Estado | Evidencia |
|---|---|---|
| 0. Auditoría | Completado | Este documento |
| 1. Backend de calificaciones | Completado (local, PG16 y PG17) | Migración `20261203090000`, 84/84 pgTAP en supabase/postgres 17.11 (moderar exige sesión reciente de administrador), concurrencia 40 y 60 sesiones |
| 2. Frontend de calificaciones | Completado en local; falta PostgREST real y dispositivo | Flag `CERCLY_CALIFICACIONES` (apagado), resumen embebido, detalle con estrellas, degradación segura; 48 pruebas Flutter nuevas |
| 3. Productos y servicios | Completado (local, PG17) | Migración `20261203150000`, 79/79 pgTAP (incluye denuncia → revisión → retiro de punta a punta) + 9 casos en la suite del buscador (122/122), harness oficial en verde; panel detrás del flag `CERCLY_OFERTAS` (apagado), 38 pruebas Flutter nuevas |
| 4. Motor de búsqueda | Completado (local, PG17) | Migración `20261203120000`, 113/113 pgTAP, harness oficial en verde, rendimiento realista y extremo en `docs/BUSQUEDA_V2.md` |
| 5. Interfaz del buscador | Completado en local; falta PostgREST real y dispositivo | Flag `CERCLY_BUSQUEDA_V2` (apagado), vuelta automática al buscador anterior, 30 pruebas Flutter nuevas |
| 6. Paneles y moderación | Completado en local; falta PostgREST real y dispositivo | Tarjeta de estadísticas del propietario y listado/moderación del administrador detrás de `CERCLY_CALIFICACIONES`; 20 pruebas Flutter nuevas |
| 7. Calidad y seguridad | Completado en local | Harness 49 ejecuciones en verde, PG17 1168/75 (75 = `develop`), concurrencia sin errores, Flutter 681/28/0. Sin dispositivo ni PostgREST real (ver «no probado») |
| 8. Despliegue | Paquete de Staging preparado, **sin ejecutar** | [`DESPLIEGUE_BLOQUE8_STAGING.md`](DESPLIEGUE_BLOQUE8_STAGING.md): plan 51 + 3 de lista cerrada, reversión probada, comprobaciones de solo lectura. Espera autorización |
| 9. Versión | Pendiente | 1.1.0, versionCode ≥ 31 (confirmar en Console) |

## Bloque 0. Diagnóstico del estado real (03/12/2026)

**Git.** `main` (d5cee02) está muy atrasada (8 migraciones, 1.0.0+1); la base real es
`develop`. `feature/busqueda-por-producto` apunta al mismo commit que `develop`, sin
trabajo propio. Ramas vivas relevantes: `release/play-store-0.1.9-26`,
`candidate/production-geofencing-private`. Tag `v0.1.8`.

**Versión.** `pubspec.yaml` dice `0.1.9+26`, pero las compilaciones se hacen con
`--build-name/--build-number`. *Corregido el 03/12:* después de 1.0.0 (27) se generaron
1.0.1 (28), un borrador 29 y **1.0.3 (30)** (`docs/MONETIZACION_BLOQUE_9_10_BILLING_FUNCIONAL.md`
en `feat/monetizacion-planes-derechos`; AAB verificado en `~/Descargas`). **El último versionCode
usado es 30.** La próxima versión será **1.1.0 con versionCode ≥ 31**, pendiente de confirmar en
Play Console.

**Supabase.** *Corregido el 03/12:* **Producción tiene 51 migraciones**: las 44 de `develop`
(incluida `20261125180000`) más 7 del lote 1.0.3 aplicadas el 28/11 (`20261125213337`,
`…213338`, `…215900`, `20261126001850`, `…005705`, `…024942`, `20261128145952`). Se
verificó contra el plan aplicado: precondición = las 44 de `develop`, estado final = 51 y el
100 % del texto de las 7 presente en el plan. Las otras 4 migraciones de
`feat/monetizacion-planes-derechos` (`…214746`, `…022222`, `…122041`, `…085703`) **no** están
en Producción. Staging tuvo SQL aplicado desde el Dashboard sin historial
(`docs/demo-019-...`). Antes de desplegar: `supabase migration list` en cada entorno.
**El plan de despliegue del Bloque 8 parte de esa cadena de 51 migraciones.**

**Buscador actual.**
- Con ubicación: RPC `buscar_establecimientos_cercanos` (SECURITY INVOKER, así hereda
  el RLS UGC de retiros y bloqueos). `LIKE '%término%'` sobre nombre, categoría y
  subcategoría con `translate` de tildes. Orden solo por distancia. No usa descripción,
  promociones, sinónimos ni similitud. Sin índices de texto.
- **Defecto:** sin ubicación, `EstablecimientoPublicoService.listar` descarga una página
  de 20 filas ordenadas por nombre y filtra el término en Flutter. La mayoría de
  coincidencias nunca aparecen y la paginación queda incoherente.
- Flutter ya tiene debounce de 450 ms, control de respuestas obsoletas por versión y
  páginas de 20 (`ExplorarController`).

**Infraestructura previa.** No existe nada de calificaciones, productos, servicios ni
etiquetas. Extensiones: solo `postgis` (esquema `extensions`). `pg_trgm` y `unaccent`
no están instaladas en ninguna migración. Taxonomía: 14 categorías y 57 subcategorías,
útiles como semilla del diccionario de sinónimos.

**Seguridad existente que condiciona el diseño.**
- UGC (`20261120034446`): políticas RESTRICTIVE de catálogo con
  `cercly_ugc_privado.visible_fila` (retiros por moderación y bloqueos por persona).
  Escrituras de contenido exigen aceptación de normas por trigger.
- Sesión vigente: `cercly_ugc_privado.exigir_sesion()` valida `session_id` contra
  `auth.sessions`.
- **Eliminación de cuentas:** `tiene_dependencias` trata como dependencia cualquier FK
  hacia `auth.users`/`usuarios` que no esté en una lista cerrada
  (`es_referencia_identidad_plataforma`). Toda tabla nueva con identidad debe
  registrarse ahí; si no, todas las supresiones pasan a revisión manual.
- Una guarda impide `delete from auth.users` sin caso autorizado.
- Gestión de negocio: `puede_gestionar_establecimiento` (propietario, miembro activo o
  administración). Fichas OSM pueden no tener propietario.

**Feature flags.** Solo `--dart-define` en compilación. La activación gradual se hará
con flags de compilación y migraciones aditivas; el RPC antiguo se conserva para las
versiones distribuidas.

**Entorno de esta sesión.** Sin Flutter SDK (storage.googleapis.com y pub.dev
bloqueados), sin registros de contenedores, sin push a GitHub (la app de GitHub no
tiene acceso de escritura). Se montó PostgreSQL 16.15 + PostGIS 3.4 + pgTAP locales:
`scripts/sql_local_pg/aplicar_migraciones_local.sh` emula la plataforma
(`supabase/tests/local/plataforma_supabase_local.sql`) y aplica todas las migraciones.
Única adaptación: quitar `MAINTAIN` (privilegio de PG17) en servidores <17.

**Línea base SQL (44 migraciones, PG16 local):** 622 comprobaciones aprobadas.
Suites con fallos previos ajenos a este trabajo: dependen del fixture OSM de Tulcán
(`consulta_establecimientos_cercanos`, `importacion_osm_tulcan`,
`promover_osm_establecimientos`, `security_access`) o son anteriores a la exigencia de
sesión vigente/normas UGC (`correcciones_*`, `registro_nuevo_establecimiento`,
`supresion_revisada`, `admin_estadisticas`). Idénticos antes y después del Bloque 1.

## Bloque 1. Decisiones de backend de calificaciones

Migración `20261203090000_calificaciones_establecimientos.sql`.

- **Calificaciones en esquema privado** `cercly_calificaciones_privado.calificaciones`,
  sin grants para `anon`, `authenticated` ni `service_role`. Nadie consulta identidades
  por la API. Una fila por persona y negocio (`unique`), `smallint` con CHECK 1..5, FK
  con cascada a `auth.users` y `establecimientos`.
- **Resumen precalculado** `public.resumen_calificaciones` (total, suma, distribución,
  `promedio` generado). Se eligió frente a agregación en cada consulta porque listados,
  mapa y búsqueda necesitan el promedio de muchas fichas a la vez: lectura O(1) por
  ficha, sin N+1 y apto para ordenar. Se mantiene por trigger con deltas bajo bloqueo
  de fila (`insert … on conflict do update`), correcto con concurrencia. Clientes:
  `select` solo de `establecimiento_id, total, promedio, actualizado_en`; sin escritura.
  RLS hereda la visibilidad del catálogo. Sin fila = «Sin calificaciones».
- **RPC (`authenticated`, SECURITY DEFINER, `search_path=''`, sesión vigente):**
  `calificar_establecimiento(uuid, integer)` (alta o edición atómica, devuelve
  `nueva`, `total`, `promedio`), `eliminar_mi_calificacion`,
  `mi_calificacion_establecimiento`, `estadisticas_calificaciones_establecimiento`
  (propietario, miembro o administración: distribución y últimos 30 días),
  `admin_calificaciones_establecimiento` (listado sin identidad con señales
  `cuenta_reciente` y `altas_autor_24h`), `admin_moderar_calificacion` (excluir o
  restaurar con motivo de 10–500 caracteres; nunca cambia estrellas). DEFINER es
  necesario porque las tablas no tienen grants de cliente; cada función comprueba la
  autorización explícitamente.
- **Reglas en servidor:** solo fichas aprobadas, publicables, no retiradas ni de un
  responsable bloqueado por quien califica; propietario y miembros activos excluidos;
  cuota de 30 altas nuevas por persona en 24 h (serializada con advisory lock; editar no
  consume cuota). Las fichas OSM sin propietario sí se pueden calificar.
- **No se exige aceptación de normas UGC** para calificar: no hay texto ni imágenes.
  Decisión revisable.
- **Las denuncias UGC no incluyen calificaciones:** sin contenido que denunciar. La
  moderación es administrativa, con traza en `cercly_calificaciones_privado.moderacion`
  (sin FK a la calificación ni identidad del autor, para sobrevivir a la supresión).
- **Eliminación de cuentas:** se amplió `es_referencia_identidad_plataforma` con
  `calificaciones.usuario_id` (cascada) y `moderacion.actor_id` (set null). Definición
  copiada de `20261120034446` más dos filas. ACL de la función verificada idéntica.
- No se usa lenguaje de «visita verificada».

**Pruebas Bloque 1 (reales, PG 16.15 local, datos sintéticos `@cercly.test`):**
- `supabase/tests/calificaciones_establecimientos_test.sql`: **80/80**. Cubre rango 0/6,
  negativos y decimales (`22P02`, como PostgREST), nulos, duplicados, edición sin
  incremento, eliminación con recálculo, anónimo, sesión revocada, ficha pendiente, no
  publicable, retirada, bloqueada e inexistente, propietario y miembro por llamada
  directa, lectura de identidades y distribución por REST, manipulación del contador,
  estadísticas ajenas, permisos de moderación, traza, recálculo completo, cuota,
  supresión de cuenta por el flujo oficial y borrado de establecimiento.
- `scripts/sql_local_pg/concurrencia_calificaciones_local.sh` (40 sesiones paralelas):
  misma persona → 1 fila y total 1; 40 personas → total 40 sin pérdidas; ediciones y
  borrados mezclados → resumen igual al recálculo; 0 errores.
- Regresión: 31 suites existentes con salida idéntica antes y después.

**No probado aún:** PostgREST/HTTP real, Staging.

### Validación en el entorno habitual (03/12/2026, otra sesión con Podman)

El parche llegó ya aplicado como `fc0c901` (mismo `patch-id` que
`cercly-bloque1-calificaciones.patch`); no se volvió a aplicar. `develop` no avanzó
desde `ec0649a`: sin conflictos.

Entorno: imagen local `supabase/postgres` 17.11.0.002 fijada por digest
(`sha256:04501663…`, la misma de `scripts/test_supabase_security_local.py`),
contenedor nuevo con `--network none --rm --pull=never`, bootstrap
`scripts/sql/security_platform_bootstrap.sql`, migraciones como `postgres`. Runner
nuevo: `scripts/sql_local_pg/suites_supabase_pg17.sh` (TAP por suite y
`resumen.tsv`). Solo datos sintéticos `@cercly.test`.

| Corrida | Migraciones | Suites PASS/FAIL | Comprobaciones ok / not ok |
|---|---|---|---|
| Línea base `origin/develop` | 44 | 17 / 14 | 637 / 75 |
| Rama con Bloque 1 | 45 | 18 / 14 | 717 / 75 |

- `calificaciones_establecimientos_test`: **80/80**.
- Las 31 suites existentes producen salida TAP idéntica línea a línea en ambas corridas.
  Las 14 que fallan son las mismas fallas previas del diagnóstico (sesión UGC vigente,
  normas UGC, fixture OSM). La línea base PG17 (637) difiere de la PG16 (622) por el
  motor, no por el Bloque 1.
- Concurrencia (`concurrencia_calificaciones_local.sh`, ahora con modo
  `CERCLY_CONTENEDOR`): 40 sesiones → A) 1 fila, total 1; B) 40/40, suma = recálculo;
  C) 27 = 40 − 13 borrados, resumen = recálculo; 0 errores. Repetida con 60 sesiones en
  contenedor nuevo: 1/1, 60/60, 40 = recálculo, 0 errores.

**Ensayo sobre la cadena equivalente a Producción.** Producción tiene 51 migraciones
(ver más abajo): las 44 de `develop` más 7 del lote 1.0.3 que viven solo en la rama
local `feat/monetizacion-planes-derechos` (`20261125213337`, `…213338`, `…215900`,
`20261126001850`, `…005705`, `…024942`, `20261128145952`). Se montó ese árbol + el
Bloque 1 (52) con el bootstrap de esa rama (añade `is_anonymous`, `banned_until` y
`auth.sessions.not_after`, que exige `…024942`):
- Calificaciones **80/80**.
- Con y sin el Bloque 1, las suites de `develop` y las 7 suites de monetización dan
  resultado idéntico. Las diferencias frente a `develop` (`fcm_promotions_rules`,
  `geofencing_shared`) y las fallas de las suites de monetización vienen del lote 1.0.3
  y de las migraciones excluidas de Producción, ya documentadas el 28/11.
- El lote 1.0.3 no redefine `es_referencia_identidad_plataforma` ni crea FK aplicadas
  hacia la identidad, así que la redefinición del Bloque 1 no pierde entradas.

## Hallazgos del 03/12 que corrigen el Bloque 0

- **Versión.** Existen compilaciones posteriores a 1.0.0 (27): `Cercly-1.0.1-28` (25/11) y
  `Cercly-1.0.3-30` (28/11, AAB verificado con versionCode 30). Se usaron los
  versionCode 28 a 30, así que la próxima entrega necesita **versionCode ≥ 31**. La
  propuesta 1.1.0 sigue siendo mayor que 1.0.3; confirmar en Play Console.
- **Producción.** El 28/11 se aplicaron 7 migraciones del lote 1.0.3: Producción tiene 51,
  no 43 ni 44. Ese código no está en `develop` ni en `origin`: solo en la rama local
  `feat/monetizacion-planes-derechos`. Esta rama parte de `develop` y no incluye ese
  lote. Antes del Bloque 8 hay que decidir cómo se integran ambas líneas.
- **Decisión del titular (03/12), opción (b):** la rama de monetización se subió a origin
  (`c139647`) y se integra en `develop` con el PR #46. El informe de verificación está
  comentado en el PR. Bloqueo: las 4 migraciones no aplicadas rompen la eliminación de
  cuentas en el esquema del repositorio (FK sin registrar). Después de la fusión:
  rebase de esta rama sobre el nuevo `develop`, regresión completa (51 + nuevas) y solo
  entonces Bloque 2. El Bloque 4 (SQL) avanza mientras tanto.

## Bloque 4. Motor de búsqueda (03/12/2026, local)

Diseño, ponderaciones, pruebas y mediciones: [`BUSQUEDA_V2.md`](BUSQUEDA_V2.md).

- RPC nuevo `buscar_establecimientos_v2` (`SECURITY INVOKER`) y `sugerencias_busqueda`.
  `buscar_establecimientos_cercanos` no cambia.
- Texto completo en español con `unaccent`, trigramas para errores ortográficos y un
  diccionario de sinónimos sembrado desde la taxonomía, más términos de Ecuador.
- La relevancia manda. La distancia y la media bayesiana (m = 3,5, C = 5) solo
  complementan, con un factor de 1 a 1,25. Los patrocinios no puntúan.
- Corrige el defecto de búsqueda sin ubicación: el listado sin texto se pagina en el
  servidor.
- Validación en supabase/postgres 17.11 con Podman sin red, con las suites ejecutadas
  como `supabase_admin`: suite nueva 113/113, también con el fixture OSM cargado.
  Las 32 suites existentes no cambian. La regresión completa se repite tras el
  rebase.
- Rendimiento (medianas, como `anon`; detalle en `BUSQUEDA_V2.md`):
  - realista (OSM de Tulcán + 20 000 sintéticas, 1,3 % por término): de 4 a 57 ms;
  - extremo (50 000, 9 % por término): de 4 a 415 ms. «cortarme el pelo» supera los
    300 ms. Queda como mejora futura con criterio de activación (latencia real
    en Producción > 300 ms); la opción preferida son columnas `tsvector` guardadas.
  - El RPC antiguo tarda 4,6–5,0 s.
- No aplicado en Staging ni en Producción. Las extensiones no están autorizadas por ahora.
- Sin datos de negocios reales: el diccionario solo contiene términos genéricos y las
  pruebas usan `@cercly.test`.

## Pendientes y riesgos abiertos

- Confirmar en Console el último versionCode usado (≥ 30 según los AAB locales) y la versión de esta entrega.
- Verificar con `supabase migration list` qué migraciones tiene cada entorno.
- `pg_trgm`/`unaccent`: **no autorizado por ahora** (decisión del 03/12). Van en el
  paquete del Bloque 8 y se aplican primero solo en Staging.
- Ejecutar `flutter analyze`/`flutter test` en una máquina con Flutter 3.47.3 cuando
  haya cambios Dart.
- Actualizar la declaración de seguridad de datos de Play: las calificaciones son
  contenido generado por usuarios vinculado a la cuenta.

## Integración tras el PR #46 (03/12/2026)

- `origin/develop` = `c743df5` (merge commit del PR #46; CI «Validar Cercly STAGING»
  en verde, run 47049248765, según el titular).
- Rebase de `feature/ratings-smart-search`: los 14 commits propios se conservan
  idénticos (`git range-diff` sin cambios de contenido). Ninguno estaba ya en
  `develop`: `99ae4a3` (runner como `supabase_admin`) no forma parte de `c743df5` y se
  reaplicó como `dc61cff`. Sin conflictos. Antes se creó la rama de respaldo
  `backup/ratings-antes-rebase-202612030121`.
- `git am bloque1-fix-lista-supresion.patch`: se aplicó sin conflictos (`9085590`).
- Manifiesto del harness: `20261203090000` y `20261203120000` al final de la cadena,
  con sus suites, la huella de datos y una nueva pasada de las suites de supresión
  (`26a2f66`).
- Resultados contra la línea base `c743df5`:
  - **Harness oficial** (`scripts/test_supabase_security_local.py`): «Todas las
    suites SQL aprobaron», salida 0, 46 ejecuciones de suite sin fallos.
    Calificaciones 81/81 y buscador 113/113; la supresión con los Bloques 1 y 4 da
    24/24, 42/42 y 15/15; Play simulado 24/24.
  - **`suites_supabase_pg17.sh`**, como `supabase_admin`:
    - `c743df5`: 56 migraciones, 883 ok / 75 not_ok, 23 PASS / 15 FAIL;
    - rama: 58 migraciones, 1077 / 75, 25 / 15.
    - La diferencia son las dos suites nuevas (81/81 con la guarda de FK, ok 13 y
      14, y 113/113). Las demás tienen salida TAP idéntica, salvo marcas de tiempo.
    - Los 75 not_ok y los 15 FAIL son los de `develop`. `admin_estadisticas_alpha`
      necesita la semilla del harness, donde pasa 7/7.
  - **Flutter** (`d2fbaf8`, mismo Dart que `c743df5`): analyze sin incidencias; 545
    aprobadas, 28 omitidas, 0 fallos.
- Push con `--force-with-lease` solo de esta rama: `10b2c5c...d2fbaf8`.

## Bloque 2. Frontend de calificaciones (en curso)

- **Flag** `CERCLY_CALIFICACIONES` (`lib/config/calificaciones_options.dart`):
  - apagado por defecto;
  - apagado, la app no pide `resumen_calificaciones` ni llama a las RPC de
    calificaciones, así que es compatible con Producción sin la migración;
  - activación: `--dart-define=CERCLY_CALIFICACIONES=true`, solo contra un backend con
    `20261203090000`.
- **Capas** (`lib/features/calificaciones/`):
  - modelo `ResumenCalificacion`;
  - repositorio `CalificacionRepository` y `CalificacionService` (RPC y lectura de una
    fila de resumen);
  - `CalificacionController` (`ChangeNotifier`): el único que consulta;
  - widgets sin consultas: `ResumenCalificacionView` y
    `CalificarEstablecimientoCard`.
- **Sin N+1:** el listado, el mapa y el detalle reciben el resumen embebido en el
  mismo `select` de establecimientos (`resumen_calificaciones(total,promedio)`, 1:1
  por PK = FK). Solo se usan columnas con grant público.
  - Al abrir el detalle se hace una sola llamada (`mi_calificacion_establecimiento`)
    y solo si hay sesión.
  - Tras eliminar se relee una fila de resumen.
- **Presentación:**
  - «★ 4,6 (28 calificaciones)», con coma decimal; en tarjetas, «4,6 (28)»;
  - «Sin calificaciones» cuando no hay fila, nunca cero estrellas.
- **Detalle:**
  - cinco estrellas con etiqueta y `Semantics` («4 estrellas: Buena») y área táctil
    de 48 px;
  - estados de carga y de guardado, confirmación (SnackBar) y error;
  - edición tocando otra estrella y eliminación con diálogo de confirmación;
  - colores Sky (`warning` para las estrellas), probado con los temas día y noche.
- **Errores:** mensajes fijos en el cliente por SQLSTATE, sin texto técnico del
  servidor. 42501: «No puedes calificar un establecimiento que administras». P0002: no
  disponible. 54000: límite diario. 28000: sesión vencida, con botón para iniciar
  sesión. 22023/22P02: rango. También errores de red.
- **Degradación segura** (`CalificacionesDisponibilidad`, estado de la sesión).
  Aplica con el flag encendido contra un backend sin la migración:
  - si el select con `resumen_calificaciones` responde PGRST200, PGRST201, PGRST205
    o 42P01, se repite **una sola vez** sin el embebido;
  - lo mismo si `mi_calificacion_establecimiento` o `calificar_establecimiento`
    responden PGRST202 o 42883;
  - en ambos casos las calificaciones se ocultan el resto de la sesión en la tarjeta,
    el mapa y el detalle, y el evento solo se registra en modo debug.
  - Un error ajeno (por ejemplo 500/XX000) no se reintenta ni oculta nada.
  - Hallazgo: con `.maybeSingle()` (detalle por id), postgrest-dart entrega el
    estado HTTP como código y el JSON del error en el mensaje. El código se extrae
    de ese JSON; sin esto, el detalle por id no se degradaba.
- **Propietario:** el detalle no muestra las estrellas cuando la persona es el
  `propietario_id` de la ficha. El servidor también excluye a los miembros.
- **Pruebas:**
  - `test/features/calificaciones/`: 48 pruebas de repositorio, controlador,
    widgets y degradación. Las de degradación usan un PostgREST local mínimo
    sobre HTTP real para el listado, con y sin ubicación, y para el detalle por id;
  - suite completa: 593 aprobadas, 28 omitidas, 0 fallos (línea base 545 / 28);
  - `flutter analyze`: sin incidencias.
- **Pendiente:**
  - comprobar el embebido y las RPC contra PostgREST real (Staging, cuando se
    autorice), porque en local no hay PostgREST;
  - prueba manual en dispositivo;
  - resultados de búsqueda v2 (Bloque 5);
  - panel del propietario con distribución (Bloque 6);
  - cola de moderación en el panel administrativo (Bloque 6).

## Bloque 3. Productos y servicios (03/12/2026, local)

- **Sin estructura reutilizable.** `cercly_comercial_privado.play_productos` es el
  catálogo de facturación de Google Play. Se crea `public.ofertas_establecimiento`
  (producto, servicio o palabra clave). No es una tienda: sin precios, inventario,
  pedidos ni facturación.
- **Sin identidad.** La tabla no tiene ninguna FK hacia `auth.users` y desaparece en
  cascada con el establecimiento. No se toca `es_referencia_identidad_plataforma`;
  la guarda de la suite de calificaciones sigue pasando (81/81).
- **Lectura (RLS):** el público ve solo lo publicado de fichas aprobadas, publicables
  y visibles según `visible_fila('oferta', …)` (retiros y bloqueos). Quien gestiona
  el negocio ve también lo oculto. `creado_en` no se expone.
- **Escritura, solo por RPC** (`guardar_oferta_establecimiento`,
  `eliminar_oferta_establecimiento`, `ofertas_establecimiento_gestion`):
  - sesión vigente, `ugc_exigir_normas`, `puede_gestionar_establecimiento`;
  - rechazo si la ficha o su responsable están retirados; un elemento retirado
    solo puede eliminarse;
  - el disparador `ugc_aceptacion` también protege la tabla.
- **Límites:** nombre 2–60, descripción ≤ 160, palabra clave ≤ 40 caracteres y
  ≤ 3 palabras sin listas; 80 productos y servicios, 20 palabras clave y 40 altas
  por día y establecimiento. Antispam: sin enlaces, correos, teléfonos ni
  caracteres repetidos.
- **Duplicados:** restricción única sobre el nombre normalizado (minúsculas, sin
  tildes ni signos), también entre tipos.
- **Moderación:** nuevo tipo de denuncia `oferta` en `ugc_denunciar`,
  `negocio`, `visible_objetivo` y `ugc_contexto_denuncia` (redefinidas desde
  `20261120034446`, sin otros cambios).
- **Buscador:** `cercly_busqueda.candidatos` se redefine con una sola novedad, la
  señal de ofertas publicadas. Pesos en `docs/BUSQUEDA_V2.md`: producto o servicio
  0,75–0,95 y palabra clave 0,70–0,90, siempre por encima de la categoría genérica
  (0,45) y de la subcategoría por sinónimo (0,60). Las fichas sin elementos siguen
  encontrándose igual; la migración no inserta datos.
- **Hallazgo:** redefinir `candidatos` en otra sesión fallaba con «permission denied
  to set parameter pg_trgm.word_similarity_threshold» porque la librería aún no
  estaba cargada. La migración la carga primero con una llamada a `similarity`.
- **Flutter:** `lib/features/ofertas/` (modelo, servicio, controlador, pantalla) y
  tarjeta «Productos y servicios» en el resumen del panel del propietario, solo con
  `--dart-define=CERCLY_OFERTAS=true`. Mensajes fijos por código; si el backend no
  tiene la migración, la pantalla lo explica y no permite agregar.
- **Pruebas:**
  - PG17 (supabase_admin): 59 migraciones, 1155 ok / 75 not_ok, 26 PASS / 15 FAIL.
    Frente a la corrida anterior solo cambian `busqueda` (113 → 122) y la nueva
    `ofertas` (69); los 75 not_ok ya estaban en `develop`;
  - harness oficial: salida 0, 48 ejecuciones de suite sin fallos;
  - Flutter: 631 aprobadas, 28 omitidas, 0 fallos (antes 593); analyze limpio.
- **Pendiente:** verificación contra PostgREST real (Staging, con autorización) y
  prueba en dispositivo.

## Bloque 5. Interfaz del buscador (03/12/2026, local)

- **Flag `CERCLY_BUSQUEDA_V2`**, apagado por defecto. Con el flag apagado, Explorar
  hace exactamente las mismas consultas que antes (lo comprueban las pruebas
  existentes y una nueva que verifica que no se llama a v2 ni a sugerencias).
- **Dónde actúa:** solo cuando hay texto. Sin texto, el listado, los filtros, el
  mapa y la paginación siguen por el camino anterior.
- **`ExplorarController`:** conserva el debounce (450 ms), el control de
  respuestas obsoletas por versión y la paginación (20 por página, hasta el
  desplazamiento 1000 que admite el servidor). Envía categoría, subcategoría,
  «solo promociones» y, solo con ubicación válida, coordenadas y radio.
- **Detalles sin N+1:** la RPC devuelve orden, distancia, calificación y
  coincidencia; las fichas se completan con la misma consulta por lote que usa la
  búsqueda cercana (refactor `_detallesPorIds`, sin cambio de comportamiento).
- **Vuelta al buscador anterior:** si `buscar_establecimientos_v2` o
  `sugerencias_busqueda` responden PGRST202 o 42883, la misma consulta se repite
  con el buscador anterior y v2 queda desactivado el resto de la sesión (aviso
  solo en debug). Un error de red sí se muestra («Reintentar»), sin cambiar de
  buscador.
- **Sugerencias:** espera propia de 250 ms, desde 2 caracteres, con control de
  respuestas obsoletas. Al tocar una, el campo se rellena y se busca al instante.
  Un fallo de sugerencias no afecta a la búsqueda.
- **Resultado:**
  - nombre;
  - «★ 4,5 · 450 m» solo con datos reales: la calificación únicamente con
    `CERCLY_CALIFICACIONES` encendido y la distancia únicamente con ubicación
    válida (el servicio la descarta si no se envió ubicación);
  - «Coincidencia: …» con el texto del servidor solo para descripción, producto o
    servicio, palabra clave y promoción. La taxonomía se muestra como «Coincide
    por categoría: …» o «Categoría relacionada: …», para no afirmar que vende
    algo. La coincidencia por nombre no añade línea.
- **Estados:** carga (indicador lineal al refrescar con resultados visibles), sin
  resultados, error de red y botón de limpiar (ya existentes, se conservan).
- **Pruebas:** 30 nuevas (modelo, servicio con parámetros y mapeo, controlador,
  tarjeta y pantalla). Flutter: 661 aprobadas, 28 omitidas, 0 fallos (antes
  631); analyze limpio.
- **Pendiente:** verificación contra PostgREST real y prueba en dispositivo.

## Corrección de seguridad del Bloque 1 (03/12/2026)

- `admin_moderar_calificacion` exige ahora `es_administrador()` **y**
  `cercly_account_private.sesion_reciente(u)`, con el mismo 42501 «Administrador con
  sesión reciente requerido» que `ugc_revisar_denuncia`. Se editó la migración
  `20261203090000` porque no está desplegada en ningún entorno.
- `admin_calificaciones_establecimiento` **no cambia**: `ugc_denuncias_admin` y
  `ugc_contexto_denuncia` solo exigen sesión y administrador, sin sesión reciente.
- Pruebas nuevas (84/84):
  - con una sesión de administrador de hace una hora, moderar falla con 42501 y el
    resumen no cambia;
  - el listado sigue funcionando con esa sesión;
  - con la sesión renovada, la exclusión funciona.

## Bloque 6. Paneles y moderación (03/12/2026, local)

- **Propietario.** La pestaña Estadísticas muestra `EstadisticasCalificacionesCard`,
  detrás de `CERCLY_CALIFICACIONES`, con datos de
  `estadisticas_calificaciones_establecimiento`:
  - promedio y total («★ 4,6 · 28 calificaciones»);
  - la distribución real de 5 a 1 estrellas;
  - las calificaciones de los últimos 30 días;
  - «Sin calificaciones» si el total es 0.
  - Sin identidades ni acciones. Si la RPC falta (PGRST202/42883), marca la
    disponibilidad de la sesión y la tarjeta desaparece. Un error de red ofrece
    «Reintentar».
- **Administración.** En la ficha del panel existente («Ver detalles»), un botón
  «Calificaciones» abre `CalificacionesAdminScreen`, alimentada por
  `admin_calificaciones_establecimiento`. No crea un sistema paralelo.
  - Cada calificación muestra:
    - las estrellas;
    - las fechas de creación y edición;
    - «Cuenta reciente»;
    - «Altas del autor en 24 h»;
    - si está «Excluida».
  - Excluir o restaurar pasa por un diálogo con motivo obligatorio de 10 a 500
    caracteres, validado también en el servicio y en el servidor.
  - Con una sesión antigua aparece un mensaje claro: «Por seguridad, moderar exige
    haber iniciado sesión hace menos de 5 minutos. Cierra sesión y vuelve a entrar.»
  - No existe ninguna opción para cambiar estrellas: el servicio nunca envía
    `p_estrellas`.
- **Servicio y controladores.**
  - `CalificacionesGestionRepository` (en `CalificacionService`) traduce los errores:
    - 42501 con «reciente» → `requiereSesionReciente`;
    - otro 42501 → sin permiso;
    - P0002 → ya tiene ese estado o no existe;
    - 22023 → motivo.
  - Controladores: `EstadisticasCalificacionesController` y
    `CalificacionesAdminController`.
- **Pruebas:**
  - `test/features/calificaciones/calificaciones_gestion_test.dart` (17);
  - el flag en el panel del propietario (1);
  - el acceso desde la ficha del administrador, con y sin flag (2).

## Bloque 7. Calidad y seguridad (03/12/2026, local)

Comparado con `develop` = `c743df5`. Evidencias en el scratchpad de la sesión
(`ev/harness_b7`, `ev/pg17_b7`, `ev/concurrencia_b7.out`, `ev/b6_test.log`,
`ev/prod51_mas3`).

**Harness oficial:**
- salida 0, «Todas las suites SQL aprobaron», 49 ejecuciones de suite;
- calificaciones 84/84, buscador 122/122, ofertas 79/79;
- supresión con los Bloques 1, 3 y 4: 24/24, 42/42 y 15/15.

**`suites_supabase_pg17.sh`** (`supabase_admin`):

| Árbol | Migraciones | ok / not_ok | Suites PASS / FAIL |
|---|---|---|---|
| `c743df5` | 56 | 883 / 75 | 23 / 15 |
| Rama | 59 | 1168 / 75 | 26 / 15 |

El diff de `resumen.tsv` solo añade las 3 suites nuevas.

**Cadena 51 de Producción + 3:**
- las suites nuevas y las de supresión pasan;
- solo fallan las suites de difusión, de la puerta de licencia Play y de validación
  de proximidad, porque sus objetos no están en Producción.

**Concurrencia** (contenedor PG17 ya migrado), 0 errores:
- misma persona ×40 → 1 fila;
- 40 personas → 40/120, igual al recálculo;
- mezcla → 27/132, igual al recálculo.

**Flutter:**
- `flutter analyze` sin incidencias;
- `flutter test` 681 aprobadas, 28 omitidas, 0 fallos (`c743df5`: 545/28).

**Reversión del lote:** probada en local; ver `DESPLIEGUE_BLOQUE8_STAGING.md`.

### Sección 10: no probado

- **10.1 Calificaciones.** Todos los casos están cubiertos en pgTAP, incluidos
  decimales (22P02), concurrencia, supresión de cuentas, privacidad y llamadas
  directas. **No probado:** llamadas reales a través de PostgREST/GoTrue. Flutter se
  prueba con dobles y con un servidor HTTP local que imita PostgREST.
- **10.2 Buscador.** Las 24 consultas, los 10 criterios de resultados y la inyección
  SQL están cubiertos en pgTAP con datos sintéticos. «Errores de conexión» está
  cubierto en Flutter con dobles.
  - **No probado:** la relevancia con datos reales de negocios. Solo hay sintéticos y
    el fixture OSM de Tulcán, que no tiene productos.
  - **No probado:** la latencia en Staging o Producción. Solo hay mediciones locales.
- **10.3 Productos y servicios.** Todo cubierto en pgTAP y Flutter. **No probado:** el
  panel en dispositivo.
- **10.4 Regresión.**
  - Probado: `flutter analyze`, `flutter test` (unitarias y de widgets), SQL y RLS.
  - **No probado:**
    - las pruebas de integración en `integration_test/`;
    - la compilación Android (no se generó APK ni AAB en este trabajo);
    - el emulador;
    - el dispositivo físico.

## Compatibilidad de la app 1.0.3 con denuncias de tipo `oferta`

Revisado sobre `c743df5` (`lib/features/ugc/ugc_service.dart` y
`ugc_screen.dart`, sin cambios en esta rama):

- **No falla.** La app trata `tipo` como texto: la lista muestra
  «oferta · motivo · estado». `ugc_contexto_denuncia` devuelve el nombre del
  negocio, `titulo` (nombre del producto) y `texto` (su descripción), que la
  pantalla ya pinta. No hay `ruta`, así que no intenta firmar imágenes. Las
  acciones (iniciar revisión, retirar, desestimar) son genéricas y funcionan.
- **Se ve peor:** la etiqueta es la palabra cruda «oferta», sin decir si es
  producto, servicio o palabra clave (`oferta_tipo` no se muestra), y no hay
  enlace a la ficha. Es el mismo estilo crudo que «fotografia» o «promocion».
- La app 1.0.3 no puede crear denuncias de tipo `oferta`: no tiene esa opción.
- No se ha cambiado el comportamiento del servidor para compensarlo.

## Bloque 8: Staging, fase 1 y ensayo de las fases 2a y 2b (03/12/2026)

- **Fase 1 (solo lectura) ejecutada.** Staging tiene **41** migraciones, no 51; faltan
  10.
- **Decisión del titular:** llevar Staging primero a las 51 de Producción (fase 2a) y
  después aplicar el Bloque 8 (fase 2b).
- **Plan 2a:** `generar_plan_staging_41_51.py`. Es idéntico al plan del expediente del
  28/11, y las huellas de las 10 están verificadas.
- **Ensayo local sin red** sobre el respaldo real (`bloque8_ensayo_staging.py`):
  - deriva 0;
  - 2a: `CERCly_51_PASS`, con `revision_global` pasando a `false`;
  - 2b: `CERCLY_BLOQUE8_54_PASS`;
  - suites nuevas 84/84, 122/122 y 79/79.

  Detalle en `DESPLIEGUE_BLOQUE8_STAGING.md`, apartado 10.
- **Corrección de pruebas:** las 3 suites nuevas fijan `auth.sessions.created_at`, que
  en GoTrue no tiene valor por defecto.
- **Fases 2a y 2b aplicadas en Staging el 03/12 (12:52 UTC).**
  - 54 migraciones, comprobaciones idénticas al ensayo, prueba HTTP correcta y
    `vacuum (analyze)` hecho.
  - Detalle y rendimiento en `DESPLIEGUE_BLOQUE8_STAGING.md`, apartado 10.9.
- **Pendiente:** QA funcional con un build de Staging y la comprobación de la 1.0.3
  contra Staging. Nada en Producción.

## Checklist del Bloque 8 (acumulado)

Requisitos del paquete según la sección 9: contenido de las migraciones, orden,
tablas y permisos afectados, riesgos, resultados de pruebas, respaldo, recuperación
y comprobaciones posteriores. Se aplica primero en Staging y solo con autorización.

- [ ] Partir de las 51 migraciones de Producción y del árbol de `develop` ya fusionado
  con el PR #46.
- [ ] Extensiones `pg_trgm` y `unaccent` en el esquema `extensions`. Entran con
  `20261203120000`. Requieren autorización y van primero solo en Staging.
- [ ] **Verificación de solo lectura de los esquemas expuestos**, en Staging y en
  Producción. La API de datos debe exponer únicamente `public` y `graphql_public`.
  `cercly_busqueda.candidatos` es `SECURITY DEFINER` y ejecutable por `anon`: solo es
  seguro si `cercly_busqueda` no está expuesto.
  - Ver *Settings → API → Exposed schemas* en el panel, o la configuración
    `db_schema` / `api.schemas`, sin modificarla.
  - Comprobar también, solo con SELECT, que `cercly_busqueda` no aparece en
    `pgrst.db_schemas`:
    `select rolname, rolconfig from pg_roles where rolname = 'authenticator';`
  - Si aparece cualquier esquema adicional, **no desplegar** y avisar al titular.
- [ ] Medir en Staging el bloqueo de la creación de los índices GIN (sin
  `CONCURRENTLY`, dentro de la transacción de la migración).
- [ ] Después de aplicar `20261203120000` en un entorno con datos, y tras cualquier
  importación masiva (lotes OSM), ejecutar fuera de una transacción
  `vacuum (analyze) public.establecimientos;` y
  `vacuum (analyze) public.promociones;`. Procedimiento en
  `supabase/importacion_osm_tulcan/README.md`.
- [ ] `CERCLY_CALIFICACIONES` solo se enciende en un build cuyo backend ya tenga
  `20261203090000` verificado con `supabase migration list`. Con el flag apagado,
  la app es compatible con el esquema actual.
- [ ] `20261203150000` va después de `20261203120000` (usa `cercly_busqueda` y
  redefine `candidatos`). Tras aplicarla con datos: `vacuum (analyze)
  public.ofertas_establecimiento;`.
- [ ] Administrar denuncias solo desde la versión nueva: la 1.0.3 muestra las de
  tipo `oferta` sin fallar, pero con la etiqueta cruda «oferta» y sin indicar si
  es producto, servicio o palabra clave (ver «Compatibilidad de la app 1.0.3»).
- [ ] `CERCLY_BUSQUEDA_V2` solo se enciende en un build cuyo backend ya tenga
  `20261203120000` (y `20261203150000` para productos) verificado con
  `supabase migration list`. Sin la RPC, la app vuelve al buscador anterior.
- [ ] `CERCLY_OFERTAS` solo se enciende en un build cuyo backend ya tenga
  `20261203150000` verificado con `supabase migration list`.
- [ ] Desplegar en Staging **solo** `20261203090000`, `20261203120000` y
  `20261203150000`, con el plan de lista cerrada
  (`scripts/sql_local_pg/generar_plan_bloque8.py`). No usar `supabase db push` desde
  el repositorio: empujaría también las 5 migraciones que no están en Producción.
- [x] Orden de `20261202230000` frente a `20261203090000`: la lista de
  `es_referencia_identidad_plataforma` es idéntica en ambas, verificado en ambos
  órdenes (md5 igual, guarda de FK en verde).
  - Cualquier redefinición futura debe mantener las dos copias iguales.
- [ ] Prueba HTTP de esquemas expuestos antes y después
  (`scripts/sql_local_pg/bloque8_esquemas_expuestos_http.sh`): debe dar `PGRST106`.
  Cualquier otra respuesta: no desplegar. La consulta a `pg_roles` solo informa.
- [ ] Moderar calificaciones exige sesión de administrador de menos de 5 minutos:
  avisar a quien administre.
- [x] Manifiesto del harness actualizado con las migraciones de los Bloques 1, 3 y 4
  (`scripts/test_supabase_security_local.py`).

