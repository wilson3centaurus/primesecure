package com.robokorda.primesecure

import org.junit.Assert.*
import org.junit.Test

class RemovalRulesTest {
    private val self = "com.robokorda.primesecure"
    private fun removable(pkg: String, protected: Set<String> = emptySet(), approved: Set<String> = emptySet(), system: Boolean = false) =
        RemovalRules.removable(pkg, self, protected, approved, system)

    @Test fun removesOrdinaryListedApps() { assertTrue(removable("com.game.one")) }
    @Test fun neverRemovesPrimeSecureSystemProtectedOrApprovedApps() {
        assertFalse(removable(self))
        assertFalse(removable("com.android.chrome", system = true))
        assertFalse(removable("com.launcher", protected = setOf("com.launcher")))
        assertFalse(removable("com.duolingo", approved = setOf("com.duolingo")))
    }
    @Test fun rejectsMalformedPackages() {
        assertFalse(removable("nodots"))
        assertFalse(removable("bad name.app"))
        assertFalse(removable("a." + "b".repeat(200)))
    }
}
