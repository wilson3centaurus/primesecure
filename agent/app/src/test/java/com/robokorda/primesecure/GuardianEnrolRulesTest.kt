package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test
import java.util.Calendar

class GuardianEnrolRulesTest {
    private val now: Calendar = Calendar.getInstance().apply { clear(); set(2026, Calendar.DECEMBER, 18) }
    private fun valid(vararg overrides: Pair<String, Any?>) = linkedMapOf<String, Any?>(
        "guardian_first_name" to "Rudo", "guardian_last_name" to "Moyo", "guardian_id_number" to "63-123456A78",
        "guardian_phone" to "+263771234567", "guardian_whatsapp" to "+263771234567", "home_address" to "12 Main Road, Marondera",
        "relationship" to "mother", "student_first_name" to "Tendai", "student_last_name" to "Moyo", "student_dob" to "2011-04-02",
        "class_form" to 2, "class_section" to "", "declaration" to true,
    ).apply { overrides.forEach { put(it.first, it.second) } }
    private fun problem(vararg overrides: Pair<String, Any?>, needsSchool: Boolean = false) =
        GuardianEnrolRules.problem(valid(*overrides), needsSchool, now)

    @Test fun completeDetailsPass() {
        assertNull(problem())
        assertNull(problem("school_id" to "s", needsSchool = true))
        assertNull(problem("guardian_last_name" to "O'Neil-Moyo", "guardian_id_number" to "631234567A78"))
    }

    @Test fun eachMissingPieceIsExplained() {
        assertEquals("Please choose your relationship to the student.", problem("relationship" to ""))
        assertEquals("Phone number: a 0 followed by 9 digits, e.g. 0771234567.", problem("guardian_phone" to "0771"))
        assertEquals("Please tap the date of birth box and choose the student's birthday.", problem("student_dob" to ""))
        assertEquals("Please choose the student's form.", problem("class_form" to 0))
        assertEquals("Class should be letters only, for example A.", problem("class_section" to "2B"))
        assertEquals("Please choose the student's school.", problem(needsSchool = true))
        assertEquals("Almost there! Please tick the declaration box.", problem("declaration" to false))
    }

    @Test fun namesAndIdsAreValidated() {
        assertEquals("Please enter your name and surname (letters only).", problem("guardian_first_name" to "R2"))
        assertEquals("Please enter the student's name and surname (letters only).", problem("student_last_name" to "M"))
        assertTrue(problem("guardian_id_number" to "ABC12")!!.startsWith("That national ID number does not look right"))
    }

    @Test fun dateOfBirthMustSuitASecondaryStudent() {
        assertTrue(problem("student_dob" to "2024-01-01")!!.contains("younger than 8"))
        assertTrue(problem("student_dob" to "1990-01-01")!!.contains("older than 25"))
        assertNull(problem("student_dob" to "2018-12-18"))
    }

    @Test fun phoneIsAZeroPlusNineDigits() {
        assertEquals("+263771234567", GuardianEnrolRules.localPhone("0771234567"))
        assertEquals("+263771234567", GuardianEnrolRules.localPhone("0771 234 567"))
        assertNull(GuardianEnrolRules.localPhone("077123456"))
        assertNull(GuardianEnrolRules.localPhone("07712345678"))
        assertNull(GuardianEnrolRules.localPhone("0071234567"))
        assertNull(GuardianEnrolRules.localPhone("0"))
    }

    @Test fun namesAreTidied() {
        assertEquals("Tendai Moyo", GuardianEnrolRules.tidyName("  tendai   moyo "))
        assertEquals("McDonald", GuardianEnrolRules.tidyName("McDonald"))
    }

    @Test fun serverMessagesLoseTheHttpPrefix() {
        assertEquals("Enter a valid phone number", GuardianEnrolRules.friendly(ApiException(400, "HTTP 400: Enter a valid phone number")))
    }
}
