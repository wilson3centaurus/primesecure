package com.robokorda.primesecure

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.util.Base64
import org.json.JSONObject
import java.security.SecureRandom

/** Android's escrow token is private to this device and is never returned to the server or WebView. */
object PasswordRecovery {
    private fun prefs(context: Context) = context.getSharedPreferences("password-recovery", Context.MODE_PRIVATE)
    fun status(context: Context): String = runCatching {
        if (!AdminReceiver.isDeviceOwner(context)) "unsupported"
        else if (prefs(context).getString("device",null)!=AgentStore(context).deviceId) "not_enabled"
        else if (prefs(context).getString("token", null) == null) "not_enabled"
        else if (AdminReceiver.dpm(context).isResetPasswordTokenActive(AdminReceiver.component(context))) "ready" else "needs_confirmation"
    }.getOrDefault("unsupported")
    /** Prepare recovery automatically before the student creates a credential. */
    fun prepare(context: Context): String {
        check(AdminReceiver.isDeviceOwner(context)) { "Device-owner access is required." }
        val device = AgentStore(context).deviceId ?: error("Enroll this Primebook before preparing recovery.")
        val prefs = prefs(context)
        if (prefs.getString("device", null) != device) prefs.edit().clear().putString("device", device).commit()
        if (prefs.getString("token", null) == null) {
            val token = ByteArray(32).also { SecureRandom().nextBytes(it) }
            // Persist before registering so a crash cannot leave an escrow token we no longer know.
            check(prefs.edit().putString("token", Base64.encodeToString(token, Base64.NO_WRAP)).commit())
            if (!AdminReceiver.dpm(context).setResetPasswordToken(AdminReceiver.component(context), token)) {
                prefs.edit().remove("token").commit(); error("Password recovery is not supported by this Primebook.")
            }
        }
        // Android drops an inactive token at reboot. While no screen lock exists the token
        // activates without any student confirmation, so keep re-arming it automatically.
        val dpm = AdminReceiver.dpm(context); val admin = AdminReceiver.component(context)
        if (!dpm.isResetPasswordTokenActive(admin) &&
            !context.getSystemService(KeyguardManager::class.java).isDeviceSecure) {
            val token = Base64.decode(prefs.getString("token", null)!!, Base64.NO_WRAP)
            dpm.setResetPasswordToken(admin, token)
        }
        return status(context)
    }
    fun activate(activity: Activity) {
        if (prepare(activity) == "needs_confirmation") {
            val prefs = prefs(activity)
            // Android discards an inactive escrow token at reboot; register our saved token again.
            val token=Base64.decode(prefs.getString("token",null) ?: error("Recovery token unavailable"),Base64.NO_WRAP)
            check(AdminReceiver.dpm(activity).setResetPasswordToken(AdminReceiver.component(activity),token)) { "Password recovery is unavailable on this device." }
            val intent = activity.getSystemService(KeyguardManager::class.java).createConfirmDeviceCredentialIntent("Enable school password recovery", "Confirm your current device password once. Your school can then reset it if you forget it.")
            if (intent != null) activity.startActivityForResult(intent, 803)
        }
    }
    fun reset(context: Context, payload: JSONObject): JSONObject {
        payload.stringOrNull("expires_at")?.let { check(java.time.Instant.parse(it).toEpochMilli()>System.currentTimeMillis()) { "This temporary password reset has expired. Ask the administrator to send a new one." } }
        check(status(context) == "ready") { "Recovery must first be activated on this Primebook while its student can unlock it." }
        // {"remove": true} (dashboard "Remove password", 0.9.65+): no screen lock at all.
        val remove = payload.optBoolean("remove")
        val password = if (remove) null else payload.getString("password")
            .also { require(it.length in 6..64) { "Choose a temporary password between 6 and 64 characters." } }
        val token = Base64.decode(prefs(context).getString("token", null) ?: error("Recovery token unavailable"), Base64.NO_WRAP)
        PasswordChangeGuard.expect(context)
        check(AdminReceiver.dpm(context).resetPasswordWithToken(AdminReceiver.component(context), password, token, 0)) { "Android rejected the password reset. Check the device's password policy." }
        DeviceLog.event(context, "info", "recovery", if (remove) "password_removed_by_school" else "password_reset_by_school")
        return JSONObject().put("reset", true).put("removed", remove)
    }
    /** The saved escrow token for this enrollment, if any (used only on this device). */
    internal fun token(context: Context): ByteArray? = runCatching {
        prefs(context).takeIf { it.getString("device", null) == AgentStore(context).deviceId }
            ?.getString("token", null)?.let { Base64.decode(it, Base64.NO_WRAP) }
    }.getOrNull()
    fun clear(context: Context) {
        runCatching { AdminReceiver.dpm(context).clearResetPasswordToken(AdminReceiver.component(context)) }
        prefs(context).edit().clear().commit()
        BootRecovery.clear(context)
    }
    suspend fun registerBoot(context:Context) {
        if(status(context)!="ready"||BootRecovery.registered(context))return
        val token=Base64.decode(prefs(context).getString("token",null) ?: return,Base64.NO_WRAP)
        BootRecovery.register(context,token)
    }
}
