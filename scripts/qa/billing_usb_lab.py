#!/usr/bin/env python3
"""Arranca un laboratorio desechable. Requiere Podman, OpenSSL e imágenes en caché."""

import argparse
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import secrets
import shutil
import ssl
import subprocess
import sys
import time
import uuid
from urllib.error import HTTPError
from urllib.request import Request, build_opener, ProxyHandler, HTTPSHandler

ROOT = Path(__file__).resolve().parents[2]
PODMAN = ['podman', '--remote=false']
IMAGES = 'public.ecr.aws/supabase/'
MODE = 'billing_usb_qa_sin_rtdn'
LOCAL = 'https://127.0.0.1:9443'


def json_http(url, body=None, token=None, method=None, ca=None, headers=None):
    headers = {**(headers or {}), 'Content-Type': 'application/json'}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    if ca:
        context.load_verify_locations(str(ca))
    opener = build_opener(ProxyHandler({}), HTTPSHandler(context=context))
    request = Request(url, data=None if body is None else json.dumps(body).encode(),
                      headers=headers, method=method)
    try:
        with opener.open(request, timeout=8) as response:
            return response.status, response.read()
    except HTTPError as error:
        return error.code, error.read()


def ejecutar(args, **kwargs):
    return subprocess.run(args, text=True, check=True, **kwargs)


def pod(*args, **kwargs):
    return ejecutar(PODMAN + list(args), **kwargs)


def b64url(data):
    return base64.urlsafe_b64encode(data).decode().rstrip('=')


def jwt(secret, role):
    payload = b64url(json.dumps({'role': role, 'exp': int(time.time()) + 86400}).encode())
    prefix = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.' + payload
    hashed = hmac.digest(secret.encode(), prefix.encode(), hashlib.sha256)
    return prefix + '.' + b64url(hashed)


def esperar(comprobar, nombre):
    for _ in range(55):
        try:
            if comprobar():
                return
        except (OSError, subprocess.CalledProcessError):
            pass
        time.sleep(1)
    raise RuntimeError(f'{nombre} no está disponible')


