package com.cercly.cercly.proximity

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.cercly.cercly.BuildConfig
import com.cercly.cercly.MainActivity
import com.cercly.cercly.R
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.*
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.util.concurrent.Executors
import java.util.UUID
import java.util.TimeZone

/** Private Production candidate. No QA entry points, coordinates in logs or continuous GPS. */
object ProductionGeofencing {
    const val EXTRA_ID = "cercly_establishment_id"
    const val EXTRA_PROMOTION = "cercly_promotion_id"
    const val EXTRA_SESSION = "cercly_proximity_session_id"
    const val ACTION = "com.cercly.cercly.PRODUCTION_GEOFENCE"
    private const val CHANNEL = "promociones_cercanas"
    private const val PREFS = "cercly_production_proximity_v1"
    private val executor = Executors.newSingleThreadExecutor()
    // Serializes registration/removal callbacks, including consent revocation while GMS is busy.
    private var registrationBusy = false
    private var generation = 0L
    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun foreground(c: Context) = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private fun granted(c: Context, p: String) = ContextCompat.checkSelfPermission(c, p) == PackageManager.PERMISSION_GRANTED
    private fun now() = System.currentTimeMillis()
    private fun result(c: Context, value: String) {
        prefs(c).edit().putString("result", value).putLong("checkedAt", now()).apply()
    }
    private fun allowed(c: Context): Boolean {
        if (!(BuildConfig.PROXIMITY_LOCAL_QA || BuildConfig.PROXIMITY_RELEASE_103)) return false
        val session = GeofenceSessionStore.load(c) ?: return false
        val gate = foreground(c).getString("flutter.cercly.geofence.authorized_session.v1", null)
        if (!ProximityPolicy.authorizedSession(gate, prefs(c).getString("userId", null), session.sessionId) ||
            session.userId != prefs(c).getString("userId", null)) return false
        val s = status(c)
        return listOf("consent", "foregroundAlerts", "precise", "background", "notifications", "location", "gms")
            .all { s[it] == true }
    }
    fun status(c: Context): Map<String, Any> {
        val p = prefs(c)
        val manager = c.getSystemService(NotificationManager::class.java)
        val channel = if (Build.VERSION.SDK_INT >= 26) manager.getNotificationChannel(CHANNEL) else null
        return mapOf(
            "consent" to p.getBoolean("consent", false),
            "foregroundAlerts" to foreground(c).getBoolean("flutter.cercly.alertas_proximidad.activas.v1", false),
            "precise" to granted(c, Manifest.permission.ACCESS_FINE_LOCATION),
            "background" to (Build.VERSION.SDK_INT < 29 || granted(c, Manifest.permission.ACCESS_BACKGROUND_LOCATION)),
            "notifications" to (NotificationManagerCompat.from(c).areNotificationsEnabled() &&
                (Build.VERSION.SDK_INT < 33 || granted(c, Manifest.permission.POST_NOTIFICATIONS)) &&
                (channel == null || channel.importance != NotificationManager.IMPORTANCE_NONE)),
            "location" to androidx.core.location.LocationManagerCompat.isLocationEnabled(
                c.getSystemService(Context.LOCATION_SERVICE) as LocationManager),
            "gms" to (GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(c) == ConnectionResult.SUCCESS),
            // Acceptance is historical; the GMS API cannot enumerate active registrations.
            "acceptedAt" to p.getLong("acceptedAt", 0),
            "zoneCount" to zones(c).count { it.getLong("expires") > now() },
            "registration" to p.getString("registration", "not_registered").orEmpty(),
            "result" to p.getString("result", "not_checked").orEmpty(),
            "checkedAt" to p.getLong("checkedAt", 0),
            "enterAt" to p.getLong("enterAt", 0), "exitAt" to p.getLong("exitAt", 0),
            "notificationAt" to p.getLong("notificationAt", 0),
        )
    }
    @Synchronized fun consent(c: Context, enabled: Boolean): Boolean {
        if (enabled && !(BuildConfig.PROXIMITY_LOCAL_QA || BuildConfig.PROXIMITY_RELEASE_103)) return false
        val saved = prefs(c).edit().putBoolean("consent", enabled).commit()
        if (!enabled || !saved) {
            val cleared = GeofenceSessionStore.clear(c)
            remove(c)
            return saved && cleared
        }
        return true
    }
    // Do not carry zones, consent or the local ledger over to another account.
    @Synchronized fun accountChanged(c: Context, userId: String?, expectedUserId: String? = null, expectedSessionId: String? = null): Boolean {
        val p = prefs(c)
        val previous = p.getString("userId", null)
        if (userId == null && expectedUserId != null) {
            val current = GeofenceSessionStore.load(c)
            if (!ProximityPolicy.mayRetireExpectedSession(expectedUserId, expectedSessionId, previous, current?.sessionId)) return false
        }
        if (previous == userId && userId != null) return true
        val cleared = GeofenceSessionStore.clear(c)
        remove(c)
        val saved = p.edit().clear().putString("userId", userId).commit()
        return cleared && saved
    }
    /**
     * Native retirement is serialized with publishIfAuthorized (which also
     * synchronizes on this object). After this method acknowledges retirement,
     * an in-flight event cannot post a new notification for the old session.
     *
     * The Flutter preferences gate is written before clearing tokens. A crash
     * halfway through retirement therefore leaves native delivery disabled.
     */
    @Synchronized fun retireLocalSession(
        c: Context,
        expectedUserId: String?,
        expectedSessionId: String?,
    ): Boolean {
        val p = prefs(c)
        val previousUser = p.getString("userId", null)
        val currentSession = GeofenceSessionStore.load(c)
        if (!ProximityPolicy.mayRetireExpectedSession(
                expectedUserId, expectedSessionId, previousUser, currentSession?.sessionId)) return false
        // Same SharedPreferences namespace as GeofenceAuthorizationGate in Dart.
        // Commit synchronously while holding the native notification lock.
        val gateSaved = foreground(c).edit()
            .putString("flutter.cercly.geofence.authorized_session.v1", "")
            .commit()
        if (!gateSaved) return false
        generation++
        val tokenCleared = GeofenceSessionStore.clear(c)
        val consentDisabled = p.edit().putBoolean("consent", false).commit()
        remove(c)
        // Remove an alert which was published just before retirement began.
        NotificationManagerCompat.from(c).cancel(4819)
        return tokenCleared && consentDisabled
    }

