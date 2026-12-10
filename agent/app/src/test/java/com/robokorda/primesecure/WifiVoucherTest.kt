package com.robokorda.primesecure

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WifiVoucherTest {
    @Test fun unifiPortalRedirectGivesLoginUrls() {
        assertEquals(
            listOf("https://192.168.1.1:8843/guest/s/default/login", "http://192.168.1.1:8880/guest/s/default/login"),
            WifiVoucher.loginUrls("https://192.168.1.1:8843/guest/s/default/?ap=aa:bb&id=cc:dd&url=http%3A%2F%2Fconnectivitycheck.gstatic.com"),
        )
        assertEquals(listOf("http://portal.local:8880/guest/s/rusko/login"),
            WifiVoucher.loginUrls("http://portal.local:8880/guest/s/rusko/?id=1"))
    }

    @Test fun otherPortalsAreLeftAlone() {
        assertNull(WifiVoucher.loginUrls("https://login.example.net/hotspot?mac=1"))
        assertNull(WifiVoucher.loginUrls("not a url"))
    }

    @Test fun tenDigitVouchersAreShownLikeUnifi() {
        assertEquals("12345-67890", WifiVoucher.display("1234567890"))
        assertEquals("123456", WifiVoucher.display("123456"))
    }
}
