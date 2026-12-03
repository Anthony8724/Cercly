package com.cercly.cercly.billing

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class BillingRecognitionActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        // El registro automático de plugins de FlutterActivity queda fuera de este perfil.
        MethodChannel(engine.dartExecutor.binaryMessenger, "cercly/billing/qa")
            .setMethodCallHandler { call, result -> responderReconocimiento(call.method, result) }
    }
}

internal fun responderReconocimiento(metodo: String, resultado: MethodChannel.Result) {
    if (metodo == "disponible") {
        resultado.success(false)
    } else {
        resultado.error("play_deshabilitado", null, null)
    }
}
