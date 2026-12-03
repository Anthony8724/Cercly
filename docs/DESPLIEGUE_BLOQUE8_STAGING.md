# Bloque 8. Paquete de despliegue en Staging (calificaciones, buscador v2 y productos)

Estado: **preparado, sin ejecutar.** No se ha conectado nada a Staging ni a Producción.
Cada paso remoto de este documento espera la autorización expresa del titular.
Producción necesita un paquete aparte, después de validar Staging.

Este documento responde a los 9 puntos de la sección 9 de
`REQUISITOS_CALIFICACIONES_BUSQUEDA.md`.

Rama: `feature/ratings-smart-search`. Línea base: `develop` = `c743df5`.

## 0. Alcance: qué entra y qué no

Producción tiene **51 migraciones** (ver `ACTUALIZACION_CALIFICACIONES_BUSQUEDA.md`,
Bloque 0). El repositorio tiene 59. Faltan **8**, y no todas son de este trabajo:

| Versión | Archivo | ¿En este paquete? |
|---|---|---|
| 20261125214746 | `monetizacion_play_verificacion_local` | **No.** Play Billing, excluida el 28/11 |
| 20261126022222 | `monetizacion_difusion_patrocinada` | **No.** Campañas patrocinadas, excluida el 28/11 |
| 20261126122041 | `monetizacion_play_puerta_licencia` | **No.** Play Billing, excluida el 28/11 |
| 20261128085703 | `billing_usb_qa_conciliacion_acotada` | **No.** Play Billing, excluida el 28/11 |
| 20261202230000 | `registrar_fk_monetizacion_eliminacion` | **No.** Registra las FK de las 4 anteriores; desde el 03/12 su lista es idéntica a la de `20261203090000` |
| **20261203090000** | `calificaciones_establecimientos` | **Sí** |
| **20261203120000** | `busqueda_establecimientos_v2` | **Sí** |
| **20261203150000** | `ofertas_establecimientos` | **Sí** |

**Propuesta: desplegar solo las 3 del Bloque 8.** Las otras 5 tocan Play Billing y
campañas patrocinadas, que están fuera de este trabajo y no se pueden tocar. Necesitan
su propia decisión.

Comprobado en local con supabase/postgres 17.11: la cadena **51 + 3**, sin esas 5, se
aplica sin errores. Pasan las suites nuevas (84/84, 122/122 y 79/79) y las de
eliminación de cuentas (24/24, 42/42 y 15/15).

Las únicas suites que cambian frente a la cadena completa son tres:
- `monetizacion_difusion_test`;
- `monetizacion_play_puerta_licencia_test`;
- `proximidad_validacion_entrega_test`, que necesita `cercly_difusion_privado.configuracion`.

Fallan porque sus objetos no existen. Es lo esperado, y esos objetos tampoco están en
Producción.

> **Orden: resuelto el 03/12.** `20261202230000` tiene una versión anterior a la
> del lote y redefine la misma función,
> `cercly_account_private.es_referencia_identidad_plataforma`. Con su lista
> anterior, si se aplicaba más tarde, borraba las dos filas de calificaciones, y
> la supresión de cuentas con calificaciones pasaba a exigir revisión manual. Como
> no está aplicada en ningún entorno remoto, se editó para que su lista sea
> **idéntica** a la de `20261203090000`. Su cabecera lo explica.
>
> Verificado en local con PG17:
>
> | Cadena | md5 de la definición | Permisos | Calificaciones (guarda de FK `ok 14`) | Supresión |
> |---|---|---|---|---|
> | 51 + 3 + `20261202230000` | `1859da52203cc7c40b2d9d63b295ac55` | `postgres=X/postgres` | 84/84 | 24/24, 20/20, 42/42, 15/15 |
> | Cadena completa de 59 | `1859da52203cc7c40b2d9d63b295ac55` (idéntico) | `postgres=X/postgres` | 84/84 | 24/24, 42/42, 15/15 |
> | Control: la versión **anterior** de `20261202230000` aplicada al final | — | — | 72/84, la guarda falla | — |
> | Versión nueva otra vez | — | — | 84/84 | — |
>
> Cualquier redefinición futura de esa función debe mantener las dos copias iguales.

### Estado de Staging: desconocido, se comprueba antes de nada

