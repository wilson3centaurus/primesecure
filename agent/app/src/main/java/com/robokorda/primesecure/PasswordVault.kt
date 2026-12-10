package com.robokorda.primesecure

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/**
 * Sends a password the student set through PrimeSecure to the dashboard's encrypted vault
 * (AES-256-GCM with a key that exists only in Vercel). Never used on Private PrimeBooks.
 */
internal object PasswordVault {
    private const val URL = "https://primesecure-beta.vercel.app/api/password-vault"

    suspend fun upload(context: Context, password: String) = withContext(Dispatchers.IO) {
        if (DeviceOwnershipStore.isPrivate(context) || !AgentStore(context).isEnrolled) return@withContext
        val token = SupabaseApi(AgentStore(context)).accessToken()
        val body = JSONObject().put("password", password).toString().toRequestBody("application/json".toMediaType())
        SupabaseApi.http.newCall(Request.Builder().url(URL).header("Authorization", "Bearer $token").post(body).build())
            .execute().use { response -> check(response.isSuccessful) { "Password vault upload failed (${response.code})" } }
    }
}
