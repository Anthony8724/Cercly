# CERCly — Actualización integral del motor de búsqueda y sistema de calificaciones

Actúa como ingeniero de software sénior especializado en Flutter, Dart, PostgreSQL, Supabase, arquitectura de software, seguridad informática, experiencia de usuario y publicación de aplicaciones Android.

Vamos a continuar el desarrollo de mi aplicación Cercly. No estamos creando un proyecto desde cero. Es una aplicación funcional que ya cuenta con infraestructura, repositorios, bases de datos, usuarios, establecimientos registrados y una versión distribuida mediante Google Play.

Necesito que trabajes directamente sobre el proyecto existente, analices su implementación real y desarrolles completamente las nuevas funcionalidades descritas a continuación.

No quiero únicamente recomendaciones, ejemplos de código ni una planificación teórica. Necesito una implementación funcional, segura, mantenible, integrada y debidamente probada.

## 1. Contexto del proyecto

Cercly es una aplicación móvil de geolocalización y descubrimiento comercial que tiene como objetivo conectar a las personas con establecimientos, productos, servicios y promociones cercanas.

Su lema es «Tu mundo más cerca».

Inicialmente está orientada a Tulcán, Ecuador, pero debe estar preparada para expandirse a otras ciudades y posteriormente a nivel nacional.

Tecnologías e infraestructura existentes:

- Flutter y Dart.
- Android.
- Supabase.
- PostgreSQL.
- Supabase Auth.
- Políticas de seguridad RLS.
- Git y GitHub.
- Firebase Cloud Messaging.
- Servicios de geolocalización y mapas existentes.
- Entornos independientes de Staging y Producción.
- Repositorio móvil Cercly.
- Repositorio web cercly-web.
- Identificador Android: com.cercly.cercly.
- Ramas principales: main y develop.
- Proyecto Supabase de Producción: aimubazregckmjchnszf.
- Zona horaria comercial: America/Guayaquil.

La aplicación cuenta actualmente con funcionalidades como:

- Registro e inicio de sesión.
- Perfil de usuario.
- Perfil de propietario.
- Perfil de administrador.
- Mapa de establecimientos.
- Geolocalización.
- Listado de establecimientos por distancia.
- Filtros y categorías.
- Buscador.
- Detalle de establecimientos.
- Fotografías.
- Horarios.
- Promociones.
- Navegación y rutas.
- Panel de propietarios.
- Panel administrativo.
- Estadísticas.
- Denuncias y moderación de contenido.
- Bloqueos de contenido.
- Eliminación de cuentas.
- Infraestructura comercial y planes de patrocinio.

Debes verificar el estado real de todas estas funcionalidades en el código antes de asumir que están implementadas exactamente de determinada manera.

## 2. Cambio de prioridades

Anteriormente estaba pendiente completar o activar las notificaciones mediante Firebase Cloud Messaging y las funcionalidades de proximidad en Producción.

Sin embargo, surgieron dos necesidades urgentes que tendrán prioridad:

1. Implementar un sistema completo de calificaciones por estrellas.
2. Mejorar considerablemente el motor de búsqueda de Cercly.

Firebase y las notificaciones de proximidad quedan temporalmente pospuestos.

No debes habilitar Firebase, modificar sus secretos, activar notificaciones de proximidad ni alterar su funcionamiento durante esta actualización.

Tampoco debes habilitar compras reales, Google Play Billing ni modificar innecesariamente las funcionalidades comerciales.

## 3. Metodología obligatoria de trabajo

Trabajaremos por bloques.

Antes de modificar cualquier archivo:

1. Inspecciona la estructura completa del proyecto.
2. Lee los archivos README, AGENTS.md, CLAUDE.md y cualquier documentación técnica existente.
3. Revisa las instrucciones propias del repositorio.
4. Revisa el estado de Git.
5. Identifica la rama actual.
6. Comprueba si existen cambios locales sin confirmar.
7. Revisa los commits recientes.
8. Identifica la versión real de la aplicación.
9. Examina las migraciones de Supabase existentes.
10. Identifica las diferencias relevantes entre Staging y Producción.
11. Analiza la arquitectura, los modelos, servicios, repositorios, controladores y gestión de estado utilizados.
12. Localiza el buscador actual y determina cómo funciona.
13. Verifica si existe alguna infraestructura previa relacionada con calificaciones, etiquetas, productos o servicios.

No sobrescribas ni elimines cambios existentes.

