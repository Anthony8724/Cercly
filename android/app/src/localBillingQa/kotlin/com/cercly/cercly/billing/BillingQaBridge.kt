package com.cercly.cercly.billing

import android.app.Activity
import com.cercly.cercly.BuildConfig
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Biblioteca aislada. La entrega de este bloque no establece conexiones con Play. */
internal class BillingQaBridge {
    private companion object {
        const val CONEXION_OFICIAL_APROBADA = false
        const val CONEXION_USB_APROBADA = false
        const val PAQUETE = "com.cercly.cercly"
        const val OPCION_LICENCIA = "cercly-licencia"
        val PRODUCTOS = setOf("cercly_impulso_8d", "cercly_estandar_30d", "cercly_premium_30d")
        val VINCULO = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
    }

    private var client: BillingClient? = null
    private var conectando = false
    @Volatile private var generacionFlujo = 0L
    private var canal: MethodChannel? = null
    private var eventos: EventChannel? = null
    private var sink: EventChannel.EventSink? = null

    fun connect(activity: Activity, messenger: BinaryMessenger) {
        val autorizado = activity.packageName == PAQUETE &&
            ((BuildConfig.BILLING_LICENSE_QA && CONEXION_OFICIAL_APROBADA) ||
                (BuildConfig.BILLING_USB_QA && CONEXION_USB_APROBADA))
        eventos = EventChannel(messenger, "cercly/billing/eventos").also {
            it.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, stream: EventChannel.EventSink) { sink = stream }
                override fun onCancel(arguments: Any?) { sink = null }
            })
        }
        canal = MethodChannel(messenger, "cercly/billing/qa").also { canal ->
            canal.setMethodCallHandler { call, result ->
                if (call.method == "disponible") {
                    result.success(autorizado)
                    return@setMethodCallHandler
                }
                if (call.method == "invalidar") {
                    generacionFlujo++
                    result.success(null)
                    return@setMethodCallHandler
                }
                if (!autorizado) {
                    result.error("play_deshabilitado", null, null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "productos" -> {
                        val productos = call.argument<List<String>>("productos").orEmpty().distinct()
                        if (productos.isEmpty() || productos.any { it !in PRODUCTOS }) {
                            result.error("producto_invalido", null, null)
                        } else conCliente(activity, result) { billing ->
                            consultar(billing, productos) { estado, ofertas ->
                                result.success(mapOf("estado" to estado, "ofertas" to ofertas.map { (detalle, oferta) ->
                                    mapOf("producto" to detalle.productId, "precio" to oferta.formattedPrice,
                                        "opcion" to oferta.offerToken)
                                }))
                            }
                        }
                    }
                    "comprar" -> {
                        val generacion = ++generacionFlujo
                        val producto = call.argument<String>("producto")
                        val opcion = call.argument<String>("opcion")
                        val precio = call.argument<String>("precio")
                        val cuenta = call.argument<String>("cuenta")
                        val contexto = call.argument<String>("contexto")
                        if (producto == null || producto !in PRODUCTOS || opcion.isNullOrBlank() ||
                            precio.isNullOrBlank() || cuenta == null || !VINCULO.matches(cuenta) ||
                            contexto == null || !VINCULO.matches(contexto)) {
                            result.error("intencion_invalida", null, null)
                        } else conCliente(activity, result) { billing ->
                            consultar(billing, listOf(producto)) { estado, ofertas ->
                                val seleccion = ofertas.singleOrNull { (detalle, oferta) ->
                                    detalle.productId == producto && oferta.offerToken == opcion &&
                                        oferta.formattedPrice == precio
                                }
                                if (estado != "ok" || seleccion == null) {
                                    result.success(if (estado == "ok") "precio_cambio" else estado)
                                } else activity.runOnUiThread {
                                    if (generacion != generacionFlujo || activity.isFinishing || activity.isDestroyed) {
                                        result.success("sesion_cambio")
                                        return@runOnUiThread
                                    }
                                    val params = BillingFlowParams.ProductDetailsParams.newBuilder()
                                        .setProductDetails(seleccion.first)
                                        .setOfferToken(opcion).build()
                                    val flujo = BillingFlowParams.newBuilder()
                                        .setProductDetailsParamsList(listOf(params))
                                        .setObfuscatedAccountId(cuenta).setObfuscatedProfileId(contexto).build()
                                    result.success(estado(billing.launchBillingFlow(activity, flujo)))
                                }
                            }
                        }
                    }
                    "recuperar" -> conCliente(activity, result) { billing ->
                        billing.queryPurchasesAsync(
                            QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.INAPP).build()
                        ) { respuesta, compras ->
                            result.success(mapOf("estado" to estado(respuesta), "compras" to compras.mapNotNull(::compra)))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun conCliente(activity: Activity, result: MethodChannel.Result, operacion: (BillingClient) -> Unit) {
        val activo = client
        if (activo != null) {
            if (conectando) result.error("conexion_play_pendiente", null, null)
            else operacion(activo)
            return
        }
        val nuevo = BillingClient.newBuilder(activity.applicationContext)
            .setListener { respuesta, compras ->
                val evento = mapOf("estado" to estado(respuesta), "compras" to compras.orEmpty().mapNotNull(::compra))
                activity.runOnUiThread { sink?.success(evento) }
            }
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection().build()
        client = nuevo
        conectando = true
        nuevo.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(respuesta: BillingResult) {
                if (client !== nuevo) return
                conectando = false
                if (respuesta.responseCode == BillingClient.BillingResponseCode.OK) operacion(nuevo)
                else {
                    client = null
                    nuevo.endConnection()
                    result.error(estado(respuesta), null, null)
                }
            }
            override fun onBillingServiceDisconnected() { /* BillingClient reconecta en la próxima operación. */ }
        })
    }

    private fun consultar(
        billing: BillingClient, productos: List<String>,
        respuesta: (String, List<Pair<ProductDetails, ProductDetails.OneTimePurchaseOfferDetails>>) -> Unit,
    ) {
        val params = QueryProductDetailsParams.newBuilder().setProductList(productos.map {
            QueryProductDetailsParams.Product.newBuilder().setProductId(it)
                .setProductType(BillingClient.ProductType.INAPP).build()
        }).build()
        billing.queryProductDetailsAsync(params) { resultado, datos ->
            respuesta(estado(resultado), datos.productDetailsList.mapNotNull { detalle ->
                val oferta = detalle.oneTimePurchaseOfferDetailsList.orEmpty().singleOrNull {
                    it.purchaseOptionId == OPCION_LICENCIA && it.offerId == null &&
                        it.rentalDetails == null && it.preorderDetails == null
                }
                if (oferta == null) null else detalle to oferta
            })
        }
    }

    private fun compra(p: Purchase): Map<String, String>? {
        val producto = p.products.singleOrNull()?.takeIf { it in PRODUCTOS } ?: return null
        val cuenta = p.accountIdentifiers?.obfuscatedAccountId ?: return null
        val contexto = p.accountIdentifiers?.obfuscatedProfileId ?: return null
        val estado = when (p.purchaseState) {
            Purchase.PurchaseState.PURCHASED -> "recibida"
            Purchase.PurchaseState.PENDING -> "pendiente"
            else -> return null
        }
        if (p.quantity != 1 || !VINCULO.matches(cuenta) || !VINCULO.matches(contexto) ||
            p.purchaseToken.length !in 1..2048) return null
        return mapOf("producto" to producto, "cuenta" to cuenta, "contexto" to contexto,
            "estado" to estado, "token" to p.purchaseToken)
    }

    private fun estado(resultado: BillingResult): String = when (resultado.responseCode) {
        BillingClient.BillingResponseCode.OK -> "ok"
        BillingClient.BillingResponseCode.USER_CANCELED -> "cancelada"
        BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> "recuperacion_requerida"
        BillingClient.BillingResponseCode.ITEM_UNAVAILABLE -> "producto_no_disponible"
        else -> "play_no_disponible"
    }

    fun close() {
        generacionFlujo++
        canal?.setMethodCallHandler(null)
        eventos?.setStreamHandler(null)
        canal = null
        eventos = null
        sink = null
        client?.endConnection()
        client = null
        conectando = false
    }
}
