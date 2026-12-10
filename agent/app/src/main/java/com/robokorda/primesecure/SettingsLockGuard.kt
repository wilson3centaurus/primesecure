package com.robokorda.primesecure

import android.app.Activity
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.PowerManager
import android.view.Gravity
import android.widget.LinearLayout
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Android 11 has no Device Owner restriction for the screen-lock settings, so a student could
 * set their own PIN (AdminReceiver.onPasswordChanged removed it again, but the option stayed).
 * On school PrimeBooks this watches for Settings' screen-lock screens and covers them with the
 * school notice, then returns to the desktop. Private PrimeBooks are never affected.
 */
internal object SettingsLockGuard {
    const val SUPPORT_SHORT = "Device passwords are managed by your school. Contact RoboKorda Support if you need a password change."
    const val SUPPORT_LONG = "This PrimeBook is managed by your school. Device passwords are managed by your school so authorised staff can reset them without erasing your work. Contact RoboKorda Support if you need a password change."

    private val settingsPackages = setOf("com.android.settings")
    // ChooseLockGeneric, ChooseLockPassword, ChooseLockPattern, SetupChooseLock*, ConfirmLockPassword,
    // ConfirmLockPattern and their $InternalActivity variants (the screens that set or remove a lock).
    private val lockScreen = Regex("""\.password\.(Setup)?(ChooseLock|ConfirmLock|ConfirmDeviceCredential)\w*(\$\w+)?$""")

    fun isLockScreen(pkg: String?, cls: String?): Boolean =
        pkg in settingsPackages && cls != null && lockScreen.containsMatchIn(cls)

    fun enforced(context: Context): Boolean =
        AdminReceiver.isDeviceOwner(context) && AgentStore(context).isEnrolled && !DeviceOwnershipStore.isPrivate(context)

    fun start(context: Context, scope: CoroutineScope): Job = scope.launch {
        val usage = context.getSystemService(UsageStatsManager::class.java)
        val power = context.getSystemService(PowerManager::class.java)
        var since = System.currentTimeMillis()
        var lastBlock = 0L
        while (isActive) {
            delay(if (power.isInteractive) 600 else 5_000)
            val now = System.currentTimeMillis()
            if (!power.isInteractive) { since = now; continue }
            val hit = runCatching {
                val events = usage.queryEvents(since - 200, now)
                val e = UsageEvents.Event(); var found = false
                while (events.hasNextEvent()) {
                    events.getNextEvent(e)
                    if (e.eventType == UsageEvents.Event.ACTIVITY_RESUMED && isLockScreen(e.packageName, e.className)) found = true
                }
                found
            }.getOrDefault(false)
            since = now
            if (hit && now - lastBlock > 2_000 && runCatching { enforced(context) }.getOrDefault(false)) {
                lastBlock = now
                DeviceLog.event(context, "warning", "policy", "settings_screen_lock_blocked")
                runCatching {
                    context.startActivity(Intent(context, ManagedPasswordNoticeActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION))
                }
            }
        }
    }

    /** Messages Android shows inside Settings for anything the school has blocked. */
    fun applySupportMessages(context: Context, privateDevice: Boolean) {
        val dpm = AdminReceiver.dpm(context); val admin = AdminReceiver.component(context)
        runCatching {
            dpm.setShortSupportMessage(admin, if (privateDevice) null else SUPPORT_SHORT)
            dpm.setLongSupportMessage(admin, if (privateDevice) null else SUPPORT_LONG)
        }
    }
}

/** Shown over Settings' screen-lock screens on school PrimeBooks. OK returns to the desktop. */
class ManagedPasswordNoticeActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val home = { startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); finish() }
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(32), dp(28), dp(32), dp(24))
            background = FirstBootUi.rounded(this@ManagedPasswordNoticeActivity, Color.WHITE, 18, FirstBootUi.line)
            addView(FirstBootUi.text(this@ManagedPasswordNoticeActivity, "Screen lock is managed by your school", 22f, FirstBootUi.navy, true).apply { gravity = Gravity.CENTER })
            addView(FirstBootUi.space(this@ManagedPasswordNoticeActivity, 12))
            addView(FirstBootUi.text(this@ManagedPasswordNoticeActivity,
                "Device passwords are managed by your school so authorised staff can reset them without erasing your work. Contact RoboKorda Support if you need a password change.",
                16f, FirstBootUi.muted).apply { gravity = Gravity.CENTER })
            addView(FirstBootUi.space(this@ManagedPasswordNoticeActivity, 20))
            addView(FirstBootUi.button(this@ManagedPasswordNoticeActivity, "OK") { home() }, LinearLayout.LayoutParams(dp(200), dp(52)))
        }
        setContentView(LinearLayout(this).apply {
            gravity = Gravity.CENTER; setBackgroundColor(Color.parseColor("#CC0B1B33")); setPadding(dp(24), dp(24), dp(24), dp(24))
            addView(card, LinearLayout.LayoutParams(dp(560), LinearLayout.LayoutParams.WRAP_CONTENT))
        })
    }
    @Deprecated("Return to the desktop rather than Settings")
    override fun onBackPressed() { startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); finish() }
    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
}
