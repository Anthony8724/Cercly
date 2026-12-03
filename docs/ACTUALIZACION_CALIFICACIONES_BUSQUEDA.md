# Actualización: calificaciones y búsqueda inteligente

Registro persistente de progreso. Rama `feature/ratings-smart-search`, creada desde
`develop` en `ec0649a` (PR #45). Sin secretos. Actualizar al cerrar cada bloque.

## Estado por bloque

| Bloque | Estado | Evidencia |
|---|---|---|
| 0. Auditoría | Completado | Este documento |
| 1. Backend de calificaciones | Completado (local) | Migración `20261203090000`, 80 pgTAP, concurrencia paralela |
| 2. Frontend de calificaciones | Pendiente | Requiere Flutter SDK para analizar y probar |
| 3. Productos y servicios | Pendiente | |
| 4. Motor de búsqueda | Pendiente | |
| 5. Interfaz del buscador | Pendiente | |
| 6. Paneles y moderación | Backend listo (RPC admin y propietario); UI pendiente | |
| 7. Calidad y seguridad | Parcial | SQL local; sin Flutter ni dispositivo |
| 8. Despliegue | Pendiente | Nada aplicado en Staging ni Producción |
| 9. Versión | Pendiente | |

## Bloque 0. Diagnóstico del estado real (03/12/2026)

**Git.** `main` (d5cee02) está muy atrasada (8 migraciones, 1.0.0+1); la base real es
`develop`. `feature/busqueda-por-producto` apunta al mismo commit que `develop`, sin
trabajo propio. Ramas vivas relevantes: `release/play-store-0.1.9-26`,
`candidate/production-geofencing-private`. Tag `v0.1.8`.

**Versión.** `pubspec.yaml` dice `0.1.9+26`, pero la última candidata firmada es
**1.0.0 (versionCode 27)**, compilada con `--build-name=1.0.0 --build-number=27`
(`docs/google-play/RELEASE_1.0.0_27.md`). Esa doc marca el 27 como provisional hasta
cotejar Play Console. La próxima versión debe usar versionCode ≥ 28 y verificarse en
Console. La versión sugerida 1.0.4 no encaja con la serie (no existen 1.0.1–1.0.3):
decisión del titular, propuesta **1.1.0+28**.

**Supabase.** 44 migraciones en `develop`. Producción (`aimubazregckmjchnszf`, PG 17.6)
registró 43 el 20/11. `20261125180000_admin_usuarios_activos_detalle.sql` es posterior
y probablemente no está en Producción; Staging tuvo SQL aplicado desde el Dashboard sin
historial (`docs/demo-019-...`). Antes de desplegar: `supabase migration list` en cada
entorno.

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

**No probado aún:** PostgreSQL 17 real, PostgREST/HTTP real, Staging.

## Pendientes y riesgos abiertos

- Confirmar en Console el último versionCode usado y la versión de esta entrega.
- Verificar con `supabase migration list` qué migraciones tiene cada entorno.
- Instalar `pg_trgm`/`unaccent` en el esquema `extensions` de Staging y Producción
  requiere autorización (Bloque 4).
- Ejecutar `flutter analyze`/`flutter test` en una máquina con Flutter 3.47.3 cuando
  haya cambios Dart.
- Actualizar la declaración de seguridad de datos de Play: las calificaciones son
  contenido generado por usuarios vinculado a la cuenta.
