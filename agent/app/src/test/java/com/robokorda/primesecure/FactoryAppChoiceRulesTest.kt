package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test

class FactoryAppChoiceRulesTest {
    @Test fun studentAndStaffInstallEveryFactoryApp() {
        assertTrue(FactoryAppChoiceRules.allows(false, emptySet(), "org.videolan.vlc"))
    }
    @Test fun privateInstallsOnlyWhatTheOwnerPicked() {
        assertFalse(FactoryAppChoiceRules.allows(true, emptySet(), "org.videolan.vlc"))
        assertTrue(FactoryAppChoiceRules.allows(true, setOf("org.videolan.vlc"), "org.videolan.vlc"))
        assertFalse(FactoryAppChoiceRules.allows(true, setOf("org.videolan.vlc"), "com.lemon.lvoverseas"))
    }
    @Test fun titlesLoseVersionAndDownloadSiteNoise() {
        assertEquals("Turbo Alarm - Alarm clock", FactoryAppChoiceRules.cleanTitle("Turbo Alarm - Alarm clock v11.4.8 [FileCR]", "com.turbo.alarm"))
        assertEquals("Image Viewer", FactoryAppChoiceRules.cleanTitle("Image Viewer 2.2.b65 APKPure", "com.pcvirt.ImageViewer"))
        assertEquals("Microsoft Word - Edit Documents", FactoryAppChoiceRules.cleanTitle("Microsoft Word - Edit Documents v16.0.18129.20078 [FileCR]", "com.microsoft.office.word"))
        assertEquals("Stellarium", FactoryAppChoiceRules.cleanTitle("Stellarium", "x"))
        assertEquals("com.x", FactoryAppChoiceRules.cleanTitle("", "com.x"))
    }
}

class FactoryAllowListTest {
    @Test fun onlyStudentSchoolPrimeBooksUseFactoryAppsAsAnAllowList() {
        assertTrue(AppVisibilityRules.factoryAllowList(OwnershipPolicy.SCHOOL, SetupMode.STUDENT))
        assertFalse(AppVisibilityRules.factoryAllowList(OwnershipPolicy.SCHOOL, SetupMode.STAFF))
        assertFalse(AppVisibilityRules.factoryAllowList(OwnershipPolicy.PRIVATE, SetupMode.PRIVATE))
        assertFalse(AppVisibilityRules.factoryAllowList(OwnershipPolicy.LOCKED, SetupMode.STUDENT))
    }
    @Test fun privateKeepsOwnerInstalledAppsVisible() {
        val hidden = AppVisibilityRules.hiddenPackages(requested = emptySet(), allowed = emptySet(),
            launchable = setOf("com.floydwiz.primestore", "org.videolan.vlc"), previouslyRestricted = setOf("com.floydwiz.primestore"),
            protected = emptySet(), allowListOnly = false)
        assertTrue(hidden.isEmpty())
    }
}
