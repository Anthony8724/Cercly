#!/usr/bin/env python3
"""Comprueba un AAB de reconocimiento ya generado, sin hablar con Play ni Supabase."""

import argparse
import base64
import hashlib
from pathlib import Path
import re
import subprocess
import sys
from xml.etree import ElementTree as ET
from zipfile import ZipFile

ANDROID = '{http://schemas.android.com/apk/res/android}'
PAQUETE = 'com.cercly.cercly'
ACTIVIDAD = f'{PAQUETE}.billing.BillingRecognitionActivity'
BILLING = 'com.android.vending.BILLING'
SDK = '9.1.0'
HUELLA_CARGA = 'f0498657b1f4c7b74c9f889f44b72a5760988fbd640a94d1d9a1e2f1c48566d5'


def exigir(condicion, mensaje):
    if not condicion:
        raise ValueError(mensaje)


def verificar_manifiesto_reconocimiento(manifiesto):
    exigir(manifiesto.get('package') == PAQUETE, 'Package ID incorrecto.')
    exigir(manifiesto.get(ANDROID + 'versionCode') == '29'
           and manifiesto.get(ANDROID + 'versionName') == '1.0.2', 'Versión incompatible.')
    permisos = [nodo.get(ANDROID + 'name') for nodo in manifiesto
                if nodo.tag in ('uses-permission', 'uses-permission-sdk-23', 'uses-permission-sdk-m')]
    exigir(permisos == [BILLING], 'El único permiso admitido es BILLING.')
    exigir(manifiesto.find('instrumentation') is None and manifiesto.find('permission') is None,
           'Instrumentación o permisos propios no autorizados.')
    app = manifiesto.find('application')
    exigir(app is not None and app.get(ANDROID + 'usesCleartextTraffic') == 'false'
           and app.get(ANDROID + 'allowBackup') == 'false'
           and app.get(ANDROID + 'debuggable', 'false') == 'false'
           and app.get(ANDROID + 'testOnly', 'false') == 'false'
           and app.get(ANDROID + 'networkSecurityConfig') is None, 'Configuración de red o release insegura.')
    exigir(app.get(ANDROID + 'name', 'android.app.Application') == 'android.app.Application',
           'Clase Application no autorizada.')
    actividades = app.findall('activity')
    exigir(len(actividades) == 1 and actividades[0].get(ANDROID + 'name') == ACTIVIDAD
           and actividades[0].get(ANDROID + 'exported') == 'true', 'Actividad de reconocimiento incorrecta.')
    filtros = actividades[0].findall('intent-filter')
    exigir(len(filtros) == 1 and [(hijo.tag, hijo.get(ANDROID + 'name')) for hijo in filtros[0]] == [
        ('action', 'android.intent.action.MAIN'), ('category', 'android.intent.category.LAUNCHER'),
    ], 'Intent filter fuera del lanzador.')
    exigir(all(nodo.tag in ('activity', 'meta-data') for nodo in app), 'Componentes adicionales en el manifiesto.')
    metadata = {n.get(ANDROID + 'name'): n.get(ANDROID + 'value') for n in app.findall('meta-data')}
    exigir(metadata == {'flutterEmbedding': '2', 'com.google.android.play.billingclient.version': SDK},
           'Metadatos de Firebase, SDK incorrecto o metadatos adicionales.')


def ejecutar(args):
    resultado = subprocess.run(args, capture_output=True, text=True, check=False)
    if resultado.returncode:
        raise ValueError(f'Falló la comprobación con {Path(args[0]).name}.')
    return resultado.stdout


def verificar_firma(aab):
    salida = ejecutar(['jarsigner', '-J-Duser.language=en', '-verify', str(aab)])
    exigir('jar verified.' in salida.lower() and 'unsigned' not in salida.lower(), 'Firma JAR inválida o entradas sin firma.')
    certs = ejecutar(['keytool', '-printcert', '-jarfile', str(aab), '-rfc'])
    certificados = re.findall(r'-----BEGIN CERTIFICATE-----\s+(.*?)\s+-----END CERTIFICATE-----', certs, re.S)
    exigir(len(certificados) == 1, 'Se esperaba un único certificado de carga.')
    der = base64.b64decode(''.join(certificados[0].split()), validate=True)
    exigir(hashlib.sha256(der).hexdigest() == HUELLA_CARGA, 'Certificado de carga no autorizado.')


def verificar_contenido(aab):
    archivos_prohibidos = {'android.json', 'google-services.json', 'gateway.json', 'ficha.json', 'key.properties'}
    marcas = (b'aimubazregckmjchnszf', b'dlajxviqhkdcqnmczhvr', b'127.0.0.1:9443',
              b'Lcom/cercly/cercly/billing/BillingQaBridge;', b'Lcom/cercly/cercly/MainActivity;')
    patron = re.compile(rb'sb_(?:secret|publishable)_[A-Za-z0-9_-]{16,}|AIza[A-Za-z0-9_-]{35}|'
                        rb'-----BEGIN (?:RSA |EC |ENCRYPTED |OPENSSH )?PRIVATE KEY-----\s+[A-Za-z0-9+/=\r\n]{64,}|'
                        rb'postgres(?:ql)?://[^\s:@]{1,64}:[^\s@]{6,}@')
    sdk = False
    actividad = False
    with ZipFile(aab) as archivo:
        nombres = archivo.namelist()
        exigir(len(nombres) == len(set(nombres)) and any(n.startswith('base/dex/') for n in nombres),
               'Estructura del AAB incorrecta o entradas duplicadas.')
        for nombre in nombres:
            exigir(Path(nombre).name not in archivos_prohibidos and not nombre.endswith(('.jks', '.p12', '.keystore', '.env')),
                   'Archivo sensible dentro del AAB.')
            contenido = archivo.read(nombre)
            exigir(not any(marca in contenido for marca in marcas) and not patron.search(contenido),
                   'Entorno, puente operativo o patrón de credencial dentro del AAB.')
            if nombre.startswith('base/dex/') and nombre.endswith('.dex'):
                sdk |= b'Lcom/android/billingclient/api/BillingClient;' in contenido
                actividad |= b'Lcom/cercly/cercly/billing/BillingRecognitionActivity;' in contenido
    exigir(sdk and actividad, 'Falta BillingClient o el punto de entrada en los DEX.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('aab', type=Path)
    parser.add_argument('--bundletool-jar', required=True, type=Path)
    args = parser.parse_args()
    aab = args.aab.resolve()
    bundletool = ['java', '-jar', str(args.bundletool_jar.resolve())]
    try:
        exigir(aab.suffix == '.aab' and aab.is_file(), 'Se requiere un AAB existente.')
        ejecutar(bundletool + ['validate', f'--bundle={aab}'])
        xml = ejecutar(bundletool + ['dump', 'manifest', f'--bundle={aab}', '--module=base'])
        verificar_manifiesto_reconocimiento(ET.fromstring(xml))
        verificar_firma(aab)
        verificar_contenido(aab)
        with aab.open('rb') as fuente:
            digest = hashlib.file_digest(fuente, 'sha256').hexdigest()
        print(f'PASS reconocimiento 1.0.2 (29) · AAB SHA-256 {digest}')
    except (ValueError, OSError, ET.ParseError) as fallo:
        sys.exit(f'FAIL {fallo}')


if __name__ == '__main__':
    main()
