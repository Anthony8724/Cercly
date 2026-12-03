# Búsqueda v2 (Bloque 4)

Motor de búsqueda de establecimientos: migración
`supabase/migrations/20261203120000_busqueda_establecimientos_v2.sql`, suite
`supabase/tests/busqueda_establecimientos_v2_test.sql` y medición
`scripts/sql_local_pg/rendimiento_busqueda_local.sql`.

Estado: **solo local** (supabase/postgres 17.11 en Podman, sin red). No se ha aplicado
en Staging ni en Producción. Instalar `pg_trgm` y `unaccent` no está autorizado por
ahora: va en el paquete del Bloque 8, primero solo en Staging.

## Contrato

`public.buscar_establecimientos_v2(p_busqueda, p_latitud, p_longitud, p_radio_metros,
p_categoria_id, p_subcategoria_ids, p_solo_promociones, p_limite = 20, p_desplazamiento = 0)`

- `SECURITY INVOKER`, para `anon` y `authenticated` (no para `service_role`).
- Validación (`22023`): latitud y longitud juntas y en rango; el radio (1–50 000 m)
  requiere ubicación; límite de 1 a 50; desplazamiento de 0 a 1000. El texto se
  recorta a 400 caracteres y a 8 palabras útiles.
- Devuelve los campos públicos de la ficha, `distancia_metros` (nula sin ubicación),
  `tiene_promociones`, el resumen de calificaciones embebido (`calificacion_total`,
  `calificacion_promedio`; nulos sin valoraciones, sin N+1), `relevancia`,
  `puntuacion`, `coincidencia_tipo` (`nombre`, `descripcion`, `promocion`,
  `subcategoria`, `categoria`, `categoria_relacionada`, `aproximada`),
  `coincidencia_texto` (título de la promoción, nombre de la subcategoría o fragmento
  de la descripción) y `total_resultados`.
- **Sin texto** (vacío, espacios o solo signos): listado paginado en el servidor por
  distancia (KNN) o, sin ubicación, por nombre. `relevancia`, `puntuacion` y
  `total_resultados` son nulos; hay más páginas si la página vino llena. Esto
  corrige el defecto de `EstablecimientoPublicoService.listar`, que filtraba en
  Flutter las 20 filas descargadas.
- `public.sugerencias_busqueda(p_prefijo, p_limite ≤ 20)`: solo términos del
  diccionario y nombres de la taxonomía, nunca nombres de negocios.
- `public.buscar_establecimientos_cercanos` no cambia: lo usan las versiones
  distribuidas.

## Arquitectura y privacidad

- Con RLS, PostgreSQL no usa como condición de índice operadores no leakproof (`@@`,
  `<%`). Para `anon`, el plan directo era un seq scan con `visible_fila()` por fila.
- `cercly_busqueda.candidatos` (`SECURITY DEFINER`, `search_path = ''`) consulta
  los índices GIN parciales, que solo contienen filas públicas (fichas aprobadas y
  publicables, y promociones activas). Calcula señales, excluye retiros y bloqueos, ordena y devuelve
  una página de ids. El RPC público une esos ids con `public.establecimientos` y
  vuelve a aplicar la RLS real.
- La exclusión de retiros y bloqueos reproduce la regla de
  `cercly_ugc_privado.visible_fila('establecimiento', …)` como antijoin: la función
  cuesta unos 80 µs por fila (medido: 197 ms para 2400 filas) y puede haber miles de
  candidatos. Se usa tanto en la búsqueda con texto como en el listado sin texto.
  La suite comprueba que ambas reglas coinciden para `anon`, para quien bloquea y
  para el responsable retirado. Las promociones sí pasan por
  `visible_fila('promocion', …)`, porque son pocas.
- No se indexa nada privado: nombre, descripción, taxonomía y promociones vigentes ya
  son públicos.
- Las campañas patrocinadas no intervienen. La suite verifica que el generador no
  menciona `destacad`/`patrocin` y que añadir una campaña aprobada no cambia ninguna
  puntuación.

