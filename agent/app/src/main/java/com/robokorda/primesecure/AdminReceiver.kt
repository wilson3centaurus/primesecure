package com.robokorda.primesecure

import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle

class AdminReceiver : DeviceAdminReceiver() {
    override fun onEnabled(context: Context, intent: Intent) {
        super.onEnabled(context, intent)
        OfflineSetupNotice.refresh(context)
        if (!isDeviceOwner(context)) return
        SetupGatePolicy.applyOfflineBaseline(context)
        runCatching { SchoolSetupHome.makePreferred(context) }
        SetupGatePolicy.launchGate(context, "device_owner_enabled")
    }

    override fun onProfileProvisioningComplete(context: Context, intent: Intent) {
        if (isDeviceOwner(context)) context.startActivity(Provisioning.completionIntent(context, intent))
    }
    override fun onTransferOwnershipComplete(context: Context, bundle: PersistableBundle?) {
        if (isDeviceOwner(context)) context.startActivity(Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .apply { bundle?.getString("token")?.takeIf { it.isNotBlank() }?.let { putExtra("token", it) } })
    }

    /**
     * A screen lock PrimeSecure did not set (a PIN chosen in Settings) is removed again on school
     * PrimeBooks, so the school can always recover the device. Private PrimeBooks are left alone.
     */
    override fun onPasswordChanged(context: Context, intent: Intent, user: android.os.UserHandle) {
        super.onPasswordChanged(context, intent, user)
        if (PasswordChangeGuard.consumeExpected(context)) return
        if (!isDeviceOwner(context) || !AgentStore(context).isEnrolled || DeviceOwnershipStore.isPrivate(context)) return
        val token = runCatching { BootRecovery.load(context)?.optString("token") }.getOrNull()?.takeIf { it.isNotBlank() } ?: return
        PasswordChangeGuard.expect(context)
        val reverted = runCatching {
            dpm(context).resetPasswordWithToken(component(context), null, android.util.Base64.decode(token, android.util.Base64.NO_WRAP), 0)
        }.getOrDefault(false)
        DeviceLog.record(context, if (reverted) "warning" else "error", "policy", if (reverted) "settings_password_reverted" else "settings_password_revert_failed")
        if (reverted) Notifications.schoolSync(context, "Let's set that password in PrimeSecure",
            "Device passwords live in PrimeSecure > About Device, so your school can always help you back in. Open PrimeSecure to set yours.")
    }

    /** Wrong screen-lock password: after a few tries, PrimeSecure offers the offline unlock screen over the lock screen. */
    override fun onPasswordFailed(context: Context, intent: Intent, user: android.os.UserHandle) {
        super.onPasswordFailed(context, intent, user)
        runCatching { OfflineUnlock.onWrongPassword(context) }
    }

    override fun onLockTaskModeEntering(context: Context, intent: Intent, pkg: String) {
        super.onLockTaskModeEntering(context, intent, pkg)
        SetupGatePolicy.record(context, "lock_task_entering:$pkg")
    }

    override fun onLockTaskModeExiting(context: Context, intent: Intent) {
        super.onLockTaskModeExiting(context, intent)
        SetupGatePolicy.record(context, "lock_task_exiting")
    }
    companion object {
        fun component(context: Context) = ComponentName(context, AdminReceiver::class.java)

        fun dpm(context: Context) =
            context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager

        fun isDeviceOwner(context: Context) = dpm(context).isDeviceOwnerApp(context.packageName)
    }
}