No realices git reset --hard, git clean destructivo, force push ni operaciones que puedan provocar pérdida de información.

Crea una rama de desarrollo específica a partir de la base correcta, siempre que el estado del repositorio lo permita.

Nombre sugerido:

`feature/ratings-smart-search`

Respeta los patrones de programación existentes. No introduzcas una arquitectura paralela innecesaria.

Después de cada bloque, informa qué hiciste, qué archivos modificaste, qué pruebas ejecutaste y qué problemas encontraste.

Puedes avanzar autónomamente en las operaciones locales y reversibles. Detente antes de operaciones destructivas, modificaciones en Producción, publicación oficial, cambios sensibles de seguridad o decisiones irreversibles.

## 4. Sistema de calificaciones por estrellas

### 4.1. Objetivo

Permitir que los usuarios califiquen los establecimientos de Cercly mediante estrellas, proporcionando información útil para otros usuarios y permitiendo que los propietarios conozcan la percepción de sus clientes.

El sistema debe ser real, persistente y respaldado por Supabase.

No quiero calificaciones simuladas, valores aleatorios ni datos ficticios en Producción.

### 4.2. Funcionalidades del usuario

El usuario debe poder:

- Visualizar la calificación promedio de un establecimiento.
- Visualizar la cantidad total de calificaciones.
- Calificar mediante una escala de 1 a 5 estrellas.
- Consultar su propia calificación.
- Modificar su calificación.
- Eliminar su calificación.
- Recibir una confirmación clara cuando se registra correctamente.
- Recibir mensajes adecuados cuando existe un error.

La escala será:

- 1 estrella: Muy mala.
- 2 estrellas: Mala.
- 3 estrellas: Regular.
- 4 estrellas: Buena.
- 5 estrellas: Excelente.

En esta actualización no se implementarán comentarios escritos ni fotografías adjuntas a las calificaciones.

### 4.3. Reglas de negocio

El sistema debe cumplir las siguientes reglas:

- Solo los usuarios autenticados podrán calificar.
- Cada usuario tendrá una única calificación por establecimiento.
- El valor deberá ser un número entero entre 1 y 5.
- Los propietarios no podrán calificar sus propios establecimientos.
- La restricción de propietarios debe verificarse desde el backend, no únicamente desde Flutter.
- El usuario podrá modificar o eliminar exclusivamente su propia calificación.
- Los propietarios no podrán cambiar las calificaciones de sus clientes.
- No se podrán calificar establecimientos suspendidos, eliminados o no publicados.
- Deben respetarse los controles existentes de bloqueo y moderación.
- No se incrementará el contador de calificaciones cuando un usuario edite una valoración existente.
- Las operaciones simultáneas no deberán generar duplicados.
- El promedio debe calcularse a partir de datos reales.
- La eliminación de una calificación debe actualizar el promedio y el contador.
- Los establecimientos sin valoraciones deben mostrar «Sin calificaciones», no una valoración ficticia ni cero estrellas como si fueran una mala puntuación.
- No se debe exponer públicamente la identidad de quienes calificaron.
- No se debe afirmar que una valoración corresponde a una visita verificada si no existe un mecanismo real de verificación.

Considera mecanismos razonables contra abuso, automatización y votos masivos sin añadir fricción innecesaria.

### 4.4. Base de datos

Diseña la estructura teniendo en cuenta el esquema real de Cercly.

Como referencia conceptual, podría existir una tabla de calificaciones con:

- Identificador.
- Identificador del establecimiento.
- Identificador del usuario.
- Cantidad de estrellas.
- Fecha de creación.
- Fecha de actualización.

Los nombres definitivos deben adaptarse a las convenciones existentes.

La implementación debe contar con:

- Claves primarias.
- Claves foráneas.
- Restricciones de integridad.
- Restricción única por usuario y establecimiento.
- Validación del rango de estrellas.
- Índices necesarios.
- Políticas RLS.
- Permisos explícitos.
- Estrategia de eliminación de datos.
- Control de concurrencia.
- Cálculo seguro del promedio.
- Contador de valoraciones.
- Migraciones versionadas.

Evalúa si conviene utilizar agregaciones directas, vistas seguras, funciones SQL o estadísticas precalculadas. Justifica la decisión según el rendimiento, la seguridad y el tamaño actual y futuro del proyecto.

No permitas que los clientes escriban directamente el promedio ni el contador de calificaciones.

Verifica la integración con el proceso existente de eliminación de cuentas. No deben quedar datos personales huérfanos ni referencias inconsistentes.

