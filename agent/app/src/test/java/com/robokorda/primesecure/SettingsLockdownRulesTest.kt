package com.robokorda.primesecure
import org.junit.Assert.*
import org.junit.Test
class SettingsLockdownRulesTest {
    @Test fun emergencyPauseReleasesAllNewRestrictions() {
        assertTrue(SettingsLockdownRules.plan(true,true,true,true,true,30).values.none { it })
    }
    @Test fun wifiConfigurationAlwaysRemainsAvailableForRecovery() {
        val plan=SettingsLockdownRules.plan(true,false,false,true,false,30)
        assertTrue(plan.getValue("no_modify_accounts"))
        assertTrue(plan.getValue("no_config_credentials"))
        assertTrue(plan.getValue("no_set_wallpaper"))
        assertFalse(plan.getValue("no_config_wifi"));assertFalse(plan.getValue("no_debugging_features"))
        assertTrue(SettingsLockdownRules.plan(false,true,false,false,false,30).getValue("no_debugging_features"))
        val networkLock=SettingsLockdownRules.plan(false,false,true,false,false,30)
        assertFalse(networkLock.getValue("no_config_wifi"))
        assertTrue(networkLock.getValue("no_config_mobile_networks"))
    }
    @Test fun olderAndroidDoesNotReceiveUnsupportedRestrictions() {
        val plan=SettingsLockdownRules.plan(true,true,true,true,false,26)
        assertFalse(plan.containsKey("no_config_private_dns"));assertFalse(plan.containsKey("no_config_date_time"))
        assertTrue(plan.getValue("no_safe_boot"))
    }
    @Test fun screenLockEditorIsBlockedForEveryEnrolledStudent() {
        val enrolled=SettingsLockdownRules.plan(false,false,false,true,false,30)
        assertTrue(enrolled.getValue("no_config_credentials"))
        assertFalse(enrolled.getValue("no_modify_accounts"))
        assertFalse(enrolled.getValue("no_set_wallpaper"))

        val notEnrolled=SettingsLockdownRules.plan(false,false,false,false,false,30)
        assertFalse(notEnrolled.getValue("no_config_credentials"))
    }

    @Test fun factoryResetIsBlockedAfterEnrollmentButEmergencyPauseCanReleaseIt() {
        assertTrue(SettingsLockdownRules.factoryResetBlocked(enrolled=true,paused=false))
        assertFalse(SettingsLockdownRules.factoryResetBlocked(enrolled=true,paused=true))
        assertFalse(SettingsLockdownRules.factoryResetBlocked(enrolled=false,paused=false))
    }
}
