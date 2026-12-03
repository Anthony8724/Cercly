# Bloque 8. Paquete de despliegue en Staging (calificaciones, buscador v2 y productos)

Estado (03/12/2026):
- **Staging tiene 54 migraciones:** fases 2a (41 → 51) y 2b (51 → 54) aplicadas a las
  12:52 UTC, con todas las comprobaciones idénticas al ensayo (apartado 10.9).
- Nada en Producción.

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

### Estado de Staging: 41 migraciones (fase 1, 03/12)

La fase 1 encontró en Staging **41 migraciones**, la última `20261119001108`. Faltan 10
de las 51 de Producción y no sobra ninguna. Decisión del titular: llevar Staging primero
a las mismas 51 (fase 2a) y después aplicar el Bloque 8 (fase 2b). Las dos se
describen en el apartado 10.

**Precondición de la fase 2b:** el historial debe ser exactamente el de las 51 de
Producción. Sin autorización no se ejecuta `migration repair`.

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

## 10. Staging: fase 1 (hecha), fase 2a (41 → 51) y fase 2b (51 → 54)

### 10.1 Fase 1: resultado y respaldo (03/12, solo lectura)

| Comprobación | Resultado |
|---|---|
| Ref de `URL_STAGING` y `SUPABASE_URL_STAGING` | Coinciden; no es el de Producción |
| Servidor | PostgreSQL 17.11; volcado con `pg_dump` 17.11 de la imagen supabase/postgres en contenedor efímero |
| Historial | **41** migraciones, última `20261119001108`; faltan 10, no sobra ninguna. Idéntico a `cercly-staging-103-versiones.json` del 28/11 |
| Índice del volcado | 1901 entradas, 74 `TABLE DATA`, sin faltantes |
| Prueba HTTP | 406 `PGRST106`: `cercly_busqueda` no está expuesto |
| Comprobación 9 | La FK de `cercly_rutas_privado.rutas_limites_usuarios` no está reconocida (su migración es una de las 10 que faltan); `revision_global = true` |
| Datos | 13 establecimientos, 4 promociones. `pg_trgm` y `unaccent` no instaladas |

**Respaldo** (es el respaldo de las dos fases; no se hace otro salvo que Staging cambie
antes de aplicar): `~/RespaldosPrivados/Cercly/STAGING/20261203T121945Z-bloque8-fase1/`,
permisos 0700, cifrado gpg simétrico AES256.

| Archivo | SHA-256 |
|---|---|
| `staging-database.dump.gpg` | `e2452d8acaa17c346b0ec0153ff909f1b5020788482a5005a10c94925d9cf2cc` |
| `staging-roles-no-passwords.sql.gpg` | `b798e31372ea7871cc7423e6665d6797acd56b98f1bab5d8773cf92bdafb9fd9` |
| `manifest.json` | `273d5d162246f3ba168660ce68c1fa5b2035fa55447cb5042a73afd8d91d2d18` |

Extensiones presentes en Staging según el índice del volcado: `pgcrypto`, `pg_stat_statements`,
`postgis`, `supabase_vault`, `uuid-ossp`.

### 10.2 Fase 2a: plan 41 → 51 (preparado, no aplicado)

Las 10 migraciones que faltan, en el mismo orden y con el mismo contenido que en
Producción:

