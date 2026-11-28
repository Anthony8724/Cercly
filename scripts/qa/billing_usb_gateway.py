#!/usr/bin/env python3
"""HTTPS de loopback para Android por ADB reverse; solo rutas de uso de QA."""

import argparse
from hmac import compare_digest
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import ssl
from urllib.parse import urlsplit

ORIGIN = '127.0.0.1:9443'
AUTH = {'/auth/v1/token', '/auth/v1/user', '/auth/v1/logout'}
BILLING = {'/functions/v1/play-billing/estado', '/functions/v1/play-billing/recibir'}
REST = {'usuarios', 'establecimientos', 'categorias', 'promociones', 'ciudades',
        'establecimiento_categorias', 'horarios_establecimiento', 'miembros_establecimiento',
        'solicitudes_establecimientos'}
RPC = {'mis_capacidades', 'recuperar_mi_perfil', 'buscar_establecimientos',
       'es_administrador', 'admin_usuarios_activos_detalle',
       'monetizacion_play_productos', 'monetizacion_play_preparar',
       'monetizacion_play_recuperar_contexto', 'monetizacion_play_estado',
       'monetizacion_panel_resumen', 'monetizacion_planes', 'monetizacion_resumen',
       'monetizacion_promociones_vigentes', 'admin_estadisticas_resumen', 'admin_estadisticas_registros'}
REQUEST_HEADERS = ('Authorization', 'Content-Type', 'Accept', 'Prefer', 'Range',
                   'Accept-Profile', 'Content-Profile')
RESPONSE_HEADERS = ('Content-Type', 'Content-Range', 'Preference-Applied')


def destino(metodo, ruta):
    if ruta in AUTH and metodo in ({'GET'} if ruta.endswith('/user') else {'POST'}):
        return 9461, ruta.removeprefix('/auth/v1')
    if ruta in BILLING and metodo == 'POST':
        return 9463, ruta.removeprefix('/functions/v1')
    if ruta.startswith('/rest/v1/rpc/') and ruta.removeprefix('/rest/v1/rpc/') in RPC and metodo == 'POST':
        return 9462, ruta.removeprefix('/rest/v1')
    if ruta.startswith('/rest/v1/') and ruta.removeprefix('/rest/v1/') in REST and metodo in {'GET', 'HEAD'}:
        return 9462, ruta.removeprefix('/rest/v1')
    return None


def iniciar(carpeta):
    configuracion = json.loads((carpeta / 'gateway.json').read_text())
    publica = configuracion['publica'].encode('ascii')
    anon = configuracion['anon']

    class Puerta(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass  # La URL y los cuerpos podrían incluir datos de autenticación.

        def enviar(self, estado, datos=b'', cabeceras=()):
            self.send_response(estado)
            self.send_header('Cache-Control', 'no-store')
            self.send_header('Connection', 'close')
            self.send_header('Content-Length', str(len(datos)))
            for nombre, valor in cabeceras:
                if valor is not None:
                    self.send_header(nombre, valor)
            self.end_headers()
            if datos and self.command != 'HEAD':
                self.wfile.write(datos)

        def procesar(self):
            try:
                self.proxy()
            except (OSError, ValueError):
                self.close_connection = True

        def proxy(self):
            self.close_connection = True
            if self.headers.get_all('Host') != [ORIGIN] or self.headers.get_all('Transfer-Encoding'):
                return self.enviar(400)
            if len(self.path) > 8192 or not self.path.startswith('/') or self.path.startswith('//'):
                return self.enviar(400)
            objetivo = urlsplit(self.path)
            if not re.fullmatch(r'/[A-Za-z0-9_/-]*', objetivo.path) or objetivo.fragment:
                return self.enviar(400)
            if self.command == 'GET' and objetivo.path == '/healthz' and not objetivo.query:
                return self.enviar(200, b'cercly-billing-usb-qa\n', [('Content-Type', 'text/plain')])
            ruta = destino(self.command, objetivo.path)
            if ruta is None:
                return self.enviar(404)
            claves = self.headers.get_all('apikey', [])
            if len(claves) != 1 or not compare_digest(claves[0].encode('utf-8'), publica):
                return self.enviar(401)
            if any(len(self.headers.get_all(nombre, [])) > 1 for nombre in (*REQUEST_HEADERS, 'Content-Length')):
                return self.enviar(400)
            tam = self.headers.get('Content-Length', '0')
            if not re.fullmatch(r'[0-9]{1,5}', tam) or int(tam) > 16384:
                return self.enviar(413)
            cabeceras = {k: v for k in REQUEST_HEADERS if (v := self.headers.get(k)) is not None}
            if ruta[0] == 9462 and cabeceras.get('Authorization') in (None, 'Bearer ' + publica.decode()):
                cabeceras['Authorization'] = 'Bearer ' + anon
            ruta_upstream = ruta[1] + ('?' + objetivo.query if objetivo.query else '')
            conexion = HTTPConnection('127.0.0.1', ruta[0], timeout=6)
            try:
                conexion.request(self.command, ruta_upstream, self.rfile.read(int(tam)), cabeceras)
                respuesta = conexion.getresponse()
                datos = respuesta.read(2 ** 20 + 1)
                if len(datos) > 2 ** 20 or 300 <= respuesta.status < 400:
                    return self.enviar(502)
                self.enviar(respuesta.status, datos, [(k, respuesta.getheader(k)) for k in RESPONSE_HEADERS])
            except OSError:
                self.enviar(502)
            finally:
                conexion.close()

        do_GET = do_HEAD = do_POST = procesar

    class Servidor(ThreadingHTTPServer):
        def get_request(self):
            conexion, direccion = super().get_request()
            conexion.settimeout(8)
            return tls.wrap_socket(conexion, server_side=True), direccion

    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(carpeta / 'servidor.pem', carpeta / 'servidor.key')
    with Servidor(('127.0.0.1', 9443), Puerta) as servidor:
        servidor.serve_forever()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('carpeta', type=Path)
    iniciar(parser.parse_args().carpeta)
