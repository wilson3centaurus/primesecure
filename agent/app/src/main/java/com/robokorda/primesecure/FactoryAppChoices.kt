package com.robokorda.primesecure

import android.content.Context
import android.content.Intent
import org.json.JSONObject

/**
 * Private PrimeBooks: the owner picks which factory-preloaded apps to install. Nothing installs
 * until they choose. Student and staff PrimeBooks keep installing every factory app.
 */
internal object FactoryAppChoices {
    private fun prefs(context: Context) = context.getSharedPreferences("factory-app-choices", Context.MODE_PRIVATE)

    fun ownerChooses(context: Context) = DeviceOwnershipStore.isPrivate(context)
    fun asked(context: Context) = prefs(context).getBoolean("private_asked", false)
    fun selected(context: Context): Set<String> = prefs(context).getStringSet("private_selected", emptySet()).orEmpty().toSet()

    /** Whether a factory app may be installed automatically on this PrimeBook. */
    fun allowsAutoInstall(context: Context, packageName: String) =
        FactoryAppChoiceRules.allows(ownerChooses(context), selected(context), packageName)

    /** Factory-preloaded apps on this PrimeBook, in manifest order. */
    fun apps(context: Context): List<JSONObject> {
        val items = FactoryPreload.merge(context, JSONObject()).optJSONArray("items") ?: return emptyList()
        return (0 until items.length()).mapNotNull { items.optJSONObject(it) }
            .filter { it.optString("kind") == "app" && it.optBoolean("factory_autoinstall") && it.optString("package_name").isNotBlank() }
    }

    /** Saves the owner's choice, cancels queued installs of apps they did not pick, and starts the rest. */
    fun save(context: Context, chosen: Set<String>) {
        check(prefs(context).edit().putStringSet("private_selected", chosen).putBoolean("private_asked", true).commit())
        val dropped = apps(context).filter { it.optString("package_name") !in chosen }.map { it.optString("id") }.toSet()
        val tasks = HubTasks(context)
        tasks.pending().filter { it.optString("action") == "install" && it.optJSONObject("payload")?.optString("item_id") in dropped }
            .forEach { tasks.update(it.getString("id"), "superseded") }
        DeviceLog.event(context, "info", "setup", "private_factory_apps_chosen",
            details = JSONObject().put("chosen", chosen.size).put("offered", apps(context).size))
        HubSync.schedule(context, force = true)
    }

    /** Shows the picker once on a Private PrimeBook whose setup is finished. */
    fun promptIfNeeded(context: Context): Boolean {
        val due = runCatching {
            ownerChooses(context) && !asked(context) && AgentStore(context).isEnrolled &&
                !InitialSetup(context).pending && apps(context).isNotEmpty()
        }.getOrDefault(false)
        if (!due) return false
        return runCatching {
            context.startActivity(Intent(context, FactoryAppPickerActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.isSuccess
    }

    /** "Turbo Alarm - Alarm clock v11.4.8 [FileCR]" -> "Turbo Alarm - Alarm clock". */
    fun displayName(item: JSONObject): String = FactoryAppChoiceRules.cleanTitle(item.optString("title"), item.optString("package_name"))
}

/** Pure rules, unit-tested. */
internal object FactoryAppChoiceRules {
    fun allows(ownerChooses: Boolean, selected: Set<String>, packageName: String) = !ownerChooses || packageName in selected
    fun cleanTitle(title: String, packageName: String): String {
        val cleaned = title.replace(Regex("""\s*\[[^\]]*]"""), "").replace(Regex("""\s+v?\d+(\.\d+)+\S*.*$"""), "")
            .replace(Regex("""\s+APKPure$""", RegexOption.IGNORE_CASE), "").trim()
        return cleaned.ifBlank { title.trim().ifBlank { packageName } }
    }
}
