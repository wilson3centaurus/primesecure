package com.robokorda.primesecure

import org.json.JSONObject

/** Pure decisions for [WifiAutoJoin], kept free of Android so they can be unit tested. */
internal object WifiAutoJoinRules {
    data class Saved(val ssid: String, val password: String?, val hidden: Boolean) {
        /** Changes when the dashboard changes the password or hidden flag, so the saved copy is refreshed. */
        val fingerprint: String get() = sha256("$ssid\u0000${password ?: ""}\u0000$hidden")
    }
    data class Seen(val ssid: String, val capabilities: String, val level: Int)

    /** Wait this long without working internet before trying open Wi-Fi, so Android can join saved networks first. */
    const val OFFLINE_GRACE_MS = 45_000L
    /** At most one open-network attempt this often. */
    const val HUNT_EVERY_MS = 120_000L
    /** An open network without internet is skipped for this long (longer after repeated failures). */
    const val FAILED_FOR_MS = 30 * 60_000L
    const val WEAKEST_DBM = -80
    const val KEEP_OPEN = 5

    /** Android stores names as "name": the text between the outer quotes is taken as is. */
    fun quoted(ssid: String) = "\"$ssid\""

    fun parse(plan: JSONObject?): Pair<Boolean, List<Saved>> {
        if (plan == null) return false to emptyList()
        val list = plan.optJSONArray("networks")
        val saved = (0 until (list?.length() ?: 0)).mapNotNull { i ->
            val n = list!!.optJSONObject(i) ?: return@mapNotNull null
            val ssid = n.optString("ssid").takeIf { it.isNotBlank() && it.length <= 32 } ?: return@mapNotNull null
            val password = if (n.isNull("password") || !n.has("password")) null
                else n.optString("password").takeIf { it.length in 8..63 } ?: return@mapNotNull null // never turn a bad password into an open network
            Saved(ssid, password, n.optBoolean("hidden"))
        }.distinctBy { it.ssid }.take(40)
        return plan.optBoolean("auto_open") to saved
    }

    /** Open means no password at all. Enhanced Open (OWE) and every WEP/WPA/EAP flavour are skipped. */
    fun isOpen(capabilities: String): Boolean {
        val c = capabilities.uppercase()
        return listOf("WEP", "WPA", "PSK", "EAP", "SAE", "OWE", "802.1X").none { c.contains(it) }
    }

    fun shouldHunt(autoOpen: Boolean, online: Boolean, offlineSince: Long, lastHunt: Long, now: Long): Boolean =
        autoOpen && !online && offlineSince > 0 && now - offlineSince >= OFFLINE_GRACE_MS && now - lastHunt >= HUNT_EVERY_MS

    /** Open networks to try, strongest first, without ones that recently had no internet or are handled elsewhere. */
    fun candidates(seen: List<Seen>, failedUntil: Map<String, Long>, exclude: Set<String>, now: Long): List<String> =
        seen.asSequence()
            .filter { it.ssid.isNotBlank() && it.ssid.length <= 32 && it.level >= WEAKEST_DBM && isOpen(it.capabilities) }
            .filter { it.ssid !in exclude && (failedUntil[it.ssid] ?: 0L) <= now }
            .groupBy { it.ssid }.map { (ssid, all) -> ssid to all.maxOf { it.level } }
            .sortedByDescending { it.second }.map { it.first }.toList()

    /** Skip time after the n-th failure in a row: 30 min, 1 h, 2 h, then 3 h. */
    fun failedFor(failures: Int): Long = FAILED_FOR_MS * listOf(1L, 2L, 4L, 6L)[(failures - 1).coerceIn(0, 3)]

    private fun sha256(text: String): String =
        java.security.MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
}
