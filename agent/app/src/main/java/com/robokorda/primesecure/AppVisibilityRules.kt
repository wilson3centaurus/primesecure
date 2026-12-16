package com.robokorda.primesecure

/** Pure policy selection; platform/OEM safety always takes precedence over app approval. */
internal object AppVisibilityRules {
    /**
     * Student school PrimeBooks treat the factory apps as approved, which makes them an allow-list.
     * Private and RoboKorda staff PrimeBooks have no implicit allow-list: apps the owner installs stay
     * visible. Locked PrimeBooks use their own empty allow-list.
     */
    fun factoryAllowList(ownership: OwnershipPolicy, mode: SetupMode) =
        ownership == OwnershipPolicy.SCHOOL && mode != SetupMode.STAFF
    fun hiddenPackages(
        requested: Set<String>, allowed: Set<String>, launchable: Set<String>,
        previouslyRestricted: Set<String>, protected: Set<String>, allowListOnly: Boolean,
    ): Set<String> = buildSet {
        addAll(requested)
        if (allowed.isNotEmpty() || allowListOnly) {
            (launchable + previouslyRestricted).filterTo(this) { it !in allowed }
        }
    } - protected
}
