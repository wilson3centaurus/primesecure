package com.robokorda.primesecure

import android.app.Activity
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.os.Bundle
import android.webkit.*
import android.widget.Toast
import androidx.core.content.FileProvider
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Bundled offline UI. Credentials stay native; remote navigation is blocked. */
class HubActivity : Activity() {
    companion object {
        /** Open straight at About Device > Device password (used by the Settings screen-lock redirect). */
        const val EXTRA_OPEN_PASSWORD = "open_password"
    }
    private val scope = MainScope()
    private lateinit var web: WebView
    private lateinit var hub: HubStore
    private var ready = false
    private var poll: Job? = null
    private var pickingPhoto=false
    private var pickingAttachment=false
    private var attachmentDevice:String?=null
    private var refreshing=false
    private var wallpaperBusy=false
    private var deletingMedia=false
    private var mediaIndexedDevice:String?=null
    private val mediaDeletionEntries=java.util.concurrent.ConcurrentHashMap<String,MediaDeletion.Snapshot>()
    private val mediaCoverPaths=java.util.concurrent.ConcurrentHashMap<String,String>()
    private var cachedRuntime: JSONObject?=null
    private var cachedDevice: JSONObject?=null
    private var cachedAppCount=0
    private var cachedProtectedApps=emptySet<String>()
    private var runtimeAt=0L
    private var uiDirectory: File? = null
    private var uiConfirmed = false
    private var lastState: String? = null
    private var lastTasks: String? = null
    private var lastOnline: Boolean? = null
    private val offlineFirstBootTest get() = BuildConfig.FIRST_BOOT_TEST_MODE &&
        FirstBootTestStore(this).deviceSetupComplete && !AgentStore(this).isEnrolled
    private data class Preview(val modified:Long,val bytes:Long,val data:String)
    private val previews=object:android.util.LruCache<String,Preview>(4*1024*1024) {
        override fun sizeOf(key:String,value:Preview)=value.data.length*2
    }
    private val uiTimeout: Runnable = Runnable { if (!uiConfirmed && uiDirectory != null) { StudentUiUpdates.reject(this); uiDirectory=StudentUiUpdates.begin(this); ready=false; web.loadUrl(StudentUiUpdates.ORIGIN+"index.html"); web.postDelayed(uiTimeout,10000) } }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Unassigned PrimeBooks show only the enrolment screen until a school enrols them.
        if (DeviceOwnershipStore(this).policy(this) == OwnershipPolicy.LOCKED) {
            startActivity(Intent(this, SchoolLauncherActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)); finish(); return
        }
        if (!AgentStore(this).isEnrolled && !offlineFirstBootTest) { startActivity(Intent(this, MainActivity::class.java)); finish(); return }
        if (!offlineFirstBootTest && InitialSetup(this).pending) { startActivity(Intent(this, SetupActivity::class.java)); finish(); return }
        if (!offlineFirstBootTest) EnrollmentStartup.apply(this)
        SetupGatePolicy.leaveSetupFullscreen(this)
        hub = HubStore(this); uiDirectory=StudentUiUpdates.begin(this); web = WebView(this)
        StudentTheme.applyWindow(this);web.setBackgroundColor(StudentTheme.background(this))
        web.settings.apply {
            javaScriptEnabled = true; domStorageEnabled = false; allowFileAccess = false; allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW; setSupportMultipleWindows(false)
        }
        web.addJavascriptInterface(Bridge(), "PrimeNative")
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                val uri=request.url
                val name=uri.path?.removePrefix("/") ?: ""
                if(uri.scheme=="https"&&uri.host=="student.primesecure.local"&&uri.port==-1&&name.matches(Regex("local-media-cover/[0-9a-f]{64}\\.jpg"))) {
                    val key=name.substringAfter('/').removeSuffix(".jpg")
                    val bytes=mediaCoverPaths[key]?.let { LocalMediaCovers.read(this@HubActivity,it,key) }
                    return WebResourceResponse("image/jpeg",null,if(bytes!=null)200 else 404,if(bytes!=null)"OK" else "Unavailable",mapOf("Cache-Control" to "no-store"),java.io.ByteArrayInputStream(bytes ?: ByteArray(0)))
                }
                if(uri.scheme=="https"&&uri.host=="student.primesecure.local"&&uri.port==-1&&name.matches(Regex("resource-cover/[0-9a-fA-F-]{36}\\.jpg"))) {
                    val store=AgentStore(this@HubActivity)
                    val id=name.substringAfter('/').removeSuffix(".jpg")
                    val item=if(store.isEnrolled&&store.lastStatus=="active")hub.items().find { it.optString("id")==id&&it.optString("kind")=="resource" } else null
                  val file=item?.let { resource -> hub.prepareResourceFile(resource) }
                    val bytes=file?.let { LocalMediaCovers.render(it,"school:${store.deviceId}:$id:${it.lastModified()}:${it.length()}") }
                    return WebResourceResponse("image/jpeg",null,if(bytes!=null)200 else 404,if(bytes!=null)"OK" else "Unavailable",mapOf("Cache-Control" to "no-store"),java.io.ByteArrayInputStream(bytes ?: ByteArray(0)))
                }
                if(uri.scheme=="https"&&uri.host=="student.primesecure.local"&&uri.port==-1&&name.matches(Regex("prime-media-cover/[A-Za-z0-9_-]{11}\\.jpg"))) {
                    val cover=PrimeMediaCovers.read(this@HubActivity,name.substringAfter('/').removeSuffix(".jpg"))
                    return WebResourceResponse("image/jpeg",null,if(cover!=null)200 else 404,if(cover!=null)"OK" else "Unavailable",mapOf("Cache-Control" to "private, max-age=300"),java.io.ByteArrayInputStream(cover ?: ByteArray(0)))
                }
                if(uri.scheme=="https" && uri.host=="student.primesecure.local" && uri.port==-1 && name in setOf("index.html","workspace.js","workspace.css","primebook.png","robokorda.jpg")) {
                    val mime=when(name.substringAfterLast('.')) { "html"->"text/html";"js"->"application/javascript";"css"->"text/css";"png"->"image/png";else->"image/jpeg" }
                    return runCatching {
                        val stream=uiDirectory?.let { File(it,name).inputStream() } ?: assets.open("student/$name")
                        val body=if(name=="index.html") stream.use { StudentTheme.html(this@HubActivity,it.bufferedReader().readText()).byteInputStream() } else stream
                        WebResourceResponse(mime,"UTF-8",body)
                    }.getOrElse { WebResourceResponse("text/plain","UTF-8",java.io.ByteArrayInputStream(ByteArray(0))) }
                }
                return WebResourceResponse("text/plain", "UTF-8", java.io.ByteArrayInputStream(ByteArray(0)))
            }
            override fun onPageFinished(view: WebView, url: String) { lastState=null;lastTasks=null;lastOnline=null;ready = true; refresh() }
        }
        setContentView(web); web.loadUrl(StudentUiUpdates.ORIGIN+"index.html"); web.postDelayed(uiTimeout,10000)
        if (!offlineFirstBootTest) HubSync.schedule(this)
        pinOnce()
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // singleTask: a second launch (for example from the Settings screen-lock redirect) arrives here.
        setIntent(intent); lastState = null
    }
    override fun onResume() {
        super.onResume(); if (!::hub.isInitialized) return
        if (offlineFirstBootTest) { if (ready) refresh(); return }
        if (AgentStore(this).lastStatus == "locked") { startActivity(LockActivity.intent(this)); return }
        // School password recovery is mandatory. If a lock screen already exists Android
        // requires one credential confirmation; ask for it automatically, at most every 6 h.
        if (PasswordRecovery.status(this) == "needs_confirmation") {
            val p = getSharedPreferences("recovery-prompt", MODE_PRIVATE)
            if (System.currentTimeMillis() - p.getLong("at", 0) > 6 * 3600_000L) {
                p.edit().putLong("at", System.currentTimeMillis()).apply()
                runCatching { PasswordRecovery.activate(this) }
            }
        }
        MessageActivity.showPending(this); if (ready) { refresh();web.evaluateJavascript("window.refreshVisibleMedia?.()",null) }
        poll=scope.launch { var tick=0;while(true) {
            delay(1000)
            if(ready) {
                val tasks=withContext(Dispatchers.IO) { HubTasks(this@HubActivity).publicList().toString() }
                val online=Connectivity.online(this@HubActivity)
                if(tasks!=lastTasks || online!=lastOnline) {
                    val quoted=withContext(Dispatchers.Default) { JSONObject.quote(tasks) }
                    web.evaluateJavascript("window.receiveTasks($quoted,$online)",null)
                    lastTasks=tasks;lastOnline=online
                }
            }
            if(++tick%5==0&&ready)refresh()
        } }
    }
    override fun onPause() { poll?.cancel();poll=null;super.onPause() }
    override fun onDestroy() { scope.cancel(); if (::web.isInitialized) { web.removeCallbacks(uiTimeout); web.removeJavascriptInterface("PrimeNative"); web.destroy() }; super.onDestroy() }
    @Deprecated("Web workspace navigation")
    override fun onBackPressed() { if (ready) web.evaluateJavascript("window.goBack()", null) else { @Suppress("DEPRECATION") super.onBackPressed() } }
    private fun refresh() {
        if(refreshing)return
        refreshing=true
        scope.launch {
          try {
            val data = withContext(Dispatchers.IO) {
                if (offlineFirstBootTest) return@withContext offlineFirstBootState().toString()
                if(cachedRuntime==null || System.currentTimeMillis()-runtimeAt>60_000L) {
                    cachedRuntime=DeviceRuntime.collect(this@HubActivity);cachedDevice=DeviceInfo.collect(this@HubActivity)
                    cachedProtectedApps=runCatching { AppSafety.protectedPackages(this@HubActivity) }.getOrDefault(setOf(packageName))
                    cachedAppCount=DeviceInfo.installedApps(this@HubActivity).length();runtimeAt=System.currentTimeMillis()
                }
                // Always overlay AVB-protected factory content. This also
                // repairs devices whose cached server catalogue predates the
                // installed preload-aware agent and otherwise hides wallpapers.
                val catalog = FactoryPreload.merge(applicationContext, hub.catalog)
                val sourceItems=catalog.optJSONArray("items")?.let { rows->(0 until rows.length()).map { rows.getJSONObject(it) } } ?: emptyList()
                val requiredPackages=InitialSetup.requiredApps(catalog,sourceItems).map { it.optString("package_name") }.toSet()
                val items = sourceItems.map { item -> JSONObject(item.toString()).apply {
                    put("hidden", hub.hidden("item:${item.getString("id")}"))
                    put("available", item.optString("kind") in setOf("resource","wallpaper","media") && hub.resourceAvailable(item))
                    if (item.optString("kind") == "app") {
                        val pkg=item.optString("package_name")
                        val installed=runCatching { packageManager.getPackageInfo(pkg,0) }.getOrNull()
                        val firmware=installed?.applicationInfo?.flags?.let { it and (android.content.pm.ApplicationInfo.FLAG_SYSTEM or android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 } ?: false
                        put("installed",installed!=null)
                        put("required",pkg in requiredPackages || pkg in cachedProtectedApps || firmware)
                        put("can_uninstall",installed!=null && pkg !in requiredPackages && pkg !in cachedProtectedApps && !firmware)
                    }
                    val image = File(filesDir,"hub-preview-${item.getString("id")}.jpg")
                    if (image.exists()) {
                        val cached=previews.get(image.path)?.takeIf { it.modified==image.lastModified()&&it.bytes==image.length() }
                        val preview=cached ?: Preview(image.lastModified(),image.length(),"data:image/jpeg;base64,"+android.util.Base64.encodeToString(image.readBytes(),android.util.Base64.NO_WRAP)).also { previews.put(image.path,it) }
                        put("preview",preview.data)
                    }
                } }
                catalog.put("items",JSONArray(items)).put("messages",JSONArray(hub.messages()))
                    .put("tasks",HubTasks(this@HubActivity).publicList()).put("online",Connectivity.online(this@HubActivity))
                    .put("runtime",cachedRuntime).put("agent_version",BuildConfig.VERSION_NAME).put("ui_version",uiDirectory?.name?.drop(1)?.toIntOrNull() ?: StudentUiUpdates.BUNDLED_VERSION)
                    .put("welcome_complete",StudentWelcome(this@HubActivity).complete).put("welcome_step",StudentWelcome(this@HubActivity).step)
                    .put("media_view",getSharedPreferences("student-display",MODE_PRIVATE).getString("media_view","grid"))
                    .put("capabilities",JSONObject().put("welcome_flow",true).put("resource_covers",true).put("resource_copy",true).put("media_batch",true).put("delete_personal_media",true).put("resource_requests",true).put("open_approved_apps",true).put("uninstall_optional_apps",true).put("usage_access_setup",true).put("support_photo",true).put("theme_preferences",true).put("communication_inbox",true).put("student_chat",true).put("controlled_downloads",true).put("prime_media",true).put("prime_media_covers",true))
                    .put("download_sites",JSONArray(SchoolWebTools.all.mapNotNull { SchoolWebTools.configured(this@HubActivity,it.id) }.map { tool -> JSONObject().put("id",tool.id).put("title",tool.title).put("url",tool.startUrl).put("allowed",ApprovedWebApps.rules(this@HubActivity).allows(tool.startUrl)) }))
                    .put("ui_theme",StudentTheme.preference(this@HubActivity)).put("todo",hub.todo)
                    .put("hidden_keys",JSONArray(hub.hiddenKeys())).put("sync_error",hub.syncError ?: JSONObject.NULL)
                    .put("favorite_keys",JSONArray(hub.favoriteKeys())).put("pinned_keys",JSONArray(hub.pinnedKeys()))
                    .put("setup_progress",SetupProgress(this@HubActivity).snapshot())
                    .put("current_wallpaper_id",sourceItems.firstOrNull { it.optString("kind")=="wallpaper" && "hub:"+it.optString("storage_path")==AgentStore(this@HubActivity).appliedWallpaperUrl }?.optString("id") ?: JSONObject.NULL)
                    .put("last_sync",AgentStore(this@HubActivity).lastCheckInAt)
                    .put("school_sync",SettingsSync.snapshot(this@HubActivity))
                    .put("device",cachedDevice).put("battery",DeviceInfo.batteryDiagnostics(this@HubActivity))
                    .put("prime_id_qr",PrimeIdQr.dataUri(catalog.optString("prime_id")).let { it ?: JSONObject.NULL })
                    .put("installed_apps_count",cachedAppCount)
                hub.profileDraft?.let { catalog.put("student_profile",it).put("profile_pending",true) }
                catalog.getJSONObject("capabilities").put("favorites",true)
                val pendingActions=HubTasks(this@HubActivity).pending()
                val localReads=pendingActions.filter { it.optString("action")=="support_read" }.flatMap { task ->
                    val ids=task.getJSONObject("payload").optJSONArray("ids") ?: JSONArray()
                    (0 until ids.length()).map { ids.getString(it) }
                }.toSet()
                val localDeletes=pendingActions.filter { it.optString("action")=="support_delete" }.map { it.getJSONObject("payload").optString("id") }.toSet()
                catalog.optJSONArray("support_messages")?.let { messages -> for(i in 0 until messages.length()) {
                    val message=messages.getJSONObject(i)
                    if(message.optString("id") in localReads)message.put("read",true)
                    if(message.optString("id") in localDeletes)message.put("deleted_at","pending").put("body","Deleting message?").remove("attachment_data")
                } }
                catalog.put("pending_support",JSONArray(HubTasks(this@HubActivity).all().filter { it.optString("action") in setOf("support","name_appeal","support_photo","support_post","bug_report") && it.optString("status") !in setOf("done","superseded") }.map {
                    JSONObject().put("body",if(it.optString("action")=="support_photo")"Photo for support" else it.getJSONObject("payload").optString("body")).put("status",it.optString("status"))
                }))
                catalog.put("pending_chat",JSONArray(HubTasks(this@HubActivity).all().filter { it.optString("action").startsWith("chat_") && it.optString("status") !in setOf("done","superseded") }.map {
                    JSONObject().put("action",it.optString("action")).put("payload",it.optJSONObject("payload") ?: JSONObject()).put("status",it.optString("status"))
                }))
                catalog.toString()
            }
            if (ready && data!=lastState) {
                val quoted=withContext(Dispatchers.Default) { JSONObject.quote(data) }
                web.evaluateJavascript("window.receiveState($quoted)") {
                    if(intent.getBooleanExtra("open_support",false)) {
                        intent.removeExtra("open_support");web.evaluateJavascript("window.openSupport()",null)
                    }
                    if(intent.getBooleanExtra("open_chat",false)) {
                        intent.removeExtra("open_chat");web.evaluateJavascript("window.openSupport()",null)
                    }
                    if(intent.getBooleanExtra(EXTRA_OPEN_PASSWORD,false)) {
                        intent.removeExtra(EXTRA_OPEN_PASSWORD);web.evaluateJavascript("window.openPasswordSettings?.()",null)
                    }
                };lastState=data
            }
          } finally { refreshing=false }
        }
    }
    private fun pinOnce(force: Boolean = false) {
        val prefs=getSharedPreferences("student-hub",MODE_PRIVATE); val shortcuts=getSystemService(ShortcutManager::class.java)
        if ((force || !prefs.getBoolean("pin_requested",false)) && shortcuts.isRequestPinShortcutSupported && shortcuts.pinnedShortcuts.none { it.id=="student-hub" }) runCatching {
            shortcuts.requestPinShortcut(ShortcutInfo.Builder(this,"student-hub").setShortLabel("PrimeSecure")
                .setIcon(android.graphics.drawable.Icon.createWithResource(this,R.drawable.robokorda))
                .setIntent(Intent(this,HubActivity::class.java).setAction(Intent.ACTION_VIEW)).build(),null)
            prefs.edit().putBoolean("pin_requested",true).apply()
        }
        if (force) toast("Your Primebook launcher controls shortcut placement and whether it can be unpinned.")
    }
    inner class Bridge {
        @JavascriptInterface fun request(raw:String) {
            if(raw.length>120000) return
            scope.launch {
                try {
                    val a=JSONObject(raw)
                    if (offlineFirstBootTest) {
                        when (a.getString("action")) {
                            "ui_ready" -> if (!uiConfirmed) { uiConfirmed=true; web.removeCallbacks(uiTimeout); StudentUiUpdates.accept(this@HubActivity) }
                            "welcome_step" -> { StudentWelcome(this@HubActivity).advance(a.getInt("step")); refresh() }
                            "welcome_complete" -> { StudentWelcome(this@HubActivity).finish(); refresh() }
                            "refresh" -> refresh()
                            "theme" -> { StudentTheme.save(this@HubActivity,a.getString("value")); StudentTheme.applyWindow(this@HubActivity); refresh() }
                            "pin" -> pinOnce(true)
                            else -> toast("This test workspace will connect after server enrollment is available.")
                        }
                        return@launch
                    }
                    when(a.getString("action")) {
                        "favorite","pin" -> {
                            check(AgentStore(this@HubActivity).isEnrolled && AgentStore(this@HubActivity).lastStatus=="active") { "This workspace is unavailable." }
                            val student=a.getString("student_id");val device=a.getString("device_id")
                            check(student==(hub.catalog.stringOrNull("student_id") ?: "") && device==AgentStore(this@HubActivity).deviceId) { "This enrollment has changed. Reopen your workspace." }
                            val key=a.getString("key");val value=a.getBoolean("value")
                            // Removing stale references is allowed; adding requires a current approved/listed item.
                            if(value) when {
                                key.startsWith("item:") -> check(hub.items().any { it.optString("id")==key.removePrefix("item:") && it.optString("kind") in setOf("resource","media") }) { "This item is no longer in your library." }
                                key.startsWith("folder:") -> {
                                    val path=a.getJSONArray("folder");check(path.length() in 1..3)
                                    val parts=(0 until path.length()).map { path.getString(it) }
                                    val expected=when(parts.size) { 1->"form:"+parts[0];2->"subject:"+parts.joinToString(":");else->"category:"+parts.joinToString(":") }
                                    check(key=="folder:$expected" && hub.items().any { item -> item.optString("kind")=="resource" && parts.withIndex().all { (n,part)->item.optString(listOf("form_level","subject","category")[n],listOf("All levels","General","Notes")[n])==part } }) { "This folder is no longer in your library." }
                                }
                                key.startsWith("media:") -> {
                                    val path=key.removePrefix("media:")
                                    check(mediaIndexedDevice==AgentStore(this@HubActivity).deviceId) { "Refresh Media first." }
                                    val expected=mediaDeletionEntries[path] ?: error("Refresh Media first.")
                                    val file=withContext(Dispatchers.IO) { FileManager(AgentStore(this@HubActivity),this@HubActivity).checkedFile(path) }
                                    check(MediaDeletion.snapshot(file)==expected) { "This file changed. Refresh Media first." }
                                }
                                else -> error("Invalid library reference.")
                            }
                            withContext(Dispatchers.IO) { if(a.getString("action")=="favorite")hub.favorite(key,value,student) else hub.pin(key,value,student) }
                            if(student==(hub.catalog.stringOrNull("student_id") ?: "") && device==AgentStore(this@HubActivity).deviceId)
                                web.evaluateJavascript("window.receiveLibraryPreferences?.(${JSONObject.quote(JSONObject().put("device_id",device).put("student_id",student).put("favorite_keys",JSONArray(hub.favoriteKeys())).put("pinned_keys",JSONArray(hub.pinnedKeys())).toString())})",null)
                            refresh()
                        }
                        "media_view" -> { val value=a.optString("value");if(value in setOf("grid","list"))getSharedPreferences("student-display",MODE_PRIVATE).edit().putString("media_view",value).apply() }
                        "ui_ready" -> if (!uiConfirmed) { uiConfirmed=true; web.removeCallbacks(uiTimeout); StudentUiUpdates.accept(this@HubActivity) }
                        "refresh" -> refresh()
                        "todo" -> { hub.todo = JSONObject().put("ticked",a.optJSONArray("ticked") ?: JSONArray()).put("collapsed",a.opt("collapsed")) }
                        "theme" -> {
                            StudentTheme.save(this@HubActivity,a.getString("value"))
                            StudentTheme.applyWindow(this@HubActivity);web.setBackgroundColor(StudentTheme.background(this@HubActivity));refresh()
                        }
                        "retry_task" -> { withContext(Dispatchers.IO) { val tasks=HubTasks(this@HubActivity);tasks.retry(a.getString("id"));if(tasks.all().any { it.optString("id")==a.getString("id")&&it.optString("action")=="web_download" })WebMediaWorker.schedule(this@HubActivity,a.getString("id")) }; OfflineWorker.schedule(this@HubActivity);HubSync.schedule(this@HubActivity);refresh() }
                        "photo" -> {
                            pickingPhoto=true
                            try { startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE),804) }
                            catch(_:android.content.ActivityNotFoundException) {
                                val snapshot=withContext(Dispatchers.IO) { TelemetryWorker.snapshot(this@HubActivity) }.optJSONArray("entries") ?: JSONArray()
                                val pictures=(0 until snapshot.length()).map { snapshot.getJSONObject(it) }.filter { it.optString("mime").startsWith("image/")&&!it.optBoolean("dir") }.take(100)
                                check(pictures.isNotEmpty()) { "Add a picture to your Primebook's Pictures folder, then try again." }
                                android.app.AlertDialog.Builder(this@HubActivity).setTitle("Choose a profile picture").setItems(pictures.map { it.optString("name") }.toTypedArray()) { _,index ->
                                    val file=FileManager(AgentStore(this@HubActivity),this@HubActivity).checkedFile(pictures[index].getString("path"))
                                    onActivityResult(804,RESULT_OK,Intent().setData(android.net.Uri.fromFile(file)))
                                }.setNegativeButton("Cancel") { _,_ -> pickingPhoto=false }.show()
                            }
                        }
                        "welcome_step" -> { StudentWelcome(this@HubActivity).advance(a.getInt("step")); refresh() }
                        "welcome_complete" -> { StudentWelcome(this@HubActivity).finish(); refresh() }
                        "media_access" -> { if(android.os.Build.VERSION.SDK_INT>=30) startActivity(Intent(android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,android.net.Uri.parse("package:$packageName"))) }
                        "recovery" -> { PasswordRecovery.activate(this@HubActivity); toast("Confirm your device password if Android asks. Recovery readiness is shown in About Device.");refresh() }
                        "usage_access" -> UsageReporter.openAccessSettings(this@HubActivity)
                        "support_photo" -> SupportCaptureActivity.start(this@HubActivity)
                        "choose_attachment" -> chooseAttachment()
                        "support_post","bug_report" -> {
                            val payload=JSONObject().put("body",a.getString("body")).put("image",a.optString("image"))
                            if(a.getString("action")=="bug_report")payload.put("details",a.getJSONObject("details"))
                            enqueue(a.getString("action"),payload,if(a.getString("action")=="bug_report")"Bug report to RoboKorda" else "Message to RoboKorda")
                        }
                        "support_delete" -> enqueue("support_delete",JSONObject().put("id",a.getString("id")),"Delete support message")
                        "support_read" -> {
                            val ids=a.getJSONArray("ids");check(ids.length()<=200)
                            withContext(Dispatchers.IO) { HubTasks(this@HubActivity).enqueue("support_read",JSONObject().put("ids",ids),"Read support replies") };OfflineWorker.schedule(this@HubActivity)
                            Notifications.cancelSupport(this@HubActivity)
                        }
                        "chat_search" -> {
                            val query=a.optString("query").trim();check(query.length <= 40) { "Search text is too long." }
                            val result=withContext(Dispatchers.IO) { SupabaseApi(AgentStore(this@HubActivity)).rpc("device_chat_directory",JSONObject().put("p_query",query).put("p_limit",50),schema="primesecure") }
                            if(ready)web.evaluateJavascript("window.receiveChatDirectory?.(${JSONObject.quote(result.toString())})",null)
                        }
                        "chat_presence" -> {
                            if(!Connectivity.online(this@HubActivity))return@launch
                            val target=a.optString("device_id").takeIf { it.isNotBlank() }
                            withContext(Dispatchers.IO) { SupabaseApi(AgentStore(this@HubActivity)).rpc("device_chat_presence",JSONObject().put("p_target_device_id",target ?: JSONObject.NULL).put("p_typing",a.optBoolean("typing")),schema="primesecure") }
                        }
                        "chat_action" -> {
                            val action=a.getString("type")
                            check(action in setOf("chat_request","chat_respond","chat_cancel","chat_send","chat_read","chat_block","chat_unblock","chat_preference")) { "Unsupported chat action." }
                            enqueue(action,a.optJSONObject("payload") ?: JSONObject(),when(action) {
                                "chat_send"->"Chat message";"chat_request"->"Friend request";"chat_respond"->"Friend request response";"chat_block"->"Block student";"chat_unblock"->"Unblock student";else->"Chat update"
                            })
                            if(action=="chat_read")Notifications.cancelStudentChat(this@HubActivity)
                        }
                        "device_password" -> {
                            // Students set and change their own device password here (Settings' screen-lock
                            // pages send them to this form). The school can still reset it if it is forgotten.
                            PasswordRecovery.activate(this@HubActivity)
                            if(PasswordRecovery.status(this@HubActivity)=="ready") {
                                PasswordRecovery.reset(this@HubActivity,a);toast("Done! Your device password is set. Forgot it one day? Your school can reset it, no files lost.")
                                runtimeAt=0L;refresh()
                                val chosen=a.getString("password")
                                launch { runCatching { PasswordVault.upload(this@HubActivity,chosen) }.onFailure { DeviceLog.event(this@HubActivity,"warning","recovery","password_vault_upload_failed",it) } }
                            } else toast("One quick step first: confirm your current password when Android asks, then try again.")
                        }
                        "sync" -> { HubSync.schedule(this@HubActivity, force=true); OfflineWorker.schedule(this@HubActivity, force=true); CheckInWorker.runNow(this@HubActivity); SetupProgress.reportSoon(this@HubActivity, final=true); TelemetryWorker.schedule(this@HubActivity); toast("Refreshing the school catalog now. Saved downloads will resume."); delay(1000); refresh() }
                        "pin" -> pinOnce(true)
                        "hide" -> { withContext(Dispatchers.IO) { hub.hide(a.getString("key"),a.getBoolean("value")) }; refresh() }
                        "message" -> {
                            val m=hub.message(a.getString("id")) ?: error("Message unavailable"); val p=m.getJSONObject("payload")
                            startActivity(MessageActivity.intent(this@HubActivity,m.getString("id"),p.optString("title"),p.optString("body"),p.optString("from")))
                        }
                        "reply" -> {
                            enqueue("reply",JSONObject().put("command_id",a.getString("id")).put("body",a.getString("body")).put("anonymous",a.optBoolean("anonymous")),"Reply to school")
                        }
                        "profile" -> { val profile=a.getJSONObject("profile");withContext(Dispatchers.IO) { hub.profileDraft=profile };enqueue("profile",profile,"Profile details");refresh() }
                        "support","name_appeal" -> enqueue(a.getString("action"),JSONObject().put("body",a.getString("body")),if(a.getString("action")=="support") "Message to RoboKorda" else "Name correction request")
                        "open_app" -> {
                            val item=withContext(Dispatchers.IO) { hub.items().find { it.optString("id")==a.getString("id") && it.optString("kind")=="app" } } ?: error("This app is no longer approved by your school.")
                            check(AgentStore(this@HubActivity).lastStatus=="active") { "Your school has restricted this device." }
                            ApprovedWebApps.open(this@HubActivity,item)
                        }
                        "prime_media_terms" -> startActivity(Intent(this@HubActivity,PrimeMediaLegalActivity::class.java).putExtra("document",if(a.optString("id")=="privacy")"privacy" else "terms"))
                        "prime_media_search" -> {
                            check(Connectivity.online(this@HubActivity)) { "Connect to the internet to search YouTube. Your downloaded files are still available." }
                            val request=a.optString("request_id");val query=a.optString("query").trim();val channel=a.optString("channel")
                            try {
                                val results=PrimeMediaClient.search(this@HubActivity,query,channel)
                                web.evaluateJavascript("window.receivePrimeMedia(${JSONObject.quote(JSONObject().put("request_id",request).put("items",results).toString())})",null)
                            } catch(e:Exception) { if(e is CancellationException)throw e;web.evaluateJavascript("window.receivePrimeMedia(${JSONObject.quote(JSONObject().put("request_id",request).put("error",Connectivity.message(e)).toString())})",null) }
                        }
                        "prime_media_play" -> {
                            val id=a.getString("id");check(Connectivity.online(this@HubActivity)) { "Connect to the internet to watch this video." }
                            check(PrimeMediaClient.approved(this@HubActivity,id)) { "This video is no longer approved. Search again or choose from your school collection." }
                            startActivity(Intent(this@HubActivity,PrimeMediaPlayerActivity::class.java).putExtra("video_id",id))
                        }
                        "prime_media_download","prime_media_file" -> {
                            check(AgentStore(this@HubActivity).lastStatus=="active"&&hub.catalog.optJSONObject("prime_media")?.optBoolean("enabled")==true) { "Prime Media is unavailable for this device." }
                            val item=hub.items().find { it.optString("id")==a.getString("id")&&it.optString("kind")=="media" } ?: error("This file is no longer approved.")
                            val file=hub.resourceFile(item)
                            if(a.getString("action")=="prime_media_file"&&file.exists())openFile(file,item.getString("mime_type"))
                            else enqueue("media_download",JSONObject().put("item_id",item.getString("id")),item.getString("title"),"media:${item.getString("id")}")
                        }
                        "open_school_site" -> {
                            val tool=SchoolWebTools.configured(this@HubActivity,a.getString("id")) ?: error("This website is unavailable.")
                            check(AgentStore(this@HubActivity).lastStatus=="active"&&ApprovedWebApps.rules(this@HubActivity).allows(tool.startUrl)) { "Your school needs to approve this website in Settings > Web filtering." }
                            check(Connectivity.online(this@HubActivity)) { "Connect to the internet to search this website. Your saved files are still available in Media." }
                            startActivity(Intent(this@HubActivity,WebAppActivity::class.java).setData(android.net.Uri.parse(tool.startUrl)).putExtra("school_web_tool",tool.id))
                        }
                        "install" -> {
                            val item=hub.items().find { it.optString("id")==a.getString("id") && it.optString("kind")=="app" } ?: error("This app is unavailable.")
                            enqueue("install",JSONObject().put("item_id",item.getString("id")).put("force",true),item.getString("title"),"install:${item.getString("id")}")
                        }
                        "uninstall" -> {
                            val item=hub.items().find { it.optString("id")==a.getString("id") && it.optString("kind")=="app" } ?: error("This app is unavailable.")
                            val pkg=item.optString("package_name")
                            check(pkg!=packageName && InitialSetup.requiredApps(hub.catalog,hub.items()).none { it.optString("package_name")==pkg }) { "Your school requires this app. It cannot be removed." }
                            // The worker checks a fresh authenticated catalogue before making any change.
                            enqueue("uninstall",JSONObject().put("item_id",item.getString("id")),"Remove ${item.getString("title")}","uninstall:${item.getString("id")}")
                        }
                        "wallpaper" -> {
                            check(hub.catalog.optBoolean("allow_wallpaper_choice")) { "Your school has set a fixed wallpaper." }
                            val item=hub.items().find { it.optString("id")==a.getString("id") && it.optString("kind")=="wallpaper" } ?: error("Wallpaper unavailable")
                            check(!wallpaperBusy) { "A wallpaper is being applied. Please wait a moment." }
                            if(hub.prepareResourceFile(item) != null) {
                                wallpaperBusy=true
                                try {
                                PolicyApplier(this@HubActivity,AgentStore(this@HubActivity)).setWallpaper("hub:"+item.getString("storage_path"))
                                AgentStore(this@HubActivity).appliedWallpaperUrl="hub:"+item.getString("storage_path")
                                withContext(Dispatchers.IO) { hub.localWallpaper=item.getString("id") };enqueue("wallpaper",JSONObject().put("item_id",item.getString("id")),"Wallpaper preference")
                                toast("Wallpaper applied from your offline library.")
                                refresh()
                                } finally { wallpaperBusy=false }
                            } else { HubSync.schedule(this@HubActivity);toast("This wallpaper has not downloaded yet. Check Background tasks, then choose it when ready.") }
                        }
                        "request_app" -> enqueue("request_app",JSONObject().put("name",a.getString("name")).put("reason",a.optString("reason")),"App request")
                        "request_resource" -> enqueue("request_resource",JSONObject().put("name",a.getString("name")).put("reason",a.optString("reason")).put("resource_type",a.optString("resource_type")).put("form_level",a.optString("form_level")).put("subject",a.optString("subject")),"Learning material request")
                        "copy_resources" -> {
                            val ids=a.getJSONArray("ids");check(ids.length() in 1..100) { "Select up to 100 resources." }
                            val selected=(0 until ids.length()).map { n -> hub.items().find { it.optString("id")==ids.getString(n)&&it.optString("kind")=="resource" } ?: error("Resource unavailable") }
                            val prepared=withContext(Dispatchers.IO) { selected.map { hub.prepareResourceFile(it) } }
                            check(prepared.all { it?.isFile==true }) { "Save the selected resources offline before copying." }
                            withContext(Dispatchers.IO) { selected.zip(prepared).forEach { (item,file) -> PersonalCopies.copy(file!!,item.optString("title")) } }
                            toast("Copied to Documents / PrimeSecure Copies. Your school originals are unchanged.")
                        }
                        "copy_media" -> {
                            val requested=a.optJSONArray("paths") ?: JSONArray().put(a.getString("path"))
                            check(requested.length() in 1..100) { "Select up to 100 files." }
                            check(mediaIndexedDevice==AgentStore(this@HubActivity).deviceId) { "Refresh Media first." }
                            val paths=(0 until requested.length()).map { requested.getString(it) }.distinct()
                            withContext(Dispatchers.IO) {
                                paths.forEach { path ->
                                    val expected=mediaDeletionEntries[path] ?: error("Refresh Media first.")
                                    val file=FileManager(AgentStore(this@HubActivity),this@HubActivity).checkedFile(path)
                                    check(MediaDeletion.snapshot(file)==expected) { "The file changed. Refresh Media first." }
                                    PersonalCopies.copy(file,file.nameWithoutExtension)
                                }
                            }
                            toast("Copies saved in Documents / PrimeSecure Copies.")
                            web.evaluateJavascript("window.refreshVisibleMedia?.()",null)
                        }
                        "resource" -> {
                            val item=hub.items().find { it.getString("id")==a.getString("id") && it.optString("kind")=="resource" } ?: error("Resource unavailable")
                            val file=withContext(Dispatchers.IO) { hub.prepareResourceFile(item) }
                            if(file==null) { HubSync.schedule(this@HubActivity); toast("Download queued. Keep your Primebook online.") }
                            else openFile(file,item.optString("mime_type","application/octet-stream"))
                        }
                        "files" -> {
                            val listing=withContext(Dispatchers.IO) { FileManager(AgentStore(this@HubActivity),this@HubActivity).list(JSONObject().put("path",a.optString("path"))) }
                            web.evaluateJavascript("window.receiveFiles(${JSONObject.quote(listing.toString())})",null)
                        }
                        "media" -> {
                            val listing=withContext(Dispatchers.IO) {
                                if(!FileManager.hasAccess()) JSONObject().put("entries",JSONArray()).put("error","Media access is not enabled. Ask your school administrator to enable PrimeSecure all-files access.")
                                else {
                                    val root=android.os.Environment.getExternalStorageDirectory().canonicalFile
                                    val roots=mutableMapOf(root to "")
                                    if(hub.catalog.optJSONObject("management")?.optBoolean("block_usb_storage")!=true)
                                        File("/storage").listFiles()?.filter { it.isDirectory&&it.name.matches(Regex("[0-9a-fA-F]{4}-[0-9a-fA-F]{4}")) }?.forEach { roots[it.canonicalFile]="@usb/${it.name}" }
                                    val result=MediaDiscovery.scan(roots)
                                    val entries=JSONArray()
                                    mediaCoverPaths.clear();mediaDeletionEntries.clear();mediaIndexedDevice=AgentStore(this@HubActivity).deviceId
                                    result.files.forEach { (path,file)->
                                        mediaDeletionEntries[path]=MediaDeletion.snapshot(file)
                                        val entry=JSONObject().put("path",path).put("name",file.name).put("dir",false).put("size",file.length()).put("modified",file.lastModified())
                                        if(file.extension.lowercase() !in setOf("doc","docx","odt","rtf","txt","epub","xls","xlsx","ppt","pptx")) {
                                            val key=LocalMediaCovers.token(AgentStore(this@HubActivity).deviceId,path,file);mediaCoverPaths[key]=path;entry.put("cover_key",key)
                                        }
                                        entries.put(entry)
                                    }
                                    JSONObject().put("path","").put("entries",entries).put("truncated",result.truncated).put("inaccessible_folders",result.inaccessible)
                                }
                            }
                            web.evaluateJavascript("window.receiveFiles(${JSONObject.quote(listing.toString())})",null)
                        }
                        "delete_media" -> confirmMediaDeletion(listOf(a.getString("path")))
                        "delete_media_batch" -> { val paths=a.getJSONArray("paths");check(paths.length() in 1..100);confirmMediaDeletion((0 until paths.length()).map { paths.getString(it) }.distinct()) }
                        "open_file" -> { val file=FileManager(AgentStore(this@HubActivity),this@HubActivity).checkedFile(a.getString("path")); openFile(file,MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream") }
                    }
                } catch(e:Exception) {
                    if(e is CancellationException) throw e
                    toast(Connectivity.message(e))
                    if(ready) web.evaluateJavascript("window.actionFailed(${JSONObject.quote(Connectivity.message(e))})",null)
                }
            }
        }
    }

    private fun offlineFirstBootState(): JSONObject {
        val test = FirstBootTestStore(this)
        return JSONObject()
            .put("device_id", "offline-first-boot-test")
            .put("student_id", "TEST")
            .put("enrolled", true)
            .put("authenticated", true)
            .put("status", "active")
            .put("student_name", test.studentName)
            .put("school_name", test.school)
            .put("items", JSONArray())
            .put("messages", JSONArray())
            .put("tasks", JSONArray())
            .put("hidden_keys", JSONArray())
            .put("favorite_keys", JSONArray())
            .put("pinned_keys", JSONArray())
            .put("online", Connectivity.online(this))
            .put("agent_version", BuildConfig.VERSION_NAME)
            .put("ui_version", StudentUiUpdates.BUNDLED_VERSION)
            .put("welcome_complete", StudentWelcome(this).complete)
            .put("welcome_step", StudentWelcome(this).step)
            .put("runtime", JSONObject().put("recovery", "unsupported").put("usage", JSONObject().put("usage_access", true)))
            .put("capabilities", JSONObject().put("welcome_flow", true))
            .put("setup_progress", JSONObject())
            .put("device", JSONObject().put("model", android.os.Build.MODEL).put("os_version", android.os.Build.VERSION.RELEASE))
    }
    private fun confirmMediaDeletion(paths:List<String>) {
        if(deletingMedia)return
        val device=AgentStore(this).deviceId
        check(device!=null&&mediaIndexedDevice==device&&AgentStore(this).lastStatus=="active") { "Refresh Media before deleting files." }
        val selected=paths.associateWith { mediaDeletionEntries[it] ?: error("Only personal files listed in Media can be deleted. Refresh Media.") }
        deletingMedia=true
        android.app.AlertDialog.Builder(this).setTitle(if(paths.size==1) "Delete file?" else "Delete ${paths.size} files?")
            .setMessage("Permanently delete " + (if(paths.size==1) File(selected.values.first().canonicalPath).name else "${paths.size} selected personal files") + "? This cannot be undone.")
            .setNegativeButton("Cancel") { _,_ -> deletingMedia=false }.setOnCancelListener { deletingMedia=false }
            .setPositiveButton("Delete") { _,_ -> scope.launch {
                var removed=0
                try {
                    for((path,expected) in selected) {
                        withContext(Dispatchers.IO) {
                            val store=AgentStore(this@HubActivity)
                            check(store.isEnrolled&&store.deviceId==device&&store.lastStatus=="active") { "This device is no longer available." }
                            val file=FileManager(store,this@HubActivity).checkedFile(path)
                            MediaDeletion.delete(file,expected)
                            hub.favorite("media:$path",false);hub.pin("media:$path",false)
                            mediaDeletionEntries.remove(path);mediaCoverPaths.entries.removeAll { it.value==path }
                            runCatching { android.media.MediaScannerConnection.scanFile(this@HubActivity,arrayOf(file.path),null,null) }
                        }
                        removed++
                        web.evaluateJavascript("window.mediaFileDeleted?.(${JSONObject.quote(path)})",null)
                    }
                    toast("$removed file(s) deleted.")
                } catch(e:Exception) { if(e is CancellationException)throw e;toast("$removed file(s) deleted. "+Connectivity.message(e)) }
                finally { deletingMedia=false }
            } }.show()
    }
    private fun openFile(file:File,mime:String) {
        val extension=file.extension.lowercase()
        val kind=when { mime=="application/pdf" || extension in setOf("pdf","epub") -> "books";mime.startsWith("image/")->"images";mime.startsWith("video/")->"videos";mime.startsWith("audio/")->"music";else->"documents" }
        val management=hub.catalog.optJSONObject("management")
        val preferred=management?.optJSONObject("viewer_packages")?.optString(kind)?.takeIf { it.isNotBlank() }
        // A viewer is a preference, never an exception to the school's app approval.
        val approved=hub.items().any { it.optString("kind")=="app" && it.optString("package_name")==preferred }
        if(preferred!=null && approved) runCatching {
            val uri=FileProvider.getUriForFile(this,"$packageName.resources",file)
            startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,mime).setPackage(preferred).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        }.onSuccess { return }.onFailure { toast("Your selected viewer is unavailable for this file. Opening the built-in viewer instead.") }
        if(mime=="application/pdf" || extension=="pdf") { startActivity(Intent(this,PdfActivity::class.java).putExtra("path",file.path));return }
        if(mime.startsWith("image/") || mime.startsWith("audio/") || mime.startsWith("video/") || extension in setOf("docx","txt","epub","odt")) {
            startActivity(Intent(this,MediaActivity::class.java).putExtra("path",file.path).putExtra("mime",mime));return
        }
        toast("No approved viewer can open this format. Ask your school to select one in Apps → Media viewers.")
    }
    private fun toast(message:String)=Toast.makeText(this,message,Toast.LENGTH_LONG).show()
    private suspend fun enqueue(action:String,payload:JSONObject,title:String,key:String?=null) {
        withContext(Dispatchers.IO) { HubTasks(this@HubActivity).enqueue(action,payload,title,key) };OfflineWorker.schedule(this)
        toast("Saved on this Primebook. ${if(Connectivity.online(this)) "Processing in the background." else "Waiting for internet."} Check Background tasks.")
        refresh()
    }
    private fun chooseAttachment() {
        if(pickingAttachment)return
        pickingAttachment=true;attachmentDevice=AgentStore(this).deviceId
        val chooser=Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE)
        try { startActivityForResult(chooser,805) }
        catch(_:android.content.ActivityNotFoundException) {
            scope.launch {
                try {
                    val snapshot=withContext(Dispatchers.IO) { TelemetryWorker.snapshot(this@HubActivity) }.optJSONArray("entries") ?: JSONArray()
                    val pictures=(0 until snapshot.length()).map { snapshot.getJSONObject(it) }.filter { !it.optBoolean("dir")&&it.optString("mime").startsWith("image/") }.take(200)
                    check(pictures.isNotEmpty()) { "Take a screenshot first and save it in Pictures or Screenshots, then try again." }
                    android.app.AlertDialog.Builder(this@HubActivity).setTitle("Choose an image or screenshot").setItems(pictures.map { it.optString("name") }.toTypedArray()) { _,index ->
                        val file=FileManager(AgentStore(this@HubActivity),this@HubActivity).checkedFile(pictures[index].getString("path"))
                        onActivityResult(805,RESULT_OK,Intent().setData(android.net.Uri.fromFile(file)))
                    }.setNegativeButton("Cancel") { _,_ -> pickingAttachment=false }.setOnCancelListener { pickingAttachment=false }.show()
                } catch(e:Exception) { pickingAttachment=false;if(e is CancellationException)throw e;toast(Connectivity.message(e)) }
            }
        }
    }
    @Deprecated("Activity result compatibility")
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode==803) { CheckInWorker.runNow(this);refresh() }
        if(requestCode==805 && pickingAttachment) {
            pickingAttachment=false
            val selectedDevice=attachmentDevice;attachmentDevice=null
            if(selectedDevice!=AgentStore(this).deviceId)return
            if(resultCode!=RESULT_OK||data?.data==null)return
            val uri=data.data!!
            scope.launch {
                try {
                    val image=withContext(Dispatchers.IO) { AttachmentImages.read(this@HubActivity,uri) }
                    if(ready&&selectedDevice==AgentStore(this@HubActivity).deviceId)web.evaluateJavascript("window.receiveAttachment(${JSONObject.quote(image)})",null)
                } catch(e:Exception) { if(e is CancellationException)throw e;toast(Connectivity.message(e)) }
            }
        }
        if(requestCode==804 && pickingPhoto) {
            pickingPhoto=false
            val uri=data?.data ?: return
            scope.launch {
                try {
                    val photo=withContext(Dispatchers.IO) {
                        val bounds=android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds=true }
                        contentResolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it,null,bounds) }
                        check(bounds.outWidth>0&&bounds.outHeight>0) { "Choose a valid image." }
                        bounds.inJustDecodeBounds=false;bounds.inSampleSize=maxOf(1,maxOf(bounds.outWidth,bounds.outHeight)/256)
                        val bitmap=contentResolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it,null,bounds) } ?: error("Could not read the image.")
                        val out=java.io.ByteArrayOutputStream();bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG,70,out);bitmap.recycle()
                        check(out.size()<=65000) { "Choose a smaller profile picture." }
                        "data:image/jpeg;base64,"+android.util.Base64.encodeToString(out.toByteArray(),android.util.Base64.NO_WRAP)
                    }
                    if(ready)web.evaluateJavascript("window.receivePhoto(${JSONObject.quote(photo)})",null)
                } catch(e:Exception) { toast(Connectivity.message(e)) }
            }
        }
    }
}
