package com.robokorda.primesecure

import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** Who the PrimeBook is for. The wire value must match device-setup's MODES set. */
internal enum class SetupMode(val wire: String, val label: String, val description: String) {
    STUDENT("student", "Student", "A school PrimeBook for a student, with the school's rules."),
    PRIVATE("private", "Private", "A personally owned PrimeBook. All PrimeBook apps stay available."),
    STAFF("staff", "RoboKorda System", "A RoboKorda staff PrimeBook. All PrimeBook apps stay available.");

    companion object {
        fun fromWire(value: String?): SetupMode? = entries.firstOrNull { it.wire == value }
    }
}

/**
 * How the policy engine treats this PrimeBook.
 * - Private: nothing blocked, stock apps kept, Settings and reset allowed.
 * - Locked (unassigned, or skipped and not yet registered): only PrimeSecure visible, Settings
 *   hidden, USB transfer, Bluetooth and Settings reset blocked.
 * - Otherwise the school policy applies unchanged.
 */
internal enum class OwnershipPolicy {
    SCHOOL, PRIVATE, LOCKED;

    companion object {
        fun of(mode: SetupMode, assignmentStatus: String, skipPending: Boolean): OwnershipPolicy = when {
            skipPending -> LOCKED
            mode == SetupMode.PRIVATE -> PRIVATE
            assignmentStatus == "unassigned" -> LOCKED
            else -> SCHOOL
        }
    }
}

/** Mirrors device-setup's validation so the PrimeBook can explain mistakes before sending. */
internal object SetupOwnerRules {
    private val idNumber = Regex("^[A-Z0-9-]{5,20}$")

    /** Zimbabwe national ID numbers are typed with spaces in many ways: 63-123456 A 78. */
    fun normalizeIdNumber(raw: String): String? =
        raw.uppercase().replace(Regex("\\s+"), "").takeIf { idNumber.matches(it) }

    fun validName(raw: String): Boolean = raw.trim().length in 2..160
}

/**
 * Technician skip key. The agent ships only a PBKDF2 hash of the key (computed by Gradle from
 * SETUP_SKIP_SECRET). The typed key is checked locally, then proved to the server with an HMAC
 * bound to this device's setup request secret, so the raw key is never sent or stored.
 */
internal object SetupSkipKey {
    const val SALT = "primesecure-setup-skip-v1"
    const val ITERATIONS = 120_000
    const val MAX_FAILURES = 5
    const val LOCKOUT_MS = 15L * 60L * 1000L

    fun hash(key: String): String {
        val spec = PBEKeySpec(key.toCharArray(), SALT.toByteArray(Charsets.UTF_8), ITERATIONS, 256)
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded.toHex()
        } finally {
            spec.clearPassword()
        }
    }

    fun matches(typed: String, expectedHash: String): Boolean {
        if (expectedHash.length != 64 || typed.isEmpty()) return false
        return MessageDigest.isEqual(hash(typed).toByteArray(), expectedHash.lowercase().toByteArray())
    }

    fun proof(key: String, requestSecret: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        return mac.doFinal(requestSecret.toByteArray(Charsets.UTF_8)).toHex()
    }

    /** Remaining lockout in milliseconds, or 0 when another attempt is allowed. */
    fun lockoutRemaining(failures: Int, lastFailureAt: Long, now: Long): Long =
        if (failures < MAX_FAILURES) 0L else (lastFailureAt + LOCKOUT_MS - now).coerceAtLeast(0L)

    private fun ByteArray.toHex() = joinToString("") { "%02x".format(it) }
}