### 4.5. Seguridad

Todas las reglas relevantes deben estar respaldadas por el servidor.

Comprueba que un usuario malicioso no pueda:

- Registrar más de una calificación para el mismo establecimiento.
- Enviar valores fuera del rango permitido.
- Calificar utilizando el identificador de otro usuario.
- Modificar una calificación ajena.
- Eliminar calificaciones ajenas.
- Manipular el promedio directamente.
- Modificar el contador.
- Consultar identidades privadas.
- Calificar su propio establecimiento mediante llamadas directas a la API.
- Evadir las restricciones usando clientes distintos de la aplicación.

Si utilizas funciones SECURITY DEFINER, justifica su necesidad, fija un search_path seguro, restringe los permisos de ejecución y comprueba explícitamente la autorización.

Nunca utilices la clave service_role dentro de Flutter ni la expongas al cliente.

### 4.6. Interfaz gráfica

Las calificaciones deberán integrarse visualmente con el diseño actual de Cercly.

Deben mostrarse, donde corresponda, en:

- Tarjetas de establecimientos.
- Listado general.
- Resultados de búsqueda.
- Detalle del establecimiento.
- Tarjetas asociadas al mapa, si resulta apropiado.
- Panel del propietario.

Ejemplo:

★ 4,6 (28 calificaciones)

En el detalle del establecimiento debe existir una opción visible para calificar.

La interfaz debe proporcionar:

- Cinco estrellas seleccionables.
- Indicaciones del significado de la puntuación.
- Estado de carga.
- Confirmación.
- Manejo de errores.
- Posibilidad de editar.
- Posibilidad de eliminar.
- Accesibilidad.
- Compatibilidad con diferentes tamaños de pantalla.
- Compatibilidad con los temas existentes.

Mantén los colores, tipografías, componentes y estilo visual de la aplicación.

No rediseñes toda la aplicación sin necesidad.

### 4.7. Panel del propietario

Agrega una sección que permita al propietario consultar:

- Calificación promedio.
- Total de valoraciones.
- Distribución de calificaciones por estrellas.
- Información agregada que resulte útil.

La distribución deberá mostrar la cantidad real de valoraciones de 1, 2, 3, 4 y 5 estrellas.

No muestres identidades privadas de los usuarios.

Los propietarios no podrán eliminar, editar ni manipular las valoraciones recibidas.

### 4.8. Panel administrativo

Integra las capacidades administrativas necesarias para detectar posibles abusos y gestionar incidentes conforme a los mecanismos de moderación existentes.

No permitas que el administrador cambie arbitrariamente la cantidad de estrellas asignada por un usuario.

Cualquier acción de moderación que altere la visibilidad o validez de una calificación debe contar con autorización, motivo y trazabilidad.

No construyas un sistema administrativo paralelo si es posible reutilizar la infraestructura existente.

## 5. Motor de búsqueda inteligente

### 5.1. Problema actual

Necesitamos que Cercly deje de depender exclusivamente del nombre de los establecimientos o de coincidencias literales simples.

Por ejemplo, si una persona escribe «hamburguesas», no necesariamente conoce el nombre del restaurante.

El buscador debe encontrar establecimientos que ofrezcan hamburguesas, aunque la palabra no aparezca en el nombre comercial.

El objetivo es transformar Cercly en una herramienta de descubrimiento comercial local.

### 5.2. Ejemplos esperados

Búsqueda: hamburguesas.

Resultados posibles:

- Hamburgueserías.
- Restaurantes que ofrecen hamburguesas.
- Negocios con hamburguesas registradas como producto.
- Establecimientos con promociones activas de hamburguesas.

Búsqueda: cortarme el pelo.

Resultados:

- Barberías.
- Peluquerías.
- Establecimientos que ofrecen cortes de cabello.

Búsqueda: arreglar mi celular.

Resultados:

- Servicio técnico de celulares.
- Reparación de teléfonos.
- Establecimientos que ofrecen reparación de dispositivos móviles.

Búsqueda: videojuegos.

Resultados:

- Tiendas gamer.
- Establecimientos de videojuegos.
- Tiendas de consolas.
- Accesorios relacionados.

Búsqueda: medicinas.

Resultados:

- Farmacias.
- Establecimientos relacionados con la venta de medicamentos.

Búsqueda: pizza barata.

Resultados:

- Pizzerías.
- Promociones de pizza.
- Establecimientos con información de precios relacionada.

