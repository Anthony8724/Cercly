package com.cercly.cercly

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.cercly.cercly.billing.BillingQaBridge
import com.cercly.cercly.proximity.ProductionGeofencing as Engine

class MainActivity : FlutterActivity() {
    private var pending: Map<String, String>? = null
    private var channel: MethodChannel? = null
    private val billing = BillingQaBridge()
    override fun onCreate(state: android.os.Bundle?) {
        pending = payload(intent)
        super.onCreate(state)
    }
    override fun onResume() { super.onResume(); Engine.reconcile(this) }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        billing.connect(this, engine.dartExecutor.binaryMessenger)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "cercly/production_proximity").also { c ->
            c.setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(Engine.status(this))
                    "setConsent" -> result.success(Engine.consent(this, call.argument<Boolean>("enabled") == true))
                    "accountChanged" -> result.success(Engine.accountChanged(this, call.argument<String>("userId"),
                        call.argument<String>("expectedUserId"), call.argument<String>("expectedSessionId")))
                    "retireLocalSession" -> result.success(Engine.retireLocalSession(this,
                        call.argument<String>("expectedUserId"), call.argument<String>("expectedSessionId")))
                    "setAccessToken" -> result.success(Engine.setAccessToken(this, call.argument<String>("userId") ?: "", call.argument<String>("accessToken") ?: ""))
                    "importHistory" -> result.success(Engine.importHistory(this, call.argument<Map<String, Number>>("last") ?: emptyMap(), call.argument<List<Number>>("recent") ?: emptyList()))
                    "register" -> Engine.register(this, call.argument<String>("zones") ?: "[]") { result.success(it) }
                    "remove" -> { Engine.remove(this); result.success(null) }
                    "requestForegroundPermissions" -> {
                        if (!(BuildConfig.PROXIMITY_LOCAL_QA || BuildConfig.PROXIMITY_RELEASE_103)) {
                            result.success(false)
                        } else {
                            val permissions = if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED)
                                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION)
                            else if (Build.VERSION.SDK_INT >= 33)
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS)
                            else emptyArray()
                            if (permissions.isNotEmpty()) requestPermissions(permissions, 4921)
                            result.success(true)
                        }
                    }
                    "requestBackgroundPermission" -> {
                        val foregroundGranted = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                        when {
                            !(BuildConfig.PROXIMITY_LOCAL_QA || BuildConfig.PROXIMITY_RELEASE_103) || !foregroundGranted -> result.success(false)
                            Build.VERSION.SDK_INT >= 30 -> result.success(openApplicationSettings())
                            Build.VERSION.SDK_INT == 29 -> {
                                requestPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), 4922)
                                result.success(true)
                            }
                            else -> result.success(true)
                        }
                    }
                    "openAppSettings" -> result.success(openApplicationSettings())
                    "consumePendingNotification" -> { result.success(pending); pending = null }
                    else -> result.notImplemented()
                }
            }
        }
    }
    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        billing.close()
        super.cleanUpFlutterEngine(engine)
    }
    private fun openApplicationSettings(): Boolean = try {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        true
    } catch (_: Exception) { false }

    private fun payload(intent: Intent?): Map<String, String>? {
        if (!(BuildConfig.PROXIMITY_LOCAL_QA || BuildConfig.PROXIMITY_RELEASE_103)) return null
        val establishment = intent?.getStringExtra(Engine.EXTRA_ID) ?: return null
        val promotion = intent.getStringExtra(Engine.EXTRA_PROMOTION) ?: return null
        val session = intent.getStringExtra(Engine.EXTRA_SESSION) ?: return null
        intent.removeExtra(Engine.EXTRA_ID)
        intent.removeExtra(Engine.EXTRA_PROMOTION)
        intent.removeExtra(Engine.EXTRA_SESSION)
        return mapOf("promotionId" to promotion, "establishmentId" to establishment, "sessionId" to session)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent); setIntent(intent)
        val notice = payload(intent) ?: return
        if (channel == null) pending = notice else channel?.invokeMethod("notificationOpened", notice)
    }
}
