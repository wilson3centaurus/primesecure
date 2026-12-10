package com.robokorda.primesecure

import android.content.Context
import java.util.UUID

/** Ownership mode and assignment status recorded at enrollment; survives DeviceSetupStore.clear(). */
internal class DeviceOwnershipStore(context:Context) {
    private val prefs=context.getSharedPreferences("device-ownership",Context.MODE_PRIVATE)
    val mode:SetupMode get()=SetupMode.fromWire(prefs.getString("ownership_mode",null)) ?: SetupMode.STUDENT
    val assignmentStatus:String get()=prefs.getString("assignment_status",null) ?: "assigned"
    fun save(mode:SetupMode,assignmentStatus:String){
        prefs.edit().putString("ownership_mode",mode.wire).putString("assignment_status",assignmentStatus).commit()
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
