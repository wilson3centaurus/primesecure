package com.robokorda.primesecure

import android.app.KeyguardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.CookieManager
import android.webkit.WebStorage
import org.json.JSONObject

/**
 * "No student yet" from the dashboard. When this PrimeBook goes from a student back to unassigned,
 * the previous student's traces are removed so the next family starts clean: the old screen lock
 * (cleared with the recovery token, never guessed), the chosen wallpaper, profile draft, school
 * messages, the student's web storage and the welcome/enrolment flags. Safe to repeat.
 */
internal object StudentReset {
    private fun prefs(context: Context) = context.getSharedPreferences("student-reset", Context.MODE_PRIVATE)

    /** Called by DeviceOwnershipStore.observe when the server moves this PrimeBook back to unassigned. */
    fun request(context: Context) { prefs(context).edit().putBoolean("pending", true).commit() }
    fun cancel(context: Context) { prefs(context).edit().remove("pending").commit() }

    /** Pure rule, unit-tested: whether to clean now. */
    fun shouldRun(unassignedStudent: Boolean, pending: Boolean, checkedBefore: Boolean, traces: Boolean): Boolean =
        unassignedStudent && (pending || (!checkedBefore && traces))

    fun runIfNeeded(context: Context) {
        val ownership = DeviceOwnershipStore(context)
        val unassignedStudent = ownership.unassigned && ownership.mode == SetupMode.STUDENT && !ownership.skipPending
        val prefs = prefs(context)
        val pending = prefs.getBoolean("pending", false)
        val checked = prefs.getBoolean("checked", false)
        // A PrimeBook reset while it ran an older PrimeSecure is unassigned already: look once for leftovers.
        val traces = !pending && !checked && unassignedStudent && (screenLocked(context) || HubStore(context).localWallpaper != null)
        if (unassignedStudent && !checked) prefs.edit().putBoolean("checked", true).commit()
        if (!shouldRun(unassignedStudent, pending, checked, traces)) return

        val hub = HubStore(context)
        hub.localWallpaper = null
        hub.profileDraft = null
        hub.clearMessages()
        ownership.welcomeShown()
        ownership.clearGuardianEnrolled()
        runCatching { AgentStore(context).appliedWallpaperUrl = null }
        Handler(Looper.getMainLooper()).post {
            runCatching { WebStorage.getInstance().deleteAllData() }
            runCatching { CookieManager.getInstance().removeAllCookies(null) }
        }
        val lockCleared = !screenLocked(context) || clearScreenLock(context)
        if (lockCleared) prefs.edit().remove("pending").commit()
        DeviceLog.event(context, if (lockCleared) "info" else "warning", "setup",
            if (lockCleared) "student_reset_done" else "student_reset_screen_lock_kept",
            details = JSONObject().put("recovery", PasswordRecovery.status(context)))
    }

    private fun screenLocked(context: Context) =
        runCatching { context.getSystemService(KeyguardManager::class.java).isDeviceSecure }.getOrDefault(false)

    /** Removes the screen lock with an escrow token PrimeSecure already holds; false when it cannot. */
    private fun clearScreenLock(context: Context): Boolean {
        if (!AdminReceiver.isDeviceOwner(context)) return false
        val tokens = listOfNotNull(
            PasswordRecovery.token(context),
            runCatching { BootRecovery.load(context)?.optString("token")?.takeIf { it.isNotBlank() }?.let { Base64.decode(it, Base64.NO_WRAP) } }.getOrNull(),
        )
        return tokens.any { token ->
            PasswordChangeGuard.expect(context)
            runCatching { AdminReceiver.dpm(context).resetPasswordWithToken(AdminReceiver.component(context), null, token, 0) }.getOrDefault(false)
        }
    }
}
