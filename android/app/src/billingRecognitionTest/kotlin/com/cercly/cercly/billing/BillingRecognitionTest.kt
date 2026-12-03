package com.cercly.cercly.billing

import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Test

class BillingRecognitionTest {
    private class Respuesta : MethodChannel.Result {
        val mensajes = mutableListOf<Any?>()
        override fun success(result: Any?) { mensajes.add(result) }
        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            mensajes.add(errorCode)
        }
        override fun notImplemented() { mensajes.add("sin_implementar") }
    }

    @Test fun disponibilidadSiempreFalsa() {
        val respuesta = Respuesta()
        responderReconocimiento("disponible", respuesta)
        assertEquals(listOf(false), respuesta.mensajes)
    }

    @Test fun operacionesDeCompraYMetodosDesconocidosRechazados() {
        for (metodo in listOf("comprar", "iniciar", "productos", "recuperar", "invalidar", "launchBillingFlow")) {
            val respuesta = Respuesta()
            responderReconocimiento(metodo, respuesta)
            assertEquals(listOf("play_deshabilitado"), respuesta.mensajes)
        }
    }
}
