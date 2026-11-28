#!/usr/bin/env python3
"""Comprueba los perfiles con parámetros sintéticos. Nunca empaqueta ni firma."""

import argparse
import base64
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

RAIZ = Path(__file__).resolve().parents[1]
ANDROID = "{http://schemas.android.com/apk/res/android}"
REF = "abcdefghijklmnopqrst"
LICENCIA = {
    "CERCLY_ANDROID_BILLING_LICENSE_QA": "true",
    "CERCLY_ANDROID_BILLING_LICENSE_PROJECT_REF": REF,
    "CERCLY_ANDROID_BILLING_LICENSE_VERSION_CODE": "29",
    "SUPABASE_URL": f"https://{REF}.supabase.co",
    "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_sintetica",
}
USB = {
    "CERCLY_ANDROID_BILLING_USB_QA": "true",
    "CERCLY_BILLING_USB_CA_DER_BASE64": "A" * 600,
    "SUPABASE_URL": "https://127.0.0.1:9443",
    "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_sintetica",
}
LOCAL = {
    "CERCLY_ANDROID_LOCAL_QA": "true",
    "CERCLY_ANDROID_BILLING_QA": "true",
    "SUPABASE_URL": "http://127.0.0.1:54321",
    "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_sintetica",
}

# Ajusta únicamente el valor que Flutter leería de local.properties. El alias
# release invoca solo el análisis del manifiesto, sin necesitar el keystore.
INIT = """
gradle.beforeProject { proyecto ->
    if (proyecto.path != ':app') return
    proyecto.plugins.withId('dev.flutter.flutter-gradle-plugin') {
        proyecto.extensions.getByName('flutter').flutterVersionCode =
            proyecto.findProperty('cerclyVersionPrueba')
    }
    proyecto.tasks.register('metadataDeLicencia') {
        dependsOn('processReleaseMainManifest')
    }
}
"""