| Versión | Archivo | SHA-256 del archivo |
|---|---|---|
| 20261119231916 | `reconocer_cuota_rutas_eliminacion` | `e9b9c454edcbcdd06ac6fbbe59c595ec41985129af9e6e7a508b239ada4bad9f` |
| 20261120034446 | `controles_ugc_cercly` | `294c65dd664dbd0a0861110c88c6fe73235acc9c54c073b09e37af79a6e003fe` |
| 20261125180000 | `admin_usuarios_activos_detalle` | `560a70dd5f259d67efd130ccafcf3ae05e0a427e6f54fd6473f2e533794f30ca` |
| 20261125213337 | `monetizacion_planes_derechos` | `e5a3f8a565b3a1af45b94fc668683facbe11acea83c60fe123795602c5300dd8` |
| 20261125213338 | `monetizacion_operaciones_locales` | `fd9ce7fcbc1e30a4bcf94f44f3c7fd41371060a27667c1f93b0da9b7ab7f47d4` |
| 20261125215900 | `monetizacion_panel_resumen` | `a9e2d1cbcfb77eae3ea73cb4c28afdee1133a64eb6ee6b9e37b3575292e1de66` |
| 20261126001850 | `monetizacion_patrocinios` | `08d0c61418874ea46021bee6c971bec2905059158d34b80cafe4b090eb565216` |
| 20261126005705 | `monetizacion_metricas_patrocinio` | `108925821287eb453f397cfdd0554632edc9614800213b13ec9b603205723a01` |
| 20261126024942 | `proximidad_validacion_entrega` | `71228fe95556d8ef02574d5f36d2ffdea7d6f531e4679fd80935e49c7521c18b` |
| 20261128145952 | `cercly_actualizacion_103` | `562714357d59077718667be9615ba903a4722631d55b455738addaa9f2a14789` |

**Verificación de huellas frente al expediente de Producción:**

| Evidencia | Qué cubre | Resultado |
|---|---|---|
| Plan de Staging del 28/11 (`cercly-staging-103-plan.sql`, generado desde `f0ee9ad`, nunca aplicado) | Las 10, archivo completo | **Idénticas byte a byte** |
| `plan-produccion-103-7.sql` (lo aplicado en Producción el 28/11, `CERCLY_PROD_51_PASS`) | Las 7 del lote 1.0.3 (`20261125213337` … `20261128145952`) | **Idénticas** (normalizando el troceado por sentencias del formato CLI) |
| `schema_migrations` real de Producción en el respaldo verificado `pre-estadisticas-20261126T035438Z` (SHA256SUMS comprobado) | `20261119231916` y `20261120034446` | **Idénticas** (normalizadas) |
| — | `20261125180000` | **No verificable contra Producción:** la única evidencia posterior es el respaldo cifrado del 28/11, cuya frase no está disponible. Coincide con el plan del 28/11. No es una discrepancia, pero queda sin contraste directo |

No hay registros del 19-20/11 aparte del respaldo `pre-estadisticas` citado.

**Plan:** `scripts/sql_local_pg/generar_plan_staging_41_51.py` lo regenera desde el
repositorio y es **idéntico** al plan del expediente del 28/11 (SHA-256
`ac8c9e811685a109e0fcdfc39cb76957d2bf8a91c742a2483e32fbd8f7769552`). Mismo método de lista
cerrada que el apartado 2:
1. Bloquea `supabase_migrations.schema_migrations`.
2. Aborta si el historial no es exactamente el de las 41 actuales.
3. Aplica las 10 en orden y las registra.
4. Exige 51 al final, las barreras `cercly_actualizacion_103()` todas apagadas, los
   permisos de `admin_usuarios_activos_detalle`, ningún `usage` sobre
   `cercly_comercial_privado` y que no exista `cercly_difusion_privado`.
5. `commit` en **una sola transacción** e imprime `CERCly_51_PASS`.

Quedan fuera las 4 de Billing y difusión (`20261125214746`, `20261126022222`,
`20261126122041`, `20261128085703`) y `20261202230000`.

**Efectos laterales de la fase 2a en Staging** (los mismos que tuvo Producción):
- instala `btree_gist` (`20261120034446`) y **`pg_cron`** (`20261126005705`), que hoy
  no están en Staging;
- programa el trabajo `cercly-retencion-metricas` (cada hora, minuto 15): purga de
  métricas, sin HTTP;
- crea los esquemas de monetización del lote 1.0.3 con todas las barreras apagadas.

### 10.3 Fase 2b: plan 51 → 54

