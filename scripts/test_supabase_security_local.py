#!/usr/bin/env python3
"""Auditoría SQL en un contenedor NUEVO sin red. Nunca acepta una URL remota.

Requiere Podman y la imagen local fijada debajo. No descarga imágenes ni monta
el proyecto. Por defecto reconstruye Auth/Storage con bootstrap mínimo. La opción
--restored-verification copia la base local existente a un contenedor nuevo y
guarda un dump sensible en /tmp (directorio 700, archivo 600). No prueba HTTP.
"""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

ROOT = Path(__file__).resolve().parents[1]
IMAGE = 'public.ecr.aws/supabase/postgres@sha256:0450166354dc9c1d25f0322ac8b580774d4fb0184d2b087f6e4fe9499c66cf53'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--postgres-17-6', action='store_true',
                        help='Usar imagen local Supabase 17.6 fijada, en contenedor nuevo')
    parser.add_argument('--restored-verification', action='store_true',
                        help='Copiar cercly_verificacion del contenedor local restaurado; nunca migrar el original')
    parser.add_argument('--legacy-acl-drift', action='store_true',
                        help='Inyectar grants heredados en la copia para probar su eliminación')
    parser.add_argument('--lock-contention', action='store_true',
                        help='Probar rollback por lock_timeout en las tres migraciones')
    parser.add_argument('--diagnose-auth', action='store_true',
                        help='Comparar catálogos y reproducir la falta de USAGE sin conceder permisos')
    parser.add_argument('--evidence-dir', type=Path,
                        help='Ubicación para datos de prueba sintéticos y logs')
    args = parser.parse_args()
    if args.evidence_dir and args.restored_verification:
        parser.error('--evidence-dir es solo para ensayos sintéticos')
    if args.evidence_dir:
        args.evidence_dir.mkdir(parents=True, exist_ok=True)
    image = ('docker.io/supabase/postgres@sha256:5a4314708484bec672de2c09653a5c01fb1c84a998564ac231b0325e2238ed5b'
             if args.postgres_17_6 else IMAGE)
    name = 'cercly-security-' + uuid.uuid4().hex[:12]
    logs = Path(tempfile.mkdtemp(prefix='cercly-security-results-', dir=args.evidence_dir))
    print(f'Evidencia local: {logs}', flush=True)
    # Evita conexiones a motores remotos configuradas en el entorno.
    env = {k: v for k, v in os.environ.items()
           if k not in ('CONTAINER_HOST', 'CONTAINER_CONNECTION', 'DOCKER_HOST')}
    podman = ['podman', '--remote=false']
    database = 'cercly_audit' if args.restored_verification else 'postgres'

    def command(args, data=None):
        return subprocess.run(podman + args, input=data, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, env=env, timeout=120)

    def sql(label, text, user=None, tap=False, expected_error=None):
        # El respaldo disponible fue restaurado con propietario supabase_admin.
        # Conservarlo; no falsear equivalencia con el ejecutor remoto postgres.
        user = user or ('supabase_admin' if args.restored_verification else 'postgres')
        result = command(['exec', '-i', name, 'psql', '-X', '-At', '-U', user,
                          '-d', database, '-v', 'ON_ERROR_STOP=1',
                          '-v', 'VERBOSITY=verbose'], text.encode())
        output = result.stdout.decode()
        (logs / (label + '.log')).write_text(output)
        if expected_error:
            if result.returncode == 0 or expected_error not in output:
                raise RuntimeError(f'{label}: no se produjo el rechazo esperado; {logs}')
            print(f'{label}: rechazo esperado PASS', flush=True)
            return output
        if result.returncode:
            raise RuntimeError(f'{label}: error SQL; consultar {logs}')
        if tap:
            plans = re.findall(r'^1\.\.(\d+)$', output, re.M)
            numbers = re.findall(r'^ok (\d+)\b', output, re.M)
            expected = int(plans[0]) if len(plans) == 1 else -1
            if (expected < 1
                    or re.search(r'^(not ok|Bail out!|# Looks like)', output, re.M)
                    or numbers != [str(i) for i in range(1, expected + 1)]):
                raise RuntimeError(f'{label}: fallo o plan TAP incompleto; {logs}')
            print(f'{label}: {expected}/{expected}', flush=True)
        return output

    started = False
    try:
        result = command(['run', '-d', '--rm', '--pull=never', '--name', name,
                          '--network', 'none', '-e',
                          'POSTGRES_PASSWORD=cercly-local-audit-only', image])
        if result.returncode:
            raise RuntimeError(result.stdout.decode())
        started = True
        for _ in range(60):
            result = command(['exec', name, 'pg_isready', '-h', '127.0.0.1', '-U', 'postgres'])
            if result.returncode == 0:
                break
            time.sleep(0.5)
        else:
            raise RuntimeError('PostgreSQL local no inició')
        if args.restored_verification:
            source = 'cercly-restore-supabase'
            network = command(['inspect', source, '--format', '{{.HostConfig.NetworkMode}}'])
            if network.returncode or network.stdout.strip() != b'none':
                raise RuntimeError('La fuente restaurada debe estar sin red')
            # Copia protegida fuera de Git; conserva ACL y propietarios del respaldo.
            dump_path = logs / 'restored-verification.dump'
            with dump_path.open('xb') as dump:
                os.chmod(dump_path, 0o600)
                result = subprocess.run(podman + ['exec', source, 'pg_dump', '-U',
                    'supabase_admin', '-d', 'cercly_verificacion', '-Fc'],
                    stdout=dump, stderr=subprocess.PIPE, env=env, timeout=120)
            if result.returncode:
                raise RuntimeError('No se pudo copiar la base restaurada local')
            result = command(['exec', name, 'createdb', '-U', 'supabase_admin',
                              '-T', 'template0', database])
            if result.returncode:
                raise RuntimeError('No se pudo crear la base destino vacía')
            result = command(['exec', '-i', name, 'pg_restore', '-U', 'supabase_admin',
                              '-d', database, '--exit-on-error'], dump_path.read_bytes())
            (logs / 'restore.log').write_bytes(result.stdout)
            if result.returncode:
                raise RuntimeError(f'Restauración fallida; consultar {logs}')
            sql('pgtap-local', 'create extension if not exists pgtap with schema extensions;',
                user='supabase_admin')
            print('Copia restaurada en contenedor nuevo sin red: PASS', flush=True)
        else:
            sql('platform-bootstrap', (ROOT / 'scripts/sql/security_platform_bootstrap.sql').read_text(),
                user='supabase_admin')
        migrations = sorted((ROOT / 'supabase/migrations').glob('*.sql'))
        pending_names = (
            '20261017233138_fortalecer_acceso_perfiles.sql',
            '20261018000337_validar_seguridad_acceso.sql',
            '20261022033531_recuperar_perfil_autenticado.sql',
            '20261025225101_solicitar_eliminacion_cuenta.sql',
            '20261026033929_politica_eliminacion_revision.sql',
            '20261026064908_capacidad_superadministrador.sql',
            '20261026072156_aislar_operaciones_propietario_y_auditar_superadmin.sql',
            '20261027001121_registrar_nuevo_establecimiento.sql',
            '20261027001217_configurar_solicitud_registro_establecimiento.sql',
            '20261028071611_restringir_grants_rpc_anon.sql',
            '20261029025918_preferencias_personalizadas_usuario.sql',
            '20261029032754_revoke_elevated_preference_grants.sql',
        )
        pending = [ROOT / 'supabase/migrations' / n for n in pending_names]
        # Lista cerrada: las migraciones nuevas no idempotentes se aplican una
        # sola vez después de probar la reaplicación de las antiguas.
        forward_names = (
            '20261029085433_preferences_rpc_only_write.sql',
            '20261029183540_revoke_service_role_preferences_rpc.sql',
            '20261106034310_aplicar_correcciones_estructuradas.sql',
            '20261107121537_cerrar_actualizacion_administrativa_directa.sql',
            '20261108165118_compatibilidad_moderacion_y_privacidad.sql',
            '20261109005658_supresion_revisada_historial_minimo.sql',
            '20261109033653_conflictos_rpc_no_reintentables.sql',
            '20261111090000_fcm_promotions.sql',
            '20261112033320_promociones_destacadas.sql',
            '20261115120000_estadisticas_administrador_lectura.sql',
            '20261115235248_patrocinios_confirmacion_pago_manual.sql',
            '20261116020650_auditoria_pagos_destacadas.sql',
            '20261116061117_fcm_account_deletion_dependencies.sql',
            '20261117041814_finalizar_push_idempotente.sql',
            '20261117042746_reserva_compartida_geofencing.sql',
            '20261117044632_geofencing_sesion_activa.sql',
            '20261117050715_fcm_invalid_token_rotation_guard.sql',
            '20261117050834_fcm_session_retirement.sql',
            '20261119001108_rutas_limite_compartido.sql',
            '20261119231916_reconocer_cuota_rutas_eliminacion.sql',
        )
        forward = [ROOT / 'supabase/migrations' / n for n in forward_names]
        # Las nuevas guardas cambian deliberadamente el contrato de publicación.
        # Probar primero la base completa y después migrar/probar el contrato UGC.
        ugc = ROOT / 'supabase/migrations/20261120034446_controles_ugc_cercly.sql'
        estadisticas_admin = ROOT / 'supabase/migrations/20261125180000_admin_usuarios_activos_detalle.sql'
        comerciales = [ROOT / 'supabase/migrations' / nombre for nombre in (
            '20261125213337_monetizacion_planes_derechos.sql',
            '20261125213338_monetizacion_operaciones_locales.sql',
        )]
        play = ROOT / 'supabase/migrations/20261125214746_monetizacion_play_verificacion_local.sql'
        panel = ROOT / 'supabase/migrations/20261125215900_monetizacion_panel_resumen.sql'
        patrocinio = ROOT / 'supabase/migrations/20261126001850_monetizacion_patrocinios.sql'
        metricas = ROOT / 'supabase/migrations/20261126005705_monetizacion_metricas_patrocinio.sql'
        difusion = ROOT / 'supabase/migrations/20261126022222_monetizacion_difusion_patrocinada.sql'
        proximidad = ROOT / 'supabase/migrations/20261126024942_proximidad_validacion_entrega.sql'
        play_licencia = ROOT / 'supabase/migrations/20261126122041_monetizacion_play_puerta_licencia.sql'
        play_usb = ROOT / 'supabase/migrations/20261128085703_billing_usb_qa_conciliacion_acotada.sql'
        actualizacion = ROOT / 'supabase/migrations/20261128145952_cercly_actualizacion_103.sql'
        # Registra en la lista cerrada de identidad las FK de difusión y Billing
        # USB: se aplica después de las migraciones que crean esas FK.
        supresion_fk = ROOT / 'supabase/migrations/20261202230000_registrar_fk_monetizacion_eliminacion.sql'
        # Calificaciones (Bloque 1) y buscador v2 (Bloque 4): al final de la cadena.
        calificaciones = ROOT / 'supabase/migrations/20261203090000_calificaciones_establecimientos.sql'
        busqueda = ROOT / 'supabase/migrations/20261203120000_busqueda_establecimientos_v2.sql'
        ofertas = ROOT / 'supabase/migrations/20261203150000_ofertas_establecimientos.sql'
        posteriores = forward + [ugc, estadisticas_admin] + comerciales + [play, panel, patrocinio, metricas, difusion, proximidad, play_licencia, play_usb, actualizacion, supresion_fk, calificaciones, busqueda, ofertas]
        if any(not p.is_file() for p in pending + posteriores):
            raise RuntimeError('Falta una migración revisada del manifiesto')
        if any(p.name > pending_names[-1] and p not in posteriores for p in migrations):
            raise RuntimeError('Hay migraciones posteriores: revisar el alcance del arnés')
        for path in migrations:
            if path not in pending + posteriores and not args.restored_verification:
                sql(path.stem, path.read_text())
        if args.diagnose_auth:
            catalog_audit = (ROOT / 'scripts/sql/auth_catalog_audit.sql').read_text()
            sql('auth-catalog-before', catalog_audit)
        # No se almacenan filas reales en logs. La huella incluye todas las tablas
        # públicas y Auth; detecta cambios de datos, roles, propiedad o membresía.
        integrity_query = """
create or replace function pg_temp.data_fingerprint() returns text language plpgsql as $$
declare t record; h text; result text := '';
begin
  for t in select schemaname,tablename from pg_tables
    where schemaname in ('public','auth')
      -- Nuevas tablas vacías añadidas por la migración no son datos preexistentes.
      and tablename not in ('preferencias_usuario','preferencias_usuario_categorias','correcciones_aplicadas','auditoria_moderacion_establecimientos','push_preferences','fcm_installations','promotion_push_reservations','promociones_destacadas','auditoria_pagos_destacadas','resumen_calificaciones','ofertas_establecimiento')
    order by schemaname,tablename
  loop
    execute format('select md5(coalesce(string_agg(row_data, chr(10) order by row_data), '''')) from (select to_jsonb(x)::text row_data from %I.%I x) s', t.schemaname,t.tablename) into h;
    result := result || t.schemaname || '.' || t.tablename || ':' || h;
  end loop;
  return md5(result);
end; $$;
select pg_temp.data_fingerprint();
"""
        source_before = None
        if args.restored_verification:
            result = command(['exec', '-i', source, 'psql', '-X', '-At', '-U',
                              'supabase_admin', '-d', 'cercly_verificacion',
                              '-v', 'ON_ERROR_STOP=1'], integrity_query.encode())
            if result.returncode:
                raise RuntimeError('No se pudo verificar integridad de la fuente local')
            source_before = result.stdout.decode()
            if source_before != sql('restored-data-integrity', integrity_query):
                raise RuntimeError('La copia restaurada difiere de la fuente en datos')
            print('Huella de datos Auth/public original = copia: PASS', flush=True)
        if args.legacy_acl_drift:
            sql('legacy-acl-drift', """
grant select, insert on public.usuarios to public;
grant select (nombre), insert (id,nombre,rol), update (nombre) on public.usuarios to anon;
grant insert (id,nombre,rol), references (id) on public.usuarios to authenticated;
""")
        sql('legacy-fixtures', """
insert into auth.users(id,email,raw_user_meta_data) values
 ('b4900000-0000-0000-0000-000000000001','legacy-admin@cercly.test','{}'),
 ('b4900000-0000-0000-0000-000000000002','legacy-owner@cercly.test','{}'),
 ('b4900000-0000-0000-0000-000000000003','legacy-user@cercly.test','{}');
update public.usuarios set rol='administrador' where id='b4900000-0000-0000-0000-000000000001';
update public.usuarios set rol='propietario' where id='b4900000-0000-0000-0000-000000000002';
""", user='supabase_admin')
        snapshot_query = integrity_query
        before = sql('profiles-before', snapshot_query)
        recovery = pending[2]
        sql('recovery-before-security', recovery.read_text(),
            expected_error='Aplicar primero las migraciones de seguridad revisadas')
        for iteration in (1, 2):
            for path in pending:
                sql(f'{path.stem}-pass-{iteration}', path.read_text())
                if iteration == 1 and path == pending[0]:
                    sql('recovery-before-second-migration', recovery.read_text(),
                        expected_error='Aplicar primero las migraciones de seguridad revisadas')
                if iteration == 1 and path == pending[1]:
                    sql('column-insert-drift', 'grant insert (id) on public.usuarios to authenticated;')
                    sql('recovery-rejects-column-insert', recovery.read_text(),
                        expected_error='Aplicar primero las migraciones de seguridad revisadas')
                    sql('undo-column-insert-drift', 'revoke insert (id) on public.usuarios from authenticated;')
            after = sql(f'profiles-after-{iteration}', snapshot_query)
            if before != after:
                raise RuntimeError('Las migraciones alteraron datos existentes de Auth/public')
        print('Reaplicación y conservación de datos Auth/public: PASS', flush=True)
        for path in forward:
            sql(path.stem, path.read_text())
        if before != sql('profiles-after-forward', snapshot_query):
            raise RuntimeError('Las migraciones nuevas alteraron datos preexistentes')
        new_tables_empty = sql('new-migration-tables-empty', """
select (select count(*) from public.push_preferences)
     + (select count(*) from public.fcm_installations)
     + (select count(*) from public.promotion_push_reservations)
     + (select count(*) from public.promociones_destacadas)
     + (select count(*) from public.auditoria_pagos_destacadas);
""").strip()
        if new_tables_empty != '0':
            raise RuntimeError('Las migraciones de demostración insertaron filas fuera de un flujo autorizado')
        if sql('audit-initially-empty', 'select (select count(*) from public.correcciones_aplicadas)+(select count(*) from public.auditoria_moderacion_establecimientos);').strip() != '0':
            raise RuntimeError('La migración creó historial no solicitado')
        print('Migraciones nuevas y conservación de datos: PASS', flush=True)
        if args.diagnose_auth:
            sql('auth-catalog-after', catalog_audit)
            if not args.restored_verification:
                migration_body = recovery.read_text().replace('begin;\n', '', 1)
                migration_body = migration_body.rstrip().removesuffix('commit;')
                for label, revoke in (
                    ('usage', 'revoke usage on schema auth from authenticated;'),
                    ('execute', 'revoke execute on function auth.uid() from public, anon, authenticated;'),
                ):
                    sql('preflight-rejects-missing-' + label,
                        'begin;\n' + revoke + '\n' + migration_body + '\nrollback;',
                        user='supabase_admin',
                        expected_error='Prerrequisitos Auth incompletos: verificar restauración de permisos')
                # No GRANT sobre auth: el cierre por error revierte este REVOKE.
                sql('reproduce-restored-missing-usage', """
begin;
revoke usage on schema auth from authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','b4900000-0000-0000-0000-000000000003',true);
select * from public.recuperar_mi_perfil();
rollback;
""", user='supabase_admin', expected_error='permission denied for schema auth')
                recovered = sql('recovery-after-rollback', """
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','b4900000-0000-0000-0000-000000000003',true);
select rol from public.recuperar_mi_perfil();
rollback;
""")
                if 'usuario' not in recovered.splitlines():
                    raise RuntimeError('La recuperación no volvió a funcionar tras rollback')
                print('Causa de ACL reproducida y recuperación tras rollback: PASS', flush=True)
        if args.lock_contention:
            catalog_query = """
select md5(string_agg(row_data, chr(10) order by row_data)) from (
 select jsonb_build_array(c.oid,relname,relowner,relacl,relrowsecurity,relforcerowsecurity)::text row_data from pg_class c
  where relnamespace in ('public'::regnamespace,'auth'::regnamespace,
                         'cercly_account_private'::regnamespace)
 union all select jsonb_build_array(attrelid,attnum,attacl)::text from pg_attribute
  where attrelid in (select oid from pg_class where relnamespace in
    ('public'::regnamespace,'auth'::regnamespace,'cercly_account_private'::regnamespace))
 union all select to_jsonb(p)::text from pg_proc p
  where pronamespace in ('public'::regnamespace,'cercly_auth_private'::regnamespace,
                         'cercly_account_private'::regnamespace)
 union all select to_jsonb(p)::text from pg_policy p
 union all select to_jsonb(t)::text from pg_trigger t where not tgisinternal
) s;
"""
            for path, table in zip(pending, ('public.usuarios', 'public.establecimientos',
                                              'auth.users', 'cercly_account_private.solicitudes_eliminacion')):
                catalog_before = sql('catalog-before-lock-' + path.stem, catalog_query)
                with ThreadPoolExecutor(max_workers=1) as pool:
                    holder = pool.submit(sql, 'lock-holder-' + path.stem,
                        f'begin; lock table {table} in access exclusive mode; select pg_sleep(8); rollback;',
                        user='supabase_admin')
                    for attempt in range(100):
                        locked = sql('lock-ready-' + path.stem,
                            f"select exists(select 1 from pg_locks where relation='{table}'::regclass and mode='AccessExclusiveLock' and granted);")
                        if locked.strip() == 't':
                            break
                        time.sleep(0.05)
                    else:
                        raise RuntimeError('No se obtuvo bloqueo de prueba')
                    sql('lock-timeout-' + path.stem, path.read_text(), expected_error='55P03')
                    holder.result()
                if catalog_before != sql('catalog-after-lock-' + path.stem, catalog_query):
                    raise RuntimeError('Un fallo de migración dejó cambios parciales en catálogos')
            print('Rollback de las cuatro migraciones bajo contención: PASS', flush=True)
        # Ocho transacciones distintas compiten por el mismo perfil ausente.
        # Se usan identidades sintéticas, nunca la base restaurada del usuario.
        concurrent_id = 'b6100000-0000-0000-0000-000000000001'
        sql('concurrency-fixture', f"""
insert into auth.users(id,email,raw_user_meta_data)
values ('{concurrent_id}','concurrent@cercly.test','{{"rol":"administrador"}}');
delete from public.usuarios where id='{concurrent_id}';
""", user='supabase_admin')
        def recover(index):
            output = sql(f'concurrency-{index}', f"""
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','{concurrent_id}',true);
select rol from public.recuperar_mi_perfil();
select pg_sleep(0.2);
commit;
""")
            if 'usuario' not in output.splitlines():
                raise RuntimeError('Recuperación concurrente sin rol básico')
        with ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(recover, range(8)))
        output = sql('concurrency-result', f"select count(*) from public.usuarios where id='{concurrent_id}';")
        if output.strip() != '1':
            raise RuntimeError('Resultado concurrente inválido')
        print('Recuperación concurrente: 8/8; un único perfil usuario', flush=True)
        for name_sql in ('cargar_staging', 'promover_establecimientos', 'habilitar_osm_pruebas_local'):
            if args.restored_verification:
                continue
            content = (ROOT / f'supabase/importacion_osm_tulcan/{name_sql}.sql').read_text()
            if name_sql == 'cargar_staging':
                original = "\\copy importacion_osm_tulcan_raw from 'supabase/seed/importacion_osm_tulcan.csv' with (format csv, header true, encoding 'UTF8')"
                csv = (ROOT / 'supabase/seed/importacion_osm_tulcan.csv').read_text().rstrip('\n')
                if original not in content:
                    raise RuntimeError('Cambió el contrato del cargador CSV local')
                content = content.replace(original,
                    "copy importacion_osm_tulcan_raw from stdin with (format csv, header true, encoding 'UTF8');\n"
                    + csv + '\n\\.\n')
            sql(name_sql, content)
        before_suites = sql('data-before-suites', integrity_query)
        # Las tablas nuevas se excluyen del contraste antes/después de CREARLAS,
        # pero su historial sí debe quedar intacto tras cada suite con rollback.
        audit_integrity_query = """
select jsonb_build_object(
 'correcciones', (select md5(coalesce(string_agg(to_jsonb(a)::text,chr(10) order by to_jsonb(a)::text),'')) from public.correcciones_aplicadas a),
 'moderacion', (select md5(coalesce(string_agg(to_jsonb(a)::text,chr(10) order by to_jsonb(a)::text),'')) from public.auditoria_moderacion_establecimientos a));
"""
        audits_before_suites = sql('audits-before-suites', audit_integrity_query)
        for path in sorted((ROOT / 'supabase/tests').glob('*test.sql')):
            if path.name in ('ugc_play_test.sql', 'admin_estadisticas_alpha_test.sql', 'monetizacion_planes_test.sql', 'monetizacion_patrocinios_test.sql', 'monetizacion_metricas_test.sql', 'monetizacion_difusion_test.sql', 'proximidad_validacion_entrega_test.sql', 'monetizacion_play_puerta_licencia_test.sql', 'calificaciones_establecimientos_test.sql', 'busqueda_establecimientos_v2_test.sql', 'ofertas_establecimientos_test.sql'):
                continue  # Se ejecutan tras sus respectivas migraciones.
            if args.restored_verification and path.name not in (
                    'auth_access_test.sql', 'security_access_test.sql',
                    'profile_recovery_test.sql', 'auth_final_permissions_test.sql',
                    'account_deletion_test.sql', 'superadmin_capabilities_test.sql',
                    'owner_operation_security_test.sql', 'preferencias_usuario_test.sql'):
                continue
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
        if before_suites != sql('data-after-suites', integrity_query):
            raise RuntimeError('Una suite modificó datos fuera de rollback')
        if audits_before_suites != sql('audits-after-suites', audit_integrity_query):
            raise RuntimeError('Una suite modificó auditorías fuera de rollback')
        if not args.restored_verification:
            sql('cleanup-preview', (ROOT / 'scripts/sql/vista_previa_limpieza.sql').read_text())
            if before_suites != sql('data-after-preview', integrity_query):
                raise RuntimeError('La vista previa de limpieza modificó datos')
            sql(ugc.stem, ugc.read_text())
            if before_suites != sql('data-after-ugc-migration', integrity_query):
                raise RuntimeError('La migración UGC modificó datos previos')
            sql('ugc_play_test', (ROOT / 'supabase/tests/ugc_play_test.sql').read_text(),
                tap=True, user='supabase_admin')
            if before_suites != sql('data-after-ugc-tests', integrity_query):
                raise RuntimeError('UGC modificó datos fuera de rollback')
            sql(estadisticas_admin.stem, estadisticas_admin.read_text())
            if before_suites != sql('data-after-admin-statistics-migration', integrity_query):
                raise RuntimeError('Estadísticas administrativas modificó datos de Auth/public')
            path = ROOT / 'supabase/tests/admin_estadisticas_alpha_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-admin-statistics-tests', integrity_query):
                raise RuntimeError('La suite administrativa modificó datos fuera de rollback')
            for path in comerciales:
                sql(path.stem, path.read_text())
            if before_suites != sql('data-after-commercial-migrations', integrity_query):
                raise RuntimeError('Monetización modificó datos preexistentes de Auth/public')
            sql(panel.stem, panel.read_text())
            path = ROOT / 'supabase/tests/monetizacion_planes_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-commercial-tests', integrity_query):
                raise RuntimeError('La suite comercial modificó datos fuera de rollback')
            antes_play = sql('data-before-play', integrity_query)
            sql(play.stem, play.read_text())
            if antes_play != sql('data-after-play-migration', integrity_query):
                raise RuntimeError('La migración Play modificó datos preexistentes de Auth/public')
            sql(patrocinio.stem, patrocinio.read_text())
            if antes_play != sql('data-after-sponsorship-migration', integrity_query):
                raise RuntimeError('Patrocinios modificó datos preexistentes de Auth/public')
            path = ROOT / 'supabase/tests/monetizacion_patrocinios_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-sponsorship-tests', integrity_query):
                raise RuntimeError('Patrocinios modificó datos fuera de rollback')
            sql(metricas.stem, metricas.read_text())
            path = ROOT / 'supabase/tests/monetizacion_metricas_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-metrics-tests', integrity_query):
                raise RuntimeError('Métricas modificó datos preexistentes fuera de rollback')
            sql(difusion.stem, difusion.read_text())
            path = ROOT / 'supabase/tests/monetizacion_difusion_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-diffusion-tests', integrity_query):
                raise RuntimeError('Difusión modificó datos preexistentes fuera de rollback')
            sql(proximidad.stem, proximidad.read_text())
            sql(actualizacion.stem, actualizacion.read_text())
            path = ROOT / 'supabase/tests/proximidad_validacion_entrega_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-proximidad-tests', integrity_query):
                raise RuntimeError('Proximidad modificó datos preexistentes fuera de rollback')
            sql(play_licencia.stem, play_licencia.read_text())
            sql(play_usb.stem, play_usb.read_text())
            sql(supresion_fk.stem, supresion_fk.read_text())
            if before_suites != sql('data-after-identity-fk-registration', integrity_query):
                raise RuntimeError('El registro de FK de identidad modificó datos de Auth/public')
            # Con el esquema completo, la supresión de cuentas debe seguir sin
            # pasar a revisión por FK sin registrar (motivo de 20261202230000).
            for nombre in ('account_deletion_test', 'fcm_account_deletion_test', 'rutas_account_deletion_test'):
                path = ROOT / 'supabase/tests' / f'{nombre}.sql'
                sql(f'{nombre}-esquema-completo', path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-identity-deletion-tests', integrity_query):
                raise RuntimeError('Las suites de supresión modificaron datos fuera de rollback')
            path = ROOT / 'supabase/tests/monetizacion_play_puerta_licencia_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            if before_suites != sql('data-after-play-license-tests', integrity_query):
                raise RuntimeError('La puerta Play modificó datos preexistentes fuera de rollback')
            probar_compras_concurrentes(sql)
            # El caso histórico de reembolso comprueba cercanía con geocercas de prueba.
            sql('proximidad-activa-solo-play-sintetico',
                'update cercly_notification_private.proximidad_controles set geofencing=true;')
            play_tests = subprocess.run(
                ['node', '--test', 'scripts/test_play_billing_local.mjs'], cwd=ROOT,
                env={**env, 'CERCLY_SQL_TEST_CONTAINER': name},
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180,
            )
            sql('proximidad-restaurar-despues-de-play',
                'update cercly_notification_private.proximidad_controles set geofencing=false;')
            (logs / 'play-billing-local.log').write_bytes(play_tests.stdout)
            print(play_tests.stdout.decode(), end='', flush=True)
            if play_tests.returncode:
                raise RuntimeError(f'Fallaron las pruebas Play simuladas; consultar {logs}')
            antes_bloques = sql('data-before-ratings', integrity_query)
            sql(calificaciones.stem, calificaciones.read_text())
            if antes_bloques != sql('data-after-ratings-migration', integrity_query):
                raise RuntimeError('Calificaciones modificó datos preexistentes de Auth/public')
            path = ROOT / 'supabase/tests/calificaciones_establecimientos_test.sql'
            sql(path.stem, path.read_text(), tap=True, user='supabase_admin')
            sql(busqueda.stem, busqueda.read_text())
            if antes_bloques != sql('data-after-search-migration', integrity_query):
                raise RuntimeError('El buscador v2 modificó datos preexistentes de Auth/public')
            # Bloque 3: redefine el generador del buscador; su suite incluye los
            # casos de productos y servicios, por eso va después de la migración.
            sql(ofertas.stem, ofertas.read_text())
            if antes_bloques != sql('data-after-offers-migration', integrity_query):
                raise RuntimeError('Productos y servicios modificó datos preexistentes de Auth/public')
            for nombre in ('busqueda_establecimientos_v2_test', 'ofertas_establecimientos_test', 'ugc_play_test'):
                path = ROOT / 'supabase/tests' / f'{nombre}.sql'
                sql(f'{nombre}-con-bloques-1-3-4' if nombre == 'ugc_play_test' else path.stem,
                    path.read_text(), tap=True, user='supabase_admin')
            # Con calificaciones, buscador y ofertas, la supresión de cuentas sigue completa.
            for nombre in ('account_deletion_test', 'fcm_account_deletion_test', 'rutas_account_deletion_test'):
                path = ROOT / 'supabase/tests' / f'{nombre}.sql'
                sql(f'{nombre}-con-bloques-1-3-4', path.read_text(), tap=True, user='supabase_admin')
            if antes_bloques != sql('data-after-blocks-tests', integrity_query):
                raise RuntimeError('Los Bloques 1, 3 o 4 modificaron datos fuera de rollback')
        print('Todas las suites SQL aprobaron.', flush=True)
    finally:
        if args.restored_verification and 'source_before' in locals() and source_before:
            result = command(['exec', '-i', source, 'psql', '-X', '-At', '-U',
                              'supabase_admin', '-d', 'cercly_verificacion',
                              '-v', 'ON_ERROR_STOP=1'], integrity_query.encode())
            if result.returncode or result.stdout.decode() != source_before:
                print('ALERTA: no se pudo acreditar conservación de la fuente', flush=True)
            else:
                print('Fuente restaurada original sin cambios de datos: PASS', flush=True)
        if started:
            # Solo el contenedor creado por esta ejecución; ningún volumen del usuario.
            result = command(['stop', '--time', '5', name])
            if result.returncode:
                print(f'No se pudo detener el contenedor local {name}', flush=True)


def probar_compras_concurrentes(sql):
    usuario = 'a5100000-0000-4000-8000-000000000001'
    comercio = 'a5200000-0000-4000-8000-000000000001'
    solicitud = 'a5300000-0000-4000-8000-000000000001'
    fixture = sql('commercial-race-fixture', f"""
insert into auth.users (id,email,raw_user_meta_data)
values ('{usuario}','race@planes.cercly.test','{{}}');
insert into auth.sessions (id,user_id,created_at) values ('{usuario}','{usuario}',now());
insert into public.establecimientos
  (id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable)
values ('{comercio}','{usuario}',(select id from public.categorias order by id limit 1),
  'Comercio de concurrencia','Dirección de prueba',0,0,'aprobado',true);
select cercly_comercial_privado.fijar_autorizacion('{usuario}','{comercio}',true);
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','{usuario}',true);
select set_config('request.jwt.claims','{{"sub":"{usuario}","session_id":"{usuario}"}}',true);
select public.monetizacion_crear_intencion('{comercio}','impulso','{solicitud}');
commit;
""", user='supabase_admin')
    intencion = re.findall(r'^[0-9a-f-]{36}$', fixture, re.M)[-1]

    def esperar_estado(nombre, evento):
        limite = time.monotonic() + 3
        while time.monotonic() < limite:
            activo = sql('commercial-race-lock-' + nombre, f"""
select exists(select 1 from pg_stat_activity
  where application_name = '{nombre}' and wait_event = '{evento}');
""")
            if activo.strip() == 't':
                return
            time.sleep(0.05)
        raise RuntimeError(f'No se observó la espera de concurrencia para {nombre}')

    def comprar(nombre, espera):
        return sql(nombre, f"""
begin;
set local application_name = '{nombre}';
select cercly_comercial_privado.registrar_resultado_compra(
  '{intencion}','simulado','{nombre}','aprobada',400,'USD');
{espera}
commit;
""")

    with ThreadPoolExecutor(max_workers=2) as pool:
        primera = pool.submit(comprar, 'commercial-race-a', 'select pg_sleep(5);')
        esperar_estado('commercial-race-a', 'PgSleep')
        segunda = pool.submit(comprar, 'commercial-race-b', '')
        esperar_estado('commercial-race-b', 'advisory')
        if ('aplicada' not in primera.result().splitlines()
                or 'incompatible' not in segunda.result().splitlines()):
            raise RuntimeError('No se produjeron los resultados concurrentes esperados')

    resultado = sql('commercial-race-result', f"""
select
  (select count(*) from cercly_comercial_privado.derechos where establecimiento_id = '{comercio}'),
  (select count(*) from cercly_comercial_privado.compras where intencion_id = '{intencion}' and estado = 'aplicada'),
  (select count(*) from cercly_comercial_privado.compras where intencion_id = '{intencion}' and estado = 'incompatible');
""")
    if resultado.strip() != '1|1|1':
        raise RuntimeError('La carrera no conservó un derecho, una compra aplicada y una incompatible')
    print('Compras concurrentes: espera advisory observada, 1 derecho, 1 aplicada, 1 incompatible: PASS', flush=True)

    administrador = 'a5100000-0000-4000-8000-000000000002'
    promo_a = 'a5400000-0000-4000-8000-000000000001'
    promo_b = 'a5400000-0000-4000-8000-000000000002'
    clave_a = 'a5500000-0000-4000-8000-000000000001'
    clave_b = 'a5500000-0000-4000-8000-000000000002'

    def identidad(actor):
        return f"""
select set_config('request.jwt.claim.sub','{actor}',true);
select set_config('request.jwt.claims','{{"sub":"{actor}","session_id":"{actor}"}}',true);
"""

    sql('sponsorship-race-fixture', f"""
begin;
insert into auth.users(id,email,raw_user_meta_data)
values ('{administrador}','moderador@patrocinio.cercly.test','{{}}');
insert into auth.sessions(id,user_id,created_at) values ('{administrador}','{administrador}',now());
update public.usuarios set rol='administrador' where id='{administrador}';
{identidad(usuario)}
select public.ugc_aceptar_normas(version,huella) from cercly_ugc_privado.normas where vigente;
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin,radio_alerta_metros)
select p,'{comercio}','Oferta concurrente',now()-interval '1 day',now()+interval '1 day',100
from unnest(array['{promo_a}','{promo_b}']::uuid[]) p;
commit;
""", user='supabase_admin')

    def carrera(nombre, actor, sentencia, esperar=False):
        return sql(nombre, f"""
begin;
set local application_name = '{nombre}';
set local role authenticated;
{identidad(actor)}
{sentencia}
{'select pg_sleep(5);' if esperar else ''}
commit;
""", user='supabase_admin')

    reservar = f"select public.monetizacion_reservar_promocion('{comercio}','{promo_a}','{clave_a}');"
    conflicto = f"""
do $$ begin
  perform public.monetizacion_reservar_promocion('{comercio}','{promo_b}','{clave_b}');
  raise exception 'La segunda reserva no debía ocupar cupo';
exception when sqlstate 'PT409' then
  raise notice 'Segunda reserva rechazada por cupo';
end $$;
"""
    with ThreadPoolExecutor(max_workers=2) as pool:
        primera = pool.submit(carrera, 'sponsorship-race-a', usuario, reservar, True)
        esperar_estado('sponsorship-race-a', 'PgSleep')
        segunda = pool.submit(carrera, 'sponsorship-race-b', usuario, conflicto)
        esperar_estado('sponsorship-race-b', 'advisory')
        id_campana = re.findall(r'^[0-9a-f-]{36}$', primera.result(), re.M)[-1]
        segunda.result()

    revision = sql('sponsorship-race-revision', f"""
select revision_id from cercly_comercial_privado.asignaciones where id='{id_campana}';
""").strip()
    aprobar = f"""
select public.patrocinio_admin_decidir(
  '{id_campana}','{revision}','aprobar','Decisión concurrente sintética');
"""
    with ThreadPoolExecutor(max_workers=2) as pool:
        primera = pool.submit(carrera, 'sponsorship-approve-a', administrador, aprobar, True)
        esperar_estado('sponsorship-approve-a', 'PgSleep')
        segunda = pool.submit(carrera, 'sponsorship-approve-b', administrador, aprobar)
        esperar_estado('sponsorship-approve-b', 'advisory')
        primera.result()
        segunda.result()
    resultado = sql('sponsorship-race-result', f"""
select (select count(*) from cercly_comercial_privado.asignaciones
        where establecimiento_id='{comercio}' and estado='publicada'),
       (select count(*) from cercly_comercial_privado.auditoria
        where entidad_id='{id_campana}' and accion='revision_promocion' and estado='publicada'),
       (select count(*) from public.monetizacion_promociones_vigentes('{comercio}'));
""")
    if resultado.strip() != '1|1|1':
        raise RuntimeError('La carrera de patrocinio no conservó un único consumo y publicación')
    print('Patrocinios concurrentes: esperas advisory observadas, 1 consumo, 1 aprobación, 1 publicación: PASS', flush=True)


if __name__ == '__main__':
    main()
