package com.robokorda.primesecure

import android.Manifest
import kotlinx.coroutines.launch
import android.annotation.SuppressLint
import android.app.Activity
import android.app.ActivityManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.ToneGenerator
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

/**
 * Factory Autopilot (V29+): hands-free first boot for a production batch.
 *
 * On the setup gate of a never-enrolled PrimeBook it joins the open factory Wi-Fi
 * (BuildConfig.FACTORY_AUTOPILOT_SSID), asks the server for a slot in the open batch, registers the
 * PrimeBook exactly like "Finish without a student", waits for school policy and the current agent,
 * then powers off. No batch, no factory Wi-Fi, or a test build = the normal manual setup, silently.
 * A real failure during a batch shows a red screen and sounds an alarm until a technician acts.
 */
internal object FactoryAutopilotRules {
    /** Server answers that mean "this is not a factory run": fall back to manual setup without an alarm. */
    fun silentFallback(errorCode: String): Boolean = errorCode in setOf("no_active_batch", "autopilot_unavailable")

    fun quotedSsid(ssid: String): String = "\"${ssid.replace("\"", "\\\"")}\""

    fun configured(key: String, ssid: String, testMode: Boolean): Boolean =
        !testMode && key.matches(Regex("^[0-9a-f]{64}$")) && ssid.isNotBlank()

    /** Scan results that list other networks but not the factory one: we are not at the factory. */
    fun factoryNetworkAbsent(visible: List<String>, ssid: String): Boolean = visible.isNotEmpty() && ssid !in visible

    fun agentCurrent(installed: Long, required: Int): Boolean = required <= 0 || installed >= required

    fun message(errorCode: String, fallback: String): String = when (errorCode) {
        "batch_full" -> "The factory batch is full. Raise the quota in the dashboard (Factory), then press Retry."
        "invalid_autopilot_proof" -> "The server did not accept this PrimeSecure build for Factory Autopilot."
        "autopilot_rate_limited" -> "Too many autopilot attempts. Wait 15 minutes, then press Retry."
        "device_unavailable" -> "This PrimeBook is retired in the dashboard. Restore it, then press Retry."
        "factory_school_missing" -> "The RoboKorda HQ Factory school is missing on the server."
        else -> fallback
    }
}

internal object FactoryAutopilot {
    private const val PREFS = "factory-autopilot"
    const val PHASE_IDLE = "idle"
    const val PHASE_RUNNING = "running"
    const val PHASE_DONE = "done"

    val configured get() = FactoryAutopilotRules.configured(BuildConfig.FACTORY_AUTOPILOT_KEY, BuildConfig.FACTORY_AUTOPILOT_SSID, BuildConfig.FIRST_BOOT_TEST_MODE)
    val ssid: String get() = BuildConfig.FACTORY_AUTOPILOT_SSID

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    fun phase(context: Context): String = prefs(context).getString("phase", PHASE_IDLE) ?: PHASE_IDLE
    fun minAgentCode(context: Context): Int = prefs(context).getInt("min_agent_code", 0)
    fun powerOffAfterSetup(context: Context): Boolean = prefs(context).getBoolean("power_off", true)
    fun deviceId(context: Context): String? = prefs(context).getString("device_id", null)
    fun requestSecret(context: Context): String? = prefs(context).getString("request_secret", null)

    fun started(context: Context, secret: String, deviceId: String, minAgentCode: Int, powerOff: Boolean) {
        check(prefs(context).edit().putString("phase", PHASE_RUNNING).putString("request_secret", secret)
            .putString("device_id", deviceId).putInt("min_agent_code", minAgentCode).putBoolean("power_off", powerOff).commit())
    }
    fun finished(context: Context) { prefs(context).edit().putString("phase", PHASE_DONE).commit() }

    private fun bootCount(context: Context) = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
    /** Manual setup was chosen (or this is not the factory) for the rest of this boot. A reboot tries again. */
    fun decline(context: Context) { prefs(context).edit().putInt("declined_boot", bootCount(context)).commit() }

    /** First boot, not enrolled, not already declined this boot. */
    fun eligible(context: Context): Boolean = configured && phase(context) == PHASE_IDLE &&
        !SetupGatePolicy.setupComplete(context) && prefs(context).getInt("declined_boot", -2) != bootCount(context)

    /** Enrolled by autopilot but not finished (for example the agent restarted to update itself). */
    fun resumeNeeded(context: Context): Boolean = configured && phase(context) == PHASE_RUNNING && AgentStore(context).isEnrolled

    /**
     * True while the autopilot screen is working in this process: before the phase is saved (waiting for Device
     * Owner, Wi-Fi, registration), on the red failure screen, and during the final countdown. Cleared when it hands
     * over to manual setup or the desktop.
     */
    @Volatile var inProgress = false

