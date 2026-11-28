#!/usr/bin/env python3
"""Comprueba los perfiles con parámetros sintéticos. Nunca empaqueta ni firma."""

import argparse
import base64
import re
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET
from zipfile import ZipFile

from qa.validar_aab_recognition import verificar_contenido, verificar_manifiesto_reconocimiento

RAIZ = Path(__file__).resolve().parents[1]
ANDROID = "{http://schemas.android.com/apk/res/android}"
REF = "abcdefghijklmnopqrst"
RECONOCIMIENTO = {
    "CERCLY_ANDROID_BILLING_RECOGNITION": "true",
    "FLUTTER_VERSION": "3.47.5",
    "FLUTTER_CHANNEL": "stable",
    "FLUTTER_GIT_URL": "https://github.com/flutter/flutter.git",
    "FLUTTER_FRAMEWORK_REVISION": "6a19cca564",
    "FLUTTER_ENGINE_REVISION": "af7e796e16",
    "FLUTTER_DART_VERSION": "3.13.4",
}
FUNCIONAL = {
    **{k: v for k, v in RECONOCIMIENTO.items() if k.startswith("FLUTTER_")},
    "CERCLY_ANDROID_BILLING_FUNCTIONAL": "true",
    "SUPABASE_URL": "https://aimubazregckmjchnszf.supabase.co",
    "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_sintetica",
    "FLUTTER_BUILD_NAME": "1.0.3",
    "FLUTTER_BUILD_NUMBER": "30",
}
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
        proyecto.extensions.getByName('flutter').flutterVersionName =
            proyecto.findProperty('cerclyNombrePrueba')
    }
    proyecto.tasks.register('metadataDeLicencia') {
        dependsOn('processReleaseMainManifest')
    }
    proyecto.tasks.register('pruebasBillingFuncional') {
        dependsOn('processReleaseMainManifest', 'minifyReleaseWithR8')
        doLast {
            def billing = proyecto.configurations.releaseRuntimeClasspath.incoming.resolutionResult.allComponents.find {
                it.moduleVersion?.group == 'com.android.billingclient' && it.moduleVersion?.name == 'billing'
            }
            assert billing?.moduleVersion?.version == '9.1.0'
            println 'Billing SDK resuelto: ' + billing.moduleVersion
        }
    }
    proyecto.tasks.register('pruebasReconocimiento') {
        dependsOn('processReleaseMainManifest', 'testReleaseUnitTest', 'minifyReleaseWithR8')
        doLast {
            def billing = proyecto.configurations.releaseRuntimeClasspath.incoming.resolutionResult.allComponents.find {
                it.moduleVersion?.group == 'com.android.billingclient' && it.moduleVersion?.name == 'billing'
            }
            assert billing?.moduleVersion?.version == '9.1.0'
            println 'Billing SDK resuelto: ' + billing.moduleVersion
        }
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
    if perfil == "funcional":
        assert manifiesto.get(ANDROID + "versionCode") == "30"
        assert manifiesto.get(ANDROID + "versionName") == "1.0.3"
        assert aplicacion.get(ANDROID + "debuggable", "false") == "false"
        assert aplicacion.get(ANDROID + "usesCleartextTraffic") == "false"
        assert aplicacion.get(ANDROID + "allowBackup") == "false"
        assert "android.permission.INTERNET" in permisos
        assert "android.permission.ACCESS_BACKGROUND_LOCATION" not in permisos
        actividad = next(x for x in aplicacion.findall("activity")
                         if x.get(ANDROID + "name").endswith(".MainActivity"))
        assert any(x.get(ANDROID + "scheme") == "com.cercly.cercly" and
                   x.get(ANDROID + "host") == "auth-callback"
                   for x in actividad.findall("intent-filter/data"))
        assert all(r.get(ANDROID + "enabled") == "false" for r in aplicacion.findall("receiver")
                   if ".proximity.ProductionGeofence" in r.get(ANDROID + "name", ""))
        assert not any(nombre in xml for nombre in ("FirebaseInitProvider", "FirebaseMessagingReceiver",
            "FirebaseInstanceIdReceiver", "FirebaseMessagingService", "BillingRecognitionActivity"))
    if perfil == "reconocimiento":
        verificar_manifiesto_reconocimiento(manifiesto)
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
    parser.add_argument("--integracion-103", action="store_true", help="release oficial y permisos")
    parser.add_argument("--solo-funcional", action="store_true", help="pruebas del candidato 1.0.3")
    args = parser.parse_args()
    evidencia = args.evidencia.resolve()
    evidencia.mkdir()
    init = evidencia / "gradle.init.gradle"
    init.write_text(INIT, encoding="utf-8")

    def caso(nombre, parametros, tareas, *, tipo=None, version=29, version_name="1.0.2",
             target=None, rechazo=None):
        valores = parametros.items() if isinstance(parametros, dict) else parametros
        codificados = [base64.b64encode(f"{k}={v}".encode()).decode() for k, v in valores]
        log = evidencia / f"{nombre}.log"
        comando = [
            "./gradlew", "--offline", "--console=plain", "--init-script", str(init),
            f"-PcerclyVersionPrueba={version}", f"-PcerclyNombrePrueba={version_name}",
            "-Pdart-defines=" + ",".join(codificados), *tareas,
        ]
        if target is not None:
            comando.append(f"-Ptarget={target}")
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

    def funcional(nombre, parametros=FUNCIONAL, tareas=(":app:tasks",), **opciones):
        version = opciones.pop("version", 30)
        target = opciones.pop("target", "lib/main.dart")
        caso(nombre, parametros, tareas, version=version, version_name="1.0.3", target=target, **opciones)

    if args.integracion_103:
        integrado = {k: v for k, v in FUNCIONAL.items() if k != "CERCLY_ANDROID_BILLING_FUNCTIONAL"}
        integrado.update(CERCLY_ANDROID_RELEASE_103="true", CERCLY_103_GEOFENCING="true")
        funcional("integracion-103", integrado, tareas=(":app:pruebasBillingFuncional",), tipo="release")
        manifiesto = ET.parse(evidencia / "integracion-103.xml").getroot()
        app = manifiesto.find("application")
        permisos = {p.get(ANDROID + "name") for p in manifiesto.findall("uses-permission")}
        assert "android.permission.ACCESS_BACKGROUND_LOCATION" in permisos
        assert not app.findall("service[@" + ANDROID + "foregroundServiceType='location']")
        assert app.get(ANDROID + "usesCleartextTraffic") == "false"
        assert manifiesto.get(ANDROID + "versionCode") == "30" and manifiesto.get(ANDROID + "versionName") == "1.0.3"
        assert any(r.get(ANDROID + "enabled") == "true" and r.get(ANDROID + "exported") == "false"
                   for r in app.findall("receiver") if r.get(ANDROID + "name", "").endswith("ProductionGeofenceReceiver"))
        assert any(p.get(ANDROID + "name", "").endswith("FirebaseInitProvider") for p in app.findall("provider"))
        assert any(p.get(ANDROID + "name") == "firebase_messaging_auto_init_enabled" and p.get(ANDROID + "value") == "false"
                   for p in app.findall("meta-data"))
        assert "Billing SDK resuelto: com.android.billingclient:billing:9.1.0" in (evidencia / "integracion-103.log").read_text()
        dex = [p.read_bytes() for p in (RAIZ / "build/app/intermediates/dex/release/minifyReleaseWithR8").glob("**/*.dex")]
        assert any(b"cercly/billing/qa" in x and b"play_deshabilitado" in x for x in dex)
        nativo = (RAIZ / "build/app/generated/source/buildConfig/release/com/cercly/cercly/BuildConfig.java").read_text()
        assert 'PROXIMITY_RELEASE_103 = true' in nativo
        assert 'PROXIMITY_URL = "' + integrado["SUPABASE_URL"] + '"' in nativo
        assert 'PROXIMITY_KEY = "' + integrado["SUPABASE_PUBLISHABLE_KEY"] + '"' in nativo
        print("PASS integracion-103-manifiesto-y-binarios", flush=True)
        funcional("integracion-103-sin-geofencing", integrado | {"CERCLY_103_GEOFENCING": "false"},
                  tareas=(":app:metadataDeLicencia",), tipo="release")
        manifiesto = ET.parse(evidencia / "integracion-103-sin-geofencing.xml").getroot()
        assert "android.permission.ACCESS_BACKGROUND_LOCATION" not in {p.get(ANDROID + "name") for p in manifiesto.findall("uses-permission")}
        for clave in ("CERCLY_DIFUSION_PATROCINADA", "CERCLY_ANDROID_BILLING_LICENSE_QA", "CERCLY_ANDROID_BILLING_FUNCTIONAL", "CERCLY_STAGING"):
            funcional("integracion-103-" + clave.lower(), integrado | {clave: "true"},
                      rechazo="Billing funcional requiere solo la configuración pública de Alpha")
        return

    funcional("funcional", tareas=(":app:pruebasBillingFuncional",), tipo="release")
    assert "Billing SDK resuelto: com.android.billingclient:billing:9.1.0" in (
        evidencia / "funcional.log").read_text()
    dex = [p.read_bytes() for p in (RAIZ / "build/app/intermediates/dex/release/minifyReleaseWithR8").glob("**/*.dex")]
    assert any(b"Lcom/android/billingclient/api/BillingClient;" in x for x in dex)
    assert any(b"Lcom/cercly/cercly/MainActivity;" in x for x in dex)
    assert all(b"cercly/billing/qa" not in x and b"cercly/billing/eventos" not in x for x in dex)
    aot_funcional = list((RAIZ / "build/app/intermediates/flutter/release").glob("*/app.so"))
    assert aot_funcional, "No se produjo Flutter AOT para el candidato funcional"
    for archivo in aot_funcional:
        binario = archivo.read_bytes()
        assert b"https://aimubazregckmjchnszf.supabase.co" in binario
        assert not re.search(rb"sb_secret_[A-Za-z0-9_-]{16,}", binario)
        for valor in (b"androidpublisher.googleapis.com", b"monetizacion_play_preparar",
                      b"difusion_solicitar", b"patrocinio_catalogo", b"proximidad_configurar_radar"):
            assert valor not in binario, (archivo, valor)
    print("PASS funcional-binarios", flush=True)
    bloqueo = "Billing funcional requiere solo la configuración pública de Alpha"
    for nombre, clave, valor in (
        ("staging", "SUPABASE_URL", "https://dlajxviqhkdcqnmczhvr.supabase.co"),
        ("http", "SUPABASE_URL", "http://aimubazregckmjchnszf.supabase.co"),
        ("servidor", "SUPABASE_SERVICE_ROLE_KEY", "sintetica"),
        ("licencia", "CERCLY_ANDROID_BILLING_LICENSE_QA", "true"),
        ("reconocimiento", "CERCLY_ANDROID_BILLING_RECOGNITION", "true"),
        ("usb", "CERCLY_ANDROID_BILLING_USB_QA", "true"),
        ("publicidad", "CERCLY_DIFUSION_PATROCINADA", "true"),
        ("geofencing", "CERCLY_PRIVATE_PROXIMITY", "true"),
        ("ruta-clave", "ORS_API_KEY", "sintetica"),
    ):
        funcional(f"funcional-{nombre}", FUNCIONAL | {clave: valor}, rechazo=bloqueo)
    funcional("funcional-version", version=29, rechazo="requiere la versión provisional 1.0.3 (30)")
    funcional("funcional-otro-target", target="lib/billing_recognition.dart", rechazo="requiere --target=lib/main.dart")
    funcional("funcional-debug", tareas=(":app:processDebugMainManifest",), rechazo="processDebugMainManifest' not found")
    if not (RAIZ / "android/key.properties").is_file():
        funcional("funcional-sin-firma", tareas=(":app:verificarFirmaBillingFuncional",),
                  rechazo="requiere el certificado de carga Cercly Upload autorizado")
    if args.solo_funcional:
        return

    target = "lib/billing_recognition.dart"
    caso("reconocimiento", RECONOCIMIENTO, [":app:pruebasReconocimiento"], tipo="release", target=target)
    assert "Billing SDK resuelto: com.android.billingclient:billing:9.1.0" in (
        evidencia / "reconocimiento.log").read_text()
    dex = list((RAIZ / "build/app/intermediates/dex/release/minifyReleaseWithR8").glob("**/*.dex"))
    aot = list((RAIZ / "build/app/intermediates/flutter/release").glob("*/app.so"))
    assert dex and aot, "Faltan el DEX de R8 o la compilación Flutter AOT de reconocimiento"
    # Evalúa los binarios reales antes del empaquetado, mediante un ZIP de diagnóstico.
    preempaque = evidencia / "reconocimiento-binarios.zip"
    with ZipFile(preempaque, "w") as archivo:
        for ruta in dex:
            archivo.write(ruta, "base/dex/" + ruta.name)
        for ruta in aot:
            archivo.write(ruta, f"base/lib/{ruta.parent.name}/libapp.so")
    verificar_contenido(preempaque)
    print(f"PASS reconocimiento-binarios ({len(dex)} DEX, {len(aot)} Flutter AOT)", flush=True)
    restringido = "Reconocimiento Billing admite una sola bandera"
    for clave, valor, nombre in (
        ("SUPABASE_URL", "https://aimubazregckmjchnszf.supabase.co", "produccion"),
        ("SUPABASE_URL", "https://dlajxviqhkdcqnmczhvr.supabase.co", "staging"),
        ("SUPABASE_URL", "http://127.0.0.1:9443", "http"),
        ("SUPABASE_PUBLISHABLE_KEY", "sb_publishable_sintetica", "credencial"),
        ("CERCLY_ANDROID_BILLING_USB_QA", "true", "usb"),
        ("CERCLY_ANDROID_BILLING_LICENSE_QA", "true", "licencia"),
        ("CERCLY_DIFUSION_PATROCINADA", "true", "publicidad"),
        ("CERCLY_PRIVATE_PROXIMITY", "true", "geofencing"),
        ("FLUTTER_GIT_URL", "https://externo.invalid/git", "metadata-insegura"),
    ):
        caso(f"reconocimiento-{nombre}", RECONOCIMIENTO | {clave: valor}, [":app:tasks"],
             target=target, rechazo=restringido)
    caso("reconocimiento-duplicado", [*RECONOCIMIENTO.items(), *RECONOCIMIENTO.items()], [":app:tasks"],
         target=target, rechazo=restringido)
    caso("reconocimiento-target", RECONOCIMIENTO, [":app:tasks"], target="lib/main.dart",
         rechazo="requiere --target=lib/billing_recognition.dart")
    caso("reconocimiento-version", RECONOCIMIENTO, [":app:tasks"], target=target, version=28,
         rechazo="requiere la versión provisional 1.0.2 (29)")
    caso("reconocimiento-nombre", RECONOCIMIENTO, [":app:tasks"], target=target, version_name="1.0.1",
         rechazo="requiere la versión provisional 1.0.2 (29)")
    caso("reconocimiento-debug", RECONOCIMIENTO, [":app:processDebugMainManifest"], target=target,
         rechazo="processDebugMainManifest' not found")
    if not (RAIZ / "android/key.properties").is_file():
        caso("reconocimiento-sin-firma", RECONOCIMIENTO, [":app:verificarFirmaReconocimiento"], target=target,
             rechazo="requiere el certificado de carga Cercly Upload autorizado")
        # El almacen y la contraseña de esta prueba son sintéticos. El archivo real nunca se reemplaza.
        clave = "solo-pruebas-locales"
        almacen = evidencia / "firmante-ajeno.p12"
        subprocess.run(["keytool", "-genkeypair", "-alias", "fixture", "-keyalg", "RSA", "-dname",
                        "CN=QA sintetico", "-keystore", str(almacen), "-storepass", clave],
                       check=True, capture_output=True)
        propiedades = RAIZ / "android/key.properties"
        try:
            with propiedades.open("x", encoding="utf-8") as fichero:
                fichero.write(f"storeFile={almacen}\nstorePassword={clave}\nkeyAlias=fixture\nkeyPassword={clave}\n")
        except FileExistsError:
            raise RuntimeError("Apareció una configuración de firma; se conservó intacta.") from None
        try:
            caso("reconocimiento-firma-ajena", RECONOCIMIENTO, [":app:verificarFirmaReconocimiento"],
                 target=target, rechazo="requiere el certificado de carga Cercly Upload autorizado")
        finally:
            propiedades.unlink()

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
