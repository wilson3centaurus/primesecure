package com.robokorda.primesecure

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

class FactoryAutopilotRulesTest {
    private fun hmac(key: String, message: String): String {
        val mac = Mac.getInstance("HmacSHA256"); mac.init(SecretKeySpec(key.toByteArray(), "HmacSHA256"))
        return mac.doFinal(message.toByteArray()).joinToString("") { "%02x".format(it) }
    }

    @Test fun `no batch or no server support falls back to manual setup without an alarm`() {
        assertTrue(FactoryAutopilotRules.silentFallback("no_active_batch"))
        assertTrue(FactoryAutopilotRules.silentFallback("autopilot_unavailable"))
        assertFalse(FactoryAutopilotRules.silentFallback("batch_full"))
        assertFalse(FactoryAutopilotRules.silentFallback("invalid_autopilot_proof"))
        assertFalse(FactoryAutopilotRules.silentFallback(""))
    }

    @Test fun `autopilot needs a 64 hex key, a network name and a production build`() {
        val key = "a".repeat(64)
        assertTrue(FactoryAutopilotRules.configured(key, "STARLINK", testMode = false))
        assertFalse(FactoryAutopilotRules.configured(key, "STARLINK", testMode = true))
        assertFalse(FactoryAutopilotRules.configured("", "STARLINK", testMode = false))
        assertFalse(FactoryAutopilotRules.configured(key, " ", testMode = false))
        assertFalse(FactoryAutopilotRules.configured("A".repeat(64), "STARLINK", testMode = false))
    }

    @Test fun `only a scan that shows other networks but not the factory one means we are elsewhere`() {
        assertTrue(FactoryAutopilotRules.factoryNetworkAbsent(listOf("SchoolNet", "Guest"), "STARLINK"))
        assertFalse(FactoryAutopilotRules.factoryNetworkAbsent(listOf("SchoolNet", "STARLINK"), "STARLINK"))
        assertFalse("an empty scan proves nothing", FactoryAutopilotRules.factoryNetworkAbsent(emptyList(), "STARLINK"))
    }

    @Test fun `agent version check and quoted ssid`() {
        assertTrue(FactoryAutopilotRules.agentCurrent(91, 90))
        assertTrue(FactoryAutopilotRules.agentCurrent(90, 90))
        assertFalse(FactoryAutopilotRules.agentCurrent(84, 90))
        assertTrue(FactoryAutopilotRules.agentCurrent(84, 0))
        assertEquals("\"STARLINK\"", FactoryAutopilotRules.quotedSsid("STARLINK"))
    }

    @Test fun `device proof matches the device-setup function derivation`() {
        // Server: key = HMAC(SETUP_SKIP_SECRET, "factory-autopilot-v1"); proof = HMAC(key, request_secret).
        val secret = "example-skip-secret-123"
        val key = hmac(secret, "factory-autopilot-v1")
        val requestSecret = "4f1c2b9e-1d2a-4c3b-9a8d-7e6f5a4b3c2d"
        assertEquals(hmac(key, requestSecret), SetupSkipKey.proof(key, requestSecret))
        assertEquals(64, SetupSkipKey.proof(key, requestSecret).length)
    }

    @Test fun `operator messages explain how to recover`() {
        assertTrue(FactoryAutopilotRules.message("batch_full", "x").contains("quota"))
        assertEquals("fallback", FactoryAutopilotRules.message("something_else", "fallback"))
    }
}