## Análisis de la consulta

1. `normalizar`: minúsculas, sin tildes (diccionario `unaccent` fijado, por eso es
   `IMMUTABLE`), solo `[a-z0-9]`.
2. Se descartan las palabras vacías del español y `cercly_busqueda.terminos_ignorados`
   (barato, cerca, mejor, tienda, negocio…).
3. Variantes: el stemmer español no es regular (`celular`→`celul`,
   `celulares`→`celular`), así que se añade la forma singular. Las variantes de 5 o más
   letras se buscan también como prefijo (`:*`). «pelo» no encuentra «peluquería».
4. Diccionario `cercly_busqueda.sinonimos`, sembrado desde la taxonomía (14 categorías,
   57 subcategorías) y con términos de Ecuador (chifa, encebollado, salchipapas,
   hornado, botica, «cortarme el pelo», «arreglar mi celular»…):
   - `directa`: la subcategoría ofrece lo buscado (medicinas → Farmacias);
   - `relacionada`: solo podría ofrecerlo (pizza → Restaurantes);
   - `expansion`: otro término que también se busca en el texto.
5. Expansión controlada, no recursiva:
   - los términos de expansión de las expresiones que coinciden;
   - el nombre de la subcategoría de una expresión directa que coincide por
     completo («cortarme el pelo» → «barberías», «peluquerías»);
   - la forma correcta de las expresiones o subcategorías que solo coinciden
     aproximadamente («hamburgesa» → «hamburguesa»).
6. La similitud por trigramas (`<%`, umbral 0,5) solo se usa con palabras de 5 o más
   letras que no aparecen exactamente en ninguna ficha pública.

## Ponderaciones

Relevancia de 0 a 1. Se toma la mejor señal de cada negocio y se suma +0,03 por cada
tipo de señal adicional (máximo +0,09).

| Señal | Peso |
|---|---|
| Nombre igual a la consulta | 1,00 |
| Producto o servicio publicado (Bloque 3) | 0,75 + 0,20 × cobertura |
| Palabra clave publicada (Bloque 3) | 0,70 + 0,20 × cobertura |
| Descripción de un producto o servicio | 0,30 + 0,30 × cobertura |
| Palabras de la consulta en el nombre | 0,50 + 0,40 × cobertura |
| Título de una promoción vigente | 0,40 + 0,35 × cobertura |
| Descripción del negocio o de una promoción vigente | 0,30 + 0,30 × cobertura |
| Frase completa del diccionario (varias palabras) | 0,85 |
| Subcategoría que ofrece lo buscado (`directa`) | 0,60 × grado |
| Nombre de la categoría | 0,45 × grado |
| Similitud ortográfica | 0,50 × similitud |
| Categoría solo relacionada | 0,30 × grado |
| Coincidencia a través de un término de expansión | 0,80 × la señal |

Un producto o servicio publicado supera siempre a la categoría genérica (0,45) y a la
subcategoría por sinónimo (0,60). Con todas las palabras presentes vale 0,95, más que
una frase completa del diccionario (0,85). El tipo de coincidencia devuelto es
`producto_servicio` o `palabra_clave`, con el nombre del elemento como texto. Los
elementos retirados por moderación no cuentan (salvo para el propietario y la
administración, como el resto del UGC). Desde `20261203150000`.

- *Cobertura*: fracción de las palabras útiles de la consulta que aparecen.
- *Grado*: 1 si la expresión coincide entera. En consultas de una palabra, 0,9 por un
  prefijo de 4 o más letras; si no, la similitud (≥ 0,55).

Puntuación final:

```
puntuacion = relevancia × (1 + 0,15 × cercanía + 0,10 × calidad)
cercanía   = 1 / (1 + distancia_km)        (0 sin ubicación)
calidad    = (media_bayesiana − 1) / 4
media_bayesiana = (5 × 3,5 + promedio × total) / (5 + total)   (3,5 sin valoraciones)
```

