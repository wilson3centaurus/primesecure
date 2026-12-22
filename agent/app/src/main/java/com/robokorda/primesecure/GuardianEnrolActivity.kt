package com.robokorda.primesecure

import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.SystemClock
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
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
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Parent self-enrolment on a PrimeBook handed over in its box ("No student yet"). The parent or
 * guardian fills in their details and the student's, accepts the declaration, and the PrimeBook
 * enrols itself into the school it was prepared for (primesecure.device_guardian_enrol).
 *
 * After a successful enrolment a full-screen thank-you stays up until the next check-in has really
 * unlocked the PrimeBook, so the parent never lands back on the enrolment page.
 */
class GuardianEnrolActivity : Activity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var form: LinearLayout
    private var scroller: ScrollView? = null
    private val fields = mutableMapOf<String, EditText>()
    private lateinit var relationship: Spinner
    private lateinit var classForm: Spinner
    private var schoolPicker: Spinner? = null
    private var schools: List<Pair<String, String>> = emptyList()
    private var originSchool: String? = null
    private var dob: String? = null
    private lateinit var dobField: TextView
    private lateinit var declaration: CheckBox
    private lateinit var sameWhatsapp: CheckBox
    private lateinit var enrol: Button
    private lateinit var status: TextView
    private var thanksShowing = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!AgentStore(this).isEnrolled) { finish(); return }
        // Enrolled already (the activity was recreated while waiting to unlock): keep the thank-you up.
        DeviceOwnershipStore(this).guardianEnrolledNames?.let { (guardian, student) ->
            if (DeviceOwnershipStore(this).policy(this) == OwnershipPolicy.LOCKED) { showThanks(guardian, student); return }
        }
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
                AlertDialog.Builder(this@GuardianEnrolActivity).setTitle("We need the internet for this bit")
                    .setMessage("Enrolment talks to our servers, so please connect to Wi-Fi and try again. ${GuardianEnrolRules.friendly(error)}")
                    .setPositiveButton("OK") { _, _ -> finish() }.setCancelable(false).show()
            }
        }
    }

    override fun onDestroy() { scope.cancel(); super.onDestroy() }

    @Deprecated("The thank-you screen stays until this PrimeBook unlocks")
    override fun onBackPressed() {
        if (thanksShowing) return
        @Suppress("DEPRECATION") super.onBackPressed()
    }

    private fun showLoading() {
        val content = FirstBootUi.centered(this).apply {
            addView(FirstBootUi.title(this@GuardianEnrolActivity, "Hello there!", 28f))
            addView(FirstBootUi.subtitle(this@GuardianEnrolActivity, "Getting the enrolment form ready. Quicker than a kettle, promise...", 15f))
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
        form.addView(FirstBootUi.subtitle(this, "Great choice (we may be a little biased). Fill in this short form and the PrimeBook " +
            "unlocks for your student. About two minutes, and no exam at the end.", 15f))

        originSchool?.let { name ->
            val school = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(18), dp(12), dp(18), dp(12))
                background = FirstBootUi.rounded(this@GuardianEnrolActivity, Color.rgb(236, 244, 255), 14, Color.rgb(190, 210, 245))
                addView(FirstBootUi.text(this@GuardianEnrolActivity, "SCHOOL", 12f, FirstBootUi.muted, true).apply { letterSpacing = .08f })
                addView(FirstBootUi.text(this@GuardianEnrolActivity, name, 18f, FirstBootUi.navy, true))
                addView(FirstBootUi.text(this@GuardianEnrolActivity, "Already set for this PrimeBook. Nothing to choose here.", 13f, FirstBootUi.muted))
            }
            form.addView(school, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(16) })
        }

        section("About you (parent or guardian)")
        row(field("Your name", input("guardian_first_name", "e.g. Rudo", InputType.TYPE_TEXT_FLAG_CAP_WORDS, 80)),
            field("Your surname", input("guardian_last_name", "e.g. Moyo", InputType.TYPE_TEXT_FLAG_CAP_WORDS, 80)))
        relationship = spinner(listOf("Tap to choose") + GuardianEnrolRules.RELATIONSHIPS.map { it.second })
        row(field("National ID number", input("guardian_id_number", "e.g. 63-123456A78", InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS, 14)),
            field("Relationship to the student", relationship))
        row(field("Phone number", phoneInput("guardian_phone"), "0 plus 9 digits, e.g. 0771234567"),
            field("WhatsApp number", phoneInput("guardian_whatsapp"), "0 plus 9 digits"))
        sameWhatsapp = CheckBox(this).apply {
            text = "My WhatsApp number is the same as my phone number"; setTextColor(FirstBootUi.navy)
            setOnCheckedChangeListener { _, on -> fields.getValue("guardian_whatsapp").isEnabled = !on }
        }
        form.addView(sameWhatsapp)
        form.addView(field("Home address", input("home_address", "House number, street, area and town",
            InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES, 300).apply { minLines = 2 }))

        section("About the student")
        row(field("Student's name", input("student_first_name", "e.g. Tendai", InputType.TYPE_TEXT_FLAG_CAP_WORDS, 80)),
            field("Student's surname", input("student_last_name", "e.g. Moyo", InputType.TYPE_TEXT_FLAG_CAP_WORDS, 80)))
        dobField = TextView(this).apply {
            text = "📅  Tap to choose"; textSize = 15f; setTextColor(FirstBootUi.muted); gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), 0, dp(14), 0); minHeight = dp(48); isClickable = true; isFocusable = true
            background = FirstBootUi.rounded(this@GuardianEnrolActivity, Color.WHITE, 10, Color.rgb(174, 184, 210))
            contentDescription = "Student's date of birth. Tap to choose."
            setOnClickListener { pickDob() }
        }
        classForm = spinner(listOf("Tap to choose") + (1..6).map { "Form $it" })
        row(field("Student's date of birth", dobField), field("Form", classForm))
        form.addView(field("Class (optional)", input("class_section", "e.g. A. Leave empty if you don't know it yet", InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS, 4)))
        if (originSchool == null) {
            // Only PrimeBooks that were not prepared for a school (no setup code, no factory batch) ask for one.
            schoolPicker = spinner(listOf("Tap to choose") + schools.map { it.second })
            form.addView(field("Student's school", schoolPicker!!))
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
                "• We will send you a link with this PrimeBook's tracking and monitoring details. It may arrive fashionably late, but it will arrive.\n" +
                    "• You will also get a parent portal to keep an eye on your student's PrimeBook.\n" +
                    "• Stuck? Our team is one call or WhatsApp away:", 14f, FirstBootUi.muted))
            GuardianEnrolRules.CONTACTS.forEach { (label, _) ->
                addView(FirstBootUi.text(this@GuardianEnrolActivity, "      $label", 14f, FirstBootUi.navy, true).apply { setTextIsSelectable(true) })
            }
        }
        form.addView(info, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(14) })

        status = FirstBootUi.text(this, "", 15f, Color.rgb(185, 28, 28), true).apply { setPadding(0, dp(10), 0, 0) }
        form.addView(status)
        enrol = FirstBootUi.button(this, "Enrol the student") { submit() }
        form.addView(enrol)
        form.addView(FirstBootUi.button(this, "Back", secondary = true) { finish() })
        val screen = FirstBootUi.screen(this, form, scroll = true)
        scroller = findScroll(screen)
        setContentView(screen)
    }

    private fun submit() {
        val value = { key: String -> fields.getValue(key).text.toString().trim() }
        val phone = GuardianEnrolRules.localPhone(value("guardian_phone"))
        val whatsapp = if (sameWhatsapp.isChecked) phone else GuardianEnrolRules.localPhone(value("guardian_whatsapp"))
        val school = schoolPicker?.selectedItemPosition?.takeIf { it > 0 }?.let { schools[it - 1].first }
        val map = linkedMapOf<String, Any?>(
            "guardian_first_name" to GuardianEnrolRules.tidyName(value("guardian_first_name")),
            "guardian_last_name" to GuardianEnrolRules.tidyName(value("guardian_last_name")),
            "guardian_id_number" to (SetupOwnerRules.normalizeIdNumber(value("guardian_id_number")) ?: value("guardian_id_number")),
            "guardian_phone" to (phone ?: value("guardian_phone")), "guardian_whatsapp" to (whatsapp ?: value("guardian_whatsapp")),
            "home_address" to value("home_address"), "relationship" to (GuardianEnrolRules.RELATIONSHIPS.getOrNull(relationship.selectedItemPosition - 1)?.first ?: ""),
            "student_first_name" to GuardianEnrolRules.tidyName(value("student_first_name")),
            "student_last_name" to GuardianEnrolRules.tidyName(value("student_last_name")),
            "student_dob" to (dob ?: ""), "class_form" to classForm.selectedItemPosition, "class_section" to (value("class_section").uppercase(Locale.ROOT)),
            "declaration" to declaration.isChecked)
        if (school != null) map["school_id"] = school
        GuardianEnrolRules.problem(map, needsSchool = originSchool == null)?.let { problem ->
            status.text = problem
            Toast.makeText(this, problem, Toast.LENGTH_LONG).show()
            scroller?.let { s -> s.post { s.smoothScrollTo(0, status.bottom) } }
            return
        }
        val details = JSONObject(map as Map<*, *>)
        status.text = ""; enrol.isEnabled = false; enrol.text = "Enrolling... (working on it!)"
        scope.launch {
            val result = runCatching { withContext(Dispatchers.IO) {
                SupabaseApi(AgentStore(this@GuardianEnrolActivity)).rpc("device_guardian_enrol", JSONObject().put("p_details", details), schema = "primesecure")
            } }
            result.onSuccess { done ->
                DeviceLog.event(this@GuardianEnrolActivity, "info", "setup", "guardian_enrolled")
                val guardian = details.optString("guardian_first_name")
                val student = done.optString("student_name").takeIf { it.isNotBlank() && it != "null" }?.split(Regex("\\s+"))?.firstOrNull()
                    ?: details.optString("student_first_name")
                DeviceOwnershipStore(this@GuardianEnrolActivity).guardianEnrolled(guardian, student)
                CheckInWorker.runNow(this@GuardianEnrolActivity); HubSync.schedule(this@GuardianEnrolActivity)
                showThanks(guardian, student)
            }.onFailure { error ->
                enrol.isEnabled = true; enrol.text = "Enrol the student"
                status.text = GuardianEnrolRules.friendly(error)
                scroller?.let { s -> s.post { s.smoothScrollTo(0, status.bottom) } }
            }
        }
    }

    /**
     * The big thank-you. It cannot be dismissed until the check-in has moved this PrimeBook out of
     * the unassigned lock, so the parent never sees the enrolment page again.
     */
    private fun showThanks(guardian: String, student: String) {
        thanksShowing = true
        val content = FirstBootUi.centered(this, 860)
        content.addView(FirstBootUi.text(this, "🎉", 60f, FirstBootUi.navy).apply { gravity = Gravity.CENTER })
        content.addView(FirstBootUi.title(this, "Thank you, ${guardian.ifBlank { "parent" }}!", 34f))
        content.addView(FirstBootUi.space(this, 8))
        content.addView(FirstBootUi.subtitle(this,
            "Thank you for the great purchase! We promise to give you and $student a great school experience with this PrimeBook, " +
                "and we hope it takes $student all the way to university. (And beyond. We dream big over here.)", 17f))
        content.addView(FirstBootUi.space(this, 18))

        val guide = FirstBootUi.card(this, 18).apply {
            orientation = LinearLayout.VERTICAL; setPadding(dp(22), dp(18), dp(22), dp(18))
            addView(FirstBootUi.text(this@GuardianEnrolActivity, "Looking for something? It is in PrimeSecure.", 19f, FirstBootUi.navy, true))
            addView(FirstBootUi.text(this@GuardianEnrolActivity,
                "Seriously, almost everything lives there. Tap the PrimeSecure icon on the desktop and you will find:", 15f, FirstBootUi.muted)
                .apply { setPadding(0, dp(4), 0, dp(8)) })
            GuardianEnrolRules.PRIMESECURE_GUIDE.forEach { (title, detail) ->
                val line = LinearLayout(this@GuardianEnrolActivity).apply { orientation = LinearLayout.HORIZONTAL; setPadding(0, dp(3), 0, dp(3)) }
                line.addView(FirstBootUi.text(this@GuardianEnrolActivity, title, 15f, FirstBootUi.navy, true), LinearLayout.LayoutParams(dp(270), ViewGroup.LayoutParams.WRAP_CONTENT))
                line.addView(FirstBootUi.text(this@GuardianEnrolActivity, detail, 15f, FirstBootUi.muted), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(line)
            }
        }
        content.addView(guide, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val progress = FirstBootUi.text(this, "Unlocking the PrimeBook for $student... (usually under a minute, we are quick when it counts)", 15f, FirstBootUi.blue, true)
            .apply { gravity = Gravity.CENTER; setPadding(0, dp(16), 0, 0) }
        content.addView(progress)
        val open = FirstBootUi.button(this, "Take me to PrimeSecure 🚀") {
            DeviceOwnershipStore(this).welcomeShown()
            startActivity(Intent(this, HubActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            finish()
        }.apply { isEnabled = false; alpha = .5f }
        content.addView(open)
        val desktop = FirstBootUi.button(this, "Go to the desktop", secondary = true) {
            DeviceOwnershipStore(this).welcomeShown()
            startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            finish()
        }.apply { visibility = View.GONE }
        content.addView(desktop)
        setContentView(FirstBootUi.screen(this, content, scroll = true))

        scope.launch {
            val started = SystemClock.elapsedRealtime()
            var lastCheck = started
            var lastAsk = 0L
            while (true) {
                // Ask the server directly, a few hundred bytes, so a slow link or a long check-in
                // behind us can never keep a freshly enrolled PrimeBook locked.
                val asked = SystemClock.elapsedRealtime()
                if (asked - lastAsk >= 5_000) {
                    lastAsk = asked
                    runCatching { CheckInWorker.observeOwnership(this@GuardianEnrolActivity, AgentStore(this@GuardianEnrolActivity)) }
                }
                if (DeviceOwnershipStore(this@GuardianEnrolActivity).policy(this@GuardianEnrolActivity) != OwnershipPolicy.LOCKED) {
                    DeviceOwnershipStore(this@GuardianEnrolActivity).clearGuardianEnrolled()
                    progress.setTextColor(FirstBootUi.green)
                    progress.text = "All unlocked. Here we are! $student's PrimeBook is ready."
                    open.isEnabled = true; open.alpha = 1f; desktop.visibility = View.VISIBLE
                    thanksShowing = false
                    return@launch
                }
                val now = SystemClock.elapsedRealtime()
                if (now - lastCheck > 20_000) { CheckInWorker.runNow(this@GuardianEnrolActivity); lastCheck = now }
                if (now - started > 90_000) progress.text = "Still unlocking... the internet is taking the scenic route. Keep Wi-Fi on, we are nearly there."
                delay(2_000)
            }
        }
    }

    private fun pickDob() {
        val now = Calendar.getInstance()
        val (earliest, latest) = GuardianEnrolRules.dobRange(now)
        val start = dob?.let { runCatching { Calendar.getInstance().apply { time = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).parse(it)!! } }.getOrNull() }
            ?: (now.clone() as Calendar).apply { add(Calendar.YEAR, -13); set(Calendar.MONTH, 0); set(Calendar.DAY_OF_MONTH, 1) }
        DatePickerDialog(this, { _, y, m, d ->
            dob = String.format(Locale.ROOT, "%04d-%02d-%02d", y, m + 1, d)
            val shown = SimpleDateFormat("d MMMM yyyy", Locale.ENGLISH).format(Calendar.getInstance().apply { set(y, m, d) }.time)
            dobField.text = "📅  $shown   (tap to change)"; dobField.setTextColor(FirstBootUi.navy)
        }, start.get(Calendar.YEAR), start.get(Calendar.MONTH), start.get(Calendar.DAY_OF_MONTH)).apply {
            setTitle("Student's date of birth")
            datePicker.minDate = earliest.timeInMillis
            datePicker.maxDate = latest.timeInMillis
        }.show()
    }

    private fun section(title: String) {
        form.addView(FirstBootUi.text(this, title, 18f, FirstBootUi.navy, true).apply { setPadding(0, dp(20), 0, dp(2)) })
    }
    /** A labelled form field: a small bold label above the input, with an optional hint below. */
    private fun field(label: String, input: View, help: String? = null) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; setPadding(0, dp(8), 0, 0)
        addView(FirstBootUi.text(this@GuardianEnrolActivity, label, 13f, FirstBootUi.navy, true).apply { setPadding(dp(2), 0, 0, dp(2)) })
        addView(input, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        if (help != null) addView(FirstBootUi.text(this@GuardianEnrolActivity, help, 12f, FirstBootUi.muted).apply { setPadding(dp(2), 0, 0, 0) })
    }
    private fun input(key: String, hint: String, type: Int, max: Int) = EditText(this).apply {
        this.hint = hint; textSize = 15f; setTextColor(FirstBootUi.navy)
        inputType = if ((type and InputType.TYPE_MASK_CLASS) == 0) InputType.TYPE_CLASS_TEXT or type else type
        filters = arrayOf(InputFilter.LengthFilter(max))
        fields[key] = this
    }
    /** Zimbabwe number: a fixed leading 0 followed by exactly nine digits. */
    private fun phoneInput(key: String) = EditText(this).apply {
        textSize = 15f; setTextColor(FirstBootUi.navy); inputType = InputType.TYPE_CLASS_PHONE
        filters = arrayOf(InputFilter { source, _, _, _, _, _ -> source.filter { it.isDigit() } }, InputFilter.LengthFilter(10))
        setText("0"); hint = "0771234567"
        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable) {
                if (!s.startsWith("0")) s.replace(0, s.length, "0" + s.toString().trimStart('0').take(9))
            }
        })
        setOnFocusChangeListener { _, focused -> if (focused) post { setSelection(text.length) } }
        fields[key] = this
    }
    private fun spinner(items: List<String>) = Spinner(this).apply {
        adapter = ArrayAdapter(this@GuardianEnrolActivity, android.R.layout.simple_spinner_dropdown_item, items)
        background = FirstBootUi.rounded(this@GuardianEnrolActivity, Color.WHITE, 10, Color.rgb(174, 184, 210))
        minimumHeight = dp(48)
    }
    private fun row(left: View, right: View) {
        val line = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.TOP }
        line.addView(left, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { rightMargin = dp(8) })
        line.addView(right, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { leftMargin = dp(8) })
        form.addView(line)
    }
    private fun findScroll(view: View): ScrollView? = when (view) {
        is ScrollView -> view
        is ViewGroup -> (0 until view.childCount).firstNotNullOfOrNull { findScroll(view.getChildAt(it)) }
        else -> null
    }
    private fun dp(value: Int) = FirstBootUi.dp(this, value)
}

/** Pure rules mirrored from primesecure.device_guardian_enrol, unit-tested. */
internal object GuardianEnrolRules {
    val RELATIONSHIPS = listOf("mother" to "Mother", "father" to "Father", "guardian" to "Guardian", "brother" to "Brother",
        "sister" to "Sister", "grandparent" to "Grandparent", "aunt" to "Aunt", "uncle" to "Uncle", "other" to "Other")
    val CONTACTS = listOf("Tafadzwa W. Sedze - 0787 209 882" to "+263787209882", "Rodney Mavura - 0775 009 390" to "+263775009390")
    /** Where things live in PrimeSecure, shown on the thank-you screen. */
    val PRIMESECURE_GUIDE = listOf(
        "🛍️  App Store" to "school-approved apps and games",
        "🖼️  Wallpapers" to "make the PrimeBook feel like theirs",
        "🔒  Device password" to "set or change it under About Device",
        "💬  Chat & support" to "friends at school, and us (we do reply!)",
        "📚  School notes & messages" to "books, past papers and school notices",
        "🎨  Settings & themes" to "light or dark, plus a few nice touches",
        "❓  Help & guide" to "for every \"where is that button?\" moment",
    )
    private val phone = Regex("^\\+263[1-9][0-9]{8}$")
    private val personName = Regex("^\\p{L}[\\p{L} '\\-]{1,79}$")
    // Zimbabwe national ID, e.g. 63-123456A78 or 63-1234567A78 (dash optional).
    private val zimbabweId = Regex("^[0-9]{2}-?[0-9]{6,7}[A-Z][0-9]{2}$")
    const val MIN_AGE = 8
    const val MAX_AGE = 25