    private val backgroundScope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.IO)
    /** Fire-and-forget work that must outlive the autopilot screen (status reports to the dashboard). */
    fun background(block: suspend () -> Unit) { backgroundScope.launch { block() } }

    /**
     * HOME (SchoolLauncherActivity) and the setup gate hand the screen back to the autopilot instead of showing their
     * own pages. On first boot the owner bootstrap relaunches HOME right after it grants Device Owner, which used to
     * cover the autopilot with "Welcome to PrimeOS".
     */
    fun shouldOwnScreen(context: Context): Boolean = configured && (inProgress || eligible(context) || resumeNeeded(context))

    fun proof(secret: String): String = SetupSkipKey.proof(BuildConfig.FACTORY_AUTOPILOT_KEY, secret)

    // ---- Wi-Fi ----

    /** Device Owner grants the location access Android needs for Wi-Fi scans, and turns location on. */
    fun prepareWifi(context: Context) {
        val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
        if (!wifi.isWifiEnabled) runCatching { @Suppress("DEPRECATION") wifi.isWifiEnabled = true }
        if (!AdminReceiver.isDeviceOwner(context)) return
        val dpm = AdminReceiver.dpm(context); val admin = AdminReceiver.component(context)
        listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION).forEach {
            runCatching { dpm.setPermissionGrantState(admin, context.packageName, it, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED) }
        }
        if (Build.VERSION.SDK_INT >= 30) runCatching { dpm.setLocationEnabled(admin, true) }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun visibleNetworks(context: Context): List<String> = runCatching {
        val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
        runCatching { wifi.startScan() }
        wifi.scanResults.mapNotNull { it.SSID?.takeIf(String::isNotBlank) }.distinct()
    }.getOrDefault(emptyList())

    /** Saves and enables the open factory network. Returns false when Android refuses. */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun joinFactoryWifi(context: Context): Boolean {
        val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
        val quoted = FactoryAutopilotRules.quotedSsid(ssid)
        val existing = runCatching { wifi.configuredNetworks }.getOrNull()?.firstOrNull { it.SSID == quoted }
        val id = existing?.networkId ?: wifi.addNetwork(WifiConfiguration().apply {
            SSID = quoted; allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
        })
        if (id < 0 || !wifi.enableNetwork(id, true)) return false
        wifi.reconnect(); return true
    }

    /** Removes the factory network again when this turned out not to be a factory run. */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun forgetFactoryWifi(context: Context) {
        val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
        val quoted = FactoryAutopilotRules.quotedSsid(ssid)
        runCatching { wifi.configuredNetworks?.filter { it.SSID == quoted }?.forEach { wifi.removeNetwork(it.networkId) } }
    }

    fun online(context: Context): Boolean {
        val cm = context.getSystemService(ConnectivityManager::class.java); val network = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(network) ?: return false
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    fun installedAgentCode(context: Context): Long = runCatching {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
    }.getOrDefault(BuildConfig.VERSION_CODE.toLong())

    // ---- Sound ----

    private fun loud(context: Context) {
        val audio = context.getSystemService(AudioManager::class.java)
        listOf(AudioManager.STREAM_ALARM, AudioManager.STREAM_MUSIC).forEach { stream ->
            runCatching { audio.setStreamVolume(stream, audio.getStreamMaxVolume(stream), 0) }
        }
    }

    /** Short "all done" chime. */
    fun chime(context: Context) {
        loud(context)
        runCatching {
            val tone = ToneGenerator(AudioManager.STREAM_ALARM, ToneGenerator.MAX_VOLUME)
            tone.startTone(ToneGenerator.TONE_PROP_ACK, 700)
            Thread.sleep(800); tone.startTone(ToneGenerator.TONE_PROP_ACK, 700); Thread.sleep(800); tone.release()
        }
    }

    /** Loud, repeating alarm. Returns a stop function. */
    fun alarm(context: Context): () -> Unit {
        loud(context)
        val running = java.util.concurrent.atomic.AtomicBoolean(true)
        val thread = Thread {
            val tone = runCatching { ToneGenerator(AudioManager.STREAM_ALARM, ToneGenerator.MAX_VOLUME) }.getOrNull() ?: return@Thread
            try {
                while (running.get()) { tone.startTone(ToneGenerator.TONE_CDMA_EMERGENCY_RINGBACK, 1500); Thread.sleep(1700) }
            } catch (_: InterruptedException) { } finally { tone.release() }
        }.apply { isDaemon = true; start() }
        return { running.set(false); thread.interrupt() }
    }

    // ---- Power ----

    /**
     * Powers the PrimeBook off. Needs android.permission.SHUTDOWN or REBOOT (privileged, allow-listed in
     * V29's privapp-permissions-robokorda.xml). Returns false if Android refused, so the caller can show
     * a "switch off now" screen instead.
     */
    fun powerOff(activity: Activity): Boolean {
        val am = activity.getSystemService(ActivityManager::class.java)
        if (am.lockTaskModeState != ActivityManager.LOCK_TASK_MODE_NONE) runCatching { activity.stopLockTask() }
        val viaIntent = runCatching {
            activity.startActivity(Intent("com.android.internal.intent.action.REQUEST_SHUTDOWN")
                .putExtra("android.intent.extra.KEY_CONFIRM", false)
                .putExtra("android.intent.extra.USER_REQUESTED_SHUTDOWN", true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        if (viaIntent.isSuccess) return true
        DeviceLog.event(activity, "warning", "setup", "factory_shutdown_intent_refused", viaIntent.exceptionOrNull())
        return powerOffDirect(activity)
    }

    fun powerOffDirect(context: Context): Boolean = runCatching {
        val pm = context.getSystemService(PowerManager::class.java)
        val field = PowerManager::class.java.getDeclaredField("mService").apply { isAccessible = true }
        val service = field.get(pm)!!
        service.javaClass.getMethod("shutdown", Boolean::class.javaPrimitiveType, String::class.java, Boolean::class.javaPrimitiveType)
            .invoke(service, false, "factory_autopilot", false)
        true
    }.onFailure { DeviceLog.event(context, "warning", "setup", "factory_shutdown_direct_refused", it) }.getOrDefault(false)
}
