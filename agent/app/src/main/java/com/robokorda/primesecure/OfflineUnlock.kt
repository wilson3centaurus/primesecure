package com.robokorda.primesecure

import android.app.Activity
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.text.InputType
import android.util.Base64
import android.view.Gravity
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Offline admin unlock (challenge-response). The PrimeBook shows its PrimeID and an 8-digit
 * challenge; a school admin types the challenge into the dashboard, which answers with an 8-digit
 * code: HMAC-SHA256(key = SHA-256 hex of the boot-recovery secret, the value the server already
 * stores, msg = "primesecure-offline-unlock-v1:<device id>:<challenge>"). The device checks the
 * code without any network and clears the screen lock with the escrow token.
 */
internal object OfflineUnlock {
    private const val CHANNEL = "offline-unlock"
    private const val NOTICE_ID = 8810
    const val MAX_ATTEMPTS = 5
    private const val CHALLENGE_TTL_MS = 30 * 60_000L

    /** Same computation as primesecure.staff_offline_unlock_code(). */
    fun response(recoverySecret: String, deviceId: String, challenge: String): String {
        val key = MessageDigest.getInstance("SHA-256").digest(recoverySecret.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key.toByteArray(Charsets.UTF_8), "HmacSHA256")) }
            .doFinal("primesecure-offline-unlock-v1:$deviceId:$challenge".toByteArray(Charsets.UTF_8))
        val number = ((mac[0].toLong() and 0x7f) shl 24) or ((mac[1].toLong() and 0xff) shl 16) or
            ((mac[2].toLong() and 0xff) shl 8) or (mac[3].toLong() and 0xff)
        return (number % 100_000_000L).toString().padStart(8, '0')
    }

    fun matches(expected: String, typed: String): Boolean {
        val clean = typed.filter { it.isDigit() }
        return clean.length == 8 && MessageDigest.isEqual(expected.toByteArray(), clean.toByteArray())
    }

    private fun prefs(context: Context) = context.createDeviceProtectedStorageContext()
        .getSharedPreferences("offline-unlock", Context.MODE_PRIVATE)

    /** The current challenge; a new one after expiry or too many wrong codes. */
    fun challenge(context: Context, renew: Boolean = false): String {
        val p = prefs(context)
        val current = p.getString("challenge", null)
        if (!renew && current != null && p.getLong("issued", 0) + CHALLENGE_TTL_MS > System.currentTimeMillis() &&
            p.getInt("failures", 0) < MAX_ATTEMPTS) return current
        val fresh = (SecureRandom().nextInt(90_000_000) + 10_000_000).toString()
        p.edit().putString("challenge", fresh).putLong("issued", System.currentTimeMillis()).putInt("failures", 0).commit()
        return fresh
    }

    fun failed(context: Context): Int = prefs(context).let { p ->
        val n = p.getInt("failures", 0) + 1; p.edit().putInt("failures", n).commit(); n
    }

    fun used(context: Context) { prefs(context).edit().clear().commit() }

    const val WRONG_TRIES_BEFORE_OFFER = 3

    /**
     * Called by AdminReceiver for each wrong screen-lock password. From the third one, the unlock screen
     * opens over the lock screen by itself (Device Owner may start it from the background). This works
     * even where the lock screen insists on the password before a notification tap opens anything.
     */
    fun onWrongPassword(context: Context) {
        if (!AdminReceiver.isDeviceOwner(context) || runCatching { DeviceOwnershipStore.isPrivate(context) }.getOrDefault(false)) return
        val tries = runCatching { AdminReceiver.dpm(context).currentFailedPasswordAttempts }.getOrDefault(0)
        val p = prefs(context); val now = System.currentTimeMillis()
        if (tries < WRONG_TRIES_BEFORE_OFFER || now - p.getLong("offered_at", 0) < 15_000) return
        p.edit().putLong("offered_at", now).commit()
        DeviceLog.record(context, "info", "recovery", "offline_unlock_offered")
        context.startActivity(Intent(context, OfflineUnlockActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP))
    }

    /** A quiet lock-screen notification that opens the unlock screen. */
    fun postNotice(context: Context) {
        if (!AdminReceiver.isDeviceOwner(context) || DeviceOwnershipStore.isPrivate(context)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Forgotten password", NotificationManager.IMPORTANCE_LOW).apply {
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC; setShowBadge(false)
        })
        val open = PendingIntent.getActivity(context, 0,
            Intent(context, OfflineUnlockActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager.notify(NOTICE_ID, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.robokorda).setContentTitle("Forgot your password?")
            .setContentText("Tap here, or type a wrong password 3 times, to get an unlock code from your school. No internet needed.")
            .setVisibility(Notification.VISIBILITY_PUBLIC).setOngoing(true).setContentIntent(open).build())
    }
}