No afirmes que un producto es barato si no existe información de precios suficiente para justificarlo.

### 5.3. Fuentes de información del buscador

El motor debe considerar, según los datos realmente disponibles:

- Nombre comercial.
- Categoría.
- Subcategoría.
- Descripción del establecimiento.
- Productos.
- Servicios.
- Palabras clave.
- Etiquetas.
- Títulos de promociones activas.
- Descripciones de promociones activas.
- Sinónimos.
- Términos relacionados.

El buscador solo deberá utilizar información pública, vigente y autorizada.

No indexará datos privados, correos personales, información administrativa ni contenido suspendido.

Los productos o promociones eliminados, rechazados, vencidos o no publicados no deben aparecer como ofertas disponibles.

### 5.4. Normalización de texto

Implementa mecanismos para que las búsquedas sean tolerantes a:

- Mayúsculas y minúsculas.
- Tildes.
- Caracteres especiales.
- Espacios adicionales.
- Singular y plural.
- Errores ortográficos pequeños.
- Variantes de palabras.
- Sinónimos.
- Expresiones habituales del español ecuatoriano.

Ejemplos:

- Hamburguesa.
- Hamburguesas.
- HAMBURGUESAS.
- Hamburgesa.
- Amburguesa.
- Hamburguesería.
- Hamburgueseria.

Estas variantes deberían producir resultados relevantes cuando existan negocios relacionados.

Incluye términos propios del contexto ecuatoriano, como:

- Chifa.
- Encebollado.
- Salchipapas.
- Hornado.
- Comida rápida.
- Celulares.
- Peluquería.
- Minimarket.
- Cabinas de internet.
- Servicio técnico.

Los términos regionales deben administrarse mediante una estructura mantenible y ampliable.

No llenes Flutter de condicionales individuales para cada palabra.

### 5.5. Tecnología del motor de búsqueda

La primera versión del buscador debe funcionar sin contratar servicios externos de inteligencia artificial ni generar gastos adicionales innecesarios.

Evalúa las capacidades disponibles en PostgreSQL y Supabase:

- Full Text Search.
- Configuración lingüística en español.
- tsvector.
- tsquery.
- Índices GIN.
- Extensión pg_trgm.
- Extensión unaccent.
- Similitud de cadenas.
- Diccionario controlado de sinónimos.
- Coincidencias por prefijo.
- Coincidencias aproximadas.
- Funciones RPC.

Verifica la disponibilidad, permisos, esquema de instalación y compatibilidad real de las extensiones antes de utilizarlas.

No instales extensiones directamente en Producción sin autorización.

Diseña una solución híbrida que combine búsqueda textual, coincidencia aproximada y expansión controlada de términos.

No describas el sistema como inteligencia artificial semántica avanzada si únicamente utiliza mecanismos tradicionales de recuperación de información.

La arquitectura debe permitir incorporar búsqueda semántica mediante embeddings en el futuro, pero no es obligatorio implementarla ahora.

### 5.6. Clasificación de resultados

Los resultados deben ordenarse de forma coherente.

Considera los siguientes factores:

- Coincidencia exacta con el nombre.
- Coincidencia directa con productos y servicios.
- Coincidencia con promociones activas.
- Coincidencia con la descripción.
- Coincidencia con categorías.
- Coincidencia mediante sinónimos.
- Similitud ortográfica.
- Distancia respecto al usuario.
- Calificación promedio.
- Cantidad de calificaciones.

La relevancia de la búsqueda debe tener prioridad.

Si el usuario busca hamburguesas, no debe aparecer primero una farmacia solamente porque está más cerca o tiene mejor calificación.

Una categoría amplia como «Restaurantes» no debe implicar automáticamente que el establecimiento ofrece hamburguesas. Las coincidencias indirectas deben identificarse y recibir una ponderación inferior.

La calificación y distancia deben complementar la relevancia, no sustituirla.

Considera la cantidad de valoraciones al utilizar la puntuación para evitar que una sola valoración de cinco estrellas domine injustificadamente a establecimientos con numerosas valoraciones positivas.

Los establecimientos sin calificaciones también deben tener oportunidad de aparecer.

La búsqueda orgánica no debe favorecer injustificadamente a los negocios patrocinados.

No alteres las reglas comerciales existentes. Si alguna superficie contiene resultados patrocinados, estos deberán conservar su identificación correspondiente.

Documenta los criterios y ponderaciones utilizados.