Staging tuvo SQL aplicado desde el panel sin historial, y su restauración seguía
pendiente el 28/11. **Precondición:** el historial de Staging debe ser exactamente el
de las 51 de Producción (paso 1 del procedimiento). Si no lo es, no se despliega y se
informa al titular. Sin autorización no se ejecuta `migration repair`.

## 1. Contenido de las migraciones

Huellas SHA-256 de los archivos que se despliegan, recalculadas el 03/12 tras editar
la cabecera de `20261203090000` (el plan las repite en cada sección). Como referencia,
`20261202230000`, que no se despliega, tiene la huella
`1d399dafbb91cbbbdf390e40e4cac4045cdac53de1ef91c45f1a7dbbe28be553`.

| Archivo | Líneas | sha256 |
|---|---|---|
| `20261203090000_calificaciones_establecimientos.sql` | 534 | `830d428ec242ab1c8d15b857f8d12c7d54d7f8f88455bc4c4c4471eb44106e78` |
| `20261203120000_busqueda_establecimientos_v2.sql` | 821 | `ffe29b7d2c20bd758597163b0732b952f022c4ec1e2db8ccd42c3ef11eab1e1d` |
| `20261203150000_ofertas_establecimientos.sql` | 693 | `749e06ca5557fb22ac2a4dce25fde8743e371dd6203bd92f0a6e342796b35bda` |

### 20261203090000: calificaciones

- **Esquema privado `cercly_calificaciones_privado`.**
  - Tablas `calificaciones` (única por establecimiento y persona; estrellas de 1 a 5,
    con `excluida`) y `moderacion` (traza con actor, acción y motivo).
  - Ambas con RLS y sin permisos para clientes.
- **Tabla pública `public.resumen_calificaciones`.**
  - Una fila por establecimiento con calificaciones vigentes: total, promedio y
    fecha.
  - RLS: solo es visible si el establecimiento es público. `select` por columnas
    para `anon` y `authenticated`, sin escritura.
- **Disparadores.**
  - `calificaciones_mantener_resumen` recalcula el resumen por delta, en la misma
    transacción.
  - `calificaciones_proteger_identidad` impide reasignar la autoría.
- **RPC `SECURITY DEFINER`, solo para `authenticated`.**
  - Usuario: `calificar_establecimiento`, `eliminar_mi_calificacion`,
    `mi_calificacion_establecimiento`.
  - Propietario (solo agregados): `estadisticas_calificaciones_establecimiento`.
  - Administración:
    - `admin_calificaciones_establecimiento`: listado sin identidades. Exige
      administrador, como `ugc_denuncias_admin`.
    - `admin_moderar_calificacion`: excluir o restaurar con un motivo de 10 a 500
      caracteres. Exige administrador **con sesión reciente**, como
      `ugc_revisar_denuncia`.
- **Eliminación de cuentas.** Redefine
  `cercly_account_private.es_referencia_identidad_plataforma`. Es una copia exacta de
  la de `20261202230000` (que ya incluye estas filas): las 2 filas nuevas son
  `calificaciones.usuario_id` en cascada y `moderacion.actor_id` a null.
  - Esa definición incluye 4 filas de tablas que Producción no tiene: difusión y
    `play_usb_piloto`.
  - Es inocuo porque la función solo compara nombres en `pg_constraint`. Una fila sin
    tabla nunca coincide. Verificado en local sobre 51 + 3.

### 20261203120000: buscador v2

- `create extension if not exists pg_trgm` y `unaccent`, ambas **con schema
  extensions**. Ver el apartado 4.
- **Esquema `cercly_busqueda`.**
  - Contiene el tipo `consulta`, la configuración de texto `cercly_busqueda.es`
    (español con unaccent) y las funciones de normalización y puntuación.
  - También `candidatos`, que es `SECURITY DEFINER`.
  - Tablas `sinonimos` (163 filas de términos genéricos) y `terminos_ignorados`.
  - `usage` del esquema para `anon` y `authenticated`. Las tablas quedan sin permisos.
- **RPC `public.buscar_establecimientos_v2` y `public.sugerencias_busqueda`.**
  - Ambas `SECURITY INVOKER`, con ejecución para `anon` y `authenticated`.
  - `buscar_establecimientos_cercanos` no cambia, para la app 1.0.3.
- **4 índices sobre tablas existentes,** creados sin `CONCURRENTLY` dentro de la
  transacción:
  - en `public.establecimientos`: `establecimientos_busqueda_fts_idx` (GIN),
    `establecimientos_busqueda_trgm_idx` (GIN) y
    `establecimientos_publicos_nombre_idx`;
  - en `public.promociones`: `promociones_busqueda_fts_idx` (GIN).