class Laboratorio:
    def __init__(self, carpeta):
        self.carpeta = carpeta
        self.identificador = 'cercly-usb-' + carpeta.name.removeprefix('cercly-usb-')
        self.cert = carpeta / 'ca.pem'

    def archivo(self, nombre, texto):
        (self.carpeta / nombre).write_text(texto)

    def entorno(self, nombre, valores):
        self.archivo(nombre + '.env', '\n'.join(f'{k}={v}' for k, v in valores.items()) + '\n')
        return str(self.carpeta / (nombre + '.env'))

    def contenedor(self, nombre, imagen, valores, *opciones, comando=()):
        pod('run', '-d', '--pull=never', '--pod', self.identificador, '--name', self.identificador + '-' + nombre,
            '--env-file', self.entorno(nombre, valores), *opciones, IMAGES + imagen, *comando,
            stdout=subprocess.DEVNULL)

    def sql(self, texto, usuario='postgres'):
        return pod('exec', '-i', self.identificador + '-db', 'psql', '-XAtq', '-U', usuario, '-d',
                   'postgres', '-v', 'ON_ERROR_STOP=1', input=texto, capture_output=True).stdout.strip()

    def certificados(self):
        pem = self.carpeta
        with (pem / 'tls.log').open('w') as log:
            def openssl(*args):
                ejecutar(['openssl', *args], cwd=pem, stdout=log, stderr=log)
            openssl('req', '-x509', '-newkey', 'rsa:3072', '-nodes', '-days', '2', '-subj', '/CN=Cercly USB QA CA',
                    '-addext', 'basicConstraints=critical,CA:TRUE,pathlen:0',
                    '-addext', 'keyUsage=critical,keyCertSign', '-keyout', 'ca.key', '-out', 'ca.pem')
            openssl('req', '-newkey', 'rsa:2048', '-nodes', '-subj', '/CN=127.0.0.1',
                    '-keyout', 'servidor.key', '-out', 'servidor.csr')
            self.archivo('tls.ext', 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\n'
                         'extendedKeyUsage=serverAuth\nsubjectAltName=IP:127.0.0.1\n')
            openssl('x509', '-req', '-in', 'servidor.csr', '-CA', 'ca.pem', '-CAkey', 'ca.key',
                    '-CAcreateserial', '-days', '2', '-extfile', 'tls.ext', '-out', 'servidor.pem')
            openssl('x509', '-in', 'ca.pem', '-outform', 'DER', '-out', 'ca.der')
        (pem / 'ca.key').unlink()

    def iniciar(self, cache):
        pg, auth, rest, storage, worker = (secrets.token_hex(32) for _ in range(5))
        firma, secreto = secrets.token_hex(32), secrets.token_hex(32)
        anon, service = (jwt(firma, role) for role in ('anon', 'service_role'))
        publica = 'sb_publishable_' + secrets.token_urlsafe(32)
        def conexion(rol, clave):
            return f'postgresql://{rol}:{clave}@127.0.0.1:5432/postgres'
        # Sin gateway por defecto a Internet y con los tres puertos host en loopback.
        pod('network', 'create', '--internal', self.identificador, stdout=subprocess.DEVNULL)
        pod('pod', 'create', '--network', self.identificador, '--name', self.identificador,
            '-p', '127.0.0.1:9461:9999', '-p', '127.0.0.1:9462:3000', '-p', '127.0.0.1:9463:9000',
            stdout=subprocess.DEVNULL)
        self.contenedor('db', 'postgres:17.11.0.018', {'POSTGRES_PASSWORD': pg, 'POSTGRES_HOST': '/var/run/postgresql'})
        esperar(lambda: pod('exec', self.identificador + '-db', 'pg_isready', '-h', '127.0.0.1',
                            '-U', 'postgres', '-d', 'postgres', capture_output=True).returncode == 0, 'PostgreSQL TCP')
        self.sql(f"alter role supabase_auth_admin password '{auth}'; alter role authenticator password '{rest}'; "
                 f"alter role supabase_storage_admin password '{storage}';", 'supabase_admin')
        self.contenedor('auth', 'gotrue:v2.197.0', {
            'GOTRUE_API_HOST': '0.0.0.0', 'GOTRUE_API_PORT': '9999', 'API_EXTERNAL_URL': LOCAL,
            'GOTRUE_SITE_URL': LOCAL, 'GOTRUE_DB_DRIVER': 'postgres',
            'GOTRUE_DB_DATABASE_URL': conexion('supabase_auth_admin', auth), 'GOTRUE_JWT_SECRET': firma,
            'GOTRUE_JWT_ADMIN_ROLES': 'service_role', 'GOTRUE_JWT_AUD': 'authenticated',
            'GOTRUE_JWT_DEFAULT_GROUP_NAME': 'authenticated', 'GOTRUE_EXTERNAL_EMAIL_ENABLED': 'true',
            'GOTRUE_DISABLE_SIGNUP': 'true',
        })
        esperar(lambda: json_http('http://127.0.0.1:9461/health')[0] == 200, 'Auth')
        self.contenedor('storage', 'storage-api:v1.84.19', {
            'SERVER_HOST': '0.0.0.0', 'SERVER_PORT': '5000', 'DATABASE_URL': conexion('supabase_storage_admin', storage),
            'POSTGREST_URL': 'http://127.0.0.1:3000', 'PGRST_JWT_SECRET': firma, 'AUTH_JWT_SECRET': firma,
            'ANON_KEY': anon, 'SERVICE_KEY': service, 'TENANT_ID': 'usbqa', 'REGION': 'local',
            'GLOBAL_S3_BUCKET': 'local', 'STORAGE_BACKEND': 'file', 'FILE_STORAGE_BACKEND_PATH': '/tmp/storage',
        })
        esperar(lambda: self.sql("select to_regclass('storage.objects') is not null") == 't', 'esquema Storage')
        for migracion in sorted((ROOT / 'supabase/migrations').glob('*.sql')):
            try:
                self.sql(migracion.read_text())
            except subprocess.CalledProcessError as error:
                self.archivo('migracion.log', migracion.name + '\n' + error.stderr)
                raise RuntimeError(f'Falló {migracion.name}; consulta migracion.log') from None
        self.contenedor('rest', 'postgrest:v16.5', {
            'PGRST_DB_URI': conexion('authenticator', rest), 'PGRST_DB_SCHEMAS': 'public',
            'PGRST_DB_ANON_ROLE': 'anon', 'PGRST_JWT_SECRET': firma,
        })
        esperar(lambda: json_http('http://127.0.0.1:9462/', token=anon)[0] == 200, 'PostgREST')
        cuentas = {}
        for rol in ('titular', 'lector', 'admin'):
            credenciales = {'email': rol + '@billing-usb.cercly.test', 'password': secrets.token_hex(20)}
            status, body = json_http('http://127.0.0.1:9461/admin/users', dict(credenciales, email_confirm=True), service)
            if status not in (200, 201):
                raise RuntimeError(f'Auth local no creó una cuenta sintética: {status}')
            cuentas[rol] = dict(credenciales, id=json.loads(body)['id'])
        tester = cuentas['titular']['id']
        self.sql(f"create role cercly_play_usb_login login inherit nosuperuser nocreatedb nocreaterole "
                 f"noreplication nobypassrls password '{worker}'; "
                 "grant cercly_play_usb_worker to cercly_play_usb_login with inherit true, set false; "
                 f"insert into cercly_comercial_privado.play_usb_piloto(tester) values ('{tester}');", 'supabase_admin')
        negocio, oferta = (str(uuid.uuid4()) for _ in range(2))
        self.sql(f"""
          update public.usuarios set rol='administrador' where id='{cuentas['admin']['id']}';
          insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,
            estado,publicable,ciudad,provincia)
          values ('{negocio}','{tester}',(select id from public.categorias order by id limit 1),
            'Comercio USB QA','Dirección sintética',0,0,'aprobado',true,'Tulcán','Carchi');
          select cercly_comercial_privado.fijar_autorizacion('{tester}','{negocio}',true);
          insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin)
          values ('{oferta}','{negocio}','Promoción orgánica USB QA',clock_timestamp()-interval '1 hour',
            clock_timestamp()+interval '2 days');
        """)
        self.archivo('ficha.json', json.dumps(dict(cuentas, negocio=negocio, oferta=oferta)))
        self.archivo('gateway.json', json.dumps({'publica': publica, 'anon': anon}))
        self.archivo('play.json', '{"compras":{},"anuladas":[]}')
        source = self.carpeta / 'runtime'
        (source / 'scripts/qa').mkdir(parents=True)
        shutil.copyfile(ROOT / 'scripts/qa/serve_billing_usb.ts', source / 'scripts/qa/index.ts')
        shutil.copytree(ROOT / 'supabase/functions/_shared/play_billing', source / 'supabase/functions/_shared/play_billing')
        shutil.copytree(cache / 'npm/registry.npmjs.org/postgres', self.carpeta / 'deno/npm/registry.npmjs.org/postgres')
        self.contenedor('edge', 'edge-runtime:v1.77.8', {
            'CERCLY_PLAY_MODO': MODE, 'CERCLY_USB_TESTER': tester, 'CERCLY_USB_DB_PASSWORD': worker,
            'CERCLY_USB_WORKER_SECRET': secreto, 'CERCLY_USB_CUSTODIA': base64.b64encode(secrets.token_bytes(32)).decode(),
            'DENO_DIR': '/cache',
        }, '--user', '0', '-v', f'{source}:/runtime:ro,Z', '-v', f'{self.carpeta}/deno:/cache:Z',
            '-v', f'{self.carpeta}/play.json:/lab/play.json:ro,Z', comando=('start','--main-service','/runtime/scripts/qa'))
        esperar(lambda: json_http('http://127.0.0.1:9463/play-billing/estado', {})[0] == 401, 'Edge Runtime')
        self.certificados()
        self.archivo('android.json', json.dumps({'CERCLY_ANDROID_BILLING_USB_QA': 'true',
            'SUPABASE_URL': LOCAL, 'SUPABASE_PUBLISHABLE_KEY': publica,
            'CERCLY_BILLING_USB_CA_DER_BASE64': base64.b64encode((self.carpeta / 'ca.der').read_bytes()).decode()}))
        with (self.carpeta / 'gateway.log').open('w') as log:
            proceso = subprocess.Popen([sys.executable, str(ROOT / 'scripts/qa/billing_usb_gateway.py'), str(self.carpeta)],
                                       stdout=log, stderr=log, start_new_session=True)
        self.archivo('gateway.pid', str(proceso.pid))
        esperar(lambda: json_http(LOCAL + '/healthz', ca=self.cert)[0] == 200, 'gateway HTTPS')
        print(f'PASS · laboratorio local inicializado en {self.carpeta}', flush=True)

    def detener(self):
        pid_file = self.carpeta / 'gateway.pid'
        if pid_file.exists():
            pid = int(pid_file.read_text())
            cmdline = Path(f'/proc/{pid}/cmdline')
            if cmdline.exists() and str(self.carpeta).encode() in cmdline.read_bytes().split(b'\0'):
                os.kill(pid, 15)
        pod('pod', 'rm', '-f', '--ignore', self.identificador, stdout=subprocess.DEVNULL)
        pod('network', 'rm', self.identificador, stdout=subprocess.DEVNULL)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('accion', choices=('iniciar', 'detener'))
    parser.add_argument('carpeta', type=Path)
    parser.add_argument('--deno-cache', type=Path, default=Path.home() / '.cache/deno')
    args = parser.parse_args()
    carpeta = args.carpeta.resolve()
    if carpeta.parent != Path('/tmp') or not carpeta.name.startswith('cercly-usb-'):
        parser.error('Usa un directorio nuevo /tmp/cercly-usb-<identificador>.')
    os.umask(0o077)
    lab = Laboratorio(carpeta)
    if args.accion == 'iniciar':
        carpeta.mkdir()
        lab.iniciar(args.deno_cache)
    else:
        lab.detener()


if __name__ == '__main__':
    main()
