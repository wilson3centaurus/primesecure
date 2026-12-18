package com.robokorda.primesecure

import android.content.Context
import org.json.JSONObject

/**
 * The wallpaper a student picked in PrimeSecure. While the school allows wallpaper choices it wins
 * over the school default, both at check-in and in the cached policy that AgentService re-applies
 * every minute (that re-apply used to put the default back straight after a student's pick).
 */
internal object WallpaperChoice {
    /** The student's chosen wallpaper item, or null when there is none or the school set a fixed wallpaper. */
    fun chosen(context: Context): JSONObject? {
        val hub = HubStore(context)
        val id = hub.localWallpaper ?: return null
        return pick(hub.catalog, id)
    }

    /** The wallpaper item with [id] when the catalogue allows wallpaper choices. */
    fun pick(catalog: JSONObject, id: String): JSONObject? {
        val array = catalog.optJSONArray("items") ?: return null
        val items = (0 until array.length()).map { array.getJSONObject(it) }
        val index = index(catalog.optBoolean("allow_wallpaper_choice"), items.map { it.optString("id") to it.optString("kind") }, id)
        return index?.let { items[it] }
    }

    /** Pure rule, unit-tested: position of wallpaper [id] in (id, kind) pairs, or null when choices are off. */
    fun index(allowChoice: Boolean, items: List<Pair<String, String>>, id: String): Int? =
        if (!allowChoice) null else items.indexOfFirst { it.first == id && it.second == "wallpaper" }.takeIf { it >= 0 }

    /** A copy of [policy] without the school's fixed wallpaper, so the student's pick stays. */
    fun override(policy: JSONObject): JSONObject =
        JSONObject(policy.toString()).apply { remove("wallpaper_url"); put("lock_wallpaper", false) }
}
