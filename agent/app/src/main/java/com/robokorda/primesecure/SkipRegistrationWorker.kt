package com.robokorda.primesecure

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Finishes an offline technician skip. The setup wizard stored only the HMAC proof of the key and
 * the request secret it was made with; once the PrimeBook is online this registers it through
 * device-setup's factory_register and enrolls it. Until then it stays on the unassigned screen.
 */
class SkipRegistrationWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val ownership = DeviceOwnershipStore(applicationContext)
        if (AgentStore(applicationContext).isEnrolled) { ownership.finishSkip(); return Result.success() }
        val proof = ownership.skipProof ?: return Result.success()
        val secret = ownership.skipSecret ?: return Result.success()
        if (!AdminReceiver.isDeviceOwner(applicationContext)) return Result.retry()
        return try {
            val identity = DeviceInfo.collect(applicationContext).apply {
                val stable = PrimeBookIdentity.json(applicationContext)
                stable.keys().forEach { put(it, stable.get(it)) }
            }
            val result = DeviceSetupApi(applicationContext).factoryRegister(secret, proof, identity)
            val mode = SetupMode.fromWire(result.optString("ownership_mode")) ?: SetupMode.STUDENT
            val assignment = result.optString("assignment_status").takeIf { it == "assigned" || it == "unassigned" } ?: "unassigned"
            ownership.save(mode, assignment)
            val student = result.optString("student_name").takeIf { it.isNotBlank() && it != "null" }
            CheckInWorker.enroll(applicationContext, result.getString("enroll_token"), JSONObject()
                .put("student_name", student ?: if (mode == SetupMode.STAFF) "RoboKorda System" else "No student assigned")
                .put("ownership_mode", mode.wire)
                .put("assignment_status", assignment)
                .put("school_name", result.optString("school_name").ifBlank { "RoboKorda HQ Factory" })
                .put("class_form", result.optInt("class_form").takeIf { it in 1..6 })
                .put("class_section", result.optString("class_section").takeIf { it.matches(Regex("^[A-Z]{1,4}$")) }))
            ownership.finishSkip()
            DeviceLog.event(applicationContext, "info", "setup", "technician_skip_registered")
            Result.success()
        } catch (e: SetupApiException) {
            DeviceLog.event(applicationContext, "warning", "setup", "technician_skip_refused", e, JSONObject().put("code", e.code))
            // A wrong key will not become right; say so on the unassigned screen and stop retrying.
            if (e.code == "invalid_skip_key" || e.code == "invalid_request_secret") {
                ownership.skipRefused(e.message ?: "The skip key was not accepted.")
                Result.failure()
            } else Result.retry()
        } catch (e: Exception) {
            DeviceLog.event(applicationContext, "warning", "setup", "technician_skip_retry", e)
            Result.retry()
        }
    }

    companion object {
        private const val NAME = "technician-skip-registration"
        fun schedule(context: Context) {
            val request = OneTimeWorkRequestBuilder<SkipRegistrationWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork(NAME, ExistingWorkPolicy.KEEP, request)
        }
    }
}