El plan del apartado 2 (`generar_plan_bloque8.py`, SHA-256
`1220742e24b90ac8c7e8ce065d355feb125831c78782e6d97edd34a15c5c3f80`), sin cambios. Instala
`pg_trgm` y `unaccent` en `extensions`.

### 10.4 Ensayo local sobre el respaldo real (03/12)

Script: `scripts/sql_local_pg/bloque8_ensayo_staging.py CARPETA_FASE1`.

**Condiciones:**
- descifra el respaldo (huellas del `manifest.json` comprobadas antes y después) en una
  subcarpeta 0700 de la carpeta privada;
- restaura en supabase/postgres 17.11, contenedor `--rm`, **`--network none`**
  (comprobado con `podman inspect`), sin más volumen que esa subcarpeta en solo
  lectura;
- usa la configuración real de la imagen (`-D /etc/postgresql`, con supautils) y
  pg_cron con los trabajos desactivados (`cron.launch_active_jobs=off`);
- restaura en una transacción en `cercly_restore`, igual que el 28/11;
- aplica los planes como `postgres` (no superusuario, miembro de
  `supabase_privileged_role`), como haría la conexión del pooler;
- al terminar detiene el contenedor, borra con `shred -u -z` los archivos descifrados,
  y cifra y borra los registros. Solo quedan en claro `informe.json` y `deriva.json`
  (metadatos, sin filas).

**Resultado final** (`ensayo-20261203T123653Z`):

| Paso | Resultado |
|---|---|
| Descifrado | PASS, huellas verificadas |
| Restauración | PASS en una transacción; 2 roles de origen creados; 0 errores en atributos de roles |
| Historial restaurado | 41, idéntico al esperado |
| **Deriva de esquema** frente a las 41 del repositorio | **0 diferencias** en 766 objetos (ver nota) |
| Plan 2a | `CERCly_51_PASS` |
| Comprobaciones tras 2a | Historial 51 / `20261128145952` / 0 / 0; **0 FK privadas sin reconocer; `revision_global = false`** (antes `true`) |
| Plan 2b | `CERCLY_BLOQUE8_54_PASS` |
| Comprobaciones tras 2b | 54 / `20261203150000` / 3 / 0; `pg_trgm` y `unaccent` en `extensions`; objetos nuevos presentes; denuncias con `oferta`; 5 índices válidos; RLS en las 6 tablas; `anon` solo ejecuta las 2 RPC de búsqueda; ningún cliente escribe tablas ni lee calificaciones; 0 FK sin reconocer; `revision_global = false`; humo `anon`: 0 resultados para «farmacia», 1 sugerencia para «far» |
| Archivos sin cifrar al final | Ninguno |

**Nota sobre la deriva.** Se comparan funciones (definición, ACL y SECURITY DEFINER),
tablas, columnas y ACL, restricciones, índices, políticas, disparadores (incluidos los de
`auth.users`), tipos, configuraciones de texto y extensiones de `public`, `staging` y
`cercly_*`.
- Frente a la base de 41 recién migrada salen 20 diferencias: ACL vacías en Staging
  frente a `postgres=…/postgres` en 15 tablas y esquemas privados, y 3 CHECK con
  paréntesis distintos.
- **Las 20 las produce el propio `pg_dump`/`pg_restore`:** `pg_dump` omite las ACL
  iguales a las de por defecto del dueño, y la restauración vuelve a analizar los CHECK.
- Comprobado haciendo pasar la referencia de 41 por el mismo volcado y restauración: las
  20 aparecen idénticas, y no queda ninguna otra. El script compara ya contra la
  referencia volcada.
- **No hay cambios hechos desde el panel sin historial.**

**Suites pgTAP sobre la copia** (comparadas con una cadena limpia de 51 y de 54):

