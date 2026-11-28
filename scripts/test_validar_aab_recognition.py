"""Pruebas del verificador con manifiestos y archivos ZIP sintéticos."""

from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from qa.validar_aab_recognition import (
    ANDROID, verificar_contenido, verificar_firma, verificar_manifiesto_reconocimiento,
)

MANIFIESTO = '''
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
          package="com.cercly.cercly" android:versionCode="29" android:versionName="1.0.2">
  <uses-permission android:name="com.android.vending.BILLING" />
  <application android:usesCleartextTraffic="false" android:allowBackup="false">
    <meta-data android:name="flutterEmbedding" android:value="2" />
    <meta-data android:name="com.google.android.play.billingclient.version" android:value="9.1.0" />
    <activity android:name="com.cercly.cercly.billing.BillingRecognitionActivity" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
      </intent-filter>
    </activity>
  </application>
</manifest>'''
DEX = b'Lcom/android/billingclient/api/BillingClient; Lcom/cercly/cercly/billing/BillingRecognitionActivity;'


class ValidarReconocimiento(unittest.TestCase):
    def test_manifiesto_aprueba_solo_paquete_version_y_actividad_esperados(self):
        verificar_manifiesto_reconocimiento(ET.fromstring(MANIFIESTO))
        for original, nuevo in (
            ('package="com.cercly.cercly"', 'package="org.example"'),
            ('versionCode="29"', 'versionCode="28"'),
            ('BillingRecognitionActivity', 'MainActivity'),
            ('9.1.0', '9.0.0'),
        ):
            with self.subTest(nuevo=nuevo), self.assertRaises(ValueError):
                verificar_manifiesto_reconocimiento(ET.fromstring(MANIFIESTO.replace(original, nuevo)))

    def test_internet_tls_inseguro_y_servicios_se_rechazan(self):
        manifiesto = ET.fromstring(MANIFIESTO)
        permiso = ET.SubElement(manifiesto, 'uses-permission')
        permiso.set(ANDROID + 'name', 'android.permission.INTERNET')
        with self.assertRaisesRegex(ValueError, 'único permiso'):
            verificar_manifiesto_reconocimiento(manifiesto)
        manifiesto.remove(permiso)
        app = manifiesto.find('application')
        app.set(ANDROID + 'networkSecurityConfig', '@xml/tls_inseguro')
        with self.assertRaisesRegex(ValueError, 'red o release'):
            verificar_manifiesto_reconocimiento(manifiesto)
        del app.attrib[ANDROID + 'networkSecurityConfig']
        ET.SubElement(app, 'receiver')
        with self.assertRaisesRegex(ValueError, 'Componentes adicionales'):
            verificar_manifiesto_reconocimiento(manifiesto)

    def test_sdk_entorno_secreto_y_puente_de_compra(self):
        casos = (
            (DEX, None),
            (b'Lcom/cercly/cercly/billing/BillingRecognitionActivity;', 'Falta BillingClient'),
            (DEX + b' aimubazregckmjchnszf', 'Entorno'),
            (DEX + b' sb_secret_credencial_sintetica', 'Entorno'),
            (DEX + b' Lcom/cercly/cercly/billing/BillingQaBridge;', 'Entorno'),
        )
        with TemporaryDirectory() as carpeta:
            zip_path = Path(carpeta) / 'fixture.zip'
            for contenido, error in casos:
                with self.subTest(error=error):
                    with ZipFile(zip_path, 'w') as zip_file:
                        zip_file.writestr('base/dex/classes.dex', contenido)
                    if error:
                        with self.assertRaisesRegex(ValueError, error):
                            verificar_contenido(zip_path)
                    else:
                        verificar_contenido(zip_path)

    def test_firma_valida_de_otro_certificado_es_rechazada(self):
        with TemporaryDirectory() as carpeta:
            ruta = Path(carpeta)
            jar = ruta / 'fixture.jar'
            key = ruta / 'fixture.p12'
            with ZipFile(jar, 'w') as zip_file:
                zip_file.writestr('fixture.txt', 'Contenido sintético')
            with self.assertRaises(ValueError):
                verificar_firma(jar)
            clave = 'solo-pruebas-locales'
            subprocess.run(['keytool', '-genkeypair', '-alias', 'fixture', '-keyalg', 'RSA', '-dname',
                            'CN=QA sintético', '-keystore', str(key), '-storepass', clave],
                           capture_output=True, check=True)
            subprocess.run(['jarsigner', '-keystore', str(key), '-storepass', clave, str(jar), 'fixture'],
                           capture_output=True, check=True)
            with self.assertRaisesRegex(ValueError, 'no autorizado'):
                verificar_firma(jar)


if __name__ == '__main__':
    unittest.main()
