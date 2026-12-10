package com.robokorda.primesecure

import android.content.Context
import androidx.work.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

class OfflineWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = lock.withLock {
        val store = AgentStore(applicationContext)
        if (!store.isEnrolled || store.lastStatus == "retired") return@withLock Result.success()
        val hub = HubStore(applicationContext); val tasks = HubTasks(applicationContext); val api = SupabaseApi(store)
        val device = store.deviceId
        var retry = false
        // HubSync owns ALL queued catalogue installs, so they cannot race ahead of wallpapers.
        // The outbox keeps its own executor for urgent replies/profile/wallpaper choices.
        for (task in tasks.pending().filter { it.optString("action") !in setOf("install", "download", "admin_command", "web_download") }) {
            if (store.deviceId != device) return@withLock Result.success()
            val id = task.getString("id"); val action = task.getString("action"); val payload = task.getJSONObject("payload")
            try {
                tasks.update(id, "syncing")
                if(action=="media_download") {
                    PrimeMediaDownloads.download(applicationContext,payload,id)
                } else if(action == "uninstall") {
                    val revision=api.rpc("device_sync_state").optLong("revision")
                    val catalog=FactoryPreload.merge(applicationContext,api.rpc("device_hub")).put("_sync_revision",revision);hub.catalog=catalog
                    check(catalog.optString("status",store.lastStatus)=="active") { "App removal is available only on active school devices." }
                    val freshItems=catalog.optJSONArray("items") ?: org.json.JSONArray()
                    val items=(0 until freshItems.length()).map { freshItems.getJSONObject(it) }
                    val item=items.find { it.optString("id")==payload.optString("item_id") && it.optString("kind")=="app" }
                        ?: error("This app is no longer in your school's approved library.")
                    val pkg=item.getString("package_name")
                    val required=InitialSetup.requiredApps(catalog,items).any { it.optString("package_name")==pkg }
                    val app=runCatching { applicationContext.packageManager.getApplicationInfo(pkg,0) }.getOrNull()
                    val system=app?.flags?.and(android.content.pm.ApplicationInfo.FLAG_SYSTEM or android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 && app!=null
                    require(SchoolControlRules.studentMayRemove(pkg==applicationContext.packageName,required,system) && pkg !in AppSafety.protectedPackages(applicationContext)) {
                        "School defaults and essential device apps cannot be removed."
                    }
                    tasks.update(id,"removing")
                    // The fresh school catalogue is authoritative if an app ceased to be a default.
                    val blocked=applicationContext.getSharedPreferences("required-app-protection",Context.MODE_PRIVATE)
                    if(pkg in (blocked.getStringSet("packages",emptySet()) ?: emptySet())) {
                        AdminReceiver.dpm(applicationContext).setUninstallBlocked(AdminReceiver.component(applicationContext),pkg,false)
                        blocked.edit().putStringSet("packages",blocked.getStringSet("packages",emptySet())!!.toSet()-pkg).commit()
                    }
                    AppInstaller(applicationContext,store).uninstall(JSONObject().put("package",pkg))
                    if (item.optBoolean("factory_autoinstall") && !required) {
                        val choices=applicationContext.getSharedPreferences("factory-app-choices",Context.MODE_PRIVATE)
                        choices.edit().putStringSet("uninstalled",(choices.getStringSet("uninstalled",emptySet())?:emptySet())+pkg).commit()
                    }
                    tasks.update(id,"removed")
                } else if(action == "support_photo") {
                    api.rpc("device_support_photo",JSONObject().put("p_image",payload.getString("image")).put("p_request_id",id))
                    tasks.update(id,"done")
                } else {
                    api.rpc("device_offline_action", JSONObject().put("p_request_id", id).put("p_action", action).put("p_payload", payload),
                        schema = if (action.startsWith("chat_")) "primesecure" else "public")
                    tasks.update(id, "done")
                    // Keep the local profile until a fresh catalog confirms the saved values.
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                DeviceLog.event(applicationContext,"error",if(action=="install")"install" else "command","offline_action_failed",e)
                if (e is IOException || (e is ApiException && (e.code >= 500 || e.code == 429))) {
                    tasks.update(id, "waiting", error = Connectivity.message(e)); retry = true
                    continue
                }
                tasks.update(id, "failed", error = Connectivity.message(e))
            }
        }
        // A new manual install may have arrived after the running HubSync took its queue snapshot.
        // Append a follow-up instead of losing that request to KEEP while the transfer is running.
        HubSync.schedule(applicationContext, followUp = tasks.pending().any { it.optString("action") == "install" })
        SetupProgress.reportSoon(applicationContext)
        if (retry) Result.retry() else Result.success()
    }
    companion object {
        private val lock = Mutex()
        fun schedule(context: Context, force: Boolean = false) {
            WorkManager.getInstance(context).enqueueUniqueWork("hub-outbox", if (force) ExistingWorkPolicy.REPLACE else ExistingWorkPolicy.APPEND_OR_REPLACE,
                OneTimeWorkRequestBuilder<OfflineWorker>().setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                    .setBackoffCriteria(BackoffPolicy.LINEAR, 10, TimeUnit.SECONDS).build())
        }
    }
}