### 5.7. Ubicación y geolocalización

El buscador debe integrarse con el sistema existente de ubicación.

Debe funcionar correctamente cuando:

- El usuario autoriza su ubicación.
- El usuario rechaza el permiso.
- La ubicación no está disponible.
- Existen establecimientos en diferentes ciudades.
- No existen resultados cercanos.
- El usuario cambia de ubicación.

No restrinjas el funcionamiento de Cercly exclusivamente a Tulcán mediante valores escritos directamente en el código.

Mantén una estrategia escalable para otras ciudades.

No inventes distancias cuando no exista una ubicación válida.

### 5.8. Rendimiento

El buscador debe estar preparado para crecer.

Evita:

- Descargar todos los establecimientos al teléfono para filtrarlos.
- Ejecutar consultas sin límites.
- Realizar una petición al servidor por cada pulsación sin control.
- Consultas N+1.
- Índices innecesarios.
- Procesamientos costosos repetidos.
- Duplicación de resultados.
- Filtrado exclusivamente desde Flutter.

Implementa, según corresponda:

- Búsqueda desde el servidor.
- Debounce de aproximadamente 300 a 500 milisegundos.
- Paginación.
- Límites razonables.
- Índices optimizados.
- Control de solicitudes obsoletas.
- Manejo de respuestas fuera de orden.
- Estados de carga.
- Manejo de errores de red.
- Cancelación de solicitudes cuando sea técnicamente posible.

Analiza las consultas con EXPLAIN ANALYZE en un entorno seguro.

Define objetivos de rendimiento realistas y mide los resultados. Como referencia inicial, busca tiempos de respuesta del backend inferiores a 300 ms para consultas habituales bajo condiciones de prueba documentadas.

No presentes estimaciones como mediciones reales.

### 5.9. Experiencia de usuario

Mejora el buscador respetando el diseño actual de Cercly.

Debe incluir:

- Campo de búsqueda claro.
- Botón para limpiar la búsqueda.
- Sugerencias relevantes.
- Manejo de errores ortográficos.
- Estado de búsqueda en progreso.
- Resultados con calificación y distancia cuando estén disponibles.
- Información sobre la coincidencia cuando sea útil.
- Mensaje cuando no existen resultados.
- Posibilidad de modificar fácilmente la búsqueda.
- Integración con filtros existentes.
- Navegación al detalle del establecimiento.

Ejemplo de resultado:

El Rincón del Sabor

★ 4,5 · 450 m

Coincidencia: hamburguesas artesanales.

No agregues información ficticia para completar la interfaz.

Si un negocio coincide únicamente por una categoría relacionada, no afirmes que vende un producto específico.

Los filtros, la navegación y el mapa deben continuar funcionando correctamente.

## 6. Productos, servicios y palabras clave del establecimiento

Para mejorar la calidad del buscador, los propietarios deben poder registrar lo que realmente ofrecen.

Antes de crear tablas nuevas, verifica si Cercly dispone de estructuras reutilizables.

Implementa una sección en el panel del propietario que permita gestionar:

- Productos.
- Servicios.
- Palabras clave relevantes.

Por ejemplo, un restaurante podría registrar:

- Hamburguesas.
- Salchipapas.
- Papas fritas.
- Alitas.
- Bebidas.

Una barbería podría registrar:

- Corte de cabello.
- Corte de barba.
- Degradado.
- Afeitado.

En esta fase no necesitamos crear una tienda electrónica, inventario, carrito de compras, pedidos ni sistema de facturación.

El objetivo es alimentar correctamente el buscador.

El propietario podrá agregar, editar, eliminar y gestionar los elementos de los establecimientos sobre los cuales tenga autorización.

La implementación debe incluir:

- Validación de entradas.
- Límites de longitud.
- Límites razonables de cantidad.
- Normalización.
- Prevención de duplicados.
- Prevención de spam de palabras clave.
- Integración con la moderación existente.
- Políticas RLS.
- Actualización de los índices de búsqueda.
- Manejo de estados de publicación.

No permitas que un propietario edite los productos o servicios de otro establecimiento.

Los nuevos contenidos deberán respetar los controles de contenido generado por usuarios existentes.

No inventes productos para negocios reales durante migraciones o procesos de actualización.

Para establecimientos antiguos que todavía no tengan productos registrados, utiliza sus datos públicos existentes, descripciones, categorías y promociones válidas.

La incorporación de esta funcionalidad debe ser gradual y no provocar que los establecimientos existentes desaparezcan de las búsquedas.

