package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test

class MicroGCompanionTest {
    private val microg = MicroGCompanion.MICROG_CERT_SHA256
    private val otherKey = "f0fd6c5b410f25cb25c3b53346c8972fae30f8ee7411df910480ad6b2d60db83"

    @Test fun onlyMicroGSignedCompanionCounts() {
        assertTrue(MicroGCompanion.isMicroGSigned(listOf(microg)))
        assertTrue(MicroGCompanion.isMicroGSigned(listOf(microg.uppercase())))
        assertFalse(MicroGCompanion.isMicroGSigned(emptyList()))
        assertFalse(MicroGCompanion.isMicroGSigned(listOf(otherKey)))
        assertFalse(MicroGCompanion.isMicroGSigned(listOf(microg, otherKey)))
    }

    @Test fun keepsCompanionAndMicroGVisibleOnlyWhenInstalled() {
        assertEquals(setOf("com.android.vending", "com.google.android.gms", "com.google.android.gsf"), MicroGCompanion.keepVisible(true))
        assertTrue(MicroGCompanion.keepVisible(false).isEmpty())
    }

    @Test fun companionStillOnTheSchoolHideListForRealPlayStore() {
        assertTrue(MicroGCompanion.PACKAGE in ManualAppHides.firmwareDefaults)
    }
}
