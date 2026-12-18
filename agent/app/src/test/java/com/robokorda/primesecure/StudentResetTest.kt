package com.robokorda.primesecure

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StudentResetTest {
    @Test fun runsWhenDashboardResetThisPrimeBook() {
        assertTrue(StudentReset.shouldRun(unassignedStudent = true, pending = true, checkedBefore = true, traces = false))
    }
    @Test fun neverRunsOnceAStudentIsAssigned() {
        assertFalse(StudentReset.shouldRun(unassignedStudent = false, pending = true, checkedBefore = false, traces = true))
    }
    @Test fun cleansLeftoversOnceAfterUpdatingFromAnOlderAgent() {
        assertTrue(StudentReset.shouldRun(unassignedStudent = true, pending = false, checkedBefore = false, traces = true))
        assertFalse(StudentReset.shouldRun(unassignedStudent = true, pending = false, checkedBefore = true, traces = true))
    }
    @Test fun leavesCleanFactoryUnitsAlone() {
        assertFalse(StudentReset.shouldRun(unassignedStudent = true, pending = false, checkedBefore = false, traces = false))
    }
}