| Suite | Tras 2a | Tras 2b | Limpia |
|---|---|---|---|
| `calificaciones_establecimientos_test` | no aplica (aún no existe) | **84/84** | 84/84 |
| `busqueda_establecimientos_v2_test` | no aplica | **122/122** | 122/122 |
| `ofertas_establecimientos_test` | no aplica | **79/79** | 79/79 |
| `account_deletion_test` / `account_deletion_policy_test` | 24/24, 20/20 | 24/24, 20/20 | igual |
| `rutas_account_deletion_test` / `fcm_account_deletion_test` | 15/15, 42/42 | 15/15, 42/42 | igual |
| Totales | 16 PASS / 25 FAIL, ok 776 | 19 PASS / 22 FAIL, ok 1061 | 54: 23 PASS / 18 FAIL |

Las 8 suites que difieren de la cadena limpia son **las mismas, con las mismas cifras,
tras 2a y tras 2b**: el Bloque 8 no introduce ninguna diferencia.

Todas cuentan tablas enteras dando por hecho que están vacías. Es el problema ya
anotado en `PENDIENTES.md` (B) del 28/11:
- `aislamiento_eliminacion_normal_qa_test` nº 15 y `guarda_sujetos_qa_test` nº 5 y 31:
  `count(*)` de `resultados_supresion`;
- `modelo_osm_postgis_test` nº 1, 2, 6 y 8 y `refinar_taxonomia_osm_test` nº 1:
  «exactamente 12 categorías activas»;
- `correcciones_aplicadas_test` y `correcciones_casos_adicionales_test`: subconsulta
  sin filtro, «more than one row»;
- `consulta_establecimientos_cercanos_test` (16/19 frente a 14/19) y
  `supresion_revisada_test` ya fallan en limpio.

**Hallazgo corregido durante el ensayo.** En Staging (GoTrue real),
`auth.sessions.created_at` no tiene valor por defecto. El arranque local sí tiene
`default now()`.
- Las 3 suites nuevas insertaban sesiones sin `created_at`. En la copia de Staging, la
  de calificaciones se cortaba en el nº 75 con «Autenticación reciente requerida».
- Corregido en las suites (commit `76a8ff5`), no en las migraciones. Regresión limpia
  de 54 sin cambios por suite.
- Afecta solo a las pruebas: GoTrue siempre rellena `created_at`.

**Intentos previos del ensayo**, conservados cifrados en sus carpetas `ensayo-*`:
1. Dos se detuvieron por la deriva aparente del volcado.
2. Dos fallaron en el plan 2a con «must be owner of table objects», porque el
   contenedor arrancó sin supautils. Esa configuración no es la de Staging.

### 10.5 Riesgos de las fases 2a y 2b

| Riesgo | Mitigación |
|---|---|
| Staging cambia entre el respaldo y la aplicación | La guarda de 41 aborta. Si cambia, nuevo respaldo y nuevo ensayo |
| 2a instala `pg_cron` y `btree_gist` y programa una purga horaria | Es lo mismo que Producción desde el 28/11. Requiere la autorización de la fase 2a |
| `20261125180000` sin contraste directo con Producción | Coincide con el plan aprobado del 28/11. Se puede leer el `schema_migrations` de Producción en solo lectura si el titular lo autoriza |
| Barreras del lote 1.0.3 | El plan exige que todas sigan apagadas antes del `commit` |
| Bloqueos durante 2b | Con 13 establecimientos y 4 promociones, los índices GIN son inmediatos; `lock_timeout` 5 s |
| Suites que cuentan tablas enteras | No miden el despliegue (B de `PENDIENTES.md`); los resultados decisivos son las comprobaciones de solo lectura y las suites nuevas y de supresión |
| El pooler no permite lo mismo que el contenedor | El ensayo usa `postgres` sin superusuario con supautils, como el pooler; las políticas sobre `storage.objects` pasan por `policy_grants` |

### 10.6 Recuperación por fase

**Fase 2a**
- **Fallo durante el plan:** una transacción; no queda nada a medias. No se reintenta
  sin el titular.
