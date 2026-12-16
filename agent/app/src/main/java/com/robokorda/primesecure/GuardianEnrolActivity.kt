package com.robokorda.primesecure

import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.text.InputType
import android.view.Gravity
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * Parent self-enrolment on a PrimeBook handed over in its box ("No student yet"). The parent or
 * guardian fills in their details and the student's, accepts the declaration, and the PrimeBook
 * enrols itself into the school (primesecure.device_guardian_enrol). The next check-in unlocks it.
 */
class GuardianEnrolActivity : Activity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var form: LinearLayout
    private val fields = mutableMapOf<String, EditText>()
    private lateinit var relationship: Spinner
    private lateinit var classForm: Spinner
    private var schoolPicker: Spinner? = null
    private var schools: List<Pair<String, String>> = emptyList()
    private var originSchool: String? = null
    private var dob: String? = null
    private lateinit var dobButton: Button
    private lateinit var declaration: CheckBox
    private lateinit var sameWhatsapp: CheckBox
    private lateinit var enrol: Button
    private lateinit var status: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!AgentStore(this).isEnrolled) { finish(); return }
        showLoading()
        scope.launch {
            val context = runCatching { withContext(Dispatchers.IO) { SupabaseApi(AgentStore(this@GuardianEnrolActivity)).rpc("device_guardian_context", schema = "primesecure") } }
            context.onSuccess { ctx ->
                if (!ctx.optBoolean("can_enrol")) {
                    CheckInWorker.runNow(this@GuardianEnrolActivity); finish(); return@onSuccess
                }
                originSchool = ctx.optString("school_name").takeIf { it.isNotBlank() && it != "null" }
                val list = ctx.optJSONArray("schools")
                schools = (0 until (list?.length() ?: 0)).mapNotNull { list?.optJSONObject(it) }.map { it.optString("id") to it.optString("name") }
                build()
            }.onFailure { error ->
                AlertDialog.Builder(this@GuardianEnrolActivity).setTitle("Connect to the internet")
                    .setMessage("Enrolment needs Wi-Fi. ${GuardianEnrolRules.friendly(error)}")
                    .setPositiveButton("OK") { _, _ -> finish() }.setCancelable(false).show()
            }
        }
    }

    override fun onDestroy() { scope.cancel(); super.onDestroy() }

    private fun showLoading() {
        val content = FirstBootUi.centered(this).apply {
            addView(FirstBootUi.title(this@GuardianEnrolActivity, "Welcome", 28f))
            addView(FirstBootUi.subtitle(this@GuardianEnrolActivity, "Getting the enrolment form ready...", 15f))
        }
        setContentView(FirstBootUi.screen(this, content))
    }

    private fun build() {
        form = FirstBootUi.centered(this, 820)
        val logos = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
        logos.addView(ImageView(this).apply { setImageResource(R.drawable.primebook_transparent); scaleType = ImageView.ScaleType.FIT_CENTER; contentDescription = "PrimeBook" },
            LinearLayout.LayoutParams(dp(150), dp(64)))
        logos.addView(ImageView(this).apply { setImageResource(R.drawable.robokorda); scaleType = ImageView.ScaleType.FIT_CENTER; contentDescription = "RoboKorda" },
            LinearLayout.LayoutParams(dp(150), dp(64)).apply { leftMargin = dp(24) })
        form.addView(logos)
        form.addView(FirstBootUi.space(this, 10))
        form.addView(FirstBootUi.title(this, "Welcome to your PrimeBook!", 28f))
        form.addView(FirstBootUi.subtitle(this, "Thank you for your purchase. You will not regret it. Please enrol your student below. " +
            "It takes about two minutes and this PrimeBook unlocks as soon as you finish.", 15f))

        section("Parent or guardian")
        row(input("guardian_first_name", "Name", InputType.TYPE_TEXT_FLAG_CAP_WORDS), input("guardian_last_name", "Surname", InputType.TYPE_TEXT_FLAG_CAP_WORDS))
        relationship = spinner(GuardianEnrolRules.RELATIONSHIPS.map { it.second }.let { listOf("Relationship to the student") + it })
        row(input("guardian_id_number", "National ID number", InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS), relationship)
        row(input("guardian_phone", "Phone number, e.g. 0771 234 567", InputType.TYPE_CLASS_PHONE),
            input("guardian_whatsapp", "WhatsApp number", InputType.TYPE_CLASS_PHONE))
        sameWhatsapp = CheckBox(this).apply {
            text = "My WhatsApp number is the same as my phone number"; setTextColor(FirstBootUi.navy)
            setOnCheckedChangeListener { _, on -> fields.getValue("guardian_whatsapp").isEnabled = !on }
        }
        form.addView(sameWhatsapp)
        form.addView(input("home_address", "Home address", InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES).apply { minLines = 2 })

        section("Student")
        row(input("student_first_name", "Student's name", InputType.TYPE_TEXT_FLAG_CAP_WORDS), input("student_last_name", "Student's surname", InputType.TYPE_TEXT_FLAG_CAP_WORDS))
        dobButton = FirstBootUi.button(this, "Date of birth", secondary = true) { pickDob() }
        classForm = spinner(listOf("Form") + (1..6).map { "Form $it" })
        row(dobButton, classForm)
        form.addView(input("class_section", "Class (optional, e.g. A). Leave empty if you don't know it", InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS))
        if (originSchool != null) {
            form.addView(FirstBootUi.text(this, "School: $originSchool", 15f, FirstBootUi.navy, true).apply { setPadding(0, dp(10), 0, 0) })
        } else {
            schoolPicker = spinner(listOf("Choose the student's school") + schools.map { it.second })
            form.addView(schoolPicker)
        }

        section("Declaration")
        declaration = CheckBox(this).apply {
            text = "I confirm that all the details above are correct. I understand they will be used to enrol, track, monitor " +
                "and support this PrimeBook and my student's use of it."
            setTextColor(FirstBootUi.navy); textSize = 14f
        }
        form.addView(declaration)

        val info = FirstBootUi.card(this, 16).apply {
            orientation = LinearLayout.VERTICAL; setPadding(dp(18), dp(14), dp(18), dp(14))
            addView(FirstBootUi.text(this@GuardianEnrolActivity, "What happens next", 16f, FirstBootUi.navy, true))
            addView(FirstBootUi.text(this@GuardianEnrolActivity,
                "• We will send you a link soon with this PrimeBook's tracking and monitoring details.\n" +
                    "• You will also get a parent portal where you can manage your student's PrimeBook.\n" +
                    "• Need help? Call or WhatsApp RoboKorda:", 14f, FirstBootUi.muted))
            GuardianEnrolRules.CONTACTS.forEach { (label, number) ->
                val line = LinearLayout(this@GuardianEnrolActivity).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
                line.addView(FirstBootUi.text(this@GuardianEnrolActivity, label, 14f, FirstBootUi.navy), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                line.addView(small("Call") { open(Intent(Intent.ACTION_DIAL, Uri.parse("tel:$number"))) })
                line.addView(small("WhatsApp") { open(Intent(Intent.ACTION_VIEW, Uri.parse("https://wa.me/${number.removePrefix("+")}"))) })
                addView(line)
            }
        }
        form.addView(info, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(14) })

        status = FirstBootUi.text(this, "", 14f, Color.rgb(185, 28, 28)).apply { setPadding(0, dp(10), 0, 0) }
        form.addView(status)
        enrol = FirstBootUi.button(this, "Enrol the student") { submit() }
        form.addView(enrol)
        form.addView(FirstBootUi.button(this, "Back", secondary = true) { finish() })
        setContentView(FirstBootUi.screen(this, form, scroll = true))
    }

    private fun submit() {
        val value = { key: String -> fields.getValue(key).text.toString().trim() }
        val phone = PhoneNumbers.zimbabwe(value("guardian_phone"))
        val whatsapp = if (sameWhatsapp.isChecked) phone else PhoneNumbers.zimbabwe(value("guardian_whatsapp"))
        val school = schoolPicker?.selectedItemPosition?.takeIf { it > 0 }?.let { schools[it - 1].first }
        val map = linkedMapOf<String, Any?>(
            "guardian_first_name" to value("guardian_first_name"), "guardian_last_name" to value("guardian_last_name"),
            "guardian_id_number" to (SetupOwnerRules.normalizeIdNumber(value("guardian_id_number")) ?: value("guardian_id_number")), "guardian_phone" to (phone ?: value("guardian_phone")), "guardian_whatsapp" to (whatsapp ?: value("guardian_whatsapp")),
            "home_address" to value("home_address"), "relationship" to (GuardianEnrolRules.RELATIONSHIPS.getOrNull(relationship.selectedItemPosition - 1)?.first ?: ""),
            "student_first_name" to value("student_first_name"), "student_last_name" to value("student_last_name"),
            "student_dob" to (dob ?: ""), "class_form" to classForm.selectedItemPosition, "class_section" to (value("class_section").uppercase(Locale.ROOT)),
            "declaration" to declaration.isChecked)
        if (school != null) map["school_id"] = school
        GuardianEnrolRules.problem(map, needsSchool = originSchool == null)?.let { status.text = it; return }
        val details = JSONObject(map as Map<*, *>)
        status.text = ""; enrol.isEnabled = false; enrol.text = "Enrolling..."
        scope.launch {
            val result = runCatching { withContext(Dispatchers.IO) {
                SupabaseApi(AgentStore(this@GuardianEnrolActivity)).rpc("device_guardian_enrol", JSONObject().put("p_details", details), schema = "primesecure")
            } }
            result.onSuccess { done ->
                DeviceLog.event(this@GuardianEnrolActivity, "info", "setup", "guardian_enrolled")
                DeviceOwnershipStore(this@GuardianEnrolActivity).queueWelcome(details.optString("student_first_name"))
                CheckInWorker.runNow(this@GuardianEnrolActivity); HubSync.schedule(this@GuardianEnrolActivity)
                // Close by itself: the parent should not have to tap anything more.
                val thanks = "Thank you! " + "${done.optString("student_name")} is now enrolled at ${done.optString("school_name")}. " +
                        "This PrimeBook unlocks in a moment. We will send you the tracking and monitoring link soon."
                enrol.text = "Enrolled"; status.setTextColor(Color.parseColor("#1B7F3B")); status.text = thanks
                Toast.makeText(this@GuardianEnrolActivity, thanks, Toast.LENGTH_LONG).show()
                delay(3500); finish()
            }.onFailure { error ->
                enrol.isEnabled = true; enrol.text = "Enrol the student"
                status.text = GuardianEnrolRules.friendly(error)
            }
        }
    }

    private fun pickDob() {
        val now = Calendar.getInstance()
        DatePickerDialog(this, { _, y, m, d ->
            dob = String.format(Locale.ROOT, "%04d-%02d-%02d", y, m + 1, d)
            dobButton.text = "Born $dob"
        }, now.get(Calendar.YEAR) - 13, 0, 1).apply {
            datePicker.maxDate = now.timeInMillis
        }.show()
    }

    private fun section(title: String) {
        form.addView(FirstBootUi.text(this, title, 18f, FirstBootUi.navy, true).apply { setPadding(0, dp(18), 0, dp(4)) })
    }
    private fun input(key: String, hint: String, type: Int) = EditText(this).apply {
        this.hint = hint; textSize = 15f; setTextColor(FirstBootUi.navy)
        inputType = if ((type and InputType.TYPE_MASK_CLASS) == 0) InputType.TYPE_CLASS_TEXT or type else type
        fields[key] = this
    }
    private fun spinner(items: List<String>) = Spinner(this).apply {
        adapter = ArrayAdapter(this@GuardianEnrolActivity, android.R.layout.simple_spinner_dropdown_item, items)
    }
    private fun row(left: android.view.View, right: android.view.View) {
        val line = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        line.addView(left, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { rightMargin = dp(8) })
        line.addView(right, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { leftMargin = dp(8) })
        form.addView(line)
    }
    private fun small(label: String, click: () -> Unit) = Button(this).apply {
        text = label; isAllCaps = false; textSize = 13f; setOnClickListener { click() }
    }
    private fun open(intent: Intent) { runCatching { startActivity(intent) } }
    private fun dp(value: Int) = FirstBootUi.dp(this, value)
}

