package com.robokorda.primesecure

import android.content.Context
import android.content.pm.ApplicationInfo
import org.json.JSONObject

/**
 * Apps the school (or RoboKorda) wants off this PrimeBook, for example preloaded apps that
 * are not in the App Store. The list is fetched while online and cached, so removal also
 * happens offline and again if the app comes back later (preload, sideload, restore).
 *
 * Never removes PrimeSecure, firmware/system apps, protected roles (launcher, keyboard,
 * WebView) or apps the App Store currently approves for this PrimeBook.
 */
object AppRemovals {
    private const val PREFS = "app-removals"

    fun cached(context: Context): Set<String> =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getStringSet("packages", emptySet())?.toSet() ?: emptySet()

    /** Saves the server list. Returns true when it changed. */
    fun save(context: Context, answer: JSONObject): Boolean {
        val list = answer.optJSONArray("packages") ?: return false
        val packages = (0 until list.length()).map { list.optString(it) }.filter { RemovalRules.validPackage(it) }.toSet()
        if (packages == cached(context)) return false
        check(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putStringSet("packages", packages).commit()) { "Could not save the app removal list" }
        return true
    }

    /** Uninstalls every listed app that is present and removable. Returns the packages removed. */
    suspend fun enforce(context: Context, approved: Set<String> = emptySet()): List<String> {
        val wanted = cached(context)
        if (wanted.isEmpty()) return emptyList()
        val pm = context.packageManager
        val present = wanted.filter { pkg -> runCatching { pm.getPackageInfo(pkg, 0) }.isSuccess }
        if (present.isEmpty()) return emptyList()
        val protected = runCatching { AppSafety.protectedPackages(context) }.getOrDefault(setOf(context.packageName))
        val removed = mutableListOf<String>()
        for (pkg in present) {
            val system = runCatching { pm.getApplicationInfo(pkg, 0).flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 }.getOrDefault(true)
            if (!RemovalRules.removable(pkg, context.packageName, protected, approved, system)) continue
            runCatching { AppInstaller(context, AgentStore(context)).uninstall(JSONObject().put("package", pkg)) }
                .onSuccess {
                    removed += pkg
                    // Keep the factory preload from putting it back.
                    val choices = context.getSharedPreferences("factory-app-choices", Context.MODE_PRIVATE)
                    choices.edit().putStringSet("uninstalled", (choices.getStringSet("uninstalled", emptySet()) ?: emptySet()) + pkg).commit()
                    DeviceLog.event(context, "info", "apps", "removal_list_uninstalled:$pkg")
                }
                .onFailure {
                    if (it is kotlinx.coroutines.CancellationException) throw it
                    DeviceLog.event(context, "error", "apps", "removal_list_failed", it)
                }
        }
        return removed
    }
}

/** Pure rules, unit tested. */
object RemovalRules {
    private val PACKAGE = Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+$")
    fun validPackage(pkg: String) = pkg.length <= 200 && PACKAGE.matches(pkg)
    fun removable(pkg: String, self: String, protected: Set<String>, approved: Set<String>, system: Boolean) =
        validPackage(pkg) && pkg != self && pkg !in protected && pkg !in approved && !system
}
