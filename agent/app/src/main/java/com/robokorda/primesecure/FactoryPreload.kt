package com.robokorda.primesecure

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.zip.ZipFile

/** Factory content carried either by the OS image or the factory-flashed userdata image. */
internal object FactoryPreload {
    private val mutableRoot = File("/data/preloads/primesecure")
    private val roots = listOf(
        mutableRoot,
        File("/product/etc/primesecure-preload"),
        File("/system/etc/primesecure-preload"),
    )

    private fun root(): File? = roots.firstOrNull { File(it, "manifest.json").isFile }

    private fun manifest(): JSONObject? = root()?.let { base ->
        runCatching { JSONObject(File(base, "manifest.json").readText()) }.getOrNull()
    }

    /** Apps shipped in the verified image are school-approved offline sources. */
    fun appPackages(context: Context): Set<String> {
        val items = manifest()?.optJSONArray("items") ?: JSONArray()
        val available = (0 until items.length()).mapNotNull { index ->
            items.optJSONObject(index)?.takeIf { item ->
                item.optString("kind") == "app" && available(item)
            }?.optString("package_name")?.takeIf(String::isNotBlank)
        }.toSet()
        return available + importedPackages(context)
    }

    private fun imports(context: Context) =
        context.getSharedPreferences("factory-preload-imports", Context.MODE_PRIVATE)

    fun importedPackages(context: Context): Set<String> =
        imports(context).getStringSet("packages", emptySet()).orEmpty().toSet()

    /** Persist only after PackageManager confirms exact package, version and signer identity. */
    fun recordImported(context: Context, packageName: String) {
        val updated = importedPackages(context) + packageName
        check(imports(context).edit().putStringSet("packages", updated).commit()) {
            "Could not persist factory import receipt"
        }
    }

    /**
     * Delete only a direct app source under the mutable factory root. Product/system files and
     * resource archives are never consumed. SELinux may intentionally reject this operation;
     * in that case the verified source remains available and server deduplication still applies.
     */
    fun deleteImportedAppSource(item: JSONObject): Boolean {
        if (item.optString("kind") != "app") return false
        val source = file(item)?.canonicalFile ?: return false
        val base = mutableRoot.canonicalFile
        val prefix = base.path.trimEnd(File.separatorChar) + File.separator
        if (!source.path.startsWith(prefix) || source == File(base, "manifest.json")) return false
        return source.delete()
    }

    fun file(item: JSONObject): File? {
        val relative = item.stringOrNull("factory_path") ?: return null
        return rootedFile(relative)
    }

    /** True when AVB-protected bytes exist, including an archived resource. */
    fun available(item: JSONObject): Boolean = file(item) != null || archiveFile(item) != null

    /** Stable target path; does not expand an archive merely to render the catalogue. */
    fun materializedFile(context: Context, item: JSONObject): File? {
        file(item)?.let { return it }
        val sha = item.optString("sha256").lowercase()
        if (!sha.matches(Regex("[0-9a-f]{64}")) || archiveFile(item) == null) return null
        val suffix = item.optString("factory_entry").substringAfterLast('.', "bin")
            .takeIf { it.matches(Regex("[a-zA-Z0-9]{1,10}")) } ?: "bin"
        return File(File(context.filesDir, "factory-preload").apply { mkdirs() }, "$sha.$suffix")
    }