### 20261203150000: productos y servicios

- **Tabla `public.ofertas_establecimiento`.**
  - Columnas: tipo `producto`, `servicio` o `palabra_clave`; nombre de hasta 60
    caracteres; descripción de hasta 160; `publicado`.
  - Única por `(establecimiento, nombre normalizado)`. Tiene el índice GIN
    `ofertas_busqueda_fts_idx`.
  - RLS:
    - `ofertas_publicas`: solo si la oferta está publicada, la ficha aprobada y
      publicable, y la oferta no está retirada ni bloqueada.
    - `ofertas_gestion`: para quien puede gestionar el establecimiento.
  - `select` por columnas, sin escritura para clientes.
  - Lleva el disparador `ugc_aceptacion` (normas UGC vigentes).
- **Esquema `cercly_ofertas_privado`** con las funciones `limite`, `limpiar` y
  `autorizar`.
- **RPC para `authenticated`:** `guardar_oferta_establecimiento`,
  `eliminar_oferta_establecimiento` y `ofertas_establecimiento_gestion`.
- **UGC.**
  - `cercly_ugc_privado.denuncias_tipo_check` admite además `'oferta'`.
  - Se redefinen `cercly_ugc_privado.negocio`, `cercly_ugc_privado.visible_objetivo`,
    `public.ugc_denunciar` y `public.ugc_contexto_denuncia`. Solo añaden la rama
    `'oferta'`, revisado por el titular en el Bloque 3.
- **Redefine `cercly_busqueda.candidatos`** para puntuar productos y servicios.

## 2. Orden de ejecución

1. `20261203090000`
2. `20261203120000`
3. `20261203150000`: necesita `cercly_busqueda` y redefine `candidatos`.

Se aplican en **una sola transacción**, con el mismo método que el lote 1.0.3 de
Producción. El plan se genera con:

```bash
python3 scripts/sql_local_pg/generar_plan_bloque8.py /ruta/fuera/del/repo/plan_bloque8.sql
```

El plan hace lo siguiente:

1. Bloquea `supabase_migrations.schema_migrations`.
2. Exige que el historial sea **exactamente** el de las 51 de Producción. Si no, aborta
   sin tocar nada.
3. Ejecuta las 3 migraciones, sin sus propios `begin;` y `commit;`.
4. Las registra en el historial.
5. Exige que el historial final sea exactamente 51 + 3.
6. Hace `commit` e imprime `CERCLY_BLOQUE8_54_PASS`.

Límites: `lock_timeout` 5 s y `statement_timeout` 120 s.

**No se usa `supabase db push` desde este repositorio**, porque intentaría aplicar
también las 5 migraciones de la tabla del apartado 0.

En el historial, cada versión guarda el archivo completo como un único elemento de
`statements`. La CLI lo trocea por sentencias. La diferencia solo es estética:
`supabase migration list` compara versiones.

Probado en local con el historial de 51 simulado:

| Caso | Resultado |
|---|---|
| Historial con una versión de más | Aborta con «historial inicial inesperado» y no crea nada |
| Historial correcto | `CERCLY_BLOQUE8_54_PASS` |
| Segunda ejecución | Aborta |

La huella del esquema resultante es idéntica a la de aplicar los 3 archivos
directamente.

## 3. Tablas afectadas

| Tabla | Cambio | Bloqueo durante la migración |
|---|---|---|
| `public.establecimientos` | +3 índices (2 GIN) | `SHARE`: bloquea escrituras mientras se crean; las lecturas siguen |
| `public.promociones` | +1 índice GIN | `SHARE` (igual) |
| `cercly_ugc_privado.denuncias` | Restricción de tipo sustituida | `ACCESS EXCLUSIVE` breve más la validación de las filas |
| `public.resumen_calificaciones` | Nueva | — |
| `public.ofertas_establecimiento` | Nueva | — |
| `cercly_calificaciones_privado.calificaciones` y `.moderacion` | Nuevas | — |
| `cercly_busqueda.sinonimos` y `.terminos_ignorados` | Nuevas (con semilla) | — |

No se elimina ni se modifica ninguna columna, y no se borran datos.

## 4. Permisos afectados

