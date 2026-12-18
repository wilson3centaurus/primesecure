import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Base64

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

fun setting(property: String, env: String): String =
    System.getenv(env)?.takeIf { it.isNotBlank() }
        ?: providers.gradleProperty(property).orNull.orEmpty()

// Technician setup skip. Only a PBKDF2 hash of the key is compiled into the APK; the key comes
// from SETUP_SKIP_SECRET (environment, the gitignored repo-root .env, or the Gradle property
// primesecure.setupSkipSecret). Salt and iterations must match SetupSkipKey. No key = no skip.
fun setupSkipSecret(): String {
    setting("primesecure.setupSkipSecret", "SETUP_SKIP_SECRET").takeIf { it.isNotBlank() }?.let { return it }
    val envFile = rootProject.file("../.env")
    if (!envFile.isFile) return ""
    return envFile.readLines().firstNotNullOfOrNull { line ->
        line.trim().takeIf { it.startsWith("SETUP_SKIP_SECRET=") }?.substringAfter("=")?.trim()?.trim('"', '\'')
    }.orEmpty()
}
fun setupSkipHash(): String {
    val secret = setupSkipSecret()
    if (secret.isEmpty()) return ""
    if (secret.length < 12) throw GradleException("SETUP_SKIP_SECRET must be at least 12 characters.")
    val spec = javax.crypto.spec.PBEKeySpec(secret.toCharArray(), "primesecure-setup-skip-v1".toByteArray(), 120_000, 256)
    return javax.crypto.SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
        .joinToString("") { "%02x".format(it) }
}

// Factory Autopilot (V29+): HMAC(SETUP_SKIP_SECRET, "factory-autopilot-v1"). The device-setup function
// derives the same key, so the value compiled into the APK never reveals the technician skip key.
fun factoryAutopilotKey(): String {
    val secret = setupSkipSecret()
    if (secret.length < 12) return ""
    val mac = javax.crypto.Mac.getInstance("HmacSHA256")
    mac.init(javax.crypto.spec.SecretKeySpec(secret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
    return mac.doFinal("factory-autopilot-v1".toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
}

// V21 shipped with no backend URL/key compiled in, so setup failed with
// "PrimeSecure server key is not configured". Refuse to build a distributable
// APK without them. Supply them via PRIMESECURE_URL / PRIMESECURE_ANON_KEY or
// ~/.gradle/gradle.properties (primesecure.url / primesecure.anonKey).
gradle.taskGraph.whenReady {
    val distributable = allTasks.any {
        it.project == project && Regex("^(assemble|bundle|package)Release").containsMatchIn(it.name)
    }
    if (distributable && System.getenv("PRIMESECURE_ALLOW_NO_BACKEND") != "true" &&
        (setting("primesecure.url", "PRIMESECURE_URL").isBlank() || setting("primesecure.anonKey", "PRIMESECURE_ANON_KEY").isBlank())) {
        throw GradleException("Release build has no PrimeSecure server URL/key. Set PRIMESECURE_URL and PRIMESECURE_ANON_KEY (or primesecure.url / primesecure.anonKey in ~/.gradle/gradle.properties).")
    }
}

// A manually published interface can be ahead of the clock. Never let its old
// cached assets replace the newer interface bundled with this APK.
val signedUiRelease = rootProject.file("../dashboard/public/student-ui/release.json")
val signedUiVersion = if (signedUiRelease.exists()) {
    val envelope = signedUiRelease.readText()
    val payload = Regex("\"payload\"\\s*:\\s*\"([A-Za-z0-9+/=]+)\"").find(envelope)?.groupValues?.get(1)
        ?: error("Invalid signed student interface envelope")
    val decoded = String(Base64.getDecoder().decode(payload), Charsets.UTF_8)
    Regex("\"version\"\\s*:\\s*(\\d+)").find(decoded)?.groupValues?.get(1)?.toLong()
        ?: error("Missing student interface version")
} else 0L

android {
    namespace = "com.robokorda.primesecure"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.robokorda.primesecure"
        minSdk = 26
        targetSdk = 34
        // New native releases must exceed the installed recovery and production codes.
        versionCode = System.getenv("AGENT_VERSION_CODE")?.toIntOrNull() ?: 82
        versionName = System.getenv("AGENT_VERSION_NAME") ?: "0.9.50-userdata-preload-prototype"

        buildConfigField("String", "SUPABASE_URL", "\"${setting("primesecure.url", "PRIMESECURE_URL")}\"")
        buildConfigField("String", "SUPABASE_ANON_KEY", "\"${setting("primesecure.anonKey", "PRIMESECURE_ANON_KEY")}\"")
        buildConfigField("String", "SCHOOL_ID", "\"${setting("primesecure.schoolId", "PRIMESECURE_SCHOOL_ID").ifBlank { "14eea188-73b1-40bc-8f8d-15afbea27ffa" }}\"")
        buildConfigField("boolean", "FIRST_BOOT_TEST_MODE", (System.getenv("FIRST_BOOT_TEST_MODE") == "true").toString())
        buildConfigField("String", "SETUP_SKIP_HASH", "\"${setupSkipHash()}\"")
        buildConfigField("String", "FACTORY_AUTOPILOT_KEY", "\"${factoryAutopilotKey()}\"")
        buildConfigField("String", "FACTORY_AUTOPILOT_SSID", "\"${setting("primesecure.factorySsid", "FACTORY_AUTOPILOT_SSID").ifBlank { "STARLINK" }}\"")
        // Same monotonically increasing epoch used by the UI publisher. A newer
        // APK must never load an older cached web interface over its bundled UI.
        buildConfigField("int", "UI_BUNDLED_VERSION", maxOf((System.currentTimeMillis() - 1767225600000L) / 1000, signedUiVersion + 1).toString())
    }

    // Release signing comes from the agent-release workflow (secrets) or a local keystore.
    // Every device must keep receiving builds signed with this same key: back it up.
    val keystore = System.getenv("AGENT_KEYSTORE_FILE")?.takeIf { it.isNotBlank() }
    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("AGENT_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("AGENT_KEY_ALIAS")
                keyPassword = System.getenv("AGENT_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        debug {
            // testOnly lets adb remove the Device Owner without a factory reset.
            manifestPlaceholders["testOnly"] = "true"
            manifestPlaceholders["cleartext"] = "true"
        }
        release {
            isMinifyEnabled = false
            if (keystore != null) signingConfig = signingConfigs.getByName("release")
            manifestPlaceholders["testOnly"] = "false"
            manifestPlaceholders["cleartext"] = "false"
        }
    }

    buildFeatures { buildConfig = true }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions { jvmTarget.set(JvmTarget.JVM_17) }
}

dependencies {
    // Pinned: ApkSetInspector also uses apksig's binary Android manifest reader.
    implementation("com.android.tools.build:apksig:8.12.1")
    testImplementation("junit:junit:4.13.2")
    implementation("androidx.work:work-runtime-ktx:2.10.3")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.google.zxing:core:3.5.3")
}
