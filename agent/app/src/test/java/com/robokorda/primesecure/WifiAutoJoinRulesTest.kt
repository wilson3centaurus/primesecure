package com.robokorda.primesecure

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WifiAutoJoinRulesTest {
    private val r = WifiAutoJoinRules
    private fun seen(ssid: String, caps: String, level: Int) = WifiAutoJoinRules.Seen(ssid, caps, level)

    @Test fun onlyNetworksWithoutAnyPasswordCountAsOpen() {
        assertTrue(r.isOpen("[ESS]"))
        assertTrue(r.isOpen(""))
        assertFalse(r.isOpen("[WPA2-PSK-CCMP][ESS]"))
        assertFalse(r.isOpen("[RSN-SAE-CCMP][ESS]"))
        assertFalse(r.isOpen("[RSN-OWE-CCMP][ESS]"))
        assertFalse(r.isOpen("[WEP][ESS]"))
        assertFalse(r.isOpen("[WPA2-EAP-CCMP][ESS]"))
    }

    @Test fun triesStrongestOpenNetworkFirstAndSkipsRecentFailures() {
        val list = listOf(seen("Cafe", "[ESS]", -70), seen("Library", "[ESS]", -50), seen("Locked", "[WPA2-PSK-CCMP]", -30),
            seen("Cafe", "[ESS]", -45), seen("Far", "[ESS]", -88), seen("Broken", "[ESS]", -40), seen("Rusko-Hotspot", "[ESS]", -35))
        val now = 1_000_000L
        val result = r.candidates(list, mapOf("Broken" to now + 5), setOf("Rusko-Hotspot"), now)
        assertEquals(listOf("Cafe", "Library"), result)
        assertEquals(listOf("Broken", "Cafe", "Library"), r.candidates(list, mapOf("Broken" to now - 1), setOf("Rusko-Hotspot"), now))
    }

    @Test fun waitsForAndroidBeforeHuntingAndNeverWhenOnline() {
        val now = 10_000_000L
        assertFalse(r.shouldHunt(true, false, now - 10_000, 0, now))
        assertTrue(r.shouldHunt(true, false, now - 60_000, 0, now))
        assertFalse(r.shouldHunt(true, true, now - 60_000, 0, now))
        assertFalse(r.shouldHunt(false, false, now - 60_000, 0, now))
        assertFalse(r.shouldHunt(true, false, now - 600_000, now - 30_000, now))
    }

    @Test fun backsOffLongerAfterRepeatedFailures() {
        assertEquals(30 * 60_000L, r.failedFor(1))
        assertEquals(60 * 60_000L, r.failedFor(2))
        assertEquals(120 * 60_000L, r.failedFor(3))
        assertEquals(180 * 60_000L, r.failedFor(9))
    }

    @Test fun fingerprintChangesWithPassword() {
        assertNotEquals(WifiAutoJoinRules.Saved("A", "password1", false).fingerprint, WifiAutoJoinRules.Saved("A", "password2", false).fingerprint)
        assertEquals("\"Rusko Staff\"", r.quoted("Rusko Staff"))
    }
}
