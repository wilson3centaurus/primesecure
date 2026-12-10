package com.robokorda.primesecure

import android.content.Context
import android.net.Network
import android.net.NetworkCapabilities
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * School hotspot vouchers (e.g. Rusununguko's "Rusko-Hotspot"). The school imports its UniFi
 * vouchers in the dashboard; each PrimeBook is given one. When the PrimeBook joins that hotspot and
 * Android reports a captive portal, PrimeSecure submits the voucher to the UniFi guest portal so
 * the student types nothing. If that fails, the student gets a notification with the code.
 */
internal object WifiVoucher {
    private fun prefs(context: Context) = context.getSharedPreferences("wifi-voucher", Context.MODE_PRIVATE)
    fun code(context: Context): String? = prefs(context).getString("code", null)
    fun ssid(context: Context): String? = prefs(context).getString("ssid", null)
    fun status(context: Context): String? = prefs(context).getString("status", null)

    /** Formats 1234567890 as 12345-67890, like UniFi prints it. */
    fun display(code: String): String = if (code.length == 10) code.substring(0, 5) + "-" + code.substring(5) else code

    /** Called after each check-in. Private PrimeBooks are not given school vouchers. */
    suspend fun refresh(context: Context) {
        if (DeviceOwnershipStore.isPrivate(context) || !AgentStore(context).isEnrolled) return
        val voucher = runCatching { SupabaseApi(AgentStore(context)).rpc("device_wifi_voucher", schema = "primesecure") }.getOrNull() ?: return
        val code = voucher.optString("code").takeIf { it.matches(Regex("^[0-9]{5,12}$")) }
        val edit = prefs(context).edit()
        if (code == null) edit.clear() else edit.putString("code", code).putString("ssid", voucher.optString("ssid"))
            .putString("status", voucher.optString("status"))
        edit.apply()
    }

    /**
     * Pure part of the portal login: from the captive-portal redirect, the UniFi login URLs to try
     * (the portal's own scheme first, then plain HTTP on 8880 because 8843 often has a self-signed
     * certificate). Null if the redirect is not a UniFi guest portal.
     */
    fun loginUrls(redirect: String): List<String>? {
        val uri = runCatching { java.net.URI(redirect) }.getOrNull() ?: return null
        val site = Regex("/guest/s/([A-Za-z0-9_-]{1,64})/").find(uri.path ?: "")?.groupValues?.get(1) ?: return null
        val host = uri.host ?: return null
        val own = "${uri.scheme}://$host${if (uri.port > 0) ":${uri.port}" else ""}/guest/s/$site/login"
        return listOf(own, "http://$host:8880/guest/s/$site/login").distinct()
    }

    /** Called from AgentService when the network reports a captive portal. */
    suspend fun onCaptivePortal(context: Context, network: Network) {
        val code = code(context) ?: return
        val wanted = ssid(context) ?: return
        if (status(context) == "used" && prefs(context).getBoolean("logged_in_once", false)) return
        val current = runCatching { WifiInventory.collect(context, true).optString("ssid") }.getOrNull()
        if (current != wanted) return
        val client = OkHttpClient.Builder().socketFactory(network.socketFactory).followRedirects(false)
            .connectTimeout(8, TimeUnit.SECONDS).readTimeout(8, TimeUnit.SECONDS).build()
        val redirect = runCatching {
            client.newCall(Request.Builder().url("http://connectivitycheck.gstatic.com/generate_204").build()).execute()
                .use { it.header("Location") }
        }.getOrNull()
        val urls = redirect?.let { loginUrls(it) }
        val ok = urls?.any { url ->
            runCatching {
                val body = JSONObject().put("by", "voucher").put("voucher", code).toString().toRequestBody("application/json".toMediaType())
                client.newCall(Request.Builder().url(url).post(body).build()).execute().use { response ->
                    response.isSuccessful && runCatching { JSONObject(response.body?.string().orEmpty()).optJSONObject("meta")?.optString("rc") == "ok" }.getOrDefault(false)
                }
            }.getOrDefault(false)
        } == true
        DeviceLog.event(context, if (ok) "info" else "warning", "network", if (ok) "voucher_login_succeeded" else "voucher_login_failed",
            details = JSONObject().put("ssid", wanted).put("portal", redirect?.let { runCatching { java.net.URI(it).host }.getOrNull() } ?: JSONObject.NULL))
        if (ok) {
            prefs(context).edit().putBoolean("logged_in_once", true).putString("status", "used").apply()
            runCatching { SupabaseApi(AgentStore(context)).rpc("device_voucher_used", JSONObject().put("p_code", code), schema = "primesecure") }
            Notifications.schoolSync(context, "Connected to $wanted", "PrimeSecure signed in with your voucher ${display(code)}.")
        } else {
            Notifications.schoolSync(context, "Your $wanted voucher", "Enter ${display(code)} on the hotspot sign-in page to get online.")
        }
    }

    fun isCaptive(caps: NetworkCapabilities) = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL)
}