El factor está acotado entre 1 y 1,25. Una coincidencia más débil solo supera a otra
más fuerte si su relevancia es al menos el 80 % de la de aquella. Así, una farmacia
cercana con 30 valoraciones de 5 estrellas no aparece por «hamburguesas». Desempate:
distancia y luego id.

## Pruebas

`busqueda_establecimientos_v2_test.sql`: 113 comprobaciones con datos sintéticos
(`@cercly.test`, nombres inventados). Cubren:

- consultas obligatorias, incluidas las variantes de mayúsculas, tildes y errores;
- productos en la descripción y en promociones vigentes; promociones vencidas e
  inactivas;
- fichas pendientes, retiradas, de responsables retirados y bloqueadas;
- búsqueda con y sin ubicación, radio, cambio de ubicación y otra ciudad;
- filtros por categoría, subcategoría y promoción;
- paginación sin repetidos y total estable;
- consultas vacías, largas, con caracteres especiales o con intento de inyección;
- neutralidad de los patrocinios;
- conservación del RPC antiguo;
- permisos, `search_path` y sugerencias.

## Rendimiento medido (local)

**Condiciones comunes:**
- supabase/postgres 17.11.0.002 en Podman (`--network none`);
- AMD Ryzen 5 5500 (12 hilos), 15 GiB de RAM;
- `shared_buffers` 128 MB, `work_mem` 4 MB, JIT activado;
- esquema completo de esta rama y fixture público OSM de Tulcán cargado como en el
  harness: 254 fichas publicables reales del lote OSM.

**Método:** `scripts/sql_local_pg/rendimiento_busqueda_local.sh` añade fichas
sintéticas (ids deterministas, nombres «Negocio sintético N») y las revierte al
terminar. Después de cargarlas:
- ejecuta `ANALYZE`;
- vuelca la lista de pendientes de los GIN, el estado que deja autovacuum;
- ejecuta cada consulta 7 veces como `anon` y toma la mediana.

No incluye red ni PostgREST, así que **no** es la latencia que percibe el teléfono.
Son mediciones, no estimaciones.

| Perfil | Fichas | Dónde | Coincidencia por término |
|---|---|---|---|
| Realista | 20 254 (254 OSM + 20 000 sintéticas), 2 001 promociones vigentes | Tulcán, unos 6 × 6 km | 1,32–1,34 % (barbería, celulares, peluquería, pizza); 0,66 % (hamburguesas). Vocabulario de 150 términos, 2 por ficha |
| Extremo | 50 254 (254 OSM + 50 000 sintéticas), 5 007 promociones vigentes | Todo Ecuador continental | 9,33 % (3,11 % hamburguesas). Vocabulario de 32 términos, 3 por ficha |

| Consulta (página de 20) | Realista (ms) | Extremo (ms) |
|---|---|---|
| v2 «hamburguesas» con ubicación (Tulcán) | 31,4 | 114,3 |
| v2 «hamburguesas» sin ubicación | 31,3 | 109,5 |
| v2 «Hamburgesa» (error ortográfico) | 39,1 | 195,7 |
| v2 «cortarme el pelo» | 57,2 | **414,6** |
| v2 «pizza barata» (categorías amplias) | 36,0 | 249,3 |
| v2 «xyzzyqq» (sin resultados) | 10,8 | 11,1 |
| v2 «hamburguesas», página 5 | 26,5 | 114,5 |
| v2 listado sin texto, con ubicación y 5 km | 27,9 | 4,0 |
| v2 listado sin texto ni ubicación | 3,8 | 3,7 |
| `buscar_establecimientos_cercanos` «hamburguesa», 5 km | 4 966,5 | 4 591,6 |
| `sugerencias_busqueda` «hamb» | 4,0 | 3,9 |

- Las consultas internas usan los tres índices GIN parciales (Bitmap Index Scan) en
  ambos perfiles.
- Con el perfil realista, todas las consultas quedan por debajo del objetivo de
  300 ms de la sección 5.8. Con el extremo, «cortarme el pelo» lo supera.
  - Causa: la frase se amplía a «barberías» y «peluquerías». Con 9 % de coincidencia
    por término, son unos 9 000 candidatos y cada uno recalcula `to_tsvector` del
    nombre y la descripción para la cobertura.
  - Queda registrada como mejora futura (ver «Mejoras futuras»).
