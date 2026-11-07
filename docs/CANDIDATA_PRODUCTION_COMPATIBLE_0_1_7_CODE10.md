# Cercly Production privada 0.1.7+10 — preparación del 7 de noviembre de 2026

## Alcance y base

Rama `release/production-compatible-0.1.7`, worktree
`/tmp/Cercly-production-compatible-code10`, derivada de develop remoto
`44f703b8c88bd3a1405f3d63cd875607d5e6360f`, comprobado mediante fetch antes
de crear la rama. Esta entrega prepara código y configuración; no genera APK,
no instala aplicaciones ni publica cambios.

La rama `fix/promociones-solicitudes-sky` permanece en `28dac2b`, con sus
migraciones y archivos locales de recuperación intactos. No se incorporan
sus commits completos ni las dos migraciones pendientes.

## Mejoras incorporadas y archivos

- `lib/features/explorar/widgets/promociones_explorar.dart`: resuelve el
  establecimiento público por ID al tocar una promoción, aunque no aparezca
  en la primera página. Revalida aprobación/publicación, informa carga y
  errores y evita navegación/consulta duplicada mientras hay una apertura
  pendiente. Mantiene el callback que abre la ficha existente.
- `lib/features/solicitudes_establecimientos/widgets/selector_establecimiento.dart`:
  búsqueda por nombre con debounce, páginas de 20, dirección para distinguir
  nombres repetidos, deduplicación, respuestas obsoletas descartadas y
  reintento. Usa SkyPalette existente sin modificar el sistema de temas.
- `lib/features/solicitudes_establecimientos/services/solicitud_establecimiento_service.dart`:
  consultas acotadas con orden nombre/ID y filtro directo por ID; reutiliza
  asociaciones del usuario para priorizar sus negocios. No incorpora
  contratos estructurados nuevos. Mantiene INSERT y RPC de respuesta previos.
- `lib/features/solicitudes_establecimientos/screens/nueva_solicitud_screen.dart`:
  reemplaza el desplegable de negocios por la búsqueda; preselecciona un
  negocio asociado único o el ID inicial validado. Un ID inaccesible no se
  sustituye silenciosamente. Conserva el formulario de explicación manual.
- `lib/features/establecimientos/screens/mis_negocios_screen.dart`: acceso
  directo al reporte manual con establecimiento y tipo preseleccionados.
- `lib/features/solicitudes_establecimientos/screens/solicitudes_administrador_screen.dart`:
  conserva aprobación/rechazo manuales y aclara que una revisión de corrección
  no modifica automáticamente la ficha. No elimina ni desactiva operaciones.
- `pubspec.yaml`: versión `0.1.7+10`.
- `scripts/verificar_candidata_production_compatible.py`: nueve controles
  locales reproducibles de alcance, contratos, versión e identidad.

Pruebas nuevas o adaptadas:

- `test/promocion_navegacion_test.dart`.
- `test/redisenio_explorar_test.dart`.
- `test/selector_establecimiento_test.dart`.
- `test/mis_negocios_correccion_test.dart`.
- `test/nueva_solicitud_screen_test.dart`.
- `test/solicitudes_service_test.dart`.
- `test/solicitudes_sky_visual_test.dart`.
- `test/production_compatibility_test.dart`.
- `test/production_admin_manual_test.dart`.

## Contrato de correcciones manuales

Se conserva `datos_propuestos: {descripcion_solicitud: texto}` y la tabla
`solicitudes_establecimientos`. Se permite informar correcciones de fichas
públicas aun sin asociación, como en el flujo anterior; seleccionar una
ficha no otorga acceso ni permisos. Las asociaciones sirven para priorizar
opciones y no reemplazan la autorización del servidor.

Las decisiones manuales siguen usando `responder_solicitud_establecimiento`.
Una aprobación registra la revisión; no se afirma que aplique valores al
negocio ni que genere la auditoría estructurada nueva. El diálogo y el mensaje
de éxito de corrección explican esta diferencia. No se modifican los mensajes
de aprobación de registro/reclamo/acceso.

Quedan fuera:

- Formulario de campos anterior/nuevo y revisión estructurada.
- `aplicar_correccion_establecimiento` y `correcciones_aplicadas`.
- `moderar_estado_establecimiento` y las nuevas protecciones SQL.
- Las migraciones `20261106034310` y `20261107121537`.

El cliente no intenta invocar esos contratos ni usa un fallback tras un error
de RPC: directamente conserva el contrato manual existente. El registro de
negocios mantiene su pantalla propia; reclamo y acceso conservan sus filtros.

## Funcionalidades preservadas

No hay cambios frente a la base en Android/Kotlin, autenticación, lib/sky,
geofencing/notificaciones, configuración Dart de Supabase, servicios de mapas,
modelos de negocio, permisos, consentimiento, cooldown o migraciones. El
lockfile de dependencias también permanece igual.

