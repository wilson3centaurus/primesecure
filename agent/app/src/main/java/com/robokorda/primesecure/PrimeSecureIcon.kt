package com.robokorda.primesecure

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager

/** The hub's app-drawer icon (activity-alias .HubLauncher). Hidden on Private PrimeBooks. */
internal object PrimeSecureIcon {
    fun setVisible(context: Context, visible: Boolean) {
        val alias = ComponentName(context, "${HubActivity::class.java.name.substringBeforeLast('.')}.HubLauncher")
        val desired = if (visible) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        if (context.packageManager.getComponentEnabledSetting(alias) == desired) return
        context.packageManager.setComponentEnabledSetting(alias, desired, PackageManager.DONT_KILL_APP)
    }
}
