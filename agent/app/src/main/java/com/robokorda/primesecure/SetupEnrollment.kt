package com.robokorda.primesecure

import android.content.Context
import org.json.JSONObject

/**
 * The Device Owner enrolment step shared by the manual setup screen (DeviceSetupActivity) and
 * Factory Autopilot, so both register a PrimeBook in exactly the same way.
 */
internal object SetupEnrollment {
    suspend fun enrollAsOwner(context: Context, setup: DeviceSetupStore, fallbackMode: SetupMode?, token: String) {
        check(AdminReceiver.isDeviceOwner(context)) { "PrimeSecure must be Device Owner to finish setup." }
        SchoolSetupHome.makePreferred(context)
        val ownership = SetupMode.fromWire(setup.ownershipMode) ?: fallbackMode ?: SetupMode.STUDENT
        val assignment = setup.assignmentStatus ?: "assigned"
        DeviceOwnershipStore(context).save(ownership, assignment)
        val displayName = setup.studentName ?: when {
            ownership == SetupMode.STAFF -> "RoboKorda System"
            assignment == "unassigned" -> "No student assigned"
            else -> "Student"
        }
        val identity = JSONObject()
            .put("student_name", displayName)
            .put("ownership_mode", ownership.wire)
            .put("assignment_status", assignment)
            .put("school_name", setup.schoolName ?: "Your school")
            .put("class_form", setup.classForm?.toIntOrNull())
            .put("class_section", setup.classSection)
            .put("assignment_date", setup.assignmentDate)
        CheckInWorker.enroll(context, token, identity)
        Provisioning.finishSystemSetup(context); setup.clear()
    }
}
