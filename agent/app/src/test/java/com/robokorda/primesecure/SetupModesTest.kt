package com.robokorda.primesecure

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

class SetupModesTest {
    @Test fun wireValuesMatchDeviceSetup() {
        assertEquals(listOf("student", "private", "staff"), SetupMode.entries.map { it.wire })
        assertEquals(SetupMode.STAFF, SetupMode.fromWire("staff"))
        assertNull(SetupMode.fromWire("teacher"))
        assertNull(SetupMode.fromWire(null))
    }

    @Test fun idNumbersNormalizeLikeTheServer() {
        assertEquals("63-123456A78", SetupOwnerRules.normalizeIdNumber(" 63-123456 a 78 "))
        assertNull(SetupOwnerRules.normalizeIdNumber("63/123456"))
        assertNull(SetupOwnerRules.normalizeIdNumber("123"))
        assertTrue(SetupOwnerRules.validName("Tariro Moyo"))
        assertFalse(SetupOwnerRules.validName(" T "))
    }

    @Test fun skipKeyMatchesOnlyItsOwnHash() {
        val hash = SetupSkipKey.hash("correct horse battery")
        assertEquals(64, hash.length)
        assertTrue(SetupSkipKey.matches("correct horse battery", hash))
        assertTrue(SetupSkipKey.matches("correct horse battery", hash.uppercase()))
        assertFalse(SetupSkipKey.matches("correct horse batterY", hash))
        assertFalse(SetupSkipKey.matches("", hash))
        assertFalse("an agent built without a key has no skip", SetupSkipKey.matches("anything", ""))
    }

    @Test fun skipProofIsTheHmacTheServerRecomputes() {
        val secret = "4f6c3b1e-2a7d-4c55-9b1a-0e3f5d6c7b8a"
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec("correct horse battery".toByteArray(), "HmacSHA256")) }
        val expected = mac.doFinal(secret.toByteArray()).joinToString("") { "%02x".format(it) }
        assertEquals(expected, SetupSkipKey.proof("correct horse battery", secret))
        assertTrue(Regex("^[0-9a-f]{64}$").matches(expected))
    }

    @Test fun lockoutStartsAtFiveFailuresAndLastsFifteenMinutes() {
        val now = 1_000_000_000L
        assertEquals(0L, SetupSkipKey.lockoutRemaining(4, now, now))
        assertEquals(SetupSkipKey.LOCKOUT_MS, SetupSkipKey.lockoutRemaining(5, now, now))
        assertEquals(0L, SetupSkipKey.lockoutRemaining(5, now, now + SetupSkipKey.LOCKOUT_MS))
    }

    @Test fun ownershipPolicyLocksUnassignedAndSkippedDevicesOnly() {
        assertEquals(OwnershipPolicy.SCHOOL, OwnershipPolicy.of(SetupMode.STUDENT, "assigned", false))
        assertEquals(OwnershipPolicy.SCHOOL, OwnershipPolicy.of(SetupMode.STAFF, "assigned", false))
        assertEquals(OwnershipPolicy.PRIVATE, OwnershipPolicy.of(SetupMode.PRIVATE, "assigned", false))
        assertEquals(OwnershipPolicy.LOCKED, OwnershipPolicy.of(SetupMode.STUDENT, "unassigned", false))
        assertEquals("an offline skip stays locked until registered", OwnershipPolicy.LOCKED, OwnershipPolicy.of(SetupMode.PRIVATE, "assigned", true))
    }
}
