package com.robokorda.primesecure

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/** A refused device-setup request; [code] is the server's error code (empty if none). */
internal class SetupApiException(val code:String,val status:Int,message:String):IllegalStateException(message)

internal class DeviceSetupApi(context:Context) {
    private val store=AgentStore(context)
    private val json="application/json".toMediaType()

    suspend fun listSchools(secret:String):List<Pair<String,String>> {
        val result=post("/functions/v1/device-setup",JSONObject().put("action","list_schools").put("request_secret",secret),null)
        val rows=result.optJSONArray("schools") ?: return emptyList()
        return (0 until rows.length()).mapNotNull { i ->
            val row=rows.optJSONObject(i) ?: return@mapNotNull null
            val id=row.optString("id");val name=row.optString("name")
            if(id.isBlank()||name.isBlank()) null else id to name
        }
    }

    suspend fun verifyCode(secret:String,code:String,identity:JSONObject,mode:SetupMode=SetupMode.STUDENT,schoolId:String?=null):JSONObject =
        post("/functions/v1/device-setup", JSONObject(identity.toString()).put("action","verify_code").put("setup_code",code)
            .put("setup_mode",mode.wire).put("request_secret",secret).apply { schoolId?.let { put("school_id",it) } },null)

    suspend fun assign(secret:String,session:String,studentName:String,classForm:Int,classSection:String):JSONObject = post("/functions/v1/device-setup",
        assignBody(secret,session,SetupMode.STUDENT).put("student_name",studentName)
            .put("class_form",classForm).put("class_section",classSection),null)

    /** Student setup finished with no student; the device waits in RoboKorda HQ Factory. */
    suspend fun assignUnassigned(secret:String,session:String):JSONObject = post("/functions/v1/device-setup",
        assignBody(secret,session,SetupMode.STUDENT).put("unassigned",true),null)

    suspend fun assignPrivate(secret:String,session:String,ownerName:String,idNumber:String,phone:String):JSONObject = post("/functions/v1/device-setup",
        assignBody(secret,session,SetupMode.PRIVATE).put("owner_name",ownerName).put("owner_id_number",idNumber).put("owner_phone",phone),null)

    suspend fun assignStaff(secret:String,session:String):JSONObject = post("/functions/v1/device-setup",
        assignBody(secret,session,SetupMode.STAFF),null)

    suspend fun activate(secret:String,session:String,mode:SetupMode=SetupMode.STUDENT):JSONObject = post("/functions/v1/device-setup",
        JSONObject().put("action","activate").put("session_id",session).put("setup_mode",mode.wire).put("request_secret",secret),null)

    suspend fun factoryRegister(secret:String,proof:String,identity:JSONObject):JSONObject = post("/functions/v1/device-setup",
        JSONObject(identity.toString()).put("action","factory_register").put("skip_proof",proof).put("request_secret",secret),null)

    suspend fun factoryAutopilot(secret:String,proof:String,identity:JSONObject):JSONObject = post("/functions/v1/device-setup",
        JSONObject(identity.toString()).put("action","factory_autopilot").put("autopilot_proof",proof).put("request_secret",secret),null)

    suspend fun factoryReport(secret:String,status:String,stage:String,error:String?=null,deviceId:String?=null):JSONObject = post("/functions/v1/device-setup",
        JSONObject().put("action","factory_report").put("request_secret",secret).put("status",status).put("stage",stage)
            .put("agent_version","${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            .apply { error?.let { put("error",it.take(480)) }; deviceId?.let { put("device_id",it) } },null)

    private fun assignBody(secret:String,session:String,mode:SetupMode)=JSONObject().put("action","assign")
        .put("session_id",session).put("setup_mode",mode.wire).put("request_secret",secret)

    suspend fun setupEvent(secret:String,event:String,identity:JSONObject,callbackPhone:String?=null,wifiSsid:String?=null):JSONObject =
        post("/functions/v1/device-setup", JSONObject(identity.toString())
            .put("action","setup_event").put("event",event).put("request_secret",secret)
            .apply {
                callbackPhone?.let { put("callback_phone",it) }
                wifiSsid?.let { put("wifi_ssid",it) }
            }, null)

    private suspend fun post(path:String,body:JSONObject,bearer:String?):JSONObject=withContext(Dispatchers.IO) {
        val key=store.anonKey.takeIf { it.isNotBlank() } ?: error("PrimeSecure server key is not configured.")
        val request=Request.Builder().url(store.serverUrl.trimEnd('/')+path).header("apikey",key)
            .header("Authorization","Bearer ${bearer ?: key}")
            .post(body.toString().toRequestBody(json)).build()
        SupabaseApi.http.newCall(request).execute().use { response ->
            val text=response.body?.string().orEmpty();val parsed=runCatching { JSONObject(text) }.getOrElse { JSONObject() }
            if(!response.isSuccessful) {
                val code=parsed.optString("error")
                throw SetupApiException(code,response.code,when(code){
                    "invalid_request_secret" -> "This setup request is no longer valid. Restart setup or contact RoboKorda."
                    "invalid_setup_code" -> "Enter the six-digit setup code provided by your school."
                    "unknown_setup_code" -> "That setup code is invalid or has expired. Ask your school for a new code."
                    "setup_code_in_use" -> "That setup code is already being used on another PrimeBook. Ask your school for a new code."
                    "invalid_student_name" -> "Enter the student's full name."
                    "identity_unavailable" -> "This PrimeBook could not read its hardware identity. Open technician diagnostics."
                    "code_purpose_mismatch" -> "That code is for a ${SetupMode.fromWire(parsed.optString("code_purpose"))?.label ?: "different"} setup. Go back and choose that type, or ask for a code of the type you chose."
                    "device_mode_mismatch" -> "This PrimeBook is registered as ${SetupMode.fromWire(parsed.optString("ownership_mode"))?.label ?: "another type"}. Choose that type, or ask RoboKorda to change it from the dashboard."
                    "school_mismatch" -> "That code belongs to a different school than the one selected. Check the school and try again."
                    "invalid_owner_name" -> "Enter the owner's full name."
                    "invalid_owner_id_number" -> "Enter a valid national ID number, for example 63-123456A78."
                    "invalid_phone" -> "Enter a valid phone number."
                    "invalid_skip_key", "skip_unavailable" -> "The skip key was not accepted."
                    "skip_rate_limited" -> "Too many skip attempts. Wait 15 minutes and try again."
                    "factory_school_missing" -> "The server is not ready for unassigned PrimeBooks yet. Contact RoboKorda."
                    else -> parsed.optString("msg").ifBlank { parsed.optString("message") }.ifBlank { "Server request failed (${response.code})." }
                }.toString())
            }
            parsed
        }
    }
}