    @Synchronized fun setAccessToken(c: Context, userId: String, token: String): Boolean {
        if (!(BuildConfig.PROXIMITY_LOCAL_QA || BuildConfig.PROXIMITY_RELEASE_103) || !prefs(c).getBoolean("consent", false)) return false
        if (prefs(c).getString("userId", null) != userId) return false
        generation++
        return GeofenceSessionStore.save(c, userId, token)
    }
    @Synchronized fun importHistory(c: Context, last: Map<String, Number>, recent: List<Number>): Boolean {
        val p = prefs(c)
        if (p.getBoolean("historyImported", false)) return true
        val e = p.edit()
        last.filterKeys(ProximityPolicy::uuid).forEach { (id, time) -> e.putLong("last_$id", time.toLong()) }
        e.putLong("global", (recent.map { it.toLong() } + last.values.map { it.toLong() }).maxOrNull() ?: 0)
        e.putString("daily", recent.map { it.toLong() }.filter { now() - it < ProximityPolicy.DAY }.joinToString(","))
        return e.putBoolean("historyImported", true).commit()
    }
    private fun legacyCooldown(c: Context, id: String): String? {
        val p = prefs(c)
        val daily = p.getString("daily", "").orEmpty().split(',').mapNotNull { it.toLongOrNull() }
        return ProximityPolicy.cooldown(now(),p.getLong("last_$id",0),p.getLong("global",0),daily)
    }
    private fun pending(c: Context) = PendingIntent.getBroadcast(c, 4917,
        Intent(c, ProductionGeofenceReceiver::class.java).setAction(ACTION),
        PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
    private fun zones(c: Context): List<JSONObject> = try {
        val a = JSONArray(prefs(c).getString("zones", "[]"))
        (0 until a.length()).map { a.getJSONObject(it) }
    } catch (_: Exception) { emptyList() }

    @Synchronized fun remove(c: Context) {
        generation++
        prefs(c).edit().putString("zones", "[]").putLong("acceptedAt", 0)
            .putString("registration", "removal_pending").commit()
        try {
            LocationServices.getGeofencingClient(c).removeGeofences(pending(c)).addOnCompleteListener { task ->
                synchronized(this) {
                    if (zones(c).isEmpty()) prefs(c).edit().putString("registration",
                        if (task.isSuccessful) "removed" else "removal_failed").apply()
                }
            }
        } catch (_: Exception) { prefs(c).edit().putString("registration", "removal_failed").apply() }
    }
    @Synchronized fun register(c: Context, json: String, done: (String) -> Unit) {
        if (registrationBusy) { done("registration_busy"); return }
        if (!allowed(c) || prefs(c).getString("userId", null) == null || !prefs(c).getBoolean("historyImported", false)) { done("authorization_required"); return }
        val items = try {
            val array = JSONArray(json)
            require(array.length() <= ProximityPolicy.MAX_ZONES)
            (0 until array.length()).map { array.getJSONObject(it) }.onEach { z ->
                require(ProximityPolicy.uuid(z.getString("id")) && ProximityPolicy.uuid(z.getString("business")))
                require(z.getString("userId") == prefs(c).getString("userId", null))
                require(ProximityPolicy.positionValid(z.getDouble("lat"), z.getDouble("lon")))
                require(z.getDouble("radius") in 100.0..5000.0)
                require(z.getLong("expires") > now())
                z.put("expires", minOf(z.getLong("expires"), now() + 7 * ProximityPolicy.DAY))
            }.also { require(it.map { z -> z.getString("id") }.distinct().size == it.size) }
        } catch (_: Exception) { done("invalid_zones"); return }
        if (items.isEmpty()) { remove(c); done("no_eligible_zones"); return }

        // Preserve active GMS registrations when the authorized zones
        // have not changed. Renew at least once per day.
        val unchanged = runCatching {
            val stored = zones(c)
            val p = prefs(c)
            val acceptedAt = p.getLong("acceptedAt", 0L)
            val timestamp = now()
            p.getString("registration", "") == "accepted_by_gms" &&
                acceptedAt > timestamp - ProximityPolicy.DAY &&
                acceptedAt <= timestamp &&
                stored.size == items.size &&
                items.all { item ->
                    stored.any { old ->
                        old.getString("id") == item.getString("id") &&
                        old.getString("business") == item.getString("business") &&
                        old.getString("userId") == item.getString("userId") &&
                        old.getDouble("lat") == item.getDouble("lat") &&
                        old.getDouble("lon") == item.getDouble("lon") &&
                        old.getDouble("radius") == item.getDouble("radius") &&
                        old.getLong("expires") > timestamp + ProximityPolicy.DAY &&
                        item.getLong("expires") >= old.getLong("expires")
                    }
                }
        }.getOrDefault(false)

        if (unchanged) {
            done("accepted_by_gms")
            return
        }
        registrationBusy = true
        val revision = ++generation
        val p = prefs(c)
        p.edit().putString("registration", "registration_pending").putLong("acceptedAt", 0).apply()
        val client = LocationServices.getGeofencingClient(c)
        fun finish(value: String) { registrationBusy = false; p.edit().putString("registration", value).apply(); done(value) }
        try {
            client.removeGeofences(pending(c)).addOnCompleteListener { removed ->
                synchronized(this) {
                    if (!removed.isSuccessful) { finish("removal_failed"); return@addOnCompleteListener }
                    p.edit().putString("zones", "[]").commit()
                    if (revision != generation || !allowed(c)) { finish("authorization_changed"); return@addOnCompleteListener }
                    try {
                        val fences = items.map { z -> Geofence.Builder().setRequestId(z.getString("id"))
                            .setCircularRegion(z.getDouble("lat"), z.getDouble("lon"), z.getDouble("radius").toFloat())
                            .setExpirationDuration((z.getLong("expires") - now()).coerceAtLeast(1))
                            .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_EXIT).build() }
                        val request = GeofencingRequest.Builder().setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER)
                            .addGeofences(fences).build()
                        // Save geometry before GMS can deliver an initial transition.
                        if (!p.edit().putString("zones", JSONArray(items).toString()).commit()) { finish("storage_error"); return@addOnCompleteListener }
                        client.addGeofences(request, pending(c)).addOnCompleteListener { added ->
                            synchronized(this) {
                                if (revision != generation || !allowed(c)) { remove(c); finish("authorization_changed") }
                                else if (added.isSuccessful) {
                                    p.edit().putLong("acceptedAt", now()).apply(); finish("accepted_by_gms")
                                } else { p.edit().putString("zones", "[]").commit(); finish("registration_failed") }
                            }
                        }
                    } catch (_: Exception) { p.edit().putString("zones", "[]").commit(); finish("registration_failed") }
                }
            }
        } catch (_: Exception) { finish("removal_failed") }
    }
    fun restore(c: Context, done: () -> Unit) {
        if (!allowed(c)) { remove(c); done(); return }
        val fresh = zones(c).filter { it.getLong("expires") > now() }
        // A reboot or package replacement requires real GMS registration.
        if (!prefs(c).edit()
                .putString("registration", "restore_pending").commit()) {
            done()
            return
        }
        register(c, JSONArray(fresh).toString()) { done() }
    }
    fun reconcile(c: Context) {
        if (!allowed(c)) {
            if (zones(c).isNotEmpty()) remove(c)
        }
    }
    fun receive(c: Context, intent: Intent, finish: () -> Unit) {
        if (intent.action != ACTION) { finish(); return }
        val event = GeofencingEvent.fromIntent(intent)
        if (event == null || event.hasError()) { result(c, "gms_error_${event?.errorCode ?: -1}"); finish(); return }
        val transition = event.geofenceTransition
        if (transition != Geofence.GEOFENCE_TRANSITION_ENTER && transition != Geofence.GEOFENCE_TRANSITION_EXIT) { finish(); return }
        prefs(c).edit().putLong(if (transition == Geofence.GEOFENCE_TRANSITION_ENTER) "enterAt" else "exitAt", now()).commit()
        if (transition == Geofence.GEOFENCE_TRANSITION_EXIT) { result(c, "gms_exit"); finish(); return }
        if (!allowed(c)) { result(c, "authorization_required"); remove(c); finish(); return }
        val ids = event.triggeringGeofences.orEmpty().map { it.requestId }.filter(ProximityPolicy::uuid).take(ProximityPolicy.MAX_ZONES)
        val location = event.triggeringLocation
        if (location == null || ids.isEmpty()) { result(c, "missing_event_location_or_id"); finish(); return }
        // Drop overlapping work rather than queue receivers beyond their execution window.
        if (!processing.compareAndSet(false, true)) { result(c, "event_busy"); finish(); return }
        executor.execute {
            try {
                // Un evento puede traer varias geocercas. Elegir una sola entrada
                // evita exceder la ventana de ejecución de BroadcastReceiver.
                val zone = zones(c).asSequence()
                    .filter { it.getString("id") in ids && it.getLong("expires") > now() }
                    .filter { it.optString("userId") == prefs(c).getString("userId", null) }
                    .minByOrNull { ProximityPolicy.distance(location.latitude, location.longitude,
                        it.getDouble("lat"), it.getDouble("lon")) }
                result(c, if (zone == null) "promotion_unavailable" else validateAndNotify(c, zone, location))
            } catch (_: Exception) {
                result(c, "error_validacion")
            } finally {
                processing.set(false)
                finish()
            }
        }
    }

    private val processing = java.util.concurrent.atomic.AtomicBoolean(false)

    private fun validateAndNotify(c: Context, zone: JSONObject, location: Location): String {
        val revision = synchronized(this) { generation }
        val session = GeofenceSessionStore.load(c) ?: return "authentication_required"
        if (!allowed(c) || !prefs(c).getBoolean("historyImported", false) ||
            zone.optString("userId") != session.userId ||
            zones(c).none { it.toString() == zone.toString() }) return "authorization_required"

        val distance = ProximityPolicy.distance(location.latitude, location.longitude,
            zone.getDouble("lat"), zone.getDouble("lon"))
        val age = ProximityPolicy.ageMillis(SystemClock.elapsedRealtimeNanos(),location.elapsedRealtimeNanos)
        val userRadius = foreground(c).getLong("flutter.cercly.alertas_proximidad.radio_metros.v1", 1500L).toDouble()
        val radius = minOf(zone.getDouble("radius"), userRadius, 1500.0)
        if (!location.hasAccuracy() || !ProximityPolicy.positionValid(location.latitude, location.longitude) ||
            !ProximityPolicy.inRange(distance, location.accuracy.toDouble(), age, radius))
            return "location_outside_or_uncertain"

        val promotionId = zone.getString("id")
        val businessId = zone.getString("business")
        legacyCooldown(c,promotionId)?.let { return it }
        val payload = JSONObject().put("p_promotion_id", promotionId)
            .put("p_event_id", UUID.randomUUID().toString())
            .put("p_latitude", location.latitude).put("p_longitude", location.longitude)
            .put("p_accuracy_meters", location.accuracy.toDouble())
            .put("p_observed_at", Instant.ofEpochMilli(location.time).toString())
            .put("p_utc_offset_minutes", TimeZone.getDefault().getOffset(now()) / 60000)
        var reservation = ""
        return GeofenceDelivery.deliver(
            reserve = {
                val response = JSONArray(rpc("reservar_promocion_geofencing", payload, session.token))
                if (response.length() != 1) null else
                    response.getJSONObject(0).optString("reservation_id").also { reservation = it }
            },
            publishIfAuthorized = publish@{
                val response = rpc("proximidad_autorizar_presentacion",
                    JSONObject().put("p_reserva", reservation), session.token)
                if (response.trim() == "null") return@publish "presentation_denied"
                val ficha = JSONObject(response)
                if (ficha.optString("promotion_id") != promotionId ||
                    ficha.optString("establishment_id") != businessId) return@publish "presentation_denied"
                synchronized(this) {
                    val currentAge = ProximityPolicy.ageMillis(SystemClock.elapsedRealtimeNanos(),location.elapsedRealtimeNanos)
                    when {
                        generation != revision || GeofenceSessionStore.load(c) != session ->
                            "authorization_changed_session"
                        !allowed(c) -> "authorization_changed_permissions"
                        zone.getLong("expires") <= now() || zones(c).none { it.toString() == zone.toString() } ->
                            "authorization_changed_zone"
                        !ProximityPolicy.inRange(distance, location.accuracy.toDouble(), currentAge, radius) ->
                            "location_outside_or_uncertain"
                        else -> post(c, ficha, promotionId, businessId, session.sessionId)
                    }
                }
            },
            finish = { id, status ->
                rpc("finalizar_reserva_geofencing", JSONObject().put("p_reservation_id", id)
                    .put("p_status", status), session.token)
            },
        )
    }

    private fun post(c: Context, ficha: JSONObject, promotion: String, business: String, session: String): String {
        val manager = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26)
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Promociones cercanas", NotificationManager.IMPORTANCE_HIGH))
        val intent = Intent(c, MainActivity::class.java).putExtra(EXTRA_ID, business)
            .putExtra(EXTRA_PROMOTION, promotion).putExtra(EXTRA_SESSION, session)
            .setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(c, 4918, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(c, CHANNEL).setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Promoción cerca de ti")
            .setContentText("${ficha.getString("titulo").take(100)} en ${ficha.getString("negocio").take(100)}")
            .setContentIntent(pending).setAutoCancel(true).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_HIGH).build()
        manager.notify(4819, notification)
        prefs(c).edit().putLong("notificationAt", now()).apply()
        return "native_notification_posted"
    }

    private fun rpc(name: String, payload: JSONObject, token: String): String =
        GeofenceRpcClient(BuildConfig.PROXIMITY_URL, BuildConfig.PROXIMITY_KEY,
            localQa = BuildConfig.PROXIMITY_LOCAL_QA, release103 = BuildConfig.PROXIMITY_RELEASE_103)
            .post(name, payload.toString(), token)

}

class ProductionGeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        try { ProductionGeofencing.receive(context.applicationContext, intent) { pending.finish() } }
        catch (_: Exception) { pending.finish() }
    }
}
class ProductionGeofenceRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            val pending = goAsync()
            try { ProductionGeofencing.restore(context.applicationContext) { pending.finish() } }
            catch (_: Exception) { pending.finish() }
        }
    }
}