El geofencing nativo Production requiere conservar
`CERCLY_PRIVATE_PROXIMITY=true` al compilar. La variante normal por defecto
solo incorpora el motor foreground. No se ha cambiado esa selección ni se
ha trasladado código STAGING a Production.

## Validaciones locales

- `flutter analyze --no-pub`: sin incidencias.
- `flutter test --no-pub`: **292 aprobadas, 11 omitidas**. Las integraciones
  remotas no se configuraron; dos renders condicionados al entorno también
  permanecen omitidos. No se consultó Supabase.
- Suite con `CERCLY_PRIVATE_PROXIMITY=true`: pruebas de servicio Production y
  navegación nativa, **11 aprobadas**.
- Compatibilidad HTTP y widgets: payload manual, envío autenticado, rechazo
  sin motivo, no envío sin sesión, aprobación/rechazo manuales sin escritura
  de negocio, búsqueda sin asociaciones y ausencia de contratos pendientes.
- Búsqueda y formulario renderizados por pruebas en los cuatro ambientes,
  incluyendo pantalla estrecha, texto ampliado y teclado. No equivalen a una
  validación visual del APK en Honor.
- Verificador local: **9 controles aprobados**. Compara nombres literales de
  tablas/RPC contra la base y confirma fuentes protegidas sin cambios; es
  una comprobación textual complementaria, no una consulta del esquema remoto.
- `git diff --check`: correcto.

Los primeros arneses administrativos necesitaron mocks correctos de
SharedPreferences y respuesta HTTP con request; las pruebas finales pasan.
Las regresiones previas de promociones se adaptaron al resolver asíncrono
y al nuevo requisito de consultar fuera de la primera página; no se omitieron.

Logs locales fuera de Git:
`/tmp/cercly-code10-analyze.log`, `/tmp/cercly-code10-full-tests.log`,
`/tmp/cercly-code10-private-proximity-tests.log` y
`/tmp/cercly-code10-admin-manual.log`.

## Firma y preparación de compilación futura

Se mantienen `applicationId=com.cercly.cercly` y la firma Release original.
El certificado del keystore coincide con el de las APK conservadas 0.1.1+2,
0.1.6+8 y 0.1.6+9:
`f0498657b1f4c7b74c9f889f44b72a5760988fbd640a94d1d9a1e2f1c48566d5`.

Los enlaces locales ignorados de configuración/firma referencian los archivos
originales privados. No se copian claves ni contraseñas al worktree ni al
commit. La configuración enlazada contiene el host Production
`aimubazregckmjchnszf.supabase.co`, clave publicable y ningún campo de secretos
de servidor. No se enlaza configuración privada STAGING.

Solo tras autorizar la compilación, desde este worktree:

```sh
flutter build apk --release \
  --dart-define-from-file=config/supabase.local.json \
  --dart-define=CERCLY_PRIVATE_PROXIMITY=true \
  --build-name=0.1.7 --build-number=10
```

Este comando NO se ejecutó. Después habrá que verificar el manifiesto
fusionado, firma del APK, versión, host, exclusión de QA, tamaño y SHA-256.
La verificación del código no sustituye la del binario nuevo.

Code10 supera code9 y conserva la identidad necesaria para actualizar sin
desinstalar. El Honor no estaba conectado durante esta preparación: falta
comprobar su instalación real y ensayar actualización, sesión, preferencias
y permisos. No se debe borrar almacenamiento ni desinstalar para actualizar.
La APK code9 de respaldo y STAGING validada permanecen intactas.

## Riesgos y decisiones

**GO para compilar una candidata privada 0.1.7+10 después de autorización.**
El contrato añadido usa el esquema anterior y no obliga a desplegar SQL.

**NO-GO para publicación pública.** El bypass administrativo del servidor
sigue pendiente; ocultar una acción de Flutter no lo corrige. La nueva
auditoría y su relación con eliminación de cuentas también requieren
validación separada. No se ha vuelto a consultar el estado remoto de Production
en esta tarea: la compatibilidad se basa en contratos versionados y la
auditoría previa, más pruebas con transporte simulado.

El GO físico de geofencing del 3 de noviembre corresponde a STAGING. Falta
validar Production con promoción real vigente, pantalla bloqueada antes del
ENTER, notificación nativa nueva y navegación. No asumir vigente la promoción
documentada que vencía el 5 de noviembre. Revisión de privacidad/distribución,+batería y escenarios de reinicio/revocación siguen pendientes.

**NO-GO para desplegar migraciones:** continúa la validación independiente
de recuperación, sin alterar ni descartar sus correcciones. No hubo cambios
remotos, merge, push, publicación, APK ni modificación de la web.