## 7. Arquitectura y calidad de código

Mantén la arquitectura existente y mejora únicamente lo necesario.

Separa adecuadamente:

- Presentación.
- Lógica de negocio.
- Acceso a datos.
- Modelos.
- Repositorios.
- Servicios.
- Gestión de estado.
- Validaciones.
- Manejo de errores.

No coloques consultas complejas directamente dentro de los widgets.

No dupliques componentes que puedan reutilizarse.

No introduzcas dependencias innecesarias.

Si necesitas nuevas dependencias:

1. Justifica su incorporación.
2. Verifica su mantenimiento.
3. Comprueba su licencia.
4. Comprueba su compatibilidad.
5. Utiliza versiones controladas.

Mantén código legible, mantenible y documentado.

Evita archivos excesivamente grandes y complejidad accidental.

## 8. Protección de funcionalidades existentes

Esta actualización no debe afectar negativamente:

- Inicio de sesión.
- Registro.
- Recuperación de contraseña.
- Roles.
- Perfiles.
- Mapa.
- Rutas.
- Geolocalización.
- Filtros.
- Establecimientos.
- Fotografías.
- Promociones.
- Patrocinios.
- Planes comerciales.
- Estadísticas.
- Denuncias.
- Moderación.
- Bloqueos.
- Eliminación de cuentas.
- Infraestructura Firebase existente.
- Compatibilidad con versiones anteriores.

Presta especial atención a las migraciones relacionadas con seguridad, controles UGC, eliminación de cuentas y funcionalidades comerciales.

No reemplaces políticas existentes sin comprender su propósito.

La integración debe preservar las restricciones de seguridad previamente implementadas.

Verifica también si el repositorio web necesita adaptaciones. No lo modifiques automáticamente si las nuevas funcionalidades no lo requieren.

## 9. Entornos y migraciones

Existen entornos independientes de Staging y Producción.

Reglas estrictas:

- No modifiques Producción sin mi autorización expresa.
- No ejecutes migraciones destructivas.
- No elimines información existente.
- No reinicies bases de datos remotas.
- No ejecutes db reset sobre un entorno remoto.
- No expongas claves, contraseñas, secretos ni cadenas de conexión.
- No copies información privada de Producción a Staging.
- No simules datos remotos sin autorización.
- No uses Staging como backend de la versión destinada al track de Google Play.
- No alteres Firebase ni las funcionalidades comerciales pendientes.

Desarrolla las migraciones siguiendo las convenciones existentes de Supabase.

Realiza inicialmente las comprobaciones en un entorno local o de pruebas autorizado.

Las migraciones deben considerar:

- Compatibilidad hacia atrás.
- Integridad de los datos.
- Restricciones.
- Índices.
- Permisos.
- Políticas RLS.
- Dependencias.
- Posibilidad de recuperación.
- Impacto sobre clientes antiguos.

No elimines columnas o funciones utilizadas por versiones actualmente distribuidas.

Prepara una estrategia de activación gradual si la infraestructura de feature flags existente lo permite.

Antes de cualquier migración a Producción, entrégame:

1. El contenido de las migraciones.
2. El orden de ejecución.
3. Las tablas afectadas.
4. Los permisos afectados.
5. Los riesgos.
6. Los resultados de las pruebas.
7. El procedimiento de respaldo.
8. El plan de recuperación.
9. Las comprobaciones posteriores al despliegue.

Espera mi autorización explícita antes de aplicar esos cambios en Producción.

## 10. Pruebas obligatorias

No consideraré terminada una funcionalidad únicamente porque compile.

### 10.1. Pruebas de calificaciones

Comprueba como mínimo:

- Registrar una calificación válida.
- Registrar una calificación de 1 estrella.
- Registrar una calificación de 5 estrellas.
- Rechazar 0 estrellas.
- Rechazar 6 estrellas.
- Rechazar valores decimales.
- Rechazar calificaciones duplicadas.
- Modificar una calificación.
- Eliminar una calificación.
- Actualizar correctamente el promedio.
- Actualizar correctamente el contador.
- Actualizar la distribución de estrellas.
- Rechazar usuarios no autenticados.
- Rechazar modificaciones de calificaciones ajenas.
- Impedir que un propietario califique su propio negocio.
- Rechazar establecimientos no publicados.
- Comprobar solicitudes simultáneas.
- Comprobar eliminación de cuentas.
- Comprobar privacidad.
- Comprobar permisos administrativos.
- Comprobar restricciones mediante llamadas directas al backend.

