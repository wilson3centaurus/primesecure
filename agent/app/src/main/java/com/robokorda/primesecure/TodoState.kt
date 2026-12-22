package com.robokorda.primesecure

import org.json.JSONArray
import org.json.JSONObject

/**
 * The Home to-do list's ticks and its Show/Hide state. The student workspace has no DOM storage
 * (HubActivity keeps it off), so the page saves this through the bridge and HubStore keeps it per
 * student. Only known task ids and a boolean (or "not chosen yet") are ever stored.
 */
internal object TodoState {
    val TASKS = setOf("profile", "password", "friends", "about", "wallpaper", "help", "theme")

    /** Known task ids only, each once, in the order given. */
    fun cleanTicked(ids: List<String>): List<String> = ids.filter { it in TASKS }.distinct()

    /** Show/Hide is a real choice only when it is a boolean; anything else means "not chosen yet". */
    fun cleanCollapsed(value: Any?): Boolean? = value as? Boolean

    fun sanitize(raw: JSONObject?): JSONObject {
        val ticked = raw?.optJSONArray("ticked") ?: JSONArray()
        val ids = cleanTicked((0 until ticked.length()).map { ticked.optString(it) })
        return JSONObject().put("ticked", JSONArray(ids))
            .put("collapsed", cleanCollapsed(raw?.opt("collapsed")) ?: JSONObject.NULL)
    }

    fun parse(stored: String?): JSONObject = sanitize(stored?.let { runCatching { JSONObject(it) }.getOrNull() })
}
