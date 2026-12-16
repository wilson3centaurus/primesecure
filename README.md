# PrimeSecure

Self-hosted MDM for PrimeOS (Android 11) student Primebooks.

> **Start with [docs/INDEX.md](docs/INDEX.md)** (17 Dec 2026): architecture and features, backups and disaster recovery, the security review, and the 2027 roadmap. Production image: V28b. Fleet agent: 0.9.58 (code 90).

The paired firmware workspace is `C:\Users\XO\Desktop\PrimeOS-RoboKorda`. Its [authoritative engineering handoff](../PrimeOS-RoboKorda/docs/CURRENT_STATUS_README.md) records the V7-V21 history, Device Owner proof, registration work, recovery/AVB findings, storage rules and current incident. APK/backend changes here and flash-image changes there must be verified together on the same pilot.

> **Firmware stop notice — 10 November 2026:** PrimeSecure `0.9.37-v21fullscreen-background` / code 70 builds and passes PC tests, but the V21 fresh firmware physically bootloops before Android/ADB on the tested unlocked PrimeBook. Do not flash V21 or infer firmware readiness from the APK build. Recover with one complete matched known-good firmware set first.

| Path | What |
| --- | --- |
| `agent/` | Kotlin Device Owner agent (`com.robokorda.primesecure`) |
| `dashboard/` | Next.js dashboard (Vercel) — see [dashboard/README.md](dashboard/README.md) |
| `supabase/` | Migrations, edge functions, and DB tests for the self-hosted Supabase on Contabo |
| `.github/workflows/` | CI: debug APK, signed release APK (manual), dashboard lint + build |

Tenancy: RoboKorda (`super_admin`) → schools (`school_admin`, `teacher`) → devices. Isolation is
enforced in Postgres RLS on `school_id`; see `supabase/migrations/20261008000002_rls.sql`.

## Build order and status

1. ✅ Supabase schema + RLS + auth — `supabase/`, tested with `cd supabase/tests && npm test`
2. 🧪 Agent enroll + check-in + policy apply — **needs testing on a real Primebook**
3. 🧪 Dashboard: login, schools, staff, devices + enroll tokens, school and device policies
4. 🧪 Commands: messages (instant via Realtime), lock / suspend / retire as device states
5. 🧪 Location: on-demand **Locate** (network location, IP fallback) with a map
6. 🧪 Files (push to one/all devices, browse, delete) + web filtering (Chrome managed config + School Browser)
7. 🧪 Self-update + signed release workflow

## Backend

See [docs/SETUP.md](docs/SETUP.md): apply migrations, deploy the `enroll` function, create the
first super_admin, and issue an enroll token for a test device.

How a device authenticates: the dashboard creates a `devices` row, which carries a single-use
8-character enroll token (7-day expiry). The agent sends the token to the `enroll` edge function,
which creates a dedicated auth user for that device and returns its credentials. From then on the
agent signs in as itself; RLS lets it read only its own device row, policy and commands, and it
writes only through `device_check_in()` / `device_ack_command()`.

## Agent

### Build

Bake the backend into the APK (the anon key is public by design):

```bash
cd agent && ./gradlew assembleDebug -Pprimesecure.url=https://supabase.example.com -Pprimesecure.anonKey=eyJ...
```

or set the `PRIMESECURE_URL` / `PRIMESECURE_ANON_KEY` repository **variables** and download the
`primesecure-agent-debug` artifact from the GitHub Actions run.

Debug builds are `testOnly` (adb can remove the Device Owner without a factory reset) and allow
plain-HTTP servers. Release builds are neither.

### Provision a Primebook

There is currently no approved firmware pilot to flash. V8 physically proved Device Owner, while later versions refined the gate and registration flow; V21 failed physical boot. Read the paired firmware handoff before any device action.

The ADB procedure below is retained only as a development/test path for an already booting engineering device. It is not a fleet deployment or a way to diagnose a pre-Android boot loop.

For the Windows setup window (no terminal commands for operators), see [PC Setup](tools/pc-setup/README.md). The portable kit includes the verified APK and connection tools; staff authorize wireless debugging, select a device and enter its enrollment key. Device Owner still requires Android authorization. The kit does not wipe devices or bypass another owner's management.

Device Owner can only be set while the device has no accounts.

1. Settings → Accounts: remove every account (Google etc.).
2. Connect adb (Termux on the device, or from a PC):
   ```bash
   adb connect localhost:<port>
   ```
