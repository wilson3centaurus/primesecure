package com.robokorda.primesecure

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.widget.*
import kotlinx.coroutines.*
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Six-digit school verification, server assignment recovery and first enrollment. */
class DeviceSetupActivity : Activity() {
    private val classForms = (1..6).map { "Form $it" }
    private val classSections = ('A'..'Z').map(Char::toString)
    private val scope = MainScope()
    private val setup by lazy { DeviceSetupStore(this) }
    private val api by lazy { DeviceSetupApi(this) }
    private var busy = false
    private var completingManagement = false
    private var verificationVisitReported = false
    private var schools: List<Pair<String, String>>? = null
    private var schoolsLoading = false
    private val mode: SetupMode? get() = SetupMode.fromWire(setup.setupMode) ?: if (BuildConfig.FIRST_BOOT_TEST_MODE) SetupMode.STUDENT else null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (AgentStore(this).isEnrolled) { openPreparation(); return }
        if (BuildConfig.FIRST_BOOT_TEST_MODE && setup.sessionId != null &&
            setup.sessionId?.startsWith("offline-test-") != true) setup.clear()
        render(); SetupGatePolicy.enter(this); completeManagedSetup(intent); skipIfAsked(intent)
    }
    override fun onNewIntent(value: Intent) { super.onNewIntent(value); intent = value; SetupGatePolicy.enter(this); completeManagedSetup(value); skipIfAsked(value) }
    /** Opened from the Wi-Fi screen's "Technician skip": ask for the key straight away (works offline). */
    private fun skipIfAsked(value: Intent?) {
        if (value?.getBooleanExtra(EXTRA_SKIP, false) != true || !skipAvailable) return
        value.removeExtra(EXTRA_SKIP); askSkipKey(fromWifi = !Connectivity.online(this))
    }
    override fun onResume() { super.onResume(); if (!AgentStore(this).isEnrolled) SetupGatePolicy.enter(this) }
    override fun onWindowFocusChanged(hasFocus: Boolean) { super.onWindowFocusChanged(hasFocus); if (hasFocus) SetupGatePolicy.configureLikeRequiredNotice(this) }
    override fun onDestroy() { scope.cancel(); super.onDestroy() }
    @Deprecated("Setup cannot be skipped")
    override fun onBackPressed() { startActivity(Intent(this, SetupWifiActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)); finish() }

    private fun render() {
        val content = when {
            setup.sessionId == null && mode == null -> modeScreen()
            setup.sessionId == null -> verificationScreen()
            setup.assignmentState == "assigned" -> assignmentScreen()
            mode == SetupMode.PRIVATE -> ownerScreen()
            mode == SetupMode.STAFF -> staffScreen()
            else -> studentScreen()
        }
        setContentView(FirstBootUi.screen(this, content, scroll = true))
        if (setup.sessionId == null) reportVerificationVisit()
    }

    private fun modeScreen() = FirstBootUi.centered(this, 820).apply {
        addView(FirstBootUi.icon(this@DeviceSetupActivity, R.drawable.ic_firstboot_user, 54, "Setup type"))
        addView(FirstBootUi.title(this@DeviceSetupActivity, "Who is this PrimeBook for?", 34f))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Your setup code only works for the type it was issued for.", 17f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 18))
        SetupMode.entries.forEach { choice ->
            addView(FirstBootUi.button(this@DeviceSetupActivity, choice.label, choice != SetupMode.STUDENT) {
                setup.setupMode = choice.wire
                setup.schoolId = null
                render()
            }, LinearLayout.LayoutParams(dp(600), dp(56)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.subtitle(this@DeviceSetupActivity, choice.description, 13f))
            addView(FirstBootUi.space(this@DeviceSetupActivity, 8))
        }
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity,
            "Private PrimeBooks stay registered with RoboKorda so they can be supported, recovered or converted to a school PrimeBook later.", 12f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 8))
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Back", true) { onBackPressed() },
            LinearLayout.LayoutParams(dp(600), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        if (skipAvailable) addView(FirstBootUi.button(this@DeviceSetupActivity, "Technician skip", true) { askSkipKey() },
            LinearLayout.LayoutParams(dp(600), dp(48)).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    /** Optional cross-check: the server rejects a code from a different school than the one chosen. */
    private fun schoolPicker(): Spinner = Spinner(this).apply {
        background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.WHITE, 13, FirstBootUi.line)
        val loaded = schools
        val labels = when {
            loaded == null -> listOf("Loading schools…")
            loaded.isEmpty() -> listOf("School is taken from the setup code")
            else -> listOf("Select your school (optional)") + loaded.map { it.second }
        }
        adapter = ArrayAdapter(this@DeviceSetupActivity, android.R.layout.simple_spinner_dropdown_item, labels)
        isEnabled = !loaded.isNullOrEmpty()
        loaded?.indexOfFirst { it.first == setup.schoolId }?.takeIf { it >= 0 }?.let { setSelection(it + 1) }
        onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onItemSelected(parent: AdapterView<*>?, view: android.view.View?, position: Int, id: Long) {
                setup.schoolId = if (position == 0) null else schools?.getOrNull(position - 1)?.first
            }
            override fun onNothingSelected(parent: AdapterView<*>?) = Unit
        }
        if (loaded == null) loadSchools()
    }

    private fun loadSchools() {
        if (schoolsLoading) return
        schoolsLoading = true
        scope.launch {
            schools = runCatching { api.listSchools(setup.requestSecret) }.getOrElse { emptyList() }
            schoolsLoading = false
            if (!busy && setup.sessionId == null && mode == SetupMode.STUDENT) render()
        }
    }

    private fun verificationScreen() = FirstBootUi.centered(this, 760).apply {
        val chosen = mode ?: SetupMode.STUDENT
        addView(FirstBootUi.icon(this@DeviceSetupActivity, R.drawable.ic_firstboot_verify, 54, "Verify device"))
        addView(FirstBootUi.title(this@DeviceSetupActivity, "Verify your PrimeBook", 34f))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, when (chosen) {
            SetupMode.STUDENT -> "Enter the six-digit setup code provided by your school."
            SetupMode.PRIVATE -> "Enter the six-digit Private setup code from RoboKorda."
            SetupMode.STAFF -> "Enter the six-digit RoboKorda System setup code."
        }, 17f))
        if (!BuildConfig.FIRST_BOOT_TEST_MODE) {
            addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Setup type: ${chosen.label}", 14f))
        }
        if (chosen == SetupMode.STUDENT && !BuildConfig.FIRST_BOOT_TEST_MODE) addView(schoolPicker(),
            LinearLayout.LayoutParams(dp(610), dp(58)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = dp(12) })
        addView(FirstBootUi.space(this@DeviceSetupActivity, 24))
        val code = EditText(this@DeviceSetupActivity).apply {
            hint = "—  —  —  —  —  —"; inputType = InputType.TYPE_CLASS_NUMBER; filters = arrayOf(InputFilter.LengthFilter(6))
            gravity = Gravity.CENTER; textSize = 30f; letterSpacing = .28f; isSingleLine = true
            setPadding(dp(16), dp(12), dp(16), dp(12)); background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.WHITE, 14, FirstBootUi.line)
        }
        addView(code, LinearLayout.LayoutParams(dp(610), dp(70)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        addView(FirstBootUi.space(this@DeviceSetupActivity, 10))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, if (BuildConfig.FIRST_BOOT_TEST_MODE)
            "TEST ONLY: 000000 = existing student  ·  123456 = new student"
        else "Setup codes expire shortly. Ask your school for a new code if needed.", 14f))
        if (!BuildConfig.FIRST_BOOT_TEST_MODE) {
            addView(FirstBootUi.space(this@DeviceSetupActivity, 8))
            addView(FirstBootUi.subtitle(this@DeviceSetupActivity,
                "Setup security notice: PrimeSecure reports this page visit, the Prime ID/serial, model, current Wi-Fi name when available, and the internet address observed by RoboKorda. Saved Wi-Fi passwords and precise location are not sent.", 12f))
        }
        addView(FirstBootUi.space(this@DeviceSetupActivity, 12))
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Verify") {
            val typed = code.text.toString().trim()
            if (!typed.matches(Regex("^[0-9]{6}$"))) { toast("Enter all six digits from your school setup code."); return@button }
            code.clearFocus(); getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(code.windowToken, 0)
            if (BuildConfig.FIRST_BOOT_TEST_MODE) {
                val fixture = FirstBootTestStore(this@DeviceSetupActivity)
                setup.hardwareId = PrimeBookIdentity.displayId(this@DeviceSetupActivity)
                when (typed) {
                    "000000" -> {
                        fixture.existingFixture()
                        setup.sessionId = "offline-test-existing"
                        setup.assignmentState = "assigned"
                        setup.schoolName = fixture.school
                        setup.studentName = fixture.studentName
                        setup.assignmentDate = "2026-11-03T00:00:00Z"
                        setup.classForm = fixture.classForm
                        setup.classSection = fixture.classSection
                        render()
                    }
                    "123456" -> {
                        setup.sessionId = "offline-test-new"
                        setup.assignmentState = "unassigned"
                        setup.schoolName = fixture.school
                        setup.studentName = null
                        setup.assignmentDate = null
                        render()
                    }
                    else -> toast("TEST BUILD: use 000000 for an existing student or 123456 for a new student.")
                }
                return@button
            }
            launch("Verifying this PrimeBook...") {
                val identity = DeviceInfo.collect(this@DeviceSetupActivity)
                val stable = PrimeBookIdentity.json(this@DeviceSetupActivity)
                stable.keys().forEach { identity.put(it, stable.get(it)) }
                val result = api.verifyCode(setup.requestSecret, typed, identity, chosen,
                    setup.schoolId.takeIf { chosen == SetupMode.STUDENT })
                setup.sessionId = result.getString("session_id")
                setup.ownershipMode = result.optString("ownership_mode").takeIf { it.isNotBlank() }
                setup.assignmentStatus = result.optString("assignment_status").takeIf { it.isNotBlank() && it != "null" }
                setup.assignmentState = result.getString("assignment_state")
                setup.schoolName = result.optString("school_name").takeIf { it.isNotBlank() }
                setup.studentName = result.optString("student_name").takeIf { it.isNotBlank() }
                setup.assignmentDate = result.optString("assignment_date").takeIf { it.isNotBlank() }
                setup.classForm = result.optInt("class_form").takeIf { it in 1..6 }?.toString()
                setup.classSection = result.optString("class_section").takeIf { it.matches(Regex("^[A-Z]{1,4}$")) }
                setup.hardwareId = result.optString("hardware_id").takeIf { it.isNotBlank() } ?: PrimeBookIdentity.displayId(this@DeviceSetupActivity)
                setup.enrollmentKey = result.optString("enroll_token").takeIf { it.isNotBlank() }
                render()
            }
        }, LinearLayout.LayoutParams(dp(580), dp(54)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        if (!BuildConfig.FIRST_BOOT_TEST_MODE) {
            addView(FirstBootUi.button(this@DeviceSetupActivity, "Request setup help (SOS)", true) { requestSetupHelp() },
                LinearLayout.LayoutParams(dp(580), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.button(this@DeviceSetupActivity, "Call RoboKorda support", true) { chooseSupportNumber() },
                LinearLayout.LayoutParams(dp(580), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.subtitle(this@DeviceSetupActivity,
                "SOS sends a setup-support alert to RoboKorda; it is not an emergency-services call. A callback number is optional.", 12f))
        }
        addView(FirstBootUi.button(this@DeviceSetupActivity, if (BuildConfig.FIRST_BOOT_TEST_MODE) "Back" else "Change setup type", true) {
            if (BuildConfig.FIRST_BOOT_TEST_MODE) onBackPressed() else { setup.setupMode = null; setup.schoolId = null; render() }
        }, LinearLayout.LayoutParams(dp(580), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        if (skipAvailable) addView(FirstBootUi.button(this@DeviceSetupActivity, "Technician skip", true) { askSkipKey() },
            LinearLayout.LayoutParams(dp(580), dp(48)).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    private fun setupIdentity(): JSONObject = DeviceInfo.collect(this).apply {
        val stable = PrimeBookIdentity.json(this@DeviceSetupActivity)
        stable.keys().forEach { put(it, stable.get(it)) }
    }

    private fun currentWifiName(): String? = runCatching {
        WifiInventory.collect(this, true).optString("ssid").takeIf { it.isNotBlank() }
    }.getOrNull()

    private fun reportVerificationVisit() {
        if (verificationVisitReported || BuildConfig.FIRST_BOOT_TEST_MODE) return
        verificationVisitReported = true
        scope.launch {
            runCatching { api.setupEvent(setup.requestSecret, "page_view", setupIdentity(), wifiSsid = currentWifiName()) }
        }
    }

    private fun chooseSupportNumber() {
        val labels = arrayOf("Tafadzwa W. Sedze - 0787 209 882", "Rodney Mavura - 0775 009 390")
        val numbers = arrayOf("+263787209882", "+263775009390")
        AlertDialog.Builder(this).setTitle("Call RoboKorda support").setItems(labels) { _, index ->
            startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:${numbers[index]}")))
        }.setNegativeButton("Cancel", null).show()
    }

    private fun requestSetupHelp() {
        val phone = EditText(this).apply {
            hint = "Optional callback number"
            inputType = InputType.TYPE_CLASS_PHONE
            setPadding(dp(16), dp(12), dp(16), dp(12))
        }
        AlertDialog.Builder(this).setTitle("Request setup help")
            .setMessage("RoboKorda will receive a visible setup-support alert with this PrimeBook's disclosed setup information. Add a phone number only if you want a callback.")
            .setView(phone).setNegativeButton("Cancel", null).setPositiveButton("Send alert") { _, _ ->
                val raw = phone.text.toString().trim()
                val normalized = raw.takeIf { it.isNotBlank() }?.let(PhoneNumbers::zimbabwe)
                if (raw.isNotBlank() && normalized == null) {
                    toast("Enter a valid Zimbabwe phone number, or leave it blank.")
                    return@setPositiveButton
                }
                if (busy) return@setPositiveButton
                busy = true
                scope.launch {
                    try {
                        api.setupEvent(setup.requestSecret, "support_requested", setupIdentity(), normalized, currentWifiName())
                        AlertDialog.Builder(this@DeviceSetupActivity).setTitle("Help request sent")
                            .setMessage("RoboKorda has been alerted. Keep this PrimeBook on this screen and connected if possible.")
                            .setPositiveButton("OK", null).show()
                    } catch (_: Exception) {
                        AlertDialog.Builder(this@DeviceSetupActivity).setTitle("Could not send the alert")
                            .setMessage("Check the internet connection, then try again. You can also call RoboKorda support from this page.")
                            .setPositiveButton("OK", null).show()
                    } finally { busy = false }
                }
            }.show()
    }

    private fun assignmentScreen() = FirstBootUi.centered(this, 820).apply {
        addView(FirstBootUi.icon(this@DeviceSetupActivity, R.drawable.ic_firstboot_check, 58, "Assignment found"))
        addView(FirstBootUi.title(this@DeviceSetupActivity, "This PrimeBook is already assigned", 32f))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Check the student details below.", 16f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 18))
        val details = FirstBootUi.card(this@DeviceSetupActivity).apply {
            addView(detailRow("Student name", setup.studentName ?: "Student"))
            addView(detailRow("School", setup.schoolName ?: "Assigned school"))
            addView(detailRow("Assignment date", formattedDate(setup.assignmentDate)))
            addView(detailRow("Class", classLabel()))
            addView(detailRow("Prime ID", setup.hardwareId ?: PrimeBookIdentity.displayId(this@DeviceSetupActivity), last = true))
        }
        addView(details, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 10))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "🔒  These details can only be updated by your school.", 14f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 14))
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Continue") { activateExisting() }, LinearLayout.LayoutParams(dp(540), dp(54)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Back", true) { resetVerification() }, LinearLayout.LayoutParams(dp(540), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    private fun studentScreen() = FirstBootUi.centered(this, 800).apply {
        addView(FirstBootUi.icon(this@DeviceSetupActivity, R.drawable.ic_firstboot_user, 54, "Student"))
        addView(FirstBootUi.title(this@DeviceSetupActivity, "Who will use this PrimeBook?", 34f))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Enter the student's name to get started.", 17f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 22))
        addView(FirstBootUi.text(this@DeviceSetupActivity, "STUDENT NAME", 12f, FirstBootUi.navy, true))
        val name = EditText(this@DeviceSetupActivity).apply {
            hint = "Full name"; inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS; isSingleLine = true
            setText(setup.studentName.orEmpty()); setPadding(dp(16), dp(12), dp(16), dp(12)); background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.WHITE, 13, FirstBootUi.line)
        }
        addView(name, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(62)))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 12))
        addView(FirstBootUi.text(this@DeviceSetupActivity, "CLASS", 12f, FirstBootUi.navy, true))
        val classRow = LinearLayout(this@DeviceSetupActivity).apply { orientation = LinearLayout.HORIZONTAL }
        val form = Spinner(this@DeviceSetupActivity).apply {
            adapter = ArrayAdapter(this@DeviceSetupActivity, android.R.layout.simple_spinner_dropdown_item, classForms)
            setSelection((setup.classForm?.toIntOrNull()?.minus(1) ?: 0).coerceIn(0, 5))
            background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.WHITE, 13, FirstBootUi.line)
        }
        val section = Spinner(this@DeviceSetupActivity).apply {
            adapter = ArrayAdapter(this@DeviceSetupActivity, android.R.layout.simple_spinner_dropdown_item, classSections)
            setSelection(classSections.indexOf(setup.classSection ?: "A").coerceAtLeast(0))
            background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.WHITE, 13, FirstBootUi.line)
        }
        classRow.addView(form, LinearLayout.LayoutParams(0, dp(62), 1f).apply { marginEnd = dp(8) })
        classRow.addView(section, LinearLayout.LayoutParams(0, dp(62), 1f).apply { marginStart = dp(8) })
        addView(classRow, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(62)))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 12))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Your school can update these details later.", 14f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 16))
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Continue") {
            val student = name.text.toString().trim()
            if (student.length !in 2..160) { toast("Enter the student's full name."); return@button }
            val selectedForm = form.selectedItemPosition + 1
            val selectedSection = section.selectedItem.toString()
            setup.classForm = selectedForm.toString(); setup.classSection = selectedSection
            if (BuildConfig.FIRST_BOOT_TEST_MODE && setup.sessionId == "offline-test-new") {
                FirstBootTestStore(this@DeviceSetupActivity).apply {
                    newFixture(student); classForm = selectedForm.toString(); classSection = selectedSection
                }
                setup.studentName = student
                openOfflinePreparation()
                return@button
            }
            launch("Creating the student assignment...") {
                val result = api.assign(setup.requestSecret, setup.sessionId!!, student, selectedForm, selectedSection)
                setup.studentName = result.optString("student_name", student); setup.enrollmentKey = result.getString("enroll_token")
                enrollAndPrepare(setup.enrollmentKey!!)
            }
        }, LinearLayout.LayoutParams(dp(550), dp(54)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        if (!BuildConfig.FIRST_BOOT_TEST_MODE) addView(FirstBootUi.button(this@DeviceSetupActivity, "Finish without a student", true) {
            AlertDialog.Builder(this@DeviceSetupActivity).setTitle("Finish without a student?")
                .setMessage("This PrimeBook will be listed as RoboKorda HQ Factory with no student assigned. It stays locked until a school enrols a student from the dashboard.")
                .setNegativeButton("Cancel", null).setPositiveButton("Finish") { _, _ ->
                    launch("Registering this PrimeBook...") {
                        val result = api.assignUnassigned(setup.requestSecret, setup.sessionId!!)
                        setup.studentName = null
                        finishAssignment(result)
                    }
                }.show()
        }, LinearLayout.LayoutParams(dp(550), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Back", true) { resetVerification() }, LinearLayout.LayoutParams(dp(550), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    private fun ownerScreen() = FirstBootUi.centered(this, 800).apply {
        addView(FirstBootUi.icon(this@DeviceSetupActivity, R.drawable.ic_firstboot_user, 54, "Owner"))
        addView(FirstBootUi.title(this@DeviceSetupActivity, "Who owns this PrimeBook?", 34f))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Only RoboKorda administrators can see these details.", 17f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 18))
        val name = field("OWNER FULL NAME", "Full name", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS)
        val idNumber = field("NATIONAL ID NUMBER", "63-123456A78", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS)
        val phone = field("PHONE NUMBER", "0771 234 567", InputType.TYPE_CLASS_PHONE)
        addView(FirstBootUi.space(this@DeviceSetupActivity, 16))
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Continue") {
            val owner = name.text.toString().trim()
            val id = SetupOwnerRules.normalizeIdNumber(idNumber.text.toString())
            val number = PhoneNumbers.zimbabwe(phone.text.toString().trim())
            when {
                !SetupOwnerRules.validName(owner) -> { toast("Enter the owner's full name."); return@button }
                id == null -> { toast("Enter a valid national ID number, for example 63-123456A78."); return@button }
                number == null -> { toast("Enter a valid Zimbabwe phone number."); return@button }
            }
            launch("Registering this PrimeBook...") {
                val result = api.assignPrivate(setup.requestSecret, setup.sessionId!!, owner, id!!, number!!)
                setup.studentName = result.optString("student_name", owner)
                finishAssignment(result)
            }
        }, LinearLayout.LayoutParams(dp(550), dp(54)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Back", true) { resetVerification() }, LinearLayout.LayoutParams(dp(550), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    private fun staffScreen() = FirstBootUi.centered(this, 760).apply {
        addView(FirstBootUi.icon(this@DeviceSetupActivity, R.drawable.ic_firstboot_check, 54, "RoboKorda System"))
        addView(FirstBootUi.title(this@DeviceSetupActivity, "RoboKorda System PrimeBook", 34f))
        addView(FirstBootUi.subtitle(this@DeviceSetupActivity,
            "No student or school is recorded. This PrimeBook follows the same rules as a student PrimeBook.", 17f))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 20))
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Finish setup") {
            launch("Registering this PrimeBook...") {
                val result = api.assignStaff(setup.requestSecret, setup.sessionId!!)
                setup.studentName = null
                finishAssignment(result)
            }
        }, LinearLayout.LayoutParams(dp(550), dp(54)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        addView(FirstBootUi.button(this@DeviceSetupActivity, "Back", true) { resetVerification() }, LinearLayout.LayoutParams(dp(550), dp(52)).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    private fun LinearLayout.field(label: String, hintText: String, type: Int): EditText {
        addView(FirstBootUi.text(this@DeviceSetupActivity, label, 12f, FirstBootUi.navy, true))
        val input = EditText(this@DeviceSetupActivity).apply {
            hint = hintText; inputType = type; isSingleLine = true
            setPadding(dp(16), dp(12), dp(16), dp(12)); background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.WHITE, 13, FirstBootUi.line)
        }
        addView(input, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(62)))
        addView(FirstBootUi.space(this@DeviceSetupActivity, 10))
        return input
    }

    private suspend fun finishAssignment(result: JSONObject) {
        setup.ownershipMode = result.optString("ownership_mode").takeIf { it.isNotBlank() }
        setup.assignmentStatus = result.optString("assignment_status").takeIf { it.isNotBlank() }
        setup.enrollmentKey = result.getString("enroll_token")
        enrollAndPrepare(setup.enrollmentKey!!)
    }

    private fun askSkipKey(fromWifi: Boolean = false) {
        val remaining = SetupSkipKey.lockoutRemaining(setup.skipFailures, setup.skipLastFailureAt, System.currentTimeMillis())
        if (remaining > 0) { toast("Too many skip attempts. Try again in ${(remaining / 60_000) + 1} minutes."); return }
        val key = EditText(this).apply {
            hint = "Skip key"; inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            setPadding(dp(16), dp(12), dp(16), dp(12))
        }
        AlertDialog.Builder(this).setTitle("Technician skip")
            .setMessage("For RoboKorda technicians. The PrimeBook is registered with no student and stays locked until a school enrols one. A device that is already registered gets its existing assignment back.")
            .setView(key).setNegativeButton("Cancel") { _, _ -> if (fromWifi) onBackPressed() }
            .setOnCancelListener { if (fromWifi) onBackPressed() }
            .setPositiveButton("Skip setup") { _, _ ->
                val typed = key.text.toString()
                key.setText("")
                if (busy) return@setPositiveButton
                launch("Checking the skip key...") {
                    val accepted = withContext(Dispatchers.Default) { SetupSkipKey.matches(typed, BuildConfig.SETUP_SKIP_HASH) }
                    if (!accepted) {
                        setup.skipFailures = setup.skipFailures + 1
                        setup.skipLastFailureAt = System.currentTimeMillis()
                        throw IllegalStateException("The skip key was not accepted.")
                    }
                    setup.skipFailures = 0
                    val secret = setup.requestSecret
                    val proof = SetupSkipKey.proof(typed, secret)
                    if (!Connectivity.online(this@DeviceSetupActivity)) { skipOffline(proof, secret); return@launch }
                    val result = try { api.factoryRegister(secret, proof, setupIdentity()) }
                        catch (e: SetupApiException) { throw e }
                        catch (e: Exception) { skipOffline(proof, secret); return@launch }
                    setup.setupMode = result.optString("ownership_mode").ifBlank { SetupMode.STUDENT.wire }
                    setup.schoolName = result.optString("school_name").takeIf { it.isNotBlank() }
                    setup.studentName = result.optString("student_name").takeIf { it.isNotBlank() && it != "null" }
                    setup.classForm = result.optInt("class_form").takeIf { it in 1..6 }?.toString()
                    setup.classSection = result.optString("class_section").takeIf { it.matches(Regex("^[A-Z]{1,4}$")) }
                    setup.assignmentDate = result.optString("assignment_date").takeIf { it.isNotBlank() && it != "null" }
                    finishAssignment(result)
                }
            }.show()
    }

    /**
     * Offline technician skip. Only the proof (HMAC of the key with this request secret) is kept;
     * SkipRegistrationWorker registers the PrimeBook once online. Until then it is locked and
     * waits on the unassigned screen.
     */
    private suspend fun skipOffline(proof: String, secret: String) {
        check(AdminReceiver.isDeviceOwner(this)) { "This PrimeBook is not managed by PrimeSecure yet, so setup cannot be skipped offline." }
        DeviceOwnershipStore(this).startSkip(proof, secret)
        SkipRegistrationWorker.schedule(this)
        DeviceLog.event(this, "info", "setup", "technician_skip_offline")
        setup.clear()
        runCatching { PolicyApplier(this, AgentStore(this)).apply(JSONObject().put("scope", "technician_skip_offline")) }
            .onFailure { DeviceLog.event(this, "error", "setup", "technician_skip_policy_failed", it) }
        toast("Setup skipped offline. This PrimeBook will register itself when it connects to the internet.")
        SetupGatePolicy.releaseToPrimeOs(this)
        finish()
    }

    private fun detailRow(label: String, value: String, last: Boolean = false) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(0, dp(7), 0, dp(7))
        addView(FirstBootUi.text(this@DeviceSetupActivity, label, 14f, FirstBootUi.muted), LinearLayout.LayoutParams(dp(230), ViewGroup.LayoutParams.WRAP_CONTENT))
        addView(FirstBootUi.text(this@DeviceSetupActivity, value, 15f, FirstBootUi.navy, true), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (!last) background = FirstBootUi.rounded(this@DeviceSetupActivity, Color.TRANSPARENT, 0, FirstBootUi.line)
    }

    private fun activateExisting() {
        if (BuildConfig.FIRST_BOOT_TEST_MODE && setup.sessionId == "offline-test-existing") {
            FirstBootTestStore(this).existingFixture()
            openOfflinePreparation()
            return
        }
        setup.enrollmentKey?.takeIf { it.isNotBlank() }?.let { token ->
            launch("Securing this PrimeBook...") { enrollAndPrepare(token) }
            return
        }
        launch("Restoring this PrimeBook's school assignment...") {
            val result = api.activate(setup.requestSecret, setup.sessionId!!, mode ?: SetupMode.STUDENT)
            setup.enrollmentKey = result.getString("enroll_token"); enrollAndPrepare(setup.enrollmentKey!!)
        }
    }

    private fun openOfflinePreparation() {
        startActivity(Intent(this, OfflineTestPreparationActivity::class.java))
        finish()
    }

    private suspend fun enrollAndPrepare(token: String) {
        if (AdminReceiver.isDeviceOwner(this)) {
            SchoolSetupHome.makePreferred(this)
            val ownership = SetupMode.fromWire(setup.ownershipMode) ?: mode ?: SetupMode.STUDENT
            val assignment = setup.assignmentStatus ?: "assigned"
            DeviceOwnershipStore(this).save(ownership, assignment)
            val displayName = setup.studentName ?: when {
                ownership == SetupMode.STAFF -> "RoboKorda System"
                assignment == "unassigned" -> "No student assigned"
                else -> "Student"
            }
            val identity = JSONObject()
                .put("student_name", displayName)
                .put("ownership_mode", ownership.wire)
                .put("assignment_status", assignment)
                .put("school_name", setup.schoolName ?: "Your school")
                .put("class_form", setup.classForm?.toIntOrNull())
                .put("class_section", setup.classSection)
                .put("assignment_date", setup.assignmentDate)
            CheckInWorker.enroll(this, token, identity)
            Provisioning.finishSystemSetup(this); setup.clear(); finish()
        } else {
            val reason = Provisioning.unavailableReason(this)
            if (reason != null) throw IllegalStateException(reason)
            Provisioning.request(this, token)
        }
    }

    private fun completeManagedSetup(source: Intent?) {
        if (completingManagement || !AdminReceiver.isDeviceOwner(this) || AgentStore(this).isEnrolled) return
        val token = source?.getStringExtra("token")?.trim()?.takeIf { it.isNotEmpty() } ?: setup.enrollmentKey ?: Provisioning.pendingToken(this) ?: return
        completingManagement = true
        launch("Activating PrimeSecure and applying the school workspace...") { enrollAndPrepare(token) }
    }

    private fun launch(message: String, block: suspend () -> Unit) {
        if (busy) return; busy = true; showWorking(message)
        scope.launch {
            try { block() }
            catch (e: Exception) {
                render(); AlertDialog.Builder(this@DeviceSetupActivity).setTitle("Setup needs attention").setMessage(Connectivity.message(e)).setPositiveButton("OK", null).show()
            } finally { busy = false }
        }
    }

    private fun showWorking(message: String) {
        val content = FirstBootUi.centered(this, 700).apply {
            addView(ProgressBar(this@DeviceSetupActivity), LinearLayout.LayoutParams(dp(64), dp(64)).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(FirstBootUi.space(this@DeviceSetupActivity, 18)); addView(FirstBootUi.title(this@DeviceSetupActivity, message, 25f))
            addView(FirstBootUi.subtitle(this@DeviceSetupActivity, "Keep your PrimeBook on and connected.", 15f))
        }
        setContentView(FirstBootUi.screen(this, content))
    }

    private fun resetVerification() {
        setup.sessionId = null; setup.assignmentState = null; setup.studentName = null; setup.schoolName = null; setup.assignmentDate = null
        setup.ownershipMode = null; setup.assignmentStatus = null; render()
    }
    private fun openPreparation() { startActivity(InitialSetup(this).destination()); finish() }
    private fun formattedDate(value: String?): String = runCatching {
        DateTimeFormatter.ofPattern("d MMMM yyyy").format(Instant.parse(value).atZone(ZoneId.systemDefault()))
    }.getOrElse { value?.take(10) ?: "Recorded by the school" }
    private fun classLabel(): String = setup.classForm?.let { form ->
        "Form $form${setup.classSection?.let { " $it" }.orEmpty()}"
    } ?: "Recorded by the school"
    private fun toast(value: String) = Toast.makeText(this, value, Toast.LENGTH_LONG).show()
    private fun dp(value: Int) = FirstBootUi.dp(this, value)

    companion object {
        const val EXTRA_SKIP = "technician_skip"
        val skipAvailable get() = !BuildConfig.FIRST_BOOT_TEST_MODE && BuildConfig.SETUP_SKIP_HASH.length == 64
    }

}