- Hallazgos que cambiaron el diseño durante la medición:
  - **Planes genéricos.** Tras 5 llamadas en la misma sesión, PL/pgSQL reutilizaba
    un plan genérico del RPC: «hamburguesas» pasaba de 35 a 560 ms. Ambas funciones
    fijan `plan_cache_mode = force_custom_plan`, y la suite lo comprueba.
  - **`visible_fila()` por fila** (unos 80 µs cada una): el listado con 5 km
    tardaba 1,8 s en Tulcán. Ahora usa el mismo antijoin que la búsqueda con texto.
  - **Lista de pendientes de los GIN** tras cargas masivas: la búsqueda aproximada
    tardaba entre 20 y 220 ms según la ejecución. En Producción depende de
    autovacuum (ver riesgos).
- Primera versión, perfil extremo, como referencia: 470 ms («hamburguesas»), 4,5 s y
  9,6 s (listados sin texto).

## Riesgos y pendientes

- **Esquemas expuestos.** `cercly_busqueda.candidatos` es `SECURITY DEFINER` y
  ejecutable por `anon`. Solo es seguro si la API expone únicamente `public` y
  `graphql_public`. Está en el checklist del Bloque 8 (verificación de solo lectura en
  Staging y Producción).
- **Lista de pendientes de los GIN.** Tras una importación masiva (por ejemplo, un
  lote OSM), las búsquedas pueden ir lentas hasta que pase autovacuum. El
  procedimiento de importación (`supabase/importacion_osm_tulcan/README.md`) incluye
  un `vacuum (analyze)` posterior sobre `establecimientos` y `promociones`. También
  está en el checklist del Bloque 8.

- Requiere instalar `pg_trgm` y `unaccent` en el esquema `extensions` de cada entorno
  (autorización del titular).
- Los índices GIN se crean en la migración sin `CONCURRENTLY`, porque la migración es
  transaccional. Con el volumen actual de Producción, cientos de fichas, el bloqueo es
  breve. Hay que medirlo en el ensayo del Bloque 8.
- La regla de visibilidad duplicada (antijoin) debe actualizarse si cambia
  `visible_fila()`. La prueba de equivalencia de la suite detecta esa divergencia.
- La puesta en Staging no está autorizada todavía (decisión del 03/12). Va en el
  paquete del Bloque 8, primero solo en Staging.
- Revisar el diccionario con negocios reales del piloto. No se han añadido productos
  de negocios reales.

## Mejoras futuras

### Columnas `tsvector` guardadas (consultas que amplían a subcategorías grandes)

- **Medición que la motiva** (local, perfil extremo, 50 254 fichas, 9 % de
  coincidencia por término): «cortarme el pelo» tarda 414,6 ms de mediana. Con el
  perfil realista (OSM de Tulcán + 20 000 fichas, 1,3 %) tarda 57,2 ms.
- **Causa:** la frase se amplía a «barberías» y «peluquerías». Cada candidato (unos
  9 000 en el perfil extremo) recalcula `to_tsvector` del nombre y la descripción
  para la cobertura.
- **Criterio de activación:** latencia **real en Producción** por encima de 300 ms en
  consultas habituales, medida en el servidor (por ejemplo, `pg_stat_statements`)
  durante un periodo representativo. Las mediciones locales no bastan para activarla.
- **Opción preferida por el titular:** columnas `tsvector` generadas y almacenadas en
  `public.establecimientos` para nombre y descripción. Requisito previo: revisar
  todos los clientes y RPC que usan `select *` o `to_jsonb(e)` sobre la tabla
  (versiones distribuidas incluidas), porque las columnas nuevas aparecerían en
  sus respuestas.
- **Alternativa descartada por ahora:** un tope de unos 1 000 candidatos antes de la
  puntuación completa. Haría aproximado el total de resultados.