def verificar_manifiesto(xml, perfil):
    manifiesto = ET.fromstring(xml)
    aplicacion = manifiesto.find("application")
    permisos = {p.get(ANDROID + "name") for p in manifiesto.findall("uses-permission")}
    metadatos = {
        x.get(ANDROID + "name"): x.get(ANDROID + "value")
        for x in aplicacion.findall("meta-data")
    }
    assert ("com.android.vending.BILLING" in permisos) == (perfil != "normal")
    assert metadatos.get("com.google.android.play.billingclient.version") == (
        None if perfil == "normal" else "9.1.0"
    )
    paquete = "com.cercly.cercly.localqa" if perfil == "local" else "com.cercly.cercly"
    assert manifiesto.get("package") == paquete
    if perfil.startswith("licencia-") or perfil == "usb-debug":
        assert manifiesto.get(ANDROID + "versionCode") == "29"
        assert aplicacion.get(ANDROID + "usesCleartextTraffic") == "false"
        assert aplicacion.get(ANDROID + "allowBackup") == "false"
        assert ("com.cercly.cercly.billingusbqa" if perfil == "usb-debug" else "com.cercly.cercly.billingqa") in xml
        assert "android.permission.ACCESS_BACKGROUND_LOCATION" not in permisos
        for nombre in ("ProductionGeofenceReceiver", "ProductionGeofenceRestoreReceiver"):
            receptor = next(
                x for x in aplicacion.findall("receiver") if x.get(ANDROID + "name").endswith(nombre)
            )
            assert receptor.get(ANDROID + "enabled") == "false"
        assert not any(nombre in xml for nombre in (
            "FirebaseInitProvider", "FlutterFirebaseMessagingInitProvider",
            "FlutterFirebaseMessagingReceiver", "FirebaseInstanceIdReceiver",
            "FirebaseMessagingService",
        ))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidencia", type=Path, help="directorio nuevo para manifiestos y logs")
    args = parser.parse_args()
    evidencia = args.evidencia.resolve()
    evidencia.mkdir()
    init = evidencia / "gradle.init.gradle"
    init.write_text(INIT, encoding="utf-8")

    def caso(nombre, parametros, tareas, *, tipo=None, version=29, rechazo=None):
        valores = parametros.items() if isinstance(parametros, dict) else parametros
        codificados = [base64.b64encode(f"{k}={v}".encode()).decode() for k, v in valores]
        log = evidencia / f"{nombre}.log"
        comando = [
            "./gradlew", "--offline", "--console=plain", "--init-script", str(init),
            f"-PcerclyVersionPrueba={version}", "-Pdart-defines=" + ",".join(codificados), *tareas,
        ]
        with log.open("w", encoding="utf-8") as salida:
            resultado = subprocess.run(comando, cwd=RAIZ / "android", stdout=salida,
                                       stderr=subprocess.STDOUT, timeout=180, check=False)
        if rechazo is None:
            assert resultado.returncode == 0, log
        else:
            assert resultado.returncode != 0 and rechazo in log.read_text(encoding="utf-8"), log
        if tipo:
            ruta = (RAIZ / "build/app/intermediates/merged_manifest" / tipo
                    / f"process{tipo.title()}MainManifest/AndroidManifest.xml")
            xml = ruta.read_text(encoding="utf-8")
            (evidencia / f"{nombre}.xml").write_text(xml, encoding="utf-8")
            verificar_manifiesto(xml, nombre)
        print("PASS", nombre, flush=True)

    fusion_debug = [":app:processDebugMainManifest"]
    caso("licencia-debug", LICENCIA, fusion_debug + [":app:testDebugUnitTest", "--rerun"],
         tipo="debug")
    caso("licencia-release", LICENCIA | {"CERCLY_ANDROID_BILLING_LICENSE_RELEASE": "true"},
         [":app:metadataDeLicencia"], tipo="release")
    caso("usb-debug", USB, fusion_debug + [":app:testDebugUnitTest", "--rerun"], tipo="debug")
    caso("local", LOCAL, fusion_debug, tipo="debug")
    caso("normal", {}, fusion_debug, tipo="debug")
    usb_invalido = "Billing USB QA requiere su origen HTTPS local"
    caso("usb-staging", USB | {"SUPABASE_URL": "https://dlajxviqhkdcqnmczhvr.supabase.co"},
         [":app:tasks"], rechazo=usb_invalido)
    caso("usb-http", USB | {"SUPABASE_URL": "http://127.0.0.1:9443"},
         [":app:tasks"], rechazo=usb_invalido)
    caso("usb-sin-ca", USB | {"CERCLY_BILLING_USB_CA_DER_BASE64": ""},
         [":app:tasks"], rechazo=usb_invalido)
    caso("usb-mezclado", USB | {"CERCLY_ANDROID_LOCAL_QA": "true"},
         [":app:tasks"], rechazo=usb_invalido)
    entorno = "Billing de licencia requiere un proyecto Supabase dedicado"
    tareas = [":app:tasks"]
    for ref, nombre in (("aimubazregckmjchnszf", "produccion"), ("dlajxviqhkdcqnmczhvr", "staging")):
        caso(nombre, LICENCIA | {"CERCLY_ANDROID_BILLING_LICENSE_PROJECT_REF": ref,
             "SUPABASE_URL": f"https://{ref}.supabase.co"}, tareas, rechazo=entorno)
    caso("url-duplicada", [*LICENCIA.items(), ("SUPABASE_URL", LOCAL["SUPABASE_URL"])],
         tareas, rechazo=entorno)
    caso("bandera-duplicada", [*LICENCIA.items(), ("CERCLY_ANDROID_BILLING_LICENSE_QA", "false")],
         tareas, rechazo=entorno)
    caso("simulador", LICENCIA | {"CERCLY_OWNER_LOCAL_SIMULATION": "true"}, tareas, rechazo=entorno)
    caso("version-incompatible", LICENCIA, tareas, version=28, rechazo="Indica el mismo código reservado")
    caso("release-sin-perfil", {"CERCLY_ANDROID_BILLING_LICENSE_RELEASE": "true"}, tareas,
         rechazo="La variante release de licencia requiere el perfil")


if __name__ == "__main__":
    main()
