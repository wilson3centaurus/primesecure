# PrimeSecure architecture and how the features are built

State on 17 December 2026: agent 0.9.58 (code 90), 56 database migrations, 20 merged PRs. This is the technical map for an engineer joining or replicating the system. The per-feature notes in `docs/` go deeper. The firmware side is in `PrimeOS-RoboKorda\docs\` (start with `REPLICATION_GUIDE.md`).

## Components

```
 PrimeBook (PrimeOS / Android 11, MT6771)                         Cloud
┌───────────────────────────────────────────┐          ┌──────────────────────────────────────┐
│ PrimeSecure agent (Kotlin, Device Owner,  │  HTTPS   │ Self-hosted Supabase on VPS          │
│  priv-app in /system, package             │◀────────▶│  api.robokorda.duckdns.org           │
│  com.robokorda.primesecure)               │  + WSS   │  Postgres (public + primesecure      │
│  - policy, setup, sync, installs, updates │          │  schemas, RLS), Auth, Storage,       │
│  - WebView "student workspace"            │          │  Realtime, Edge Functions            │
│    (signed HTML/JS/CSS bundle)            │          │  (device-setup, enroll)              │
│ Factory preload in userdata               │          └──────────────▲───────────────────────┘
└───────────────────────────────────────────┘                         │
                                                                      │ supabase-js (user JWT, RLS)
 Staff browser ──▶ Dashboard (Next.js 15, Vercel, primesecure-beta.vercel.app) ──┘
 Staff phone   ──▶ Authenticator PWA (Vercel, CLI-deployed) → school setup codes
 Parents       ──▶ Parent self-enrolment page (dashboard route)