3. Install and make it Device Owner:
   ```bash
   adb install -t app-debug.apk
   ```
   ```bash
   adb shell dpm set-device-owner com.robokorda.primesecure/.AdminReceiver
   ```
   ```bash
   adb shell appops set com.robokorda.primesecure MANAGE_EXTERNAL_STORAGE allow
   ```
   (All-files access for the file browser and file push; Device Owner can't grant this one itself.)
4. Enroll with the token from the dashboard (add `--es server_url ... --es anon_key ...` if the
   build doesn't have them baked in):
   ```bash
   adb shell am start -n com.robokorda.primesecure/.MainActivity --es token K7QF-M2XP
   ```
5. Re-add the accounts.

### Step 2 test checklist (one real Primebook)

Run the queries in the Supabase SQL editor.

- [ ] Agent screen shows **Device Owner: YES**, then a Device ID and **Status: active** after enrolling.
- [ ] `select status, model, serial, android_id, os_version, battery_level, last_ip, last_seen_at from devices;`
      shows the Primebook's real details.
- [ ] Add a school policy and tap **Check in now**:
      ```sql
      insert into policies (school_id, wallpaper_url, lock_wallpaper, block_installs, hide_settings)
      values ('<school id>', 'https://<supabase-host>/storage/v1/object/public/wallpapers/<school id>/wall.png', true, true, true);
      ```
      Wallpaper changes and can't be changed by hand; Settings disappears; installing an APK from Files is blocked.
- [ ] `update policies set hidden_apps = '{com.android.chrome}' ...` → Chrome disappears from the launcher.
- [ ] `update policies set allowed_apps = '{com.android.chrome}' ...` → only Chrome (+ launcher, keyboard, PrimeSecure) remains.
- [ ] `delete from policies;` → Check in now → everything comes back (wallpaper stays as last set).
- [ ] Reboot → `last_seen_at` updates within a minute or two without opening the app.
- [ ] Leave it 30+ minutes → `last_seen_at` keeps advancing (15-minute periodic check-in).
- [ ] Debug escape hatch: **DEBUG: undo policies + release Device Owner** restores the device and drops Device Owner.

### Undo without the app

```bash
adb shell dpm remove-active-admin com.robokorda.primesecure/.AdminReceiver
```
(debug / `testOnly` builds only)

### Step 3–4 test checklist (dashboard + one enrolled Primebook)

- [ ] Sign in as the super_admin → **Schools**: add a school; the sidebar switcher selects it.
- [ ] **Staff**: add a school admin; sign in as them in a private window → they only see their school.
- [ ] **Devices → Add devices**: one line per student → each gets a token; enroll the Primebook with it → status turns **Active** and online without reloading.
- [ ] **School policy**: upload a wallpaper, lock it, hide Settings → saved; the Primebook changes within seconds (Realtime) or at the next check-in.
- [ ] Device page → **Message the student** → the message pops up on the Primebook; history shows **Done**.
- [ ] Turn the Primebook's Wi-Fi off, send a message, turn it back on → it arrives on reconnect.
- [ ] **Lock device** with a message → full-screen lock; Home/Recents don't escape; reboot → still locked. **Unlock** → back to normal.
- [ ] **Suspend** → only allowed apps (from the policy) remain; **End suspension** → apps come back.
- [ ] The agent keeps a "managed by your school" notification; Realtime reconnects after Wi-Fi drops (watch a message arrive).
- [ ] **Apps**: upload an APK → device page → **Install** → installs with no prompt; it appears in the device's app list.
- [ ] With **Block app installs** on, the dashboard install still works; installing an APK from Files does not.
- [ ] Device page → app list → **Remove** a user app → uninstalled silently.
- [ ] Device page → **Locate now** → a map appears within a minute; the caption says whether it came from
      Wi-Fi/network location or (approximate) the internet connection. Note which one PrimeOS gives.
- [ ] Agent screen shows **All-files access: yes**. Device page → **Browse files** → folders load; upload a PDF
      into `Download` → it appears; **Delete** it → gone.
- [ ] **Files** page → send a file to all devices → it lands in `Download/School` on the Primebook.
- [ ] School policy → **Block listed sites** with `youtube.com` + **Force SafeSearch** → in Chrome youtube.com is
      blocked and Google results are SafeSearch; the **School Browser** appears in the launcher and blocks it too.
- [ ] **Only allow listed sites** with `wikipedia.org` → everything else blocked in both browsers.
- [ ] **Retire** (debug device you can re-provision) → restrictions lifted, Device Owner released.

## Releases and self-update

Production Primebooks should be provisioned with a **release** APK: Android only accepts an update
signed with the same key as the installed app, and debug builds are signed with whatever debug key
the machine that built them has.

One-time setup (keep the keystore and passwords somewhere safe and backed up: losing them means
re-provisioning every device by hand):

```bash
keytool -genkeypair -v -keystore primesecure-release.jks -alias primesecure -keyalg RSA -keysize 4096 -validity 36500
```
```bash
base64 -w0 primesecure-release.jks
```

Add repository secrets `AGENT_KEYSTORE_BASE64` (the base64 output), `AGENT_KEYSTORE_PASSWORD`,
`AGENT_KEY_ALIAS` (`primesecure`) and `AGENT_KEY_PASSWORD`.

Each release:

1. Actions → **Agent (signed release APK)** → Run workflow with a version name (e.g. `1.0.0`).
2. Download the artifact `primesecure-<version>-<code>.apk`.
3. Dashboard → **Agent updates** (super_admin) → upload it; the version fields fill in from the file name.
4. Devices download it at their next check-in, verify package, version code and SHA-256, and install
   silently. **Pause** a release to stop the rollout; the Fleet box shows versions in use.

## Notes for later steps

- `MANAGE_EXTERNAL_STORAGE` is an app-op, not a runtime permission, so Device Owner can't grant it
  to itself; provisioning sets it with `adb shell appops set` (above).
- Chrome reads the web filter from its managed configuration (`URLBlocklist`, `URLAllowlist`,
  `ForceGoogleSafeSearch`, `ForceYouTubeRestrict`, `HomepageLocation`). Other browsers aren't
  filtered: hide them via `hidden_apps`, or use `allowed_apps`.
- `DISALLOW_INSTALL_APPS` also blocks the Device Owner's own silent installs, so `block_installs`
  blocks unknown sources only; Play Store can be hidden via `hidden_apps`
  (`com.android.vending`). `install_apk` lifts the unknown-sources restriction for its own session.
- Self-hosted Supabase storage limits uploads to 50 MB by default. For bigger APKs raise
  `FILE_SIZE_LIMIT` in the storage service's environment (`docker/.env` / compose) and restart it.

### Recovery and rollback (agent 0.8.2+)

On a student's device page, **Recovery & rollback** offers:

- **Pause app restrictions** restores PrimeSecure-hidden/suspended apps, retains enrollment and files,
  and pauses automatic APK/interface updates on that device. Lost-mode locks are not bypassed.
  **Resume app restrictions** reapplies the current school policy; updates remain paused until explicitly resumed.
- **Roll back interface** uses the previous saved working signed interface, or the APK's bundled interface,
  on the next opening. It pauses automatic updates so the faulty interface is not immediately downloaded again.
  This changes presentation only, not Android controls or native viewers.
- **Install a specific APK** is for RoboKorda super administrators. Rebuild the known working source
  with the same signing key and a version code higher than the installed APK, upload it under Agent updates,
  and pause that release's fleet rollout. Select it on the affected device. Only that device receives this offer.
  Merely selecting an old lower-code APK does not downgrade Android. Existing enrollment/files are retained;
  do not uninstall the device owner. Recovery builds must remain compatible with stored app data.

Publishing under **Agent updates** now defaults to a paused release. Leave **Start automatic rollout**
unchecked for a pilot, then choose the build under one device's **Install a specific APK** selector.
That selection pins the device and holds automatic updates. **Resume automatic updates** clears its pin
and lets it follow active fleet releases again. Publishing/resuming a fleet release does not override an
individual hold. Lower-code builds are displayed but disabled, with the reason beside them.

The prepared 0.8.1-recovery APK uses code 19. To leave it, install **0.8.3 (20)** or a higher-code APK.
An old source version can be restored only after rebuilding/signing it with a new install code. Editing
the dashboard's version field does not change the code inside an APK; the updater rejects a mismatch.

The small app-visibility recovery journal is saved in device-protected storage before package changes.
At locked boot, local restoration retries independently of network requests, until first unlock. It needs
neither internet nor password-recovery activation. The restricted encrypted boot channel can also fetch
administrator-requested recovery controls before unlock, even without a password escrow token; password
reset still requires prior escrow activation. No automatic login, saved Wi-Fi passwords, or student records
are added to this channel. PrimeOS must dispatch the boot receiver and allow reconnection; these controls
cannot recover an OS/firmware crash or a device whose management app never starts.

Pilot on one Primebook: verify the selected desktop and keyboard, Google hiding, offline reboot/login,
online pause/confirmation, interface rollback/reopening and explicit resume. **Settings stays protected.**
The package-name list under Apps > App rules accepts up to 100 Android package IDs; safety exclusions still apply.