- **Fallo después del `commit`:**
  1. Las barreras 1.0.3 están apagadas: la app no usa los objetos nuevos. Primero se
     revisa sin tocar nada.
  2. No hay script de reversión del lote 1.0.3; tampoco lo hubo en Producción. La
     recuperación es **restaurar el respaldo del apartado 10.1** (`pg_restore` en una
     transacción, con autorización), con el método probado ahora en local.
  3. `pg_cron`: desprogramar `cercly-retencion-metricas` antes de restaurar.

**Fase 2b**
- **Fallo durante el plan:** una transacción.
- **Fallo después:** lo descrito en el apartado 8. Primero los flags apagados; después
  `bloque8_revertir_20261203.sql` (probado: vuelve a la huella exacta de 51); por
  último, el respaldo.
- Si 2b se revierte, Staging queda en 51, igual que Producción.

### 10.7 Si se autoriza

**Fase 2a**
1. Repetir en solo lectura la lectura del historial (41) y la prueba HTTP.
2. Aplicar `plan_41_51.sql`, regenerado fuera del repositorio y con su SHA-256
   comprobado, con `psql -X -v ON_ERROR_STOP=1`. La conexión va en variables `PG*`, como
   en la fase 1, nunca en la línea de órdenes. Espera `CERCly_51_PASS`.
3. Comprobaciones con `-v fase=antes`. Espera 51 / 0 / 0, 0 FK sin reconocer y
   `revision_global = false`.

**Fase 2b** (autorización aparte): los apartados 2 y 9.

### 10.8 Ejecución autorizada el 03/12: detenida antes de conectar

Ejecutor: `scripts/sql_local_pg/bloque8_fase2_staging.py CARPETA_FASE1 CARPETA_ENSAYO`.
- Antes de aplicar, compara con la fase 1 el historial, el volumen, las extensiones y
  los objetos.
- Tras 2a compara con el ensayo y comprueba los objetos del lote 1.0.3.
- Solo si todo coincide, sigue con 2b, las comprobaciones del apartado 9, la prueba HTTP
  y los `vacuum (analyze)`.
- Termina con las mediciones en solo lectura como `anon`.
- Ante cualquier diferencia o error, se detiene sin reintentar.

Probado de punta a punta en local, con una base limpia de 41 y la prueba HTTP simulada.

**Resultado (12:47 UTC):** guardas correctas (no es Producción; los refs coinciden) y
huellas de los planes iguales a las del ensayo (`ac8c9e81…` y `1220742e…`). El primer
intento de conexión falló al **resolver por DNS el nombre del pooler**:
- el host es el mismo que funcionó en la fase 1;
- el DNS general del equipo funciona.

**No se abrió sesión, no se aplicó nada y no se reintentó.** Staging sigue en 41.
Registro: `~/RespaldosPrivados/Cercly/STAGING/20261203T124731Z-bloque8-fase2/`.

### 10.9 Ejecución del 03/12, 12:51 UTC: fases 2a y 2b aplicadas

Reintento autorizado por el titular, con un único intento de conexión. Registro:
`~/RespaldosPrivados/Cercly/STAGING/20261203T125152Z-bloque8-fase2/`.

