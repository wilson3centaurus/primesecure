package com.robokorda.primesecure

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import org.json.JSONObject
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.IOException
import java.util.concurrent.TimeUnit

class CheckInWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        if (!AgentStore(applicationContext).isEnrolled) return Result.success()
        return try {
            checkIn(applicationContext)
            Result.success()
        } catch (e: IOException) {
            Result.retry()
        } catch (e: ApiException) {
            if (e.code >= 500 || e.code == 429) Result.retry() else Result.success()
        }
    }

    companion object {
        private const val PERIODIC = "check-in"
        private const val NOW = "check-in-now"
        private val heartbeatLock = Mutex()

        private val online = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        /** WorkManager's minimum interval; survives reboots and app restarts on its own. */
        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<CheckInWorker>(15, TimeUnit.MINUTES)
                .setConstraints(online)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.KEEP, request)
        }

        fun runNow(context: Context) {
            val request = OneTimeWorkRequestBuilder<CheckInWorker>()
                .setConstraints(online)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            // Append so a check-in triggered mid-run still happens after the current one.
            WorkManager.getInstance(context).enqueueUniqueWork(NOW, ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        }

        fun retryUpdate(context: Context) {
            val request = OneTimeWorkRequestBuilder<CheckInWorker>()
                .setConstraints(online)
                .setInitialDelay(UpdateRetryRules.DELAY_MS, TimeUnit.MILLISECONDS)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork("agent-update-retry", ExistingWorkPolicy.REPLACE, request)
        }

        fun cancel(context: Context) {
            AgentService.stop(context)
            WorkManager.getInstance(context).cancelUniqueWork(PERIODIC)
            WorkManager.getInstance(context).cancelUniqueWork(NOW)
            WorkManager.getInstance(context).cancelUniqueWork("agent-update-retry")
            WorkManager.getInstance(context).cancelUniqueWork("student-hub-sync")
            WorkManager.getInstance(context).cancelUniqueWork("hub-outbox")
            WorkManager.getInstance(context).cancelUniqueWork("message-acknowledgements")
            WorkManager.getInstance(context).cancelUniqueWork("device-telemetry-now")
            WorkManager.getInstance(context).cancelUniqueWork("device-telemetry")
            WorkManager.getInstance(context).cancelUniqueWork("diagnostics-now")
            WorkManager.getInstance(context).cancelUniqueWork("diagnostics")
        }

        /**
         * Reads this PrimeBook's own mode and assignment (a few hundred bytes) and records it.
         * Servers without the profile RPC keep the state saved at setup. Returns true when the
         * server answered.
         */
        internal suspend fun observeOwnership(context: Context, store: AgentStore): Boolean =
            runCatching { SupabaseApi(store).rpc("device_profile", schema = "primesecure") }
                .onSuccess { profile ->
                    if (DeviceOwnershipStore(context).observe(profile, context)) {
                        DeviceLog.event(context, "info", "setup", "device_assigned")
                    }
                    runCatching { StudentReset.runIfNeeded(context) }
                }.isSuccess

        /** One heartbeat: report device state, receive status + policy, apply it, run queued commands. */
        suspend fun checkIn(context: Context): JSONObject = heartbeatLock.withLock { checkInUnlocked(context) }

        private suspend fun checkInUnlocked(context: Context): JSONObject {
            val store = AgentStore(context)
            try {
                DeviceInfo.grantOwnPermissions(context)
                val info = DeviceInfo.collect(context)
                val apps = runCatching { DeviceInfo.installedApps(context) }.getOrNull()
                val appsHash = apps?.toString()?.hashCode() ?: 0
                if (apps != null && appsHash != store.reportedAppsHash) info.put("apps", apps)
                val response = SupabaseApi(store).rpc("device_check_in", JSONObject().put("p_info", info))
                store.reportedAppsHash = when {
                    info.has("apps") -> appsHash
                    !response.optBoolean("apps_known", true) -> 0 // server lost it; resend next time
                    else -> store.reportedAppsHash
                }
                val status = response.optString("status")
                store.lastStatus = status
                store.lastStatusMessage = response.stringOrNull("status_message")
                LostMode.observe(context,response)
                if (status == "retired") {
                    DeviceState.apply(context, status) // forgets the enrollment; nothing more to do
                    return response
                }
                // A pending library download or a later network failure must not delay
                // the school's lost-device lock after the server has already requested it.
                if(status=="locked") DeviceState.apply(context,status)
                DeviceSafety.bind(context,store.deviceId!!)
                DeviceSafety.observe(context,response.optJSONObject("recovery_control"))
                // Ask "am I assigned?" BEFORE the multi-megabyte library list. It is a tiny call, so a
                // PrimeBook on a slow link still learns it was enrolled (and unlocks) even when the
                // library transfer below takes minutes.
                val ownershipKnown = observeOwnership(context, store)
                val sync=SupabaseApi(store).rpc("device_sync_state")
                val syncRevision=sync.optLong("revision")
                val changesPending=syncRevision>sync.optLong("applied_revision")
                SettingsSync.observe(context,sync)
                SettingsSync.phase(context,"applying")
                val policy = response.optJSONObject("policy") ?: JSONObject()
                run {
                    // The factory library is authoritative for matching IDs and must stay
                    // available even when the server is slow or briefly returns an empty
                    // catalogue. Server-only additions are merged on top of it.
                    val hub = FactoryPreload.merge(context,
                        SupabaseApi(store).deviceHub().put("_sync_revision", syncRevision)
                    )
                    HubStore(context).catalog = hub
                    val chosen = WallpaperChoice.chosen(context)
                    if (chosen != null) {
                        // A local choice is durable. Do not let the server's default
                        // wallpaper overwrite it after the preference task is synced.
                        hub.put("wallpaper", chosen)
                        policy.remove("wallpaper_url")
                        policy.put("lock_wallpaper", false)
                    } else {
                        hub.optJSONObject("wallpaper")?.let {
                            policy.put("wallpaper_url", "hub:" + it.getString("storage_path"))
                                .put("lock_wallpaper", true)
                        }
                    }
                    if (hub.optBoolean("hide_vendor_store")) {
                        val hidden = policy.optJSONArray("hidden_apps") ?: org.json.JSONArray()
                        hidden.put("com.floydwiz.primestore")
                        policy.put("hidden_apps", hidden).put("block_installs", true)
                    }
                    hub.optJSONObject("management")?.let { management ->
                        policy.put("hub_management",management)
                        if(management.optBoolean("approved_apps_only")) {
                            policy.put("allowed_apps",management.optJSONArray("approved_packages") ?: org.json.JSONArray())
                                .put("hidden_apps",org.json.JSONArray().put("com.floydwiz.primestore")).put("block_installs",true).put("hide_settings",true)
                        }
                    }
                    runCatching {
                        AdminReceiver.dpm(context).setDeviceOwnerLockScreenInfo(AdminReceiver.component(context),"RoboKorda · ${hub.optString("school_name")}")
                    }
                    runCatching { SupabaseApi(store).rpc("device_battery_report", JSONObject().put("p_readings", DeviceInfo.batteryDiagnostics(context))) }
                }
                // Ownership mode and assignment decide which policy applies (Private, unassigned
                // lock or school). Servers without the profile RPC keep the state saved at setup.
                runCatching { WifiVoucher.refresh(context) }
                runCatching { WifiAutoJoin.refresh(context) }
                if (!ownershipKnown) observeOwnership(context, store) // the early ask failed; one more try
                context.getSharedPreferences("agent-policy", Context.MODE_PRIVATE).edit().putString("policy", policy.toString()).putString("device",store.deviceId).commit()
                val applier = PolicyApplier(context, store)
                store.lastPolicySummary = applier.apply(policy, suspended = status == "suspended")
                InitialSetup(context).policyResult(applier.lastProblems)
                if(applier.lastProblems.isEmpty()) {
                    val wasPending=SettingsSync.pending(context)
                    SettingsSync.observe(context,SupabaseApi(store).rpc("device_ack_sync",JSONObject().put("p_revision",syncRevision)))
                    if(wasPending && !SettingsSync.pending(context)) {
                        DeviceLog.event(context,"info","policy","school_changes_applied")
                        Notifications.schoolSync(context,"School settings updated","Your settings and library list are synced. Books, wallpapers and app downloads continue in Background tasks.")
                    }
                } else SettingsSync.phase(context,"attention")
                DeviceState.apply(context, status)
                RoboKordaLicence.observe(context, response.optJSONObject("robokorda_licence"), status)
                store.lastCheckInAt = System.currentTimeMillis()
                runCatching { BootRecovery.ensureChannel(context) }
                runCatching { PasswordRecovery.registerBoot(context) }
                runCatching { SupabaseApi(store).rpc("device_runtime_report", JSONObject().put("p_readings", DeviceRuntime.collect(context))) }
                if(LostMode.active(context)) runCatching { Locator(context,store).locateScheduled() }
                if(store.lastError!=null)DeviceLog.event(context,"info","check_in","connection_recovered")
                store.lastError = null
                DiagnosticsWorker.schedule(context)
                if (response.optInt("pending_commands", 0) > 0) CommandRunner(context, store).runPending()
                HubSync.schedule(context,followUp=changesPending)
                TelemetryWorker.schedule(context)
                // Last: a successful update replaces this process.
                SelfUpdater.maybeUpdate(context, store, response.optJSONObject("agent_update"))
                return response
            } catch (e: Exception) {
                if(e is kotlinx.coroutines.CancellationException)throw e
                DeviceLog.event(context,"error","check_in","check_in_failed",e)
                store.lastError = Connectivity.message(e)
                SettingsSync.phase(context,"waiting")
                throw e
            }
        }

        /** Exchanges an enroll token for this device's own account, then checks in. */
        suspend fun enroll(context: Context, token: String, setupIdentity: JSONObject? = null): JSONObject {
            val store = AgentStore(context)
            if (!AdminReceiver.isDeviceOwner(context)) {
                throw IllegalStateException("Not Device Owner yet — run the dpm set-device-owner command first")
            }
            DeviceInfo.grantOwnPermissions(context)
            val result = SupabaseApi(store).enroll(token.trim().uppercase(), DeviceInfo.collect(context))
            store.saveEnrollment(
                deviceId = result.getString("device_id"),
                email = result.getString("email"),
                password = result.getString("password"),
            )
            // The setup service has already authenticated this assignment.  Save
            // its identity and the AVB-protected factory catalogue before any
            // further network call, so a slow/unreachable server cannot leave a
            // successfully enrolled student with an empty workspace.
            store.lastStatus = result.optString("status").takeIf { it.isNotBlank() } ?: "active"
            val localCatalog = FactoryPreload.merge(context, JSONObject(setupIdentity?.toString() ?: "{}")
                .put("status", store.lastStatus))
            HubStore(context).catalog = localCatalog
            DeviceLog.bind(context,store.deviceId)
            DeviceLog.event(context,"info","setup","enrollment_registered")
            runCatching {
                val recovery = PasswordRecovery.prepare(context)
                DeviceLog.event(context,"info","setup","password_recovery_prepared",details=JSONObject().put("status",recovery))
                if (recovery == "ready") PasswordRecovery.registerBoot(context)
            }.onFailure {
                DeviceLog.event(context,"warn","setup","password_recovery_prepare_failed",it)
            }
            val initial = InitialSetup(context)
            initial.begin()
            initial.catalogReceived()
            Provisioning.clear(context)
            schedule(context)
            AgentService.start(context)
            // Apply the firmware-embedded security baseline immediately. A
            // full check-in, catalogue, apps and books are background work;
            // slow internet must not hold first boot after enrollment.
            val baseline = JSONObject()
                .put("scope", "embedded_school_baseline")
                .put("block_installs", true)
            val applier = PolicyApplier(context, store)
            applier.apply(baseline)
            initial.policyResult(applier.lastProblems)
            runNow(context)
            HubSync.schedule(context)
            // Factory Autopilot shows its own progress; the manual preparation screen would cover it.
            if (!FactoryAutopilot.inProgress)
                context.startActivity(InitialSetup(context).destination().addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
            return JSONObject()
                .put("device_id", store.deviceId)
                .put("policy_source", "embedded")
                .put("background_sync", true)
        }
    }
}