```

| Part | Path | Tech |
|---|---|---|
| Agent | `agent/` | Kotlin, Android Device Policy Manager, WorkManager, OkHttp-style client (`SupabaseApi.kt`), WebView bridge (`HubActivity` ↔ `PrimeNative`) |
| Student UI | `agent/app/src/main/assets/student/` | Plain HTML/CSS/JS (`workspace.js`), CSP `img-src 'self' data:`, delivered OTA as a signed bundle |
| Dashboard | `dashboard/` | Next.js App Router, server actions, `@supabase/ssr`, Tailwind |
| Database | `supabase/migrations/` | Postgres + RLS. New objects go in `primesecure`; older ones are in `public` |
| Database tests | `supabase/tests/*.test.mjs` | PGlite (in-process Postgres) with stubbed auth |
| Maintenance | `tools/maintenance/` | Python (paramiko) and PowerShell: guarded migrations, agent build/publish, backups |
| Authenticator | `authenticator/` | PWA, issues six-digit school setup codes |

## Identity and trust model

- **Devices are Supabase auth users.** Enrolment creates an auth user per device, linked through `devices.auth_user_id`. Every device RPC starts by resolving `auth.uid()` to a non-retired device, and fails closed otherwise (`Device enrollment required`).
- **Staff** have roles: `super_admin` (RoboKorda) and `school_admin`/teacher. Each is scoped to a school by `can_manage_school()`, `can_view_school()` and `is_super_admin()`.
- **RLS everywhere.** Writes that need rules go through `security definer` functions with `set search_path = ''`. Those functions check the caller's role, revoke public/anon access and grant to `authenticated`.
- **The anon key is public** (it is compiled into the agent). Security comes from RLS and per-function checks, never from hiding the key.

## Feature map: how each one works

### Setup and enrolment
- **First boot (firmware):** an owner bootstrap script in system runs `dpm set-device-owner com.robokorda.primesecure/.AdminReceiver`, sets PrimeSecure as HOME and starts a lock-task setup gate. The script pins the embedded APK's SHA-256.
- **Setup types** (`SetupModes.kt`, migration `setup_modes`): Student, Private and RoboKorda System. System schools (`primesecure.system_schools`) hold the factory/private/staff pseudo-schools.
- **School setup code:** an admin (dashboard or authenticator) calls `staff_issue_school_setup_code`. The code is six digits with a TTL of 15–900 s, and only its hash is stored. The device sends it to the `device-setup` edge function, which claims and consumes it, then creates or links the device and returns credentials.
- **Enrol QR / unassigned flow:** devices can register to the factory school first and be assigned later (`device_profiles.assignment_status`).
- **Offline technician skip:** a salted, iterated hash of `SETUP_SKIP_SECRET` is compiled into the agent. A technician enters the secret to finish setup without Wi-Fi; `SkipRegistrationWorker` registers the device later.
- **Parent self-enrolment (PR 17):** a public form writes `primesecure.guardian_enrolments` tied to a device. **Profile prefill (PR 18):** `device_guardian_prefill()` gives the device the DOB, address and parent phone, so the student only adds a photo, a username and their own phone.

### Policy and control
- **Policy** is JSON assembled on the server (school settings, global settings and the device's own) and applied by `PolicyApplier.kt`:
  - user restrictions (factory reset, add user, unknown sources, Settings lock);
  - app visibility (hide blocked or unapproved apps; protected packages are never hidden);
  - the web filter, preferred viewers and the licence hold.
  - Cached policy is re-applied offline (`applyCached`).
- **Commands** (lock, message, ring, retire, remove APK, file transfer, remote capture with visible consent) are queued rows. They are delivered by Realtime or on the next check-in, and acknowledged by `CommandRunner.kt`.
- **Runtime modes** (school / private / staff ownership) decide how strict the policy is. Private devices run PrimeSecure hidden and do not apply school control.
- **Password vault (PR 6):** device passwords are AES-GCM sealed with `PASSWORD_VAULT_KEY` (Vercel env). Revealing one needs the admin's password + an OTP + a separate reveal secret, as the operator required.
- **Wi-Fi vouchers (PR 7):** `primesecure.wifi_vouchers`. Admins import hotspot codes; each device gets one through `device_wifi_voucher()`.

### Student workspace (the hub)
- `HubActivity` hosts a WebView with the student UI. It collects the catalogue, installed state (`getPackageInfo` per app), tasks, messages and the device runtime, and passes them to `window.receive…`.
- **Signed UI updates:** the Vercel build runs `scripts/publish-student-ui.mjs`, which signs the UI files into `/student-ui/release.json` (RSA). `StudentUiUpdates.kt` checks the signature against its embedded public key before swapping the UI. **Every UI release must work on every agent version in the field**: check `state.capabilities` and the agent version before using new native calls.
- **Hub sync** (`HubSync.kt`, WorkManager): fetches `device_hub` (approved items, settings, messages) and keeps a bounded transfer pass for app installs and file downloads, with resume, retries and per-item checkpoints. Then it:
  - settles queued installs that are already satisfied;
  - fetches the app removal list;
  - fetches the guardian prefill.
- **Notes/library, wallpapers, Prime Media, chat, support, requests**: each feature has a doc in `docs/` (STUDENT_HUB, learning-library, prime-media, communications, controlled-downloads).

### App Store (PRs 19–20)
- **Catalogue:** `hub_items` (kind `app`): APK in storage `primesecure-hub`, package name, version, `icon_data` (data URL), description, category, `source_url`, `preinstall`. Shared RoboKorda items (`school_id null`) reach a school only when it enables them (`hub_access`).
- **Adding apps** (`dashboard/src/lib/app-catalogue.ts`, `apps/catalogue-actions.ts`):
  - **Google Play link:** the listing page is parsed for metadata only (name, icon, description, category, screenshots). PrimeBooks have no Play services, so the APK is uploaded once and matched to the listing by package name.
  - **F-Droid:** search and one-click import. The APK is downloaded from f-droid.org over HTTPS, inspected (package must match), stored and published.
  - **APK upload:** chunked/split upload with server-side inspection (`lib/apk.ts`).
  - Fetches only go to an allow-list of hosts, with redirects refused.
- **Icons on the dashboard:** served by `/api/app-icon/<id>`, cached with an ETag, never inlined.
- **Installs on the device:** the student taps Install, which queues a task that `HubSync` runs through `AppInstaller` (PackageInstaller session, silent for the Device Owner, SHA-256 checked; split APK sets supported).
  - An app that is **already installed** (e.g. from the factory preload) counts as installed, matched by package name. A queued install for it is settled, not re-run.
- **Uninstall:** students can remove optional apps. School defaults (`preinstall`, viewer packages), protected apps and firmware apps cannot be removed.
- **Removal list:** `primesecure.app_removals` holds entries for a school or for every PrimeBook.
  - The dashboard tab "Remove apps" lists apps the devices report (`staff_seen_apps` reads `devices.installed_apps` from check-ins).
  - Devices get `device_app_removals()`, which never includes an app the App Store approves for that device. They cache the list, uninstall the apps (also offline, and again if they return), hide them as a fallback and drop them from the factory preload.

### Factory preload (firmware + agent)
- The userdata image carries APKs, resources and wallpapers plus a manifest. `FactoryPreload.merge` overlays factory items on the server catalogue (a factory item wins over a server item with the same package), and `InitialSetup` installs them on first run.
- A student uninstall or a removal-list entry adds the package to `factory-app-choices/uninstalled`, so it is never auto-installed again.

### Updates
- **Agent OTA:** the `agent_releases` table, published with `tools/maintenance/publish-agent-release.py`. The agent's `SelfUpdater` downloads the APK, checks its SHA-256 and installs it silently (Device Owner). Android enforces the same signer.
- **Recovery controls (0.8.2+):** per-device safe mode, UI rollback, pause updates, pin a recovery release.
- **Build:** `tools/maintenance/build-reviewed-agent.py --source <repo> --reference <last fleet APK> --code N --version X`. It builds the release, checks it, and refuses unless the signer equals the fleet signer `9f83efe0…eaa79`. Environment: JDK 17 and the aapt2 override. Run the unit tests with `gradlew :app:testDebugUnitTest`.

### Reports and monitoring
- Check-in telemetry: battery, storage, installed apps, Wi-Fi, location (if enabled), usage summaries (`device_usage_daily`, `device_app_usage_daily`). Unapproved-app activity creates `device_cases`.
- The dashboard's PrimeBook report, setup activity and support inbox; Uptime Kuma on the VPS.

## Delivery pipeline

1. Branch → code → tests:
   - `supabase/tests` (`node --test`);
   - `dashboard/scripts/*.test.mjs`;
   - `tsc --noEmit`, ESLint;
   - agent JUnit.
2. A PR on GitHub. Vercel builds a preview.
3. The operator approves, then, in order:
   - **migration** through `tools/maintenance/deploy-migration.py <file> --tables … --functions … --apply` (backup, transactional apply, object check, PostgREST check);
   - **merge** (Vercel deploys the dashboard and signs a new student UI);
   - **agent publish**, if the change needs native code.
4. Verify in production: the UI release version, the endpoints, and device check-ins.

## Conventions that matter

- New database objects go in `primesecure`, with RLS on, grants explicit, and a pglite test per function.
- Never `supabase db push`. Never print secrets. Ask before every production write.
- The student UI must keep working on old agents (gate features on `state.capabilities`).
- Agent changes need care around the WorkManager workers, which are long-lived and run across reboots: always handle `CancellationException` by re-throwing it.