- **`anon`**
  - Puede ejecutar `buscar_establecimientos_v2` y `sugerencias_busqueda`.
  - Tiene `usage` en `cercly_busqueda` y ejecución de `cercly_busqueda.candidatos`,
    `normalizar`, `documento` y `texto`. Lo usan las RPC invocadoras.
  - Puede leer `resumen_calificaciones` (columnas) y `ofertas_establecimiento`
    (columnas, filtradas por RLS).
- **`authenticated`:** todo lo de `anon`, más las RPC de calificación, de ofertas y
  las administrativas. Cada una valida dentro sesión, rol, propiedad y normas UGC.
- **Ningún cliente** escribe tablas ni lee las calificaciones individuales. Comprobado
  en el paso 8 de las comprobaciones.
- **Esquemas expuestos.** `cercly_busqueda.candidatos` es `SECURITY DEFINER` y
  ejecutable por `anon`. Solo es seguro si `cercly_busqueda` **no** está entre los
  esquemas expuestos por la API, que deben ser solo `public` y `graphql_public`.
  - **Prueba decisiva, antes y después: HTTP con la clave anon pública.**
    `scripts/sql_local_pg/bloque8_esquemas_expuestos_http.sh` envía
    `POST /rest/v1/rpc/candidatos` con `Content-Profile: cercly_busqueda`.
    - Debe responder `PGRST106` («The schema must be one of the following…»).
    - Cualquier otra respuesta: **no desplegar**.
  - La consulta a `pg_roles` del paso 2 de las comprobaciones SQL es solo
    informativa.
- **Extensiones `pg_trgm` y `unaccent`.**
  - Van en el esquema `extensions`. Instalarlas en Staging es parte de lo que se
    autoriza con este paquete.
  - Si la comprobación previa muestra que ya existen en otro esquema: **no desplegar**
    y consultar.

## 5. Riesgos

| Riesgo | Mitigación |
|---|---|
| Historial de Staging distinto del de Producción | La guarda del plan aborta. Se informa antes de cualquier `repair` |
| Bloqueo de escrituras en `establecimientos`/`promociones` mientras se crean los índices | `lock_timeout` de 5 s. Medir la duración en Staging; ver el paso 6 de las comprobaciones con el volumen real |
| `cercly_busqueda` expuesto en la API | Comprobación 2: si aparece, no desplegar |
| Clientes 1.0.3 | Sin cambios de contrato: el RPC antiguo y las columnas siguen. Los flags nuevos están apagados por defecto |
| La app 1.0.3 administra denuncias de tipo `oferta` | No falla, pero muestra la etiqueta cruda. Administrar denuncias solo desde la versión nueva |
| Orden futuro de `20261202230000` | Resuelto: listas idénticas, verificado en ambos órdenes (apartado 0) |
| Rendimiento extremo | «cortarme el pelo» supera los 300 ms con 50 000 fichas sintéticas (local). Con el volumen realista, de 4 a 57 ms. Ver `BUSQUEDA_V2.md` |
| Estadísticas del planificador tras crear índices | `vacuum (analyze)` después, fuera de la transacción (apartado 9) |

## 6. Resultados de las pruebas (locales, 03/12/2026)

Entorno: supabase/postgres 17.11 en Podman sin red. Datos sintéticos `@cercly.test` y
fixture público OSM de Tulcán. **Nada se probó contra Staging ni Producción.**

**Harness oficial** (`scripts/test_supabase_security_local.py`):
- «Todas las suites SQL aprobaron», salida 0, 49 ejecuciones de suite;
- calificaciones 84/84, buscador 122/122, ofertas 79/79.

**`suites_supabase_pg17.sh`** como `supabase_admin`, frente a `c743df5`:

| Árbol | Migraciones | ok / not_ok | Suites PASS / FAIL |
|---|---|---|---|
| `c743df5` | 56 | 883 / 75 | 23 / 15 |
| Rama | 59 | 1168 / 75 | 26 / 15 |

- La diferencia son exactamente las 3 suites nuevas: 84, 122 y 79, que suman 285.
- Los 75 not_ok y los 15 FAIL son los de `develop` y no cambian.

**Cadena 51 + 3, sin las 5 migraciones fuera de Producción:**
- las suites nuevas y las de supresión pasan;
- solo fallan las 3 suites de los objetos ausentes (apartado 0).

**Concurrencia** (`concurrencia_calificaciones_local.sh`), 0 errores:
- 40 escrituras simultáneas de la misma persona dejan 1 fila;
- 40 personas simultáneas: resumen 40/120, igual al recálculo;
- ediciones y borrados mezclados: 27/132, igual al recálculo.

