package com.robokorda.primesecure

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SettingsLockGuardTest {
    private val s = "com.android.settings"
    @Test fun screenLockScreensAreBlocked() {
        listOf("com.android.settings.password.ChooseLockGeneric", "com.android.settings.password.ChooseLockGeneric\$InternalActivity",
            "com.android.settings.password.ChooseLockPassword", "com.android.settings.password.ChooseLockPattern\$InternalActivity",
            "com.android.settings.password.SetupChooseLockPassword", "com.android.settings.password.ConfirmLockPassword\$InternalActivity",
            "com.android.settings.password.ConfirmLockPattern")
            .forEach { assertTrue(it, SettingsLockGuard.isLockScreen(s, it)) }
    }
    @Test fun otherSettingsAndAppsAreLeftAlone() {
        assertFalse(SettingsLockGuard.isLockScreen(s, "com.android.settings.SubSettings"))
        assertFalse(SettingsLockGuard.isLockScreen(s, "com.android.settings.Settings\$SecurityDashboardActivity"))
        assertFalse(SettingsLockGuard.isLockScreen(s, "com.android.settings.Settings\$WifiSettingsActivity"))
        assertFalse(SettingsLockGuard.isLockScreen("com.example.app", "com.example.password.ChooseLockPassword"))
        assertFalse(SettingsLockGuard.isLockScreen(s, null))
    }
}
