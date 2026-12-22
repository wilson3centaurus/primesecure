package com.robokorda.primesecure

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import java.security.MessageDigest

/**
 * microG Companion answers Google Play licence checks (pairip / LVL) on PrimeBooks,
 * which ship microG ("PrimeOS Services") instead of Google Play. It must use the Play
 * Store's package name, which the school image hides. Keep it visible only when it is
 * signed with microG's own key, so a real Play Store build stays hidden.
 */
internal object MicroGCompanion {
    const val PACKAGE = "com.android.vending"
    /** SHA-256 of microG's signing certificate (O=NOGAPPS Project, C=DE). */
    const val MICROG_CERT_SHA256 = "9bd06727e62796c0130eb6dab39b73157451582cbd138e86c468acc395d14165"
    /** microG core and its services framework proxy, which Companion talks to. */
    val SUPPORT_PACKAGES = setOf("com.google.android.gms", "com.google.android.gsf")

    fun isMicroGSigned(certDigests: Collection<String>): Boolean =
        certDigests.isNotEmpty() && certDigests.all { it.equals(MICROG_CERT_SHA256, ignoreCase = true) }

    fun keepVisible(installedMicroGCompanion: Boolean): Set<String> =
        if (installedMicroGCompanion) SUPPORT_PACKAGES + PACKAGE else emptySet()

    fun keepVisible(context: Context): Set<String> = keepVisible(installed(context))

    fun installed(context: Context): Boolean = runCatching { isMicroGSigned(certDigests(context)) }.getOrDefault(false)

    @Suppress("DEPRECATION")
    private fun certDigests(context: Context): List<String> {
        val pm = context.packageManager
        val certs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val info = pm.getPackageInfo(PACKAGE, PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.MATCH_UNINSTALLED_PACKAGES)
            info.signingInfo?.apkContentsSigners?.toList().orEmpty()
        } else {
            pm.getPackageInfo(PACKAGE, PackageManager.GET_SIGNATURES or PackageManager.MATCH_UNINSTALLED_PACKAGES).signatures?.toList().orEmpty()
        }
        val sha = MessageDigest.getInstance("SHA-256")
        return certs.map { cert -> sha.digest(cert.toByteArray()).joinToString("") { "%02x".format(it) } }
    }
}
