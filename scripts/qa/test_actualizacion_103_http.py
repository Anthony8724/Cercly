#!/usr/bin/env python3
"""Verifica Auth, PostgREST y permisos usando el pod USB local desechable."""

import json
import sys
from uuid import UUID
from pathlib import Path

from billing_usb_lab import Laboratorio, json_http, pod


lab = Laboratorio(Path(sys.argv[1]).resolve(strict=True))
assert lab.identificador == 'cercly-usb-final103', 'Requiere el laboratorio desechable de este ensayo'
pod('pod', 'exists', lab.identificador, capture_output=True)
ficha = json.loads((lab.carpeta / 'ficha.json').read_text())
anon = json.loads((lab.carpeta / 'gateway.json').read_text())['anon']


def autenticar(cuenta):
    email = ficha[cuenta]['email']
    assert email.endswith('@billing-usb.cercly.test')
    status, body = json_http('http://127.0.0.1:9461/token?grant_type=password', {
        'email': email, 'password': ficha[cuenta]['password'],
    })
    assert status == 200, 'Auth local rechazó el acceso'
    return json.loads(body)['access_token']


def api(ruta, token, params=None, esperado=200):
    status, body = json_http('http://127.0.0.1:9462/' + ruta, params, token=token)
    assert status == esperado, f'{ruta}: HTTP {status}, esperado {esperado}'
    return json.loads(body)


admin, lector = autenticar('admin'), autenticar('lector')
estado = api('rpc/cercly_actualizacion_103', anon, {})
assert estado == dict(comercial=False, radar=False, geofencing=False, fcm=False)
assert api('rpc/es_administrador', admin, {}) is True
assert api('rpc/es_administrador', lector, {}) is False
assert isinstance(api('rpc/admin_estadisticas_resumen', admin, {'p_dias_activos': 30}), dict)
for indicador, ruta, params in (
    ('usuarios registrados', 'usuarios?select=id&order=id', None),
    ('usuarios activos', 'rpc/admin_usuarios_activos_detalle', {'p_dias_activos': 30, 'p_limite': 200, 'p_offset': 0}),
    ('propietarios', 'usuarios?select=id&rol=eq.propietario', None),
    ('establecimientos', 'establecimientos?select=id&order=id', None),
    ('solicitudes pendientes', 'solicitudes_establecimientos?select=id&estado=eq.pendiente', None),
    ('promociones activas', 'promociones?select=id&activa=eq.true', None),
):
    assert isinstance(api(ruta, admin, params), list)
    print(f'PASS detalle HTTP · {indicador}')

api('rpc/admin_usuarios_activos_detalle', lector, {
    'p_dias_activos': 30, 'p_limite': 200, 'p_offset': 0,
}, esperado=403)
api('rpc/admin_estadisticas_resumen', lector, {'p_dias_activos': 30}, esperado=403)
assert api('promociones?select=id&activa=eq.true', lector)
print('PASS · permisos, sesión y lectura de promoción orgánica')

# El pod y las cuentas de arriba son sintéticos; el cambio se deshace aun si falla la prueba.
admin_id = UUID(ficha['admin']['id'])
try:
    lab.sql(f"update public.usuarios set rol='usuario' where id='{admin_id}'::uuid")
    api('rpc/admin_estadisticas_resumen', admin, {'p_dias_activos': 30}, esperado=403)
    assert api('rpc/es_administrador', admin, {}) is False
    print('PASS · revocación administrativa con JWT ya emitido')
finally:
    lab.sql(f"update public.usuarios set rol='administrador' where id='{admin_id}'::uuid")
