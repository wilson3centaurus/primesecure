package com.robokorda.primesecure

import android.content.Context
import java.util.UUID

/** Ownership mode and assignment status recorded at enrollment; survives DeviceSetupStore.clear(). */
internal class DeviceOwnershipStore(context:Context) {
    companion object {
        /** Safe before the first unlock (credential storage unavailable): then assumes not Private. */
        fun isPrivate(context:Context)=runCatching { DeviceOwnershipStore(context).mode==SetupMode.PRIVATE }.getOrDefault(false)
    }
    private val prefs=context.getSharedPreferences("device-ownership",Context.MODE_PRIVATE)
    val mode:SetupMode get()=SetupMode.fromWire(prefs.getString("ownership_mode",null)) ?: SetupMode.STUDENT
    val assignmentStatus:String get()=prefs.getString("assignment_status",null) ?: "assigned"
    val unassigned:Boolean get()=assignmentStatus=="unassigned"
    /** Student first name waiting for the "welcome" message after a school enrols this PrimeBook. */
    val welcomeName:String? get()=prefs.getString("welcome_name",null)
    fun save(mode:SetupMode,assignmentStatus:String){
        prefs.edit().putString("ownership_mode",mode.wire).putString("assignment_status",assignmentStatus).commit()
    }
    fun queueWelcome(studentName:String?){
        prefs.edit().putString("welcome_name",studentName?.trim()?.split(Regex("\\s+"))?.firstOrNull()?.takeIf { it.isNotBlank() } ?: "there").commit()
    }
    fun welcomeShown(){prefs.edit().remove("welcome_name").commit()}

    /**
     * A parent finished the enrolment form and the server accepted it, but the check-in that moves
     * this PrimeBook out of the unassigned lock has not landed yet. HOME shows "unlocking" instead of
     * the enrolment form meanwhile. Pair of (guardian first name, student first name).
     */
    val guardianEnrolledNames:Pair<String,String>? get()=
        prefs.getString("guardian_enrolled_student",null)?.let { (prefs.getString("guardian_enrolled_guardian",null) ?: "") to it }
    fun guardianEnrolled(guardian:String,student:String){
        prefs.edit().putString("guardian_enrolled_guardian",guardian).putString("guardian_enrolled_student",student.ifBlank { "your student" }).commit()
    }
    fun clearGuardianEnrolled(){prefs.edit().remove("guardian_enrolled_guardian").remove("guardian_enrolled_student").commit()}

    /** Offline technician skip: the HMAC proof and the request secret it was made with, kept until registered. */
    val skipProof:String? get()=prefs.getString("skip_proof",null)
    val skipSecret:String? get()=prefs.getString("skip_secret",null)
    val skipPending:Boolean get()=skipProof!=null&&skipSecret!=null
    /** Why the last registration attempt was refused for good (shown on the unassigned screen). */
    val skipError:String? get()=prefs.getString("skip_error",null)
    fun startSkip(proof:String,secret:String){
        prefs.edit().putString("ownership_mode",SetupMode.STUDENT.wire).putString("assignment_status","unassigned")
            .putString("skip_proof",proof).putString("skip_secret",secret).remove("skip_error").commit()
    }
    fun skipRefused(message:String){prefs.edit().putString("skip_error",message).commit()}
    /** Abandons an offline skip that the server refused, so the full setup wizard runs again. */
    fun cancelSkip(){
        prefs.edit().remove("skip_proof").remove("skip_secret").remove("skip_error")
            .remove("ownership_mode").remove("assignment_status").commit()
    }
    fun finishSkip(){prefs.edit().remove("skip_proof").remove("skip_secret").remove("skip_error").commit()}

    fun policy(context:Context):OwnershipPolicy=
        OwnershipPolicy.of(mode,assignmentStatus,skipPending&&!AgentStore(context).isEnrolled)

    /**
     * Applies primesecure.device_profile() from the server. Returns true when this PrimeBook
     * just went from unassigned to assigned, and queues the welcome message for that student.
     */
    fun observe(profile:org.json.JSONObject,context:Context?=null):Boolean{
        val newMode=SetupMode.fromWire(profile.optString("ownership_mode")) ?: return false
        val newStatus=profile.optString("assignment_status").takeIf { it=="assigned"||it=="unassigned" } ?: return false
        val welcomed=unassigned&&newStatus=="assigned"&&newMode==SetupMode.STUDENT
        // Back to "No student yet" from the dashboard: clean the previous student's traces.
        if(context!=null&&!unassigned&&newStatus=="unassigned"&&newMode==SetupMode.STUDENT)StudentReset.request(context)
        if(context!=null&&newStatus=="assigned")StudentReset.cancel(context)
        save(newMode,newStatus)
        if(newStatus=="assigned")clearGuardianEnrolled()
        if(welcomed)queueWelcome(profile.optString("student_name").takeIf { it.isNotBlank()&&it!="null" })
        return welcomed
    }
}

internal class DeviceSetupStore(context:Context) {
    private val prefs=context.getSharedPreferences("device-setup",Context.MODE_PRIVATE)
    var studentName:String? by string("student")
    var sessionId:String? by string("session_id")
    var assignmentState:String? by string("assignment_state")
    var schoolName:String? by string("school_name")
    var assignmentDate:String? by string("assignment_date")
    var hardwareId:String? by string("hardware_id")
    var enrollmentKey:String? by string("enrollment_key")
    var classForm:String? by string("class_form")
    var classSection:String? by string("class_section")
    var setupMode:String? by string("setup_mode")
    var schoolId:String? by string("school_id")
    var ownershipMode:String? by string("ownership_mode")
    var assignmentStatus:String? by string("assignment_status")
    var skipFailures:Int
        get()=prefs.getInt("skip_failures",0)
        set(value){prefs.edit().putInt("skip_failures",value).commit()}
    var skipLastFailureAt:Long
        get()=prefs.getLong("skip_last_failure_at",0L)
        set(value){prefs.edit().putLong("skip_last_failure_at",value).commit()}
    val requestSecret:String
        get()=prefs.getString("request_secret",null) ?: UUID.randomUUID().toString().let {
            prefs.edit().putString("request_secret",it).commit();it
        }
    // Skip lockout survives clear() so restarting setup cannot reset the attempt counter.
    fun clear(){
        val failures=skipFailures;val lastFailure=skipLastFailureAt
        prefs.edit().clear().putInt("skip_failures",failures).putLong("skip_last_failure_at",lastFailure).commit()
    }
    private fun string(name:String)=object:kotlin.properties.ReadWriteProperty<Any?,String?>{
        override fun getValue(thisRef:Any?,property:kotlin.reflect.KProperty<*>)=prefs.getString(name,null)
        override fun setValue(thisRef:Any?,property:kotlin.reflect.KProperty<*>,value:String?){prefs.edit().putString(name,value).apply()}
    }
}
