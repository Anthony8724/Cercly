#!/usr/bin/env python3
"""Ejercita Auth, PostgREST y Edge Runtime reales con compras sintéticas."""

from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import ssl
import sys
import uuid
from urllib.error import URLError

from billing_usb_lab import Laboratorio, LOCAL, MODE, json_http, pod


def main(carpeta):
    lab = Laboratorio(carpeta)
    fichero = json.loads((carpeta / 'ficha.json').read_text())
    publica = json.loads((carpeta / 'gateway.json').read_text())['publica']
    secreto = dict(linea.split('=', 1) for linea in (carpeta / 'edge.env').read_text().splitlines())['CERCLY_USB_WORKER_SECRET']
    estado_play = {'compras': {}, 'anuladas': []}
    producto = 'cercly_impulso_8d'
    negocio = fichero['negocio']

    def publicar():
        # Modifica el archivo enlazado de solo lectura del proveedor simulado.
        (carpeta / 'play.json').write_text(json.dumps(estado_play))

    def https(ruta, datos=None, token=None, esperado=200, method=None):
        codigo, body = json_http(LOCAL + ruta, datos, token, method, lab.cert, {'apikey': publica})
        assert codigo == esperado, (ruta.split('?')[0], codigo, esperado)
        return json.loads(body) if body else None

    def login(cuenta):
        return https('/auth/v1/token?grant_type=password', {k: fichero[cuenta][k] for k in ('email', 'password')})

    def rpc(nombre, token, datos=None, esperado=200):
        return https('/rest/v1/rpc/' + nombre, datos or {}, token, esperado)

    def edge(ruta, datos, token, esperado=200):
        return https('/functions/v1/play-billing/' + ruta, datos, token, esperado)

    def worker(ruta, esperado=200, credencial=secreto):
        codigo, body = json_http('http://127.0.0.1:9463/play-billing/' + ruta, {},
                                 headers={'x-cercly-worker': credencial})
        assert codigo == esperado, (ruta, codigo, esperado)
        return json.loads(body)

    def preparar(usuario):
        return rpc('monetizacion_play_preparar', usuario, dict(p_establecimiento=negocio, p_plan='impulso',
                                                                p_solicitud=str(uuid.uuid4())))

    def compra(intencion, estado='PENDING', sku=producto, opcion='cercly-licencia'):
        return {
            'testPurchaseContext': {'fopType': 'TEST'}, 'purchaseStateContext': {'purchaseState': estado},
            'obfuscatedExternalAccountId': intencion['cuenta_opaca'],
            'obfuscatedExternalProfileId': intencion['contexto_opaco'], 'productLineItem': [{
                'productId': sku, 'productOfferDetails': {'purchaseOptionId': opcion, 'quantity': 1,
                    'consumptionState': 'CONSUMPTION_STATE_YET_TO_BE_CONSUMED'},
            }],
        }

    for url, ca in ((LOCAL, None), ('https://localhost:9443', lab.cert)):
        try:
            json_http(url + '/healthz', ca=ca)
        except URLError as error:
            assert isinstance(error.reason, ssl.SSLCertVerificationError)
        else:
            raise AssertionError('Se aceptó TLS sin la CA o con nombre ajeno')
    assert json_http(LOCAL + '/healthz', ca=lab.cert)[0] == 200
    https('/auth/v1/admin/users', esperado=404)
    https('/auth/v1/signup', {}, esperado=404)
    https('/functions/v1/play-billing/procesar', {}, esperado=404)
    https('/functions/v1/play-billing/conciliar', {}, esperado=404)
    https('/functions/v1/play-billing/rtdn', {}, esperado=404)
    worker('rtdn', 404)
    worker('procesar', 403, 'credencial-incorrecta')
    print('PASS · TLS, cierre de rutas privadas, RTDN deshabilitada y autenticación del trabajador')

    sql = """set role cercly_play_usb_login;
    select has_table_privilege(current_user,'cercly_comercial_privado.play_recibos','SELECT'),
      has_table_privilege(current_user,'cercly_comercial_privado.derechos','INSERT'),
      has_function_privilege(current_user,'cercly_comercial_privado.play_puerta_invocar(text,jsonb)','EXECUTE'),
      has_function_privilege(current_user,'cercly_comercial_privado.play_usb_puerta(text,jsonb)','EXECUTE');"""
    assert lab.sql(sql, 'supabase_admin') == 'f|f|f|t'
    titular, lector, admin = (login(rol)['access_token'] for rol in ('titular','lector','admin'))
    assert edge('estado', {}, titular) == {'estado': MODE, 'google_oficial': False}
    edge('estado', {}, lector, 403)
    assert rpc('mis_capacidades', titular)[0]['propietario'] is True
    assert rpc('mis_capacidades', lector)[0]['propietario'] is False
    assert rpc('mis_capacidades', admin)[0]['administrador'] is True
    resumen_admin = rpc('admin_estadisticas_resumen', admin)
    assert {'usuarios_total', 'propietarios_total', 'usuarios_activos', 'establecimientos', 'solicitudes'} <= resumen_admin.keys()
    rpc('admin_usuarios_activos_detalle', admin, {'p_limite': 2, 'p_offset': 0, 'p_dias_activos': 30})
    rpc('admin_estadisticas_resumen', titular, esperado=403)
    lab.sql(f"update public.usuarios set rol='usuario' where id='{fichero['admin']['id']}'")
    rpc('admin_estadisticas_resumen', admin, esperado=403)
    assert rpc('es_administrador', admin) is False
    rpc('monetizacion_play_preparar', lector, dict(p_establecimiento=negocio, p_plan='impulso',
                                                  p_solicitud=str(uuid.uuid4())), 403)
    assert [x['producto'] for x in rpc('monetizacion_play_productos', titular)] == [
        producto, 'cercly_estandar_30d', 'cercly_premium_30d']
    print('PASS · Auth aislado, RLS, tres modos, mínimo privilegio y revocación de administrador')

    intencion = preparar(titular)
    token = 'usb-qa-' + str(uuid.uuid4())
    desconocido = 'usb-qa-' + str(uuid.uuid4())
    ingreso = {'intencion': intencion['intencion_id'], 'token': token}
    resumen = lambda usuario: rpc('monetizacion_panel_resumen', usuario, {'p_establecimiento': negocio})
    estado_play['compras'][token] = compra(intencion, opcion='otra-opcion')
    publicar()
    edge('recibir', ingreso, titular, 422)
    estado_play['compras'][token] = compra(intencion, sku='cercly_premium_30d')
    publicar()
    edge('recibir', ingreso, titular, 403)
    estado_play['compras'][token] = compra(intencion)
    publicar()
    edge('recibir', ingreso, lector, 403)
    edge('recibir', {'intencion': str(uuid.uuid4()), 'token': token}, titular, 403)
    with ThreadPoolExecutor(max_workers=2) as pool:
        ingresos = list(pool.map(lambda _: edge('recibir', ingreso, titular, 202), range(2)))
        assert ingresos[0]['solicitud_id'] == ingresos[1]['solicitud_id']
        assert sorted(pool.map(lambda _: worker('procesar')['estado'], range(2))) == ['pendiente','sin_trabajo']
    assert resumen(titular)['derecho_activo'] is None
    digest_desconocido = sha256(desconocido.encode()).hexdigest()
    estado_play['anuladas'] = [{'purchaseToken': desconocido}]
    publicar()
    assert worker('conciliar') == {'estado':'completada','procesadas':0,'ignoradas':1}
    assert lab.sql(f"select count(*) from cercly_comercial_privado.play_recibos where huella='{digest_desconocido}'") == '0'
    assert lab.sql(f"select count(*) from cercly_comercial_privado.play_trabajos where huella='{digest_desconocido}'") == '0'
    assert lab.sql(f"select count(*) from cercly_comercial_privado.play_usb_compras where huella='{digest_desconocido}'") == '0'
    print('PASS · Paralelismo, idempotencia, PENDING sin derecho y anulación externa sin persistencia')

    estado_play['compras'][token] = compra(intencion, 'PURCHASED')
    publicar()
    # Representa una sesión recién instalada, sin caché local de intenciones o derechos.
    titular = login('titular')['access_token']
    contexto = dict(p_contexto=intencion['contexto_opaco'], p_cuenta=intencion['cuenta_opaca'])
    assert rpc('monetizacion_play_recuperar_contexto', titular, contexto)['intencion_id'] == intencion['intencion_id']
    assert rpc('monetizacion_play_recuperar_contexto', lector, contexto) is None
    edge('recibir', ingreso, titular, 202)
    with ThreadPoolExecutor(max_workers=2) as pool:
        assert 'aplicada' in list(pool.map(lambda _: worker('procesar')['estado'], range(2)))
    worker('procesar')
    assert resumen(titular)['derecho_activo']['plan'] == 'impulso'
    assert lab.sql(f"select count(*) from cercly_comercial_privado.derechos where establecimiento_id='{negocio}'") == '1'
    assert lab.sql('select count(*) from cercly_comercial_privado.play_recibos where consumida_en is not null') == '1'
    pod('restart', lab.identificador + '-edge', capture_output=True)
    assert edge('estado', {}, titular)['estado'] == MODE
    edge('recibir', ingreso, titular, 202)
    assert worker('procesar')['estado'] == 'sin_trabajo'
    print('PASS · Recuperación por contexto y reinicio de Edge con un derecho y un consumo persistidos')

    estado_play['anuladas'].append({'purchaseToken': token})
    publicar()
    for _ in range(2):
        assert worker('conciliar') == {'estado':'completada','procesadas':1,'ignoradas':1}
    assert resumen(titular)['derecho_activo'] is None
    filas = https('/rest/v1/promociones?id=eq.' + fichero['oferta'], token=lector)
    assert len(filas) == 1 and filas[0]['activa'] is True
    temprano = preparar(titular)
    token_temprano = 'usb-qa-' + str(uuid.uuid4())
    estado_play['compras'][token_temprano] = compra(temprano, 'PURCHASED')
    estado_play['anuladas'] = [{'purchaseToken': token_temprano}]
    publicar()
    edge('recibir', {'intencion': temprano['intencion_id'], 'token': token_temprano}, titular, 202)
    assert worker('conciliar')['procesadas'] == 1
    assert worker('procesar')['estado'] == 'reembolsada'
    assert resumen(titular)['derecho_activo'] is None
    print('PASS · Anulación idempotente, revocación antes de adjudicar y promoción orgánica conservada')


if __name__ == '__main__':
    main(Path(sys.argv[1]).resolve())
