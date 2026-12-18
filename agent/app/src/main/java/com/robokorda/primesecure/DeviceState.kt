package com.robokorda.primesecure

import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Converges lock / retire state. Suspension is handled by [PolicyApplier]. */
object DeviceState {

    suspend fun apply(context: Context, status: String) {
        if (!AdminReceiver.isDeviceOwner(context)) return
        LostMode.applyAlarm(context)
        when (status) {
            "locked" -> lock(context)
            "retired" -> retire(context)
            else -> unlock(context)
        }
    }

    private suspend fun lock(context: Context) {
        val dpm = AdminReceiver.dpm(context)
        val admin = AdminReceiver.component(context)
        dpm.setLockTaskPackages(admin, arrayOf(context.packageName))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            // Power menu stays so the laptop can still be shut down; it relocks on boot.
            dpm.setLockTaskFeatures(admin, DevicePolicyManager.LOCK_TASK_FEATURE_GLOBAL_ACTIONS)
        }
        withContext(Dispatchers.Main) {
            context.startActivity(LockActivity.intent(context))
        }
    }

    private suspend fun unlock(context: Context) {
        withContext(Dispatchers.Main) { LockActivity.finishIfShowing() }
        // Pre-enrollment setup owns this allowlist. A normal check-in must not
        // silently remove it while the wizard is still running.
        if (!AgentStore(context).isEnrolled) return
        val dpm = AdminReceiver.dpm(context)
        val admin = AdminReceiver.component(context)
        // Factory Autopilot holds lock task until it powers off. Clearing the allowlist here (first check-in after
        // enrolment) threw its screen out mid-run, so the countdown died and PrimeSecure had to be reopened by hand.
        if (FactoryAutopilot.shouldOwnScreen(context)) return
        if (HubStore(context).pending() == null && dpm.getLockTaskPackages(admin).isNotEmpty()) dpm.setLockTaskPackages(admin, arrayOf())
    }

    /**
     * The school is done with this device: lift every restriction, forget the
     * enrollment and give up Device Owner. Irreversible without re-provisioning.
     */
    private suspend fun retire(context: Context) {
        LostMode.clear(context)
        unlock(context)
        val store = AgentStore(context)
        PolicyApplier(context, store).undoAll()
        PasswordRecovery.clear(context)
        CheckInWorker.cancel(context)
        store.clearEnrollment()
        HubStore(context) // discard school-private inbox and downloads when enrollment is removed
        HubTasks(context)
        context.getSharedPreferences("agent-policy",Context.MODE_PRIVATE).edit().clear().commit()
        @Suppress("DEPRECATION")
        AdminReceiver.dpm(context).clearDeviceOwnerApp(context.packageName)
    }
}