**Flutter:**
- `flutter analyze` sin incidencias;
- `flutter test`: 681 aprobadas, 28 omitidas, 0 fallos (línea base `c743df5`: 545 / 28).

**Reversión:** probada. Ver el apartado 8.

Lo que la sección 10 pide y **no se probó** está en
`ACTUALIZACION_CALIFICACIONES_BUSQUEDA.md`, apartado «Bloque 7».

## 7. Procedimiento de respaldo (antes de aplicar)

**Fase 1, automatizada:** `scripts/sql_local_pg/bloque8_fase1_staging.py` hace los
pasos 1, 2 y 4 y compara el historial con las 51 versiones esperadas.
- Lee `URL_STAGING` del entorno. No la imprime ni la escribe, y no la pasa en la línea
  de órdenes: la descompone en variables `PG*`.
- Abre todas las sesiones con `default_transaction_read_only=on`.
- Deja el resultado en `~/RespaldosPrivados/Cercly/STAGING/<UTC>-bloque8-fase1/`
  (permisos 0700), con `manifest.json` y las huellas SHA-256.

Probado en local contra una base de 51 accesible por TCP:

| Prueba | Resultado |
|---|---|
| Historial | Coincide con las 51 |
| `pg_dump` y roles | PASS |
| Índice del volcado | 3045 entradas, 63 `TABLE DATA`, sin faltantes |
| Fugas de contraseña o host en los archivos | 0 |
| Escritura en la sesión | Rechazada («read-only transaction») |
| Una versión de más en el historial | Aparece en `sobran` |

El paso 3 (prueba HTTP) se ejecuta aparte, porque necesita la URL y la clave anon de
la API, no la de la base.

**Nota sobre la restauración:** `pg_dump` local es 18.6. El volcado en formato custom
se restaura con `pg_restore` 18 contra el servidor 17.


1. **Respaldo completo de Staging,** con el mismo método de solo lectura que el
   respaldo de Producción 1.0.3 (`respaldo_produccion.py` del expediente).
   - Volcado de esquema y datos con credenciales efímeras fuera del repositorio.
   - Guardar huellas SHA-256 de los volcados.
   - Ninguna cadena de conexión, contraseña ni token se escribe en archivos del
     repositorio ni en commits.
2. **Comprobaciones previas:**

   ```bash
   psql "$URL_STAGING" -X -v fase=antes \
     -f supabase/recuperacion/bloque8_comprobaciones_solo_lectura.sql > antes.txt
   ```

   El script corre dentro de `begin read only … rollback`. Anota:
   - el historial (51);
   - los esquemas expuestos;
   - si las extensiones existían;
   - la restricción de denuncias;
   - el volumen de filas.
3. **Prueba HTTP de esquemas expuestos:**

   ```bash
   SUPABASE_URL_STAGING=… SUPABASE_ANON_KEY_STAGING=… \
     scripts/sql_local_pg/bloque8_esquemas_expuestos_http.sh
   ```

   - Salida 0 y `PGRST106`: correcto.
   - Salida 1: no desplegar.
   - La clave va a curl por la entrada estándar y no se imprime.
   - Probado en local contra un servidor falso:
     - 406/PGRST106 → 0;
     - 200 → 1;
     - sin respuesta → 1.
4. **`supabase migration list`** contra Staging. Guardar la salida.
5. **Definiciones previas de los 5 objetos que se redefinen.** Están incluidas en el
   script de reversión, tomadas de una base local con exactamente las 51 de
   Producción. Si la comprobación previa no muestra exactamente 51, esas
   definiciones no sirven y **no se despliega**.

## 8. Plan de recuperación

**Fallo durante el plan.** Todo es una transacción: cualquier error la revierte
entera, sin cambios parciales. Se revisa el error y no se reintenta sin el titular.

**Fallo después del `commit`** (comprobaciones posteriores en rojo, o regresión
funcional):

1. Primero, apagar sin tocar la base: las apps con `CERCLY_CALIFICACIONES`,
   `CERCLY_BUSQUEDA_V2` y `CERCLY_OFERTAS` apagados ignoran los objetos nuevos. La app
   1.0.3 no los usa.
