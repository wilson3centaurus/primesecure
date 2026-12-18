package com.robokorda.primesecure

import android.annotation.SuppressLint
import android.content.Context
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.provider.Settings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Wi-Fi the PrimeBook finds on its own (dashboard: Settings, Wi-Fi).
 *
 * Saved networks: after each check-in the school's saved networks are stored in Android, which then
 * joins them by itself whenever one is in range, even somewhere the PrimeBook has never been. Only
 * networks PrimeSecure added are changed or removed; ones the student saved are left alone.
 *
 * Open Wi-Fi: with no working internet for a while, PrimeSecure tries the strongest nearby open
 * network and keeps it only if it really reaches the internet. A working network is never replaced.
 */
internal object WifiAutoJoin {
    private fun prefs(context: Context) = context.getSharedPreferences("wifi-auto-join", Context.MODE_PRIVATE)
    private val hunting = AtomicBoolean(false)

    private fun plan(context: Context) = prefs(context).getString("plan", null)?.let { runCatching { JSONObject(it) }.getOrNull() }
    private fun obj(context: Context, key: String) = runCatching { JSONObject(prefs(context).getString(key, "{}")!!) }.getOrDefault(JSONObject())
    private fun arr(context: Context, key: String) = runCatching { JSONArray(prefs(context).getString(key, "[]")!!) }.getOrDefault(JSONArray())
    private fun wifi(context: Context) = context.applicationContext.getSystemService(WifiManager::class.java)
    private fun allowed(context: Context) = AgentStore(context).isEnrolled && AdminReceiver.isDeviceOwner(context) && !DeviceOwnershipStore.isPrivate(context)

    /** Called after each check-in. */
    suspend fun refresh(context: Context) {
        if (!allowed(context)) { forgetAll(context); return }
        val plan = runCatching { SupabaseApi(AgentStore(context)).rpc("device_wifi_plan", schema = "primesecure") }.getOrNull() ?: return
        prefs(context).edit().putString("plan", plan.toString()).apply()
        syncSaved(context)
    }

    /** Puts the dashboard's saved networks into Android and takes back the ones the dashboard removed. */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun syncSaved(context: Context) {
        val (_, saved) = WifiAutoJoinRules.parse(plan(context))
        grantWifiAccess(context)
        val wifi = wifi(context)
        val configured = runCatching { wifi.configuredNetworks }.getOrNull() ?: return
        val ours = obj(context, "saved"); val student = obj(context, "student_saved")
        var added = 0; var changed = 0; var removed = 0
        for (network in saved) {
            val quoted = WifiAutoJoinRules.quoted(network.ssid)
            val existing = configured.filter { it.SSID == quoted }
            if (ours.optString(network.ssid) == network.fingerprint && existing.isNotEmpty()) continue
            if (!ours.has(network.ssid) && existing.isNotEmpty()) { student.put(network.ssid, true); continue } // the student saved it already
            existing.forEach { runCatching { wifi.removeNetwork(it.networkId) } }
            val id = runCatching { wifi.addNetwork(config(network.ssid, network.password, network.hidden)) }.getOrDefault(-1)
            if (id < 0) { DeviceLog.event(context, "warning", "wifi", "saved_wifi_rejected", details = JSONObject().put("ssid", network.ssid)); continue }
            runCatching { wifi.enableNetwork(id, false) } // allowed to auto-join, without dropping the current connection
            if (ours.has(network.ssid)) changed++ else added++
            ours.put(network.ssid, network.fingerprint)
        }
        val wanted = saved.map { it.ssid }.toSet()
        ours.keys().asSequence().toList().filter { it !in wanted }.forEach { ssid ->
            val quoted = WifiAutoJoinRules.quoted(ssid)
            configured.filter { it.SSID == quoted }.forEach { runCatching { wifi.removeNetwork(it.networkId) } }
            ours.remove(ssid); removed++
        }
        student.keys().asSequence().toList().filter { it !in wanted }.forEach { student.remove(it) }
        prefs(context).edit().putString("saved", ours.toString()).putString("student_saved", student.toString()).apply()
        if (ours.length() > 0) lockDown(context)
        if (added + changed + removed > 0) DeviceLog.event(context, "info", "wifi", "saved_wifi_updated",
            details = JSONObject().put("added", added).put("changed", changed).put("removed", removed).put("total", ours.length()))
    }