    /** Expand only the selected file, verify it, then atomically publish it. */
    fun materialize(context: Context, item: JSONObject): File? {
        file(item)?.let { return it }
        val archive = archiveFile(item) ?: return null
        val entryName = safeEntry(item.optString("factory_entry")) ?: return null
        val expectedSize = item.optLong("size", -1)
        val expectedSha = item.optString("sha256").lowercase()
        if (expectedSize < 0 || !expectedSha.matches(Regex("[0-9a-f]{64}"))) return null
        val target = materializedFile(context, item) ?: return null
        if (target.isFile && target.length() == expectedSize && sha256(target) == expectedSha) return target
        val part = File(target.path + ".part")
        part.delete()
        return runCatching {
            ZipFile(archive).use { zip ->
                val entry = zip.getEntry(entryName) ?: error("Factory archive entry is missing")
                require(!entry.isDirectory && entry.size == expectedSize) { "Factory archive size mismatch" }
                val digest = MessageDigest.getInstance("SHA-256")
                zip.getInputStream(entry).use { input ->
                    FileOutputStream(part).use { output ->
                        val buffer = ByteArray(1024 * 1024)
                        var total = 0L
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            total += read
                            require(total <= expectedSize) { "Factory archive entry is oversized" }
                            digest.update(buffer, 0, read)
                            output.write(buffer, 0, read)
                        }
                        output.fd.sync()
                        require(total == expectedSize) { "Factory archive entry is incomplete" }
                    }
                }
                require(digest.digest().joinToString("") { "%02x".format(it) } == expectedSha) {
                    "Factory archive hash mismatch"
                }
            }
            if (target.exists()) target.delete()
            require(part.renameTo(target)) { "Could not publish factory resource" }
            target
        }.getOrElse { part.delete(); null }
    }

    private fun archiveFile(item: JSONObject): File? =
        item.stringOrNull("factory_archive")?.let(::rootedFile)

    private fun rootedFile(relative: String): File? {
        if (relative.startsWith('/') || relative.startsWith('\\')) return null
        val base = root()?.canonicalFile ?: return null
        val target = File(base, relative).canonicalFile
        val prefix = base.path.trimEnd(File.separatorChar) + File.separator
        return target.takeIf { it.path.startsWith(prefix) && it.isFile }
    }

    private fun safeEntry(value: String): String? = value.takeIf {
        it.isNotBlank() && !it.startsWith('/') && !it.startsWith('\\') &&
            it.split('/', '\\').none { part -> part.isBlank() || part == "." || part == ".." }
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(1024 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    fun merge(context: Context, server: JSONObject): JSONObject {
        val manifest = manifest()
        val preload = manifest?.optJSONArray("items") ?: JSONArray()
        val imported = importedPackages(context)
        // Preloaded apps on the school / RoboKorda removal list leave the student App Store
        // and are never auto-installed again.
        val removed = AppRemovals.cached(context)
        val local = (0 until preload.length()).mapNotNull { index ->
            preload.optJSONObject(index)?.let { JSONObject(it.toString()) }
        }.filter(::available).filterNot { it.optString("kind") == "app" && it.optString("package_name") in removed }.onEach { item ->
            // V22 already carries the bytes, so code updates can repair the
            // library presentation without another firmware flash.
            if (isExplore(item)) item.put("library_path", JSONArray().put("Explore and Grow")
                .put(item.optString("subject", "General")))
        }
        if (local.isEmpty() && imported.isEmpty()) return server

        val localAppPackages = local.filter { it.optString("kind") == "app" }
            .map { it.optString("package_name") }.filter { it.isNotBlank() }.toSet() + imported
        val localHashes = local.map { it.optString("sha256").lowercase() }
            .filter { it.matches(Regex("[0-9a-f]{64}")) }.toSet()
        val hasExplore = local.any(::isExplore)
        val merged = JSONArray()
        local.forEach { item ->
            // Factory apps install once without becoming non-removable school
            // requirements. A manifest may still explicitly set preinstall=true
            // when the school genuinely requires an app.
            if (item.optString("kind") == "app") item.put("factory_autoinstall", true)
            merged.put(item)
        }
        val remote = server.optJSONArray("items") ?: JSONArray()
        for (index in 0 until remote.length()) {
            val item = remote.optJSONObject(index) ?: continue
            val duplicateApp = item.optString("kind") == "app" && item.optString("package_name") in localAppPackages
            val duplicateHash = item.optString("sha256").lowercase() in localHashes
            if (!duplicateApp && !duplicateHash && !(hasExplore && isExplore(item))) merged.put(item)
        }
        return JSONObject(server.toString())
            .put("items", merged)
            .put("factory_preload_revision", manifest?.optString("revision", "imported") ?: "imported")
            .put("factory_preload_items", local.size)
    }

    private fun isExplore(item: JSONObject): Boolean {
        val label = listOf(item.optString("form_level"), item.optString("category"), item.optString("subject"))
            .joinToString(" ").lowercase().replace('&', ' ')
        return Regex("explore\\s+(?:and\\s+)?grow").containsMatchIn(label)
    }
}
