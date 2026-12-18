package com.robokorda.primesecure

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.*
import org.json.JSONObject

/** Hands-free first boot for a factory batch. See FactoryAutopilot. */
class FactoryAutopilotActivity : Activity() {
    private class AutopilotFailure(message: String) : Exception(message)

    private val scope = MainScope()
    private var job: Job? = null
    private var stopAlarm: (() -> Unit)? = null
    private val setup by lazy { DeviceSetupStore(this) }
    private val api by lazy { DeviceSetupApi(this) }
    private val steps by lazy { listOf(
        "Joining the ${FactoryAutopilot.ssid} Wi-Fi", "Registering with the factory batch", "Securing this PrimeBook",
        "Applying school policy", "Checking PrimeSecure is up to date", "Finishing and powering off",
    ) }
    private var current = 0
    private var detail = ""

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        start()
    }
    override fun onResume() {
        super.onResume()
        if (!SetupGatePolicy.setupComplete(this)) SetupGatePolicy.enter(this) else holdScreen()
    }

    // ---- Keeping the screen ----
    // Field report (V29/V29b, every unit): something covered or removed this screen after enrolment, the countdown
    // stopped, and PrimeSecure had to be reopened by hand. Hold lock task ourselves after enrolment (enter() stops
    // once setup counts as complete), and if anything still covers or destroys us mid-run, come straight back.
    private var exiting = false
    private val watchdog = android.os.Handler(android.os.Looper.getMainLooper())

    private fun holdScreen() {
        if (!FactoryAutopilot.inProgress || exiting || !AdminReceiver.isDeviceOwner(this)) return
        runCatching {
            val dpm = AdminReceiver.dpm(this); val admin = AdminReceiver.component(this)
            if (!dpm.getLockTaskPackages(admin).contains(packageName)) dpm.setLockTaskPackages(admin, arrayOf(packageName))
            if (android.os.Build.VERSION.SDK_INT >= 28) dpm.setLockTaskFeatures(admin, android.app.admin.DevicePolicyManager.LOCK_TASK_FEATURE_GLOBAL_ACTIONS)
            val am = getSystemService(android.app.ActivityManager::class.java)
            if (am.lockTaskModeState == android.app.ActivityManager.LOCK_TASK_MODE_NONE) startLockTask()
        }.onFailure { DeviceLog.event(this, "warning", "setup", "factory_autopilot_lock_task_refused", it) }
    }

    private fun covered(how: String) {
        val where = steps.getOrNull(current) ?: "?"
        DeviceLog.event(this, "warning", "setup", "factory_autopilot_$how")
        val ctx = applicationContext
        val secret = FactoryAutopilot.requestSecret(ctx) ?: return
        FactoryAutopilot.background { runCatching { DeviceSetupApi(ctx).factoryReport(secret, lastStatus, "$how during: $where".take(60), null, FactoryAutopilot.deviceId(ctx)) } }
    }

    override fun onStop() {
        super.onStop()
        if (!FactoryAutopilot.inProgress || exiting || isChangingConfigurations) return
        covered("covered")
        watchdog.postDelayed({
            if (FactoryAutopilot.inProgress && !exiting && !isDestroyed)
                startActivity(Intent(this, FactoryAutopilotActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
        }, 1_500)
    }
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && !SetupGatePolicy.setupComplete(this)) SetupGatePolicy.configureLikeRequiredNotice(this)
    }
    override fun onDestroy() {
        stopAlarm?.invoke(); scope.cancel(); watchdog.removeCallbacksAndMessages(null)
        if (FactoryAutopilot.inProgress && !exiting && !isChangingConfigurations) {
            // Removed from the screen mid-run (for example lock task cleared): start again; an enrolled run resumes.
            covered("removed")
            val app = applicationContext
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                if (FactoryAutopilot.inProgress) app.startActivity(Intent(app, FactoryAutopilotActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }, 1_000)
        }
        super.onDestroy()
    }
    @Deprecated("Autopilot is stopped from its own buttons") override fun onBackPressed() = Unit

    private fun start() {
        stopAlarm?.invoke(); stopAlarm = null
        job?.cancel()
        exiting = false
        FactoryAutopilot.inProgress = true
        job = scope.launch {
            try {
                if (!FactoryAutopilot.resumeNeeded(this@FactoryAutopilotActivity)) {
                    awaitDeviceOwner()
                    if (!joinWifi()) { fallBack("factory Wi-Fi not found"); return@launch }
                    val result = register() ?: return@launch
                    enroll(result)
                }
                prepare()
                checkAgent()
                complete()
            } catch (e: CancellationException) { throw e }
            catch (e: AutopilotFailure) { fail(e.message ?: "Setup failed.") }
            catch (e: Exception) {
                DeviceLog.event(this@FactoryAutopilotActivity, "error", "setup", "factory_autopilot_failed", e)
                fail(Connectivity.message(e))
            }
        }
    }

    // 0. On the first boot after flashing, the owner bootstrap makes PrimeSecure Device Owner a little after this
    // screen opens. Without it Android hides Wi-Fi scan results (no location grant) and enrolment cannot finish,
    // so wait for it instead of scanning blind and falling back to manual setup.
    private suspend fun awaitDeviceOwner() {
        val ctx = applicationContext
        if (AdminReceiver.isDeviceOwner(ctx)) return
        step(0, "Preparing this PrimeBook…")
        val started = SystemClock.elapsedRealtime()
        while (!AdminReceiver.isDeviceOwner(ctx)) {
            if (SystemClock.elapsedRealtime() - started > 3 * 60_000)
                throw AutopilotFailure("PrimeSecure did not take control of this PrimeBook (not Device Owner). Re-flash it, then try again.")
            detail("Waiting for PrimeSecure to take control of this PrimeBook…")
            delay(1_000)
        }
        DeviceLog.event(this, "info", "setup", "factory_autopilot_owner_ready_after_ms:${SystemClock.elapsedRealtime() - started}")
    }

    // 1. Wi-Fi. Not at the factory (network absent) = manual setup, silently.
    private suspend fun joinWifi(): Boolean {
        step(0, "Looking for ${FactoryAutopilot.ssid}…")
        val ctx = applicationContext
        withContext(Dispatchers.IO) { FactoryAutopilot.prepareWifi(ctx) }
        if (FactoryAutopilot.online(ctx)) return true
        val joined = withContext(Dispatchers.IO) { FactoryAutopilot.joinFactoryWifi(ctx) }
        val started = SystemClock.elapsedRealtime()
        var seen = false
        while (SystemClock.elapsedRealtime() - started < 90_000) {
            if (FactoryAutopilot.online(ctx)) return true
            val visible = withContext(Dispatchers.IO) { FactoryAutopilot.visibleNetworks(ctx) }
            if (FactoryAutopilot.ssid in visible) seen = true
            if (!seen && SystemClock.elapsedRealtime() - started > 30_000 && FactoryAutopilotRules.factoryNetworkAbsent(visible, FactoryAutopilot.ssid)) return false
            detail(if (seen) "Connecting to ${FactoryAutopilot.ssid}…" else "Looking for ${FactoryAutopilot.ssid}…")
            delay(3_000)
        }
        if (seen || joined && FactoryAutopilot.ssid in FactoryAutopilot.visibleNetworks(ctx))
            throw AutopilotFailure("${FactoryAutopilot.ssid} was found but there is no internet. Check the router and Starlink, then press Retry.")
        return false
    }

    // 2. Slot in the open batch. No open batch = manual setup, silently.
    private suspend fun register(): JSONObject? {
        step(1, "Asking the server for a slot…")
        val secret = setup.requestSecret
        val identity = DeviceInfo.collect(this).apply {
            val stable = PrimeBookIdentity.json(this@FactoryAutopilotActivity); stable.keys().forEach { put(it, stable.get(it)) }
        }
        var lastError: Exception? = null
        repeat(4) { attempt ->
            try {
                return api.factoryAutopilot(secret, FactoryAutopilot.proof(secret), identity)
            } catch (e: SetupApiException) {
                if (FactoryAutopilotRules.silentFallback(e.code)) { fallBack(e.code); return null }
                throw AutopilotFailure(FactoryAutopilotRules.message(e.code, e.message ?: "The server refused Factory Autopilot."))
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { lastError = e; detail("Server not reachable, retrying (${attempt + 1}/4)…"); delay(5_000L * (attempt + 1)) }
        }
        throw AutopilotFailure("Could not reach the PrimeSecure server: ${Connectivity.message(lastError ?: IllegalStateException("no answer"))}")
    }

    // 3. Same registration as the manual "Finish without a student".
    private suspend fun enroll(result: JSONObject) {
        step(2, "Registering this PrimeBook…")
        if (!AdminReceiver.isDeviceOwner(this)) throw AutopilotFailure("PrimeSecure is not managing this PrimeBook (not Device Owner). Re-flash it, then try again.")
        val secret = setup.requestSecret
        val deviceId = result.getString("device_id")
        setup.setupMode = result.optString("ownership_mode").ifBlank { SetupMode.STUDENT.wire }
        setup.ownershipMode = result.optString("ownership_mode").takeIf { it.isNotBlank() }
        setup.assignmentStatus = result.optString("assignment_status").takeIf { it.isNotBlank() && it != "null" }
        setup.schoolName = result.optString("school_name").takeIf { it.isNotBlank() }
        setup.studentName = result.optString("student_name").takeIf { it.isNotBlank() && it != "null" }
        setup.classForm = result.optInt("class_form").takeIf { it in 1..6 }?.toString()
        setup.classSection = result.optString("class_section").takeIf { it.matches(Regex("^[A-Z]{1,4}$")) }
        setup.assignmentDate = result.optString("assignment_date").takeIf { it.isNotBlank() && it != "null" }
        val token = result.getString("enroll_token")
        setup.enrollmentKey = token
        FactoryAutopilot.started(this, secret, deviceId, result.optInt("min_agent_code", 0), result.optBoolean("power_off", true))
        SetupEnrollment.enrollAsOwner(this, setup, SetupMode.STUDENT, token)
        report("enrolled", "enrolled")
    }

    // 4. Wait for the same "Ready for school" state the preparation screen waits for, then "Continue".
    private suspend fun prepare() {
        step(3, "Applying school policy…")
        val ctx = applicationContext
        EnrollmentStartup.apply(this); CheckInWorker.runNow(ctx); HubSync.schedule(ctx)
        val started = SystemClock.elapsedRealtime(); var nudged = started
        while (true) {
            val initial = InitialSetup(ctx)
            if (SetupRequirements.readyForDesktop(AdminReceiver.isDeviceOwner(ctx), AgentStore(ctx).isEnrolled, initial.policyReady, initial.catalogReady)) break
            if (SystemClock.elapsedRealtime() - started > 10 * 60_000)
                throw AutopilotFailure("School policy was not applied within 10 minutes.${initial.policyError?.let { "\n$it" } ?: ""}")
            if (SystemClock.elapsedRealtime() - nudged > 60_000) { CheckInWorker.runNow(ctx); nudged = SystemClock.elapsedRealtime() }
            detail(initial.policyError ?: if (FactoryAutopilot.online(ctx)) "Waiting for the server…" else "Waiting for internet…")
            delay(2_000)
        }
        InitialSetup(ctx).finish(); SchoolSetupHome.complete(ctx)
        CheckInWorker.runNow(ctx); HubSync.schedule(ctx); OfflineWorker.schedule(ctx)
    }

    // 5. The agent must be at least the server's active release (it updates itself; the app restarts and resumes here).
    private suspend fun checkAgent() {
        step(4, "Checking PrimeSecure is up to date…")
        val ctx = applicationContext
        val required = FactoryAutopilot.minAgentCode(ctx)
        val mark = SystemClock.elapsedRealtime(); var nudged = mark
        val wallMark = System.currentTimeMillis() // lastCheckInAt is wall-clock time
        while (!FactoryAutopilotRules.agentCurrent(FactoryAutopilot.installedAgentCode(ctx), required)) {
            if (SystemClock.elapsedRealtime() - mark > 10 * 60_000)
                throw AutopilotFailure("PrimeSecure did not update to version $required within 10 minutes. ${AgentStore(ctx).updateError.orEmpty()}")
            if (SystemClock.elapsedRealtime() - nudged > 60_000) { CheckInWorker.runNow(ctx); nudged = SystemClock.elapsedRealtime() }
            detail("Updating PrimeSecure to version $required…")
            delay(3_000)
        }
        // One check-in after setup so the dashboard shows this PrimeBook online (soft: at most 2 minutes).
        while (AgentStore(ctx).lastCheckInAt < wallMark && SystemClock.elapsedRealtime() - mark < 120_000) {
            detail("Reporting to the dashboard…"); delay(3_000)
        }
    }

    // 6. Done: chime, then power off (or open the desktop when the batch says so).
    private suspend fun complete() {
        step(5, "Setup complete")
        val ctx = applicationContext
        val powerOff = FactoryAutopilot.powerOffAfterSetup(ctx)
        report("done", if (powerOff) "powering_off" else "desktop")
        withContext(Dispatchers.IO) { FactoryAutopilot.chime(ctx) }
        if (!powerOff) {
            exiting = true; FactoryAutopilot.finished(ctx); FactoryAutopilot.inProgress = false
            SetupGatePolicy.completeSetup(this); return
        }
        // Do NOT open up the desktop before switching off: unhiding the PrimeOS launcher/apps and leaving lock task
        // here let the launcher and app installs take the screen, and the countdown carried on hidden (it needed
        // PrimeSecure to be opened by hand). The next boot applies the finished desktop (SchoolLauncherActivity).
        for (seconds in 10 downTo 1) { showDone("Powering off in $seconds s"); delay(1_000) }
        FactoryAutopilot.finished(ctx)
        exiting = true // the shutdown screen replaces this one; the watchdog must not fight it
        if (FactoryAutopilot.powerOff(this)) delay(15_000)
        if (!FactoryAutopilot.powerOffDirect(ctx)) {
            FactoryAutopilot.inProgress = false
            SetupGatePolicy.prepareCompletedDesktop(this)
            showDone("Setup complete. Hold the power button to switch off.")
            runCatching { AdminReceiver.dpm(ctx).lockNow() }
        }
    }

    private var lastStatus = "enrolling"
    private suspend fun report(status: String, stage: String, error: String? = null) {
        lastStatus = status
        val secret = FactoryAutopilot.requestSecret(this) ?: setup.requestSecret
        runCatching { api.factoryReport(secret, status, stage, error, FactoryAutopilot.deviceId(this)) }
    }

    private fun fallBack(reason: String) {
        DeviceLog.event(this, "info", "setup", "factory_autopilot_manual:$reason")
        exiting = true; FactoryAutopilot.inProgress = false
        FactoryAutopilot.decline(this)
        FactoryAutopilot.forgetFactoryWifi(this)
        finish()
    }

    private suspend fun fail(message: String) {
        DeviceLog.event(this, "error", "setup", "factory_autopilot_stopped:${steps[current]}")
        report("failed", steps[current].take(60), message)
        stopAlarm = FactoryAutopilot.alarm(applicationContext)
        val enrolled = AgentStore(this).isEnrolled
        val content = FirstBootUi.centered(this, 820).apply {
            addView(FirstBootUi.text(this@FactoryAutopilotActivity, "!", 64f, Color.WHITE, true).apply {
                gravity = Gravity.CENTER; background = FirstBootUi.rounded(this@FactoryAutopilotActivity, RED, 60)
            }, LinearLayout.LayoutParams(dp(110), dp(110)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.space(this@FactoryAutopilotActivity, 14))
            addView(FirstBootUi.title(this@FactoryAutopilotActivity, "Factory setup stopped", 34f).apply { setTextColor(RED) })
            addView(FirstBootUi.subtitle(this@FactoryAutopilotActivity, "Step: ${steps[current]}", 16f))
            addView(FirstBootUi.space(this@FactoryAutopilotActivity, 10))
            addView(FirstBootUi.card(this@FactoryAutopilotActivity).apply {
                addView(FirstBootUi.text(this@FactoryAutopilotActivity, message, 17f, FirstBootUi.navy, true))
                addView(FirstBootUi.text(this@FactoryAutopilotActivity, "Prime ID: ${PrimeBookIdentity.displayId(this@FactoryAutopilotActivity)}", 13f, FirstBootUi.muted))
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(FirstBootUi.space(this@FactoryAutopilotActivity, 14))
            addView(FirstBootUi.button(this@FactoryAutopilotActivity, "Stop alarm", true) { stopAlarm?.invoke(); stopAlarm = null },
                LinearLayout.LayoutParams(dp(560), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.button(this@FactoryAutopilotActivity, "Retry") { start() },
                LinearLayout.LayoutParams(dp(560), dp(56)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.button(this@FactoryAutopilotActivity, if (enrolled) "Open the desktop" else "Set up manually", true) {
                stopAlarm?.invoke(); stopAlarm = null
                exiting = true; FactoryAutopilot.inProgress = false
                if (AgentStore(this@FactoryAutopilotActivity).isEnrolled) {
                    FactoryAutopilot.finished(this@FactoryAutopilotActivity); SetupGatePolicy.completeSetup(this@FactoryAutopilotActivity)
                } else { FactoryAutopilot.decline(this@FactoryAutopilotActivity); finish() }
            }, LinearLayout.LayoutParams(dp(560), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        }
        setContentView(FirstBootUi.screen(this, content, scroll = true))
    }

    private fun step(index: Int, message: String) { current = index; detail = message; renderProgress() }
    private fun detail(message: String) { if (detail != message) { detail = message; renderProgress() } }

    private fun renderProgress() {
        val content = FirstBootUi.centered(this, 820).apply {
            addView(FirstBootUi.text(this@FactoryAutopilotActivity, "⚙", 54f, FirstBootUi.blue, true).apply { gravity = Gravity.CENTER })
            addView(FirstBootUi.title(this@FactoryAutopilotActivity, "Factory Autopilot", 34f))
            addView(FirstBootUi.subtitle(this@FactoryAutopilotActivity, "Setting up this PrimeBook automatically. No need to touch it.", 17f))
            addView(FirstBootUi.space(this@FactoryAutopilotActivity, 16))
            addView(FirstBootUi.card(this@FactoryAutopilotActivity, 20).apply {
                steps.forEachIndexed { index, label ->
                    val done = index < current
                    addView(LinearLayout(this@FactoryAutopilotActivity).apply {
                        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(0, dp(6), 0, dp(6))
                        addView(FirstBootUi.text(this@FactoryAutopilotActivity, if (done) "✓" else if (index == current) "◌" else "○", 22f,
                            if (done) FirstBootUi.green else if (index == current) FirstBootUi.blue else Color.rgb(164, 174, 198), true),
                            LinearLayout.LayoutParams(dp(48), dp(34)))
                        addView(FirstBootUi.text(this@FactoryAutopilotActivity, label, 16f, if (index <= current) FirstBootUi.navy else FirstBootUi.muted, index <= current),
                            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                    })
                }
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(FirstBootUi.space(this@FactoryAutopilotActivity, 10))
            addView(FirstBootUi.text(this@FactoryAutopilotActivity, detail, 14f, FirstBootUi.muted).apply { gravity = Gravity.CENTER })
            addView(FirstBootUi.text(this@FactoryAutopilotActivity, "Prime ID: ${PrimeBookIdentity.displayId(this@FactoryAutopilotActivity)}", 12f, FirstBootUi.muted).apply { gravity = Gravity.CENTER })
        }
        setContentView(FirstBootUi.screen(this, content, scroll = true))
    }

    private fun showDone(message: String) {
        val content = FirstBootUi.centered(this, 760).apply {
            addView(FirstBootUi.text(this@FactoryAutopilotActivity, "✓", 72f, FirstBootUi.green, true).apply { gravity = Gravity.CENTER })
            addView(FirstBootUi.title(this@FactoryAutopilotActivity, "This PrimeBook is set up", 36f))
            addView(FirstBootUi.subtitle(this@FactoryAutopilotActivity, message, 20f))
            addView(FirstBootUi.space(this@FactoryAutopilotActivity, 8))
            addView(FirstBootUi.text(this@FactoryAutopilotActivity, "Prime ID: ${PrimeBookIdentity.displayId(this@FactoryAutopilotActivity)}", 13f, FirstBootUi.muted).apply { gravity = Gravity.CENTER })
        }
        setContentView(FirstBootUi.screen(this, content))
    }

    private fun dp(value: Int) = FirstBootUi.dp(this, value)

    private companion object { val RED: Int = Color.rgb(200, 32, 38) }
}
