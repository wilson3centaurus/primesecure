package com.robokorda.primesecure

import android.app.Activity
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.PowerManager
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Android 11 has no Device Owner restriction for the screen-lock settings, so a student could
 * set their own PIN (AdminReceiver.onPasswordChanged removed it again, but the option stayed).
 * On school PrimeBooks this watches for Settings' screen-lock screens, closes them and opens
 * PrimeSecure at About Device > Device password instead. Private PrimeBooks are never affected.
 */
internal object SettingsLockGuard {
    const val SUPPORT_SHORT = "Set or change your device password in PrimeSecure > About Device. We moved it there so your school can always help you back in."
    const val SUPPORT_LONG = "This PrimeBook is looked after by your school. Your device password lives in PrimeSecure > About Device: set it or change it there any time. " +
        "If you ever forget it, your school can reset it without erasing your work."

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

/**
 * Started over Settings' screen-lock screens on school PrimeBooks. It does not lecture anyone: it
 * sends Settings to the background and opens PrimeSecure right at About Device > Device password,
 * where the student can set or change the password themselves.
 */
class ManagedPasswordNoticeActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // HOME first so Settings' lock screen leaves the foreground, then PrimeSecure on top.
        runCatching { startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        runCatching {
            startActivity(Intent(this, HubActivity::class.java).putExtra(HubActivity.EXTRA_OPEN_PASSWORD, true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
        }
        Toast.makeText(this, "Psst! Your device password lives in PrimeSecure now. We brought you right to it.", Toast.LENGTH_LONG).show()
        finish()
        overridePendingTransition(0, 0)
    }
}