/** Shown over the lock screen, also before the first unlock after a reboot (direct boot). */
class OfflineUnlockActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (android.os.Build.VERSION.SDK_INT >= 27) { setShowWhenLocked(true); setTurnScreenOn(true) }
        else @Suppress("DEPRECATION") window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        render(null)
    }

    private fun render(message: String?) {
        val recovery = runCatching { BootRecovery.load(this) }.getOrNull()
        val body = FirstBootUi.centered(this, 640).apply { gravity = Gravity.CENTER_HORIZONTAL }
        body.addView(FirstBootUi.title(this, "Unlock with your school", 30f))
        if (recovery == null || !recovery.has("secret") || !recovery.has("token")) {
            body.addView(FirstBootUi.subtitle(this, "Offline unlock is not ready on this PrimeBook yet. Ask your school to reset the password from the dashboard while it is online.", 16f))
            body.addView(FirstBootUi.button(this, "Close") { finish() })
            setContentView(FirstBootUi.screen(this, body, scroll = true)); return
        }
        val challenge = OfflineUnlock.challenge(this)
        body.addView(FirstBootUi.subtitle(this, "Ask your school administrator to open this PrimeBook in the PrimeSecure dashboard, choose Offline unlock and type the challenge below. Enter the 8-digit code they give you.", 16f))
        body.addView(FirstBootUi.space(this, 12))
        body.addView(FirstBootUi.text(this, "Prime ID  ${runCatching { WifiInventory.primeId(this) }.getOrNull() ?: recovery.optString("device_id")}", 14f, FirstBootUi.muted).apply { gravity = Gravity.CENTER })
        body.addView(FirstBootUi.text(this, "Challenge  ${challenge.chunked(4).joinToString(" ")}", 30f, FirstBootUi.navy, true).apply { gravity = Gravity.CENTER })
        body.addView(FirstBootUi.space(this, 12))
        val code = EditText(this).apply {
            hint = "8-digit unlock code"; inputType = InputType.TYPE_CLASS_NUMBER; gravity = Gravity.CENTER; textSize = 22f
        }
        body.addView(code, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        message?.let { body.addView(FirstBootUi.text(this, it, 14f, Color.rgb(178, 40, 40)).apply { gravity = Gravity.CENTER }) }
        body.addView(FirstBootUi.space(this, 12))
        body.addView(FirstBootUi.button(this, "Unlock") { tryUnlock(recovery, challenge, code.text.toString()) })
        body.addView(FirstBootUi.space(this, 8))
        body.addView(FirstBootUi.button(this, "Cancel", true) { finish() })
        setContentView(FirstBootUi.screen(this, body, scroll = true))
    }

    private fun tryUnlock(recovery: org.json.JSONObject, challenge: String, typed: String) {
        val expected = OfflineUnlock.response(recovery.getString("secret"), recovery.getString("device_id"), challenge)
        if (!OfflineUnlock.matches(expected, typed)) {
            val failures = OfflineUnlock.failed(this)
            DeviceLog.record(this, "warning", "recovery", "offline_unlock_rejected")
            render(if (failures >= OfflineUnlock.MAX_ATTEMPTS) "Too many wrong codes. A new challenge is shown; ask for a new code."
                .also { OfflineUnlock.challenge(this, renew = true) } else "That code is not right. Check the challenge and try again.")
            return
        }
        val token = Base64.decode(recovery.getString("token"), Base64.NO_WRAP)
        PasswordChangeGuard.expect(this)
        val cleared = runCatching { AdminReceiver.dpm(this).resetPasswordWithToken(AdminReceiver.component(this), null, token, 0) }.getOrDefault(false)
        OfflineUnlock.used(this)
        DeviceLog.record(this, if (cleared) "info" else "error", "recovery", if (cleared) "offline_unlock_succeeded" else "offline_unlock_failed")
        if (!cleared) { render("Android did not accept the unlock. Ask your school to reset the password online."); return }
        getSystemService(KeyguardManager::class.java).requestDismissKeyguard(this, null)
        val body = FirstBootUi.centered(this, 640).apply { gravity = Gravity.CENTER_HORIZONTAL }
        body.addView(FirstBootUi.title(this, "PrimeBook unlocked", 30f))
        body.addView(FirstBootUi.subtitle(this, "The screen lock was removed. Ask your school to set a new password from the dashboard.", 16f))
        body.addView(FirstBootUi.button(this, "Done") { finish() })
        setContentView(FirstBootUi.screen(this, body, scroll = true))
    }
}

/**
 * Screen-lock changes PrimeSecure makes itself are announced here first. Any other change (a PIN
 * set in Settings) is reverted on school PrimeBooks, so every password stays recoverable.
 */
internal object PasswordChangeGuard {
    private fun prefs(context: Context) = context.createDeviceProtectedStorageContext()
        .getSharedPreferences("password-change-guard", Context.MODE_PRIVATE)
    fun expect(context: Context) { prefs(context).edit().putLong("expected_until", System.currentTimeMillis() + 60_000).commit() }
    fun consumeExpected(context: Context): Boolean {
        val p = prefs(context); val expected = p.getLong("expected_until", 0) > System.currentTimeMillis()
        if (expected) p.edit().remove("expected_until").commit()
        return expected
    }
}
