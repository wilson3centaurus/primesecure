package com.robokorda.primesecure

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Keeps a Realtime connection open so commands and policy edits reach the
 * device within seconds instead of at the next 15-minute check-in. Anything
 * relevant just triggers a check-in, which applies policy and runs commands.
 */
class AgentService : Service() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var realtime: RealtimeClient? = null
    private val checkIns=SyncCoordinator(scope,{
        delay(250)
        CheckInWorker.checkIn(this@AgentService)
    },{ scheduleSafely("check_in_retry") { CheckInWorker.runNow(this@AgentService) } })
    private var telemetryLoop: Job? = null
    private var networkCallback: android.net.ConnectivityManager.NetworkCallback? = null
    @Volatile private var captiveHandled: android.net.Network? = null
    private var wifiLock: android.net.wifi.WifiManager.WifiLock? = null

    override fun onCreate() {
        super.onCreate()
        val notification = Notifications.service(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(Notifications.SERVICE_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(Notifications.SERVICE_ID, notification)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val store = AgentStore(this)
        if (!store.isEnrolled) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (realtime == null) {
            // Private PrimeBooks set up before the app picker existed are asked once here.
            scope.launch(Dispatchers.IO) { delay(20_000); FactoryAppChoices.promptIfNeeded(this@AgentService) }
            realtime = RealtimeClient(
                store, scope,
                onConnected = { urgentCommands(store);checkInSoon() }, // catch up on missed requests without waiting for bulk downloads
                onChange = { table, record -> onChange(store, table, record) },
            ).also { it.start() }
            val cm=getSystemService(android.net.ConnectivityManager::class.java)
            networkCallback=object:android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network:android.net.Network) { WifiInventory.invalidate(this@AgentService) }
                override fun onCapabilitiesChanged(network:android.net.Network,caps:android.net.NetworkCapabilities) {
                    // School hotspot: sign in to the captive portal with this PrimeBook's voucher.
                    if(WifiVoucher.isCaptive(caps)&&captiveHandled!=network) {
                        captiveHandled=network
                        scope.launch(Dispatchers.IO) { runCatching { WifiVoucher.onCaptivePortal(this@AgentService,network) } }
                    }
                    if(caps.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
                        checkInSoon()
                        scheduleSafely("network_hub") { HubSync.schedule(this@AgentService) }
                        scheduleSafely("network_outbox") {
                            if(HubTasks(this@AgentService).pending().any { it.optString("action") !in setOf("download","admin_command") }) OfflineWorker.schedule(this@AgentService)
                        }
                    }
                }
            }.also { cm.registerDefaultNetworkCallback(it) }
            // School PrimeBooks: cover Settings' screen-lock screens (no Android 11 restriction exists).
            SettingsLockGuard.start(this@AgentService, scope)
            scope.launch {
                runCatching { PolicyApplier(this@AgentService,store).applyCached() }
            }
        }
        return START_STICKY
            .also { if (telemetryLoop == null) telemetryLoop = scope.launch { var tick=0;var visibilityGate=""; while (true) {
                // Re-apply a saved hide request after the boot grace / unlock even
                // without internet. Conversely, a locked screen restores protected firmware.
                val gate="${getSystemService(android.os.UserManager::class.java).isUserUnlocked}:${getSystemService(android.app.KeyguardManager::class.java).isKeyguardLocked}:${android.os.SystemClock.elapsedRealtime()>=120_000}"
                if(gate!=visibilityGate) {
                    visibilityGate=gate
                    runCatching { PolicyApplier(this@AgentService,store).applyCached() }
                        .onFailure { DeviceLog.event(this@AgentService,"warning","policy","visibility_gate_reapply_failed",it) }
                }
                keepWifi()
                runCatching { WifiAutoJoin.tick(this@AgentService,scope) }
                scheduleSafely("usage_sample") { UsageReporter.sample(this@AgentService) }
                delay(30_000L); tick++
                // DevicePolicyManager state is local and survives loss of Wi-Fi.
                // Reconcile it anyway so an OEM launcher/package refresh cannot
                // leave a blocked firmware app visible until the next check-in.
                if(tick%2==0) runCatching { PolicyApplier(this@AgentService,store).applyCached() }
                    .onFailure { DeviceLog.event(this@AgentService,"warning","policy","offline_policy_reapply_failed",it) }
                if(Connectivity.online(this@AgentService)) {
                    urgentCommands(store)
                    try {
                        if(SettingsSync.observe(this@AgentService,SupabaseApi(store).rpc("device_sync_state")))checkInSoon()
                    } catch(e:Exception) { if(e is CancellationException)throw e }
                    if(tick%2==0) {
                        checkInSoon()
                    }
                    scheduleSafely("periodic_outbox") {
                        if(HubTasks(this@AgentService).pending().any { it.optString("action") !in setOf("download","admin_command") }) OfflineWorker.schedule(this@AgentService)
                    }
                    if(tick%10==0) scheduleSafely("periodic_telemetry") { TelemetryWorker.schedule(this@AgentService) }
                }
            } } }
    }

    private fun onChange(store: AgentStore, table: String, record: JSONObject?) {
        when (table) {
            "commands" -> {
                if(record?.optString("type") in setOf("alarm","request_capture")) urgentCommands(store)
                checkInSoon()
            }
            "policies" -> checkInSoon()
            "hub_items", "hub_access", "hub_settings", "support_messages", "student_friend_requests",
            "student_contacts", "student_blocks", "student_chat_messages", "student_chat_presence" -> {
                checkInSoon();scheduleSafely("realtime_hub") { HubSync.schedule(this) }
            }
            // Every check-in updates our own row; only a status change needs action.
            "devices" -> if (record?.optString("status") != store.lastStatus ||
                (record?.optLong("sync_revision") ?: 0)>HubStore(this).managementSync.optLong("applied_revision")) checkInSoon()
        }
    }

    /** Coalesces bursts (e.g. a message sent to the whole school) into one check-in. */
    private fun checkInSoon() {
        checkIns.request()
    }

    private fun urgentCommands(store:AgentStore) {
        scope.launch {
            try { CommandRunner(this@AgentService,store).runUrgentPending() }
            catch(e:Exception) {
                if(e is CancellationException)throw e
                DeviceLog.event(this@AgentService,"warning","command","urgent_control_fetch_failed",e)
            }
        }
    }

    private fun scheduleSafely(phase:String, block:()->Unit) {
        try { block() } catch(e:Exception) {
            if(e is CancellationException)throw e
            DeviceLog.event(this,"error","check_in","background_schedule_failed",e,JSONObject().put("phase",phase))
        }
    }

    override fun onDestroy() {
        networkCallback?.let { runCatching { getSystemService(android.net.ConnectivityManager::class.java).unregisterNetworkCallback(it) } }
        if(wifiLock?.isHeld==true)wifiLock?.release()
        realtime?.stop()
        scope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
    @Suppress("DEPRECATION")
    private fun keepWifi() {
        val wanted=LostMode.active(this) || HubStore(this).catalog.optJSONObject("management")?.optBoolean("keep_wifi_on",true) != false
        if(!wanted) { if(wifiLock?.isHeld==true)wifiLock?.release(); return }
        runCatching {
            val wm=applicationContext.getSystemService(android.net.wifi.WifiManager::class.java)
            if(AdminReceiver.isDeviceOwner(this)&&!wm.isWifiEnabled) wm.isWifiEnabled=true
            if(wifiLock==null) wifiLock=wm.createWifiLock(android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF,"PrimeSecure:school-connection").apply { setReferenceCounted(false) }
            if(wifiLock?.isHeld==false)wifiLock?.acquire()
        }
    }

    companion object {
        fun start(context: Context) {
            if (!AgentStore(context).isEnrolled) return
            val intent = Intent(context, AgentService::class.java)
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
                else context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, AgentService::class.java))
        }
    }
}
