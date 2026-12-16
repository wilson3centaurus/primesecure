package com.robokorda.primesecure

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.CheckBox
import android.widget.LinearLayout

/** Private PrimeBooks: "Which preloaded apps do you want to install?" */
class FactoryAppPickerActivity : Activity() {
    private val boxes = mutableMapOf<String, CheckBox>()
    private lateinit var install: android.widget.Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!FactoryAppChoices.ownerChooses(this)) { finish(); return }
        val apps = FactoryAppChoices.apps(this)
        val previous = FactoryAppChoices.selected(this)
        val content = FirstBootUi.centered(this).apply {
            addView(FirstBootUi.title(this@FactoryAppPickerActivity, "Install preloaded apps?", 26f))
            addView(FirstBootUi.space(this@FactoryAppPickerActivity, 6))
            addView(FirstBootUi.subtitle(this@FactoryAppPickerActivity,
                "This PrimeBook carries ${apps.size} apps offline. Tick the ones you want; nothing else is installed. " +
                    "YouTube, Google and the app store are already on your PrimeBook.", 14f))
            val bulk = LinearLayout(this@FactoryAppPickerActivity).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
            bulk.addView(FirstBootUi.button(this@FactoryAppPickerActivity, "Select all", true) { setAll(true) }.also { it.layoutParams = LinearLayout.LayoutParams(0, FirstBootUi.dp(this@FactoryAppPickerActivity, 46), 1f).apply { rightMargin = FirstBootUi.dp(this@FactoryAppPickerActivity, 6) } })
            bulk.addView(FirstBootUi.button(this@FactoryAppPickerActivity, "Clear", true) { setAll(false) }.also { it.layoutParams = LinearLayout.LayoutParams(0, FirstBootUi.dp(this@FactoryAppPickerActivity, 46), 1f).apply { leftMargin = FirstBootUi.dp(this@FactoryAppPickerActivity, 6) } })
            addView(bulk)
            val list = FirstBootUi.card(this@FactoryAppPickerActivity, 16).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(FirstBootUi.dp(this@FactoryAppPickerActivity, 14), FirstBootUi.dp(this@FactoryAppPickerActivity, 8), FirstBootUi.dp(this@FactoryAppPickerActivity, 14), FirstBootUi.dp(this@FactoryAppPickerActivity, 8))
            }
            apps.forEach { item ->
                val pkg = item.optString("package_name")
                val installed = runCatching { packageManager.getPackageInfo(pkg, 0) }.isSuccess
                val box = CheckBox(this@FactoryAppPickerActivity).apply {
                    text = FactoryAppChoices.displayName(item) + if (installed) "  (installed)" else ""
                    textSize = 15f; setTextColor(FirstBootUi.navy)
                    isChecked = installed || pkg in previous; isEnabled = !installed
                    setOnCheckedChangeListener { _, _ -> refresh() }
                }
                boxes[pkg] = box
                list.addView(box)
            }
            addView(list, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = FirstBootUi.dp(this@FactoryAppPickerActivity, 10) })
            install = FirstBootUi.button(this@FactoryAppPickerActivity, "Install") { done(chosen()) }
            addView(install)
            addView(FirstBootUi.button(this@FactoryAppPickerActivity, "Not now", true) { done(installedOnly()) })
        }
        setContentView(FirstBootUi.screen(this, content, scroll = true))
        refresh()
    }

    private fun setAll(on: Boolean) { boxes.values.filter { it.isEnabled }.forEach { it.isChecked = on }; refresh() }
    private fun chosen() = boxes.filterValues { it.isChecked }.keys
    private fun installedOnly() = boxes.filterValues { !it.isEnabled }.keys
    private fun refresh() {
        val n = boxes.values.count { it.isChecked && it.isEnabled }
        install.text = if (n == 0) "Install nothing" else "Install $n app${if (n == 1) "" else "s"}"
    }
    private fun done(selection: Set<String>) { FactoryAppChoices.save(this, selection); finish() }

    @Deprecated("Back means Not now")
    override fun onBackPressed() { done(installedOnly()) }
}