2. Si hace falta revertir el esquema, y con autorización, ejecutar
   `supabase/recuperacion/bloque8_revertir_20261203.sql`. El script:
   - comprueba que no haya denuncias ni retiros de tipo `oferta`; si los hay, aborta y
     decide el titular;
   - borra las RPC, tablas y esquemas nuevos, con una guarda que aborta si algo de
     fuera depende de ellos;
   - restaura la restricción de denuncias y las 5 funciones redefinidas tal como están
     en las 51 de Producción;
   - conserva `pg_trgm` y `unaccent`, salvo que antes se fije
     `set cercly.quitar_extensiones = 'si'`, y solo si no existían antes del
     despliegue;
   - **borra los datos nuevos:** calificaciones, ofertas y traza de moderación.
3. Corregir el historial con
   `supabase migration repair --status reverted 20261203150000 20261203120000 20261203090000`.
   Requiere autorización.
4. Si la reversión no fuera posible: restaurar el respaldo del apartado 7.

Probado en local, todo sobre la misma base:

| Prueba | Resultado |
|---|---|
| 51 → +3 → reversión | Huella del esquema **idéntica** a la de 51 (0 diferencias en funciones y permisos, tablas, columnas y ACL, restricciones, índices, políticas, disparadores, tipos, configuraciones de texto y extensiones) |
| Volver a aplicar las 3 tras revertir | Suites 84/84, 122/122 y 79/79 |
| Reversión con un retiro de tipo `oferta` presente | Aborta y el esquema queda intacto |

## 9. Comprobaciones posteriores al despliegue

1. `supabase migration list`: 54. Las 3 nuevas aparecen en local y en remoto, y las 5
   de la tabla del apartado 0 siguen solo en local.
2. Prueba HTTP de esquemas expuestos (`bloque8_esquemas_expuestos_http.sh`): debe
   seguir dando `PGRST106`.
3. Comprobaciones de solo lectura:

   ```bash
   psql "$URL_STAGING" -X -v fase=despues \
     -f supabase/recuperacion/bloque8_comprobaciones_solo_lectura.sql > despues.txt
   ```

   Resultado esperado, verificado en local:

   | Paso | Esperado |
   |---|---|
   | 1. Historial | 54 / `20261203150000` / 3 / 0 |
   | 2. Esquemas expuestos (informativo) | Sin esquemas añadidos; la decisión la da la prueba HTTP |
   | 3. Extensiones | `pg_trgm` y `unaccent` en `extensions` |
   | 4. Objetos nuevos | Todos presentes |
   | 5. Restricción de denuncias | Con `oferta` |
   | 7. Índices | 5 índices válidos |
   | 8. RLS y permisos | RLS en las 6 tablas. `anon` solo ejecuta las 2 RPC de búsqueda. Ningún cliente escribe tablas ni lee calificaciones |
   | 9. Supresión de cuentas | 0 FK privadas sin reconocer, y `revision_global = false` |
   | 10. Humo como `anon` | El buscador y las sugerencias responden |

4. Fuera de la transacción del plan:

   ```sql
   vacuum (analyze) public.establecimientos;
   vacuum (analyze) public.promociones;
   vacuum (analyze) public.ofertas_establecimiento;
   ```

5. Medir en Staging con `EXPLAIN ANALYZE` (como `anon`) las consultas de
   `rendimiento_busqueda_local.sql` y documentar volumen y condiciones. No
   extrapolar.
6. Prueba funcional con un build de Staging (nunca el del track de Google Play) con
   los 3 flags encendidos y cuentas sintéticas `@cercly.test`:
   - calificar, editar y eliminar;
   - estadísticas del propietario;
   - excluir y restaurar como administrador, con sesión reciente y con sesión antigua;
   - productos;
   - buscador con y sin ubicación;
   - denuncia de oferta.
7. Comprobar que la app 1.0.3 sigue funcionando contra Staging: búsqueda antigua,
   fichas y denuncias.

## Autorizaciones que se piden

1. **Fase 1, autorizada el 03/12:** ejecutar en Staging los pasos 1 a 4 del apartado 7
   (respaldo, comprobaciones «antes», prueba HTTP y `supabase migration list`).
2. Si el historial es exactamente el de las 51: aplicar el plan de lista cerrada,
   que incluye instalar `pg_trgm` y `unaccent` en `extensions`.
3. Las comprobaciones posteriores del apartado 9, incluidos los `vacuum (analyze)`.

La reversión, `migration repair` y cualquier paso en Producción quedan fuera de esta
autorización.