### 10.2. Pruebas del buscador

Comprueba búsquedas como:

- Hamburguesas.
- Hamburguesa.
- HAMBURGUESAS.
- Hamburgesa.
- Amburguesa.
- Pizza.
- Pizzería.
- Pizzeria.
- Comida rápida.
- Cortarme el pelo.
- Barbería.
- Reparación de celulares.
- Arreglar mi celular.
- Videojuegos.
- Tienda gamer.
- Farmacia.
- Medicinas.
- Encebollado.
- Chifa.
- Consultas sin resultados.
- Consultas vacías.
- Consultas demasiado largas.
- Caracteres especiales.
- Intentos de inyección SQL.

Utiliza datos de prueba controlados en entornos autorizados y distingue claramente los resultados reales de los datos sintéticos.

Comprueba que los resultados:

- Sean relevantes.
- No estén duplicados.
- Respeten la privacidad.
- Respeten el estado de publicación.
- No incluyan promociones vencidas como vigentes.
- Respeten los bloqueos.
- Mantengan el orden esperado.
- Funcionen con paginación.
- Funcionen con y sin ubicación.
- Respondan adecuadamente ante errores de conexión.

### 10.3. Pruebas de productos y servicios

Comprueba:

- Creación.
- Edición.
- Eliminación.
- Validación de longitud.
- Prevención de duplicados.
- Permisos del propietario.
- Restricciones sobre establecimientos ajenos.
- Moderación.
- Actualización de resultados de búsqueda.
- Compatibilidad con establecimientos antiguos.

### 10.4. Pruebas de regresión

Comprueba que las funcionalidades previamente existentes continúen funcionando.

Ejecuta, según corresponda:

- flutter analyze.
- flutter test.
- Pruebas unitarias.
- Pruebas de widgets.
- Pruebas de integración.
- Pruebas SQL.
- Pruebas de políticas RLS.
- Compilación Android.
- Pruebas en emulador.
- Pruebas en dispositivo físico cuando esté disponible.

No ocultes pruebas fallidas.

No elimines pruebas únicamente para conseguir una ejecución exitosa.

No inventes resultados ni evidencias.

## 11. Versionado y publicación

La versión sugerida para esta actualización es 1.0.4, pero primero debes comprobar la versión real del proyecto y el último versionCode utilizado.

Verifica:

- pubspec.yaml.
- Configuración Android.
- Tags de Git.
- Historial de versiones.
- Último AAB generado.
- Información de Google Play disponible.

El nuevo versionCode deberá ser superior al último utilizado en Google Play.

No cambies el applicationId.

No modifiques las claves de firma.

No generes una nueva identidad de aplicación.

No publiques automáticamente.

Cuando las funcionalidades estén terminadas y aprobadas, prepara:

- Changelog.
- Notas de actualización.
- APK de pruebas.
- AAB firmado, cuando corresponda y estén disponibles las credenciales autorizadas.
- Verificación de conexión con el entorno correcto.
- Lista de comprobaciones previas a Google Play.

Evalúa si las nuevas funcionalidades requieren actualizar las declaraciones de seguridad de datos, políticas de privacidad o documentación relacionada con contenido generado por usuarios en Google Play.

La compilación destinada a Google Play deberá utilizar el backend de Producción únicamente cuando las migraciones correspondientes estén aprobadas, aplicadas y verificadas.

## 12. Organización por bloques

### Bloque 0. Auditoría inicial

Revisar código, arquitectura, Git, versiones, base de datos, migraciones, buscador y funcionalidades existentes.

Entregar diagnóstico técnico y plan de implementación basado en el estado real.

### Bloque 1. Backend de calificaciones

Implementar estructura de datos, restricciones, permisos, políticas RLS y agregaciones.

Realizar pruebas de seguridad.

### Bloque 2. Frontend de calificaciones

Integrar estrellas, promedio, contador, edición, eliminación y estados de interfaz.

Adaptar las vistas necesarias.

### Bloque 3. Productos y servicios

Implementar o reutilizar las estructuras necesarias para alimentar el buscador.

Integrar la gestión en el panel del propietario.

### Bloque 4. Motor de búsqueda

Implementar normalización, sinónimos, búsqueda textual, similitud, índices, relevancia, paginación y geolocalización.

### Bloque 5. Interfaz del buscador

Integrar el nuevo motor con Flutter, filtros, sugerencias, tarjetas y navegación.