/** Pure rules mirrored from primesecure.device_guardian_enrol, unit-tested. */
internal object GuardianEnrolRules {
    val RELATIONSHIPS = listOf("mother" to "Mother", "father" to "Father", "guardian" to "Guardian", "brother" to "Brother",
        "sister" to "Sister", "grandparent" to "Grandparent", "aunt" to "Aunt", "uncle" to "Uncle", "other" to "Other")
    val CONTACTS = listOf("Tafadzwa W. Sedze - 0787 209 882" to "+263787209882", "Rodney Mavura - 0775 009 390" to "+263775009390")
    private val phone = Regex("^\\+[1-9][0-9]{7,14}$")

    /** The first problem to show the parent, or null when the details can be sent. */
    fun problem(d: Map<String, Any?>, needsSchool: Boolean): String? {
        fun s(key: String) = d[key]?.toString().orEmpty()
        fun name(key: String) = s(key).length in 2..80
        return when {
            !name("guardian_first_name") || !name("guardian_last_name") -> "Enter your name and surname."
            !s("relationship").let { r -> RELATIONSHIPS.any { it.first == r } } -> "Choose your relationship to the student."
            !s("guardian_id_number").matches(Regex("^[A-Z0-9-]{5,20}$")) -> "Enter a valid national ID number."
            !s("guardian_phone").matches(phone) -> "Enter a valid phone number."
            !s("guardian_whatsapp").matches(phone) -> "Enter a valid WhatsApp number."
            s("home_address").length !in 5..300 -> "Enter your home address."
            !name("student_first_name") || !name("student_last_name") -> "Enter the student's name and surname."
            s("student_dob").isBlank() -> "Choose the student's date of birth."
            (d["class_form"] as? Int ?: 0) !in 1..6 -> "Choose the student's form."
            s("class_section").let { it.isNotEmpty() && !it.matches(Regex("^[A-Z]{1,4}$")) } -> "Class should be letters only, for example A."
            needsSchool && s("school_id").isBlank() -> "Choose the student's school."
            d["declaration"] != true -> "Tick the declaration to enrol."
            else -> null
        }
    }

    /** "HTTP 400: Enter a valid phone number" -> "Enter a valid phone number". */
    fun friendly(error: Throwable): String {
        val raw = Connectivity.message(error)
        return raw.replace(Regex("^HTTP \\d+: "), "")
    }
}