    /** Called every 30 s by AgentService. Cheap unless it is time to try an open network. */
    fun tick(context: Context, scope: CoroutineScope) {
        val p = prefs(context); val now = System.currentTimeMillis()
        if (Connectivity.online(context)) { if (p.getLong("offline_since", 0) != 0L) p.edit().putLong("offline_since", 0).apply(); return }
        val offlineSince = p.getLong("offline_since", 0).takeIf { it > 0 } ?: now.also { p.edit().putLong("offline_since", it).apply() }
        val (autoOpen, _) = WifiAutoJoinRules.parse(plan(context))
        if (!WifiAutoJoinRules.shouldHunt(autoOpen, false, offlineSince, p.getLong("last_hunt", 0), now) || !allowed(context)) return
        if (!hunting.compareAndSet(false, true)) return
        p.edit().putLong("last_hunt", now).apply()
        scope.launch(Dispatchers.IO) {
            try { tryOpenNetwork(context) } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                DeviceLog.event(context, "warning", "wifi", "open_wifi_attempt_failed", e)
            } finally { hunting.set(false) }
        }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private suspend fun tryOpenNetwork(context: Context) {
        FactoryAutopilot.prepareWifi(context) // Wi-Fi on, plus the location access Android needs to list networks
        val wifi = wifi(context)
        val seen = runCatching { wifi.scanResults }.getOrNull().orEmpty()
            .map { WifiAutoJoinRules.Seen(it.SSID.orEmpty(), it.capabilities.orEmpty(), it.level) }
        runCatching { wifi.startScan() } // fresher list next time
        val failed = obj(context, "failed")
        val failedUntil = failed.keys().asSequence().associateWith { failed.optJSONObject(it)?.optLong("until") ?: 0L }
        val exclude = WifiAutoJoinRules.parse(plan(context)).second.map { it.ssid }.toSet() + setOfNotNull(WifiVoucher.ssid(context))
        val ssid = WifiAutoJoinRules.candidates(seen, failedUntil, exclude, System.currentTimeMillis()).firstOrNull() ?: return
        val quoted = WifiAutoJoinRules.quoted(ssid)
        val existing = runCatching { wifi.configuredNetworks }.getOrNull()?.firstOrNull { it.SSID == quoted }
        val id = existing?.networkId ?: runCatching { wifi.addNetwork(config(ssid, null, false)) }.getOrDefault(-1)
        if (id < 0) { markFailed(context, ssid); return }
        runCatching { wifi.enableNetwork(id, true); wifi.reconnect() }
        var working = false
        for (i in 0 until 15) {
            delay(2_000)
            if (Connectivity.online(context) && currentSsid(context) == ssid) { working = true; break }
        }
        if (working) {
            failed.remove(ssid)
            val kept = arr(context, "open_kept").let { a -> (0 until a.length()).map { a.optString(it) } }.filter { it != ssid }.toMutableList()
            if (existing == null) kept += ssid
            while (kept.size > WifiAutoJoinRules.KEEP_OPEN) {
                val old = WifiAutoJoinRules.quoted(kept.removeAt(0))
                runCatching { wifi.configuredNetworks?.filter { it.SSID == old }?.forEach { wifi.removeNetwork(it.networkId) } }
            }
            prefs(context).edit().putString("failed", failed.toString()).putString("open_kept", JSONArray(kept).toString()).apply()
            DeviceLog.event(context, "info", "wifi", "open_wifi_joined", details = JSONObject().put("ssid", ssid))
        } else {
            if (existing == null) runCatching { wifi.removeNetwork(id) }
            markFailed(context, ssid)
            DeviceLog.event(context, "info", "wifi", "open_wifi_no_internet", details = JSONObject().put("ssid", ssid))
        }
    }

    private fun markFailed(context: Context, ssid: String) {
        val failed = obj(context, "failed"); val n = (failed.optJSONObject(ssid)?.optInt("n") ?: 0) + 1
        failed.put(ssid, JSONObject().put("n", n).put("until", System.currentTimeMillis() + WifiAutoJoinRules.failedFor(n)))
        prefs(context).edit().putString("failed", failed.toString()).apply()
    }

    /** Private PrimeBook or no longer managed: take back everything PrimeSecure added. */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun forgetAll(context: Context) {
        val p = prefs(context)
        val ours = obj(context, "saved").keys().asSequence().toList() + arr(context, "open_kept").let { a -> (0 until a.length()).map { a.optString(it) } }
        if (ours.isEmpty() && !p.contains("plan")) return
        if (AdminReceiver.isDeviceOwner(context)) runCatching {
            val quoted = ours.map(WifiAutoJoinRules::quoted).toSet()
            wifi(context).configuredNetworks?.filter { it.SSID in quoted }?.forEach { wifi(context).removeNetwork(it.networkId) }
        }
        p.edit().clear().apply()
    }

    @Suppress("DEPRECATION")
    private fun config(ssid: String, password: String?, hidden: Boolean) = WifiConfiguration().apply {
        SSID = WifiAutoJoinRules.quoted(ssid); hiddenSSID = hidden
        if (password == null) allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
        else { preSharedKey = "\"$password\""; allowedKeyManagement.set(WifiConfiguration.KeyMgmt.WPA_PSK) }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun currentSsid(context: Context): String? = runCatching {
        wifi(context).connectionInfo?.ssid?.removeSurrounding("\"")?.takeIf { it.isNotBlank() && it != "<unknown ssid>" }
    }.getOrNull()

    /** Location access is what Android asks before it lists saved or nearby networks. */
    private fun grantWifiAccess(context: Context) {
        val dpm = AdminReceiver.dpm(context); val admin = AdminReceiver.component(context)
        listOf(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION).forEach {
            runCatching { dpm.setPermissionGrantState(admin, context.packageName, it, android.app.admin.DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED) }
        }
    }

    /** Students cannot change or forget networks PrimeSecure saved. */
    private fun lockDown(context: Context) {
        runCatching { AdminReceiver.dpm(context).setGlobalSetting(AdminReceiver.component(context), Settings.Global.WIFI_DEVICE_OWNER_CONFIGS_LOCKDOWN, "1") }
    }
}