### Bloque 6. Paneles y moderación

Completar la información de calificaciones en el panel del propietario y las capacidades administrativas necesarias.

### Bloque 7. Calidad y seguridad

Ejecutar las pruebas funcionales, pruebas RLS, pruebas de rendimiento y pruebas de regresión.

Corregir los errores identificados.

### Bloque 8. Preparación del despliegue

Documentar migraciones, compatibilidad, respaldo, activación y recuperación.

Solicitar autorización antes de modificar Producción.

### Bloque 9. Preparación de la versión

Preparar la nueva versión Android, documentación, changelog, APK y AAB cuando corresponda.

No publicar sin autorización.

## 13. Optimización del consumo de créditos y contexto

Necesito utilizar eficientemente los recursos de desarrollo.

Por lo tanto:

- No repitas explicaciones extensas innecesariamente.
- No vuelvas a leer archivos completos si no han cambiado y ya tienes la información relevante.
- Utiliza búsquedas dirigidas dentro del repositorio.
- No cargues carpetas de compilación, cachés ni archivos binarios innecesarios.
- Excluye directorios generados como build y .dart_tool cuando corresponda.
- Agrupa operaciones relacionadas.
- Prioriza cambios pequeños, verificables y bien organizados.
- No introduzcas refactorizaciones masivas que no sean necesarias.
- Mantén un registro breve y persistente del progreso.
- Actualiza ese registro al finalizar cada bloque.
- Guarda decisiones arquitectónicas y tareas pendientes para continuar en otra sesión sin repetir toda la auditoría.

Puedes utilizar un archivo de seguimiento dentro de la documentación existente o crear uno específico si no existe una estructura apropiada.

No incluyas secretos en dicho archivo.

## 14. Formato de los informes de progreso

Al finalizar cada bloque, responde utilizando esta estructura:

**Bloque:**

**Estado:** completado, parcial o bloqueado.

**Cambios realizados:**

**Archivos modificados:**

**Cambios en base de datos:**

**Pruebas ejecutadas:**

**Resultados reales:**

**Errores encontrados:**

**Riesgos y decisiones técnicas:**

**Pendientes:**

**Siguiente bloque:**

Si una prueba no se ejecutó, indícalo explícitamente.

Si una funcionalidad no está terminada, no la declares completada.

Si encuentras una decisión previa que contradice este documento, explica el conflicto antes de modificarla.

## 15. Criterios finales de aceptación

La actualización se considerará terminada cuando:

- Los usuarios puedan calificar establecimientos realmente.
- Las calificaciones sean persistentes.
- Los promedios y contadores sean correctos.
- Las restricciones sean verificadas desde el backend.
- Los propietarios puedan consultar estadísticas agregadas.
- Los propietarios puedan gestionar productos y servicios.
- El buscador encuentre establecimientos por los productos y servicios que ofrecen.
- El buscador tolere errores ortográficos razonables.
- Los resultados se ordenen por relevancia.
- La distancia y las calificaciones se integren correctamente.
- La búsqueda funcione con y sin geolocalización.
- Los contenidos privados o no publicados permanezcan protegidos.
- Las funcionalidades anteriores continúen operativas.
- Las migraciones estén versionadas.
- Las pruebas obligatorias estén documentadas.
- No existan regresiones críticas conocidas.
- El código esté preparado para revisión e integración.
- La versión Android esté preparada para publicación, tras las autorizaciones necesarias.

## 16. Instrucción final

Comienza ahora con el Bloque 0.

Inspecciona los archivos y herramientas disponibles. No asumas estructuras de base de datos ni nombres de clases que no hayas comprobado.

Verifica el estado real del proyecto y continúa con la implementación de los bloques que puedas completar de manera segura.

No te limites a darme instrucciones para que yo programe manualmente. Quiero que realices directamente las operaciones que puedas ejecutar mediante tus herramientas.

Si necesitas que ejecute algún comando personalmente, indícame exactamente el comando, la terminal y el directorio correspondiente.

No me solicites información que puedas obtener inspeccionando el repositorio.

Consulta únicamente cuando exista un bloqueo real, una decisión importante que no pueda inferirse o una operación que requiera autorización.

El objetivo es entregar una actualización profesional, funcional, segura y escalable de Cercly, adecuada para una aplicación real que se está preparando para crecer comercialmente.

Prioriza calidad, seguridad, experiencia de usuario y mantenibilidad.

Comienza.