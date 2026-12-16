package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test

class GuardianEnrolRulesTest {
    private fun valid(vararg overrides: Pair<String, Any?>) = linkedMapOf<String, Any?>(
        "guardian_first_name" to "Rudo", "guardian_last_name" to "Moyo", "guardian_id_number" to "63-123456A78",
        "guardian_phone" to "+263771234567", "guardian_whatsapp" to "+263771234567", "home_address" to "12 Main Road, Marondera",
        "relationship" to "mother", "student_first_name" to "Tendai", "student_last_name" to "Moyo", "student_dob" to "2011-04-02",
        "class_form" to 2, "class_section" to "", "declaration" to true,
    ).apply { overrides.forEach { put(it.first, it.second) } }

    @Test fun completeDetailsPass() {
        assertNull(GuardianEnrolRules.problem(valid(), needsSchool = false))
        assertNull(GuardianEnrolRules.problem(valid("school_id" to "s"), needsSchool = true))
    }
    @Test fun eachMissingPieceIsExplained() {
        assertEquals("Choose your relationship to the student.", GuardianEnrolRules.problem(valid("relationship" to ""), false))
        assertEquals("Enter a valid phone number.", GuardianEnrolRules.problem(valid("guardian_phone" to "0771"), false))
        assertEquals("Choose the student's date of birth.", GuardianEnrolRules.problem(valid("student_dob" to ""), false))
        assertEquals("Choose the student's form.", GuardianEnrolRules.problem(valid("class_form" to 0), false))
        assertEquals("Class should be letters only, for example A.", GuardianEnrolRules.problem(valid("class_section" to "2B"), false))
        assertEquals("Choose the student's school.", GuardianEnrolRules.problem(valid(), true))
        assertEquals("Tick the declaration to enrol.", GuardianEnrolRules.problem(valid("declaration" to false), false))
    }
    @Test fun serverMessagesLoseTheHttpPrefix() {
        assertEquals("Enter a valid phone number", GuardianEnrolRules.friendly(ApiException(400, "HTTP 400: Enter a valid phone number")))
    }
}
