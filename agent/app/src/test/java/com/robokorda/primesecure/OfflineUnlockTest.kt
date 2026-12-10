package com.robokorda.primesecure

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineUnlockTest {
    private val secret = "a".repeat(64)
    private val device = "6f1d2c3b-4a5e-4f60-8172-93a4b5c6d7e8"

    @Test fun responseIsEightDigitsAndBoundToDeviceAndChallenge() {
        val code = OfflineUnlock.response(secret, device, "12345678")
        assertTrue(Regex("^[0-9]{8}$").matches(code))
        assertEquals(code, OfflineUnlock.response(secret, device, "12345678"))
        assertNotEquals(code, OfflineUnlock.response(secret, device, "12345679"))
        assertNotEquals(code, OfflineUnlock.response(secret, "6f1d2c3b-4a5e-4f60-8172-93a4b5c6d7e9", "12345678"))
        assertNotEquals(code, OfflineUnlock.response("b".repeat(64), device, "12345678"))
    }

    @Test fun matchesIgnoresSpacesAndRejectsWrongLengths() {
        val code = OfflineUnlock.response(secret, device, "87654321")
        assertTrue(OfflineUnlock.matches(code, code.chunked(4).joinToString(" ")))
        assertFalse(OfflineUnlock.matches(code, code.dropLast(1)))
        assertFalse(OfflineUnlock.matches(code, ""))
    }

    @Test fun matchesTheServerFunctionForAKnownVector() {
        // Same vector as supabase/tests/password-vault.test.mjs (Node replica of the SQL function).
        assertEquals("96378024", OfflineUnlock.response("c".repeat(64), "11111111-2222-4333-8444-555555555555", "12345678"))
    }
}