    /** "0771234567" -> "+263771234567"; anything that is not 0 plus nine digits is rejected. */
    fun localPhone(raw: String): String? {
        val digits = raw.filter { it.isDigit() }
        return if (digits.matches(Regex("^0[1-9][0-9]{8}$"))) "+263" + digits.drop(1) else null
    }

    /** Trims, collapses spaces and capitalises each word: "  tendai   moyo " -> "Tendai Moyo". */
    fun tidyName(raw: String): String = raw.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        .joinToString(" ") { word -> word.replaceFirstChar { if (it.isLowerCase()) it.titlecase(Locale.ROOT) else it.toString() } }

    /** Earliest and latest allowed birthdays for a secondary-school student, relative to [now]. */
    fun dobRange(now: Calendar): Pair<Calendar, Calendar> =
        (now.clone() as Calendar).apply { add(Calendar.YEAR, -MAX_AGE) } to (now.clone() as Calendar).apply { add(Calendar.YEAR, -MIN_AGE) }

    /** The first problem to show the parent, or null when the details can be sent. */
    fun problem(d: Map<String, Any?>, needsSchool: Boolean, now: Calendar = Calendar.getInstance()): String? {
        fun s(key: String) = d[key]?.toString().orEmpty()
        fun name(key: String) = s(key).matches(personName)
        return when {
            !name("guardian_first_name") || !name("guardian_last_name") -> "Please enter your name and surname (letters only)."
            !s("guardian_id_number").matches(zimbabweId) -> "That national ID number does not look right. It should look like 63-123456A78."
            !s("relationship").let { r -> RELATIONSHIPS.any { it.first == r } } -> "Please choose your relationship to the student."
            !s("guardian_phone").matches(phone) -> "Phone number: a 0 followed by 9 digits, e.g. 0771234567."
            !s("guardian_whatsapp").matches(phone) -> "WhatsApp number: a 0 followed by 9 digits, e.g. 0771234567."
            s("home_address").length !in 5..300 -> "Please enter your home address (house number, street and town)."
            !name("student_first_name") || !name("student_last_name") -> "Please enter the student's name and surname (letters only)."
            s("student_dob").isBlank() -> "Please tap the date of birth box and choose the student's birthday."
            !dobInRange(s("student_dob"), now) -> "That date of birth makes the student younger than $MIN_AGE or older than $MAX_AGE. Please check it."
            (d["class_form"] as? Int ?: 0) !in 1..6 -> "Please choose the student's form."
            s("class_section").let { it.isNotEmpty() && !it.matches(Regex("^[A-Z]{1,4}$")) } -> "Class should be letters only, for example A."
            needsSchool && s("school_id").isBlank() -> "Please choose the student's school."
            d["declaration"] != true -> "Almost there! Please tick the declaration box."
            else -> null
        }
    }

    private fun dobInRange(value: String, now: Calendar): Boolean = runCatching {
        val format = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { isLenient = false }
        val (earliest, latest) = dobRange(now)
        val date = format.parse(value)!!
        val day = { c: Calendar -> format.parse(format.format(c.time))!! }
        !date.before(day(earliest)) && !date.after(day(latest))
    }.getOrDefault(false)

    /** "HTTP 400: Enter a valid phone number" -> "Enter a valid phone number". */
    fun friendly(error: Throwable): String {
        val raw = Connectivity.message(error)
        return raw.replace(Regex("^HTTP \\d+: "), "")
    }
}