| Paso | Resultado | Frente a la fase 1 o el ensayo |
|---|---|---|
| Guardas | No es Producción; los refs coinciden | — |
| Huellas de los planes | `ac8c9e81…` y `1220742e…` | Iguales al ensayo |
| Servidor | 17.11 | Igual |
| Historial previo | 41, idéntico al esperado | Igual a la fase 1 |
| Comprobaciones «antes» | Historial, extensiones, objetos, denuncias, volumen (13 establecimientos, 4 promociones) y FK | **Idénticas a la fase 1** (salvo el tamaño en disco, que no se compara) |
| Plan 2a | `CERCly_51_PASS` en 22,9 s, una transacción, como `postgres` por el pooler | Igual |
| Comprobaciones tras 2a | 51 / `20261128145952` / 0 / 0; 0 FK privadas sin reconocer; `revision_global = false`; objetos del Bloque 8 ausentes | **Idénticas al ensayo** |
| Lote 1.0.3 | `btree_gist` y `pg_cron`; `cercly_comercial_privado`; sin `cercly_difusion_privado`; `cercly_actualizacion_103()`; `admin_usuarios_activos_detalle`; trabajo `cercly-retencion-metricas` (1 trabajo en total) | Todo presente |
| Plan 2b | `CERCLY_BLOQUE8_54_PASS` en 13,9 s | Igual |
| Comprobaciones del apartado 9 | 54 / `20261203150000` / 3 / 0; `pg_trgm` y `unaccent` en `extensions`; 5 índices válidos; RLS en las 6 tablas; permisos de `anon` y `authenticated` como se esperaba; denuncias con `oferta`; 0 FK sin reconocer; `revision_global = false`; humo `anon`: 0 resultados para «farmacia» y 1 sugerencia para «far» | **Idénticas al ensayo** |
| Historial final | 54; las 4 de Billing y difusión y `20261202230000` siguen fuera | — |
| Prueba HTTP | 406 `PGRST106`, «Invalid schema: cercly_busqueda» | Correcto |
| `vacuum (analyze)` | `establecimientos`, `promociones` y `ofertas_establecimiento`: ok | — |

**Rendimiento en Staging.** Medido como `anon` en una transacción de solo lectura, con
`EXPLAIN ANALYZE` 7 veces por consulta (incluida la primera, en frío). Es tiempo de
servidor, sin red ni PostgREST.

Volumen: 13 establecimientos (2 públicos), 4 promociones activas y 0 ofertas.

| Consulta | Mediana | Mín. a máx. | Filas |
|---|---|---|---|
| v2 «farmacia» con ubicación | 26,3 ms | 23,9 a 30,2 | 0 |
| v2 «farmacia» sin ubicación | 26,2 ms | 23,7 a 28,6 | 0 |
| v2 «hamburguesas» con ubicación | 24,7 ms | 23,9 a 28,6 | 0 |
| v2 «Hamburgesa» (error ortográfico) | 24,6 ms | 23,6 a 27,7 | 0 |
| v2 «cortarme el pelo» | 26,0 ms | 25,3 a 29,3 | 0 |
| v2 «xyzzyqq» sin resultados | 22,8 ms | 22,7 a 23,6 | 0 |
| v2 listado sin texto, 5 km | 3,5 ms | 3,5 a 96,4 (la primera, en frío) | 2 |
| v2 listado sin texto ni ubicación | 3,7 ms | 3,4 a 4,3 | 2 |
| Antiguo cercanos «hamburguesa», 5 km | 4,4 ms | 1,7 a 9,4 | 0 |
| Sugerencias «far» | 8,1 ms | 7,9 a 9,4 | 1 |

Con texto, el coste es casi fijo, de unos 23 a 26 ms, aunque haya pocas fichas: lo
dominan el análisis de la consulta y los sinónimos, no el volumen. No se extrapola a
volúmenes mayores; para eso están las mediciones locales de `BUSQUEDA_V2.md`.

**Pendiente del apartado 9:** la prueba funcional con un build de Staging y la
comprobación de la app 1.0.3 (puntos 6 y 7).

## Autorizaciones que se piden

1. **Fase 1, autorizada y ejecutada el 03/12:** pasos 1 a 4 del apartado 7. Resultado:
   41 migraciones (apartado 10.1).
2. **Fase 2a, pendiente:** aplicar en Staging el plan 41 → 51 (apartado 10.2). Instala
   `btree_gist` y `pg_cron`, y programa la purga horaria, igual que en Producción.
3. **Fase 2b, pendiente y después de 2a:** aplicar el plan del apartado 2, que instala
   `pg_trgm` y `unaccent` en `extensions`.
4. Las comprobaciones posteriores del apartado 9, incluidos los `vacuum (analyze)`.

La reversión, `migration repair` y cualquier paso en Producción quedan fuera de esta
autorización.
