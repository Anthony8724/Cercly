package com.cercly.cercly.billing

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger

/** La variante pública carece de canal y de dependencia Billing. */
@Suppress("UNUSED_PARAMETER")
internal class BillingQaBridge {
    fun connect(activity: Activity, messenger: BinaryMessenger) = Unit
    fun close() = Unit
}
