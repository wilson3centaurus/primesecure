# Prime mobile apps: PrimeParent, PrimeAdmin, PrimeFind

Draft written 22 December 2026. Status: **decisions made (section 9); PrimeFind in progress.** The dashboard's parent-enrolment feed (section 7) is live.

## 1. What we are building

| App | Who | Purpose |
|---|---|---|
| **PrimeParent** | Parents and guardians, invited by a WhatsApp link | Mainly information: what their child's PrimeBook is doing, where it was last seen, school notices. Later: marks, tests, e-reports from the school ERP. Chat with the child only when the school allows it. |
| **PrimeAdmin** | School admins (their school only) and RoboKorda admins (every school) | The dashboard in your pocket: app block/unblock, usage patterns, most active students, Wi-Fi networks, lock or suspend a PrimeBook, wallpapers, USB and other device settings. |
| **PrimeFind** | RoboKorda admins and school admins, technicians | Identify any PrimeBook: type a PrimeID, scan its QR code, or point the camera at the label (OCR). It shows the student, the school, the last location and the status, and can mark the device lost. **Works fully offline.** |

**Recommendation:** build one shared codebase with three app builds. The "School Admin app" and the "RoboKorda Admin app" are **one app, PrimeAdmin**, whose powers come from the login role. The backend already works this way: `super_admin` vs `school_admin`, with RLS on `school_id`. Two separate admin apps would duplicate every screen and every fix.

## 2. The offline rule (the RoboCore lesson)

RoboCore's Android app was a TWA (`robocore/android-twa`): a website inside an app shell. With no internet there is nothing on the phone to show, hence "no internet". These apps are built the other way round, like WhatsApp:

1. **The phone's own database is what the screens show.** Every screen reads from a local SQLite database, never straight from the network. Opening the app always renders instantly: the last data, or a skeleton on the very first run.
2. **Sync runs in the background.** When there is a connection, the app pulls only what changed since its last sync (a cursor per table) and the screen updates in place. A small line says "Updated 10:42", or "Offline: showing what we had at 10:42".
3. **Actions work offline too.** Mark as lost, lock, send a message: each goes into an outbox with an ID made on the phone. The app sends it when the connection returns, and the server ignores a duplicate. Every action shows its state: queued, sent, done or failed.
4. **PrimeFind keeps a full copy of its scope.** On every connection it downloads the device directory it is allowed to see:
   - for a RoboKorda admin, all ~2,600 PrimeBooks in January (about 1–2 MB);
   - for a school admin, only their school.

   Search, QR and OCR then run against that copy with no internet. A record changed on the server since the last sync is the only thing that can be stale, and the screen shows how old the copy is.
5. **Offline data is protected.** The local database is encrypted, the app opens with a PIN or fingerprint, and data is wiped on logout or when the server revokes the account. National ID numbers and home addresses never go into the offline copy.

Server side, this needs one sync RPC per app (`primesecure.app_sync_<app>(p_cursors jsonb)`). It returns changed rows plus tombstones for deleted rows, scoped by the same RLS helpers the dashboard uses.

## 3. Technology: decision needed

| | **Flutter (recommended)** | Native Kotlin (Jetpack Compose) |
|---|---|---|
| iPhone parents | Same code builds for iOS (needs a Mac + Apple developer account + App Store review) | Android only; iOS would be a rewrite |
| Fit with the team | New, but Flutter is installed on this PC | Same language as the PrimeSecure agent and FamilyView |
| Offline database | drift (SQLite, encrypted with SQLCipher) | Room (+ SQLCipher) |
| QR + OCR offline | Google ML Kit via `mobile_scanner` / `google_mlkit_text_recognition` | Google ML Kit directly |
| Supabase | `supabase_flutter` (official) | Retrofit/Ktor, as in the agent |

Both work. Flutter wins if PrimeParent must ever reach iPhone parents; Kotlin wins if Android-only is acceptable for good. Most Zimbabwean parents use Android.

**Distribution:** Android builds are signed APKs downloaded from our own domain (the WhatsApp link). The parent must allow "Install unknown apps" once. There is no Play Store, so each app updates itself the same way the agent does: it checks a release table, compares the SHA-256 and prompts to install. Publishing on the Play Store later is optional and removes the "unknown apps" step. iPhone users can only install through the App Store.

**Notifications:** background push to phones needs Firebase Cloud Messaging (free; one Firebase project). Without it, notifications only arrive while the app is open. PrimeBooks keep using Supabase Realtime and check-ins as they do today.

## 4. PrimeParent

**Progress (22 December 2026): v1 live. Migration applied to production on 22 Dec (backup `/root/primesecure-backups/20261222150000_prime_parent-20261222T120906Z`); app published at the fixed link.**
- **No Supabase login for parents.** The auth server is shared by every project on the VPS, and its `authenticated` role can reach other projects' tables, so a parent never gets a JWT. Redeeming an invite returns an opaque session token (only its SHA-256 is stored). The app calls the dashboard's `/api/parent/{redeem,home,locate,sign-out}`, which calls `primesecure.parent_*` with the service role; those functions answer only for that parent's own children.
- **Migration `20261222150000_prime_parent.sql`** (all in `primesecure`): `parent_accounts`, `parent_invites`, `parent_links`, `parent_sessions`, `parent_locates`; `staff_create_parent_invite` (school admins) and `parent_redeem` / `parent_home` / `parent_locate` / `parent_sign_out` (service role only). Tested on a throwaway local PostgreSQL with stand-ins for the production tables: 39 checks (isolation between families, single-use and expiring codes, 5-try lock, 3 locates a day, student notified, unassign removes access, sign-out, staff cannot read tokens or code hashes).
- **Invites:** dashboard PrimeBook page â†’ "Invite parent" (when a guardian enrolment exists) â†’ one-time code (7 days) + "Send on WhatsApp" with the download link and `https://primesecure-beta.vercel.app/parent#CODE` (code in the fragment, never logged). The page opens the app with the code or downloads it.
- **App (`apps/prime_parent`, `com.robokorda.primeparent`):** connect screen, child view (status, battery, last location + Open in Maps + Locate now, 7-day activity, help). Encrypted offline copy; Locate now waits in the outbox when offline. 8 tests.
- **Not in v1:** school notices, lost/damaged case from the app, push notifications (FCM), parentâ†”child chat (section 5), ERP.
**Getting in (no SMS costs):**
1. The parent's details already exist in `primesecure.guardian_enrolments` (name, phone, WhatsApp, relationship, child, school).
2. The school or RoboKorda presses "Invite parent". This creates a single-use invite link with a short expiry. Only its hash is stored, the same pattern as setup codes.
3. Staff send that link on WhatsApp. It downloads the app and pairs it with that parent.
4. As a second check, the parent confirms the last 4 digits of their national ID.
5. One parent account can hold several children (siblings).

**Phase 1 screens (information only):**
- **My child:** PrimeBook status (online or last seen), battery, the school, the class.
- **Activity:** daily screen time, top apps (from `device_usage_daily` / `device_app_usage_daily`), school vs home hours.
- **Where is it:** last known location and when it was taken (from `public.locations`). "Locate now" is allowed a few times a day and the PrimeBook shows that a locate happened. Tracking, not control.
- **From the school:** notices the school sends to parents.
- **Help:** report the PrimeBook lost or damaged, which opens a case for the school and RoboKorda. Copy follows the warm "we REALLY care" voice and always points to the right next step.

**Later, from the ERP:** assignments, tests, marks, e-reports and attendance. RoboCore and SmartSchools already model classes, attendance and grades. The app gets a "School" tab that reads them through a server API, so the ERP can arrive without changing the app's structure.

## 5. Parent ↔ child chat (school-controlled)

- **Off by default.** A school admin turns it on for the school, optionally per form.
- **Windows:** the admin sets days and hours, e.g. Mon–Fri 17:00–19:00 and Sat 10:00–12:00, Africa/Harare time. Outside a window, messages cannot be sent. The server enforces this in the send RPC, so a modified app cannot get round it.
- **When a window opens**, a scheduled job notifies both sides: a push to the parent's phone, and a notice in PrimeSecure on the PrimeBook. A reminder goes out 10 minutes before it closes.
- **Records:** messages are kept for the school's safeguarding policy. School admins can read them (decided 22 December), and both parent and student see a line saying so.
- **New database objects** (all in `primesecure`):
  - `family_chat_settings` (per school);
  - `family_chat_windows` (day + start/end);
  - `family_links` (parent account ↔ device);
  - `family_chat_messages`;
  - RPCs `parent_send_message` / `device_send_parent_message`, with window checks;
  - a scheduled notifier (`pg_cron`, or a Vercel cron calling an edge function).
- **PrimeBook side:** a "Family" thread in the student UI's existing chat. This ships as a signed UI release, gated on `state.capabilities`. The window-open notice may need a small agent change.

## 6. PrimeAdmin and PrimeFind

| Feature | What exists today | New work |
|---|---|---|
| Block / unblock apps | App Store approvals (`hub_access`), removal list (`app_removals`), policy app visibility | Mobile screens only |
| Usage patterns, most active students, which apps | `device_usage_daily`, `device_app_usage_daily` (per day) | **"What times" needs hourly buckets**: agent reports per-hour screen time plus a new table. Agent release. |
| Which Wi-Fi is being connected | Check-in sends only Wi-Fi on/off | **Agent reports SSID** (and whether it is a school network from `wifi_networks`) at check-in, plus a history table. Agent release. |
| Lock / suspend a PrimeBook | Device states + commands (`CommandRunner.kt`) | Mobile screens; use the existing RPCs |
| Upload wallpapers | Dashboard wallpapers (storage + hub items) | Mobile upload with the camera or gallery |
| Block USB storage / USB file transfer | Policy keys `block_usb_storage`, `block_usb_transfer` already applied by `PolicyApplier.kt` | Check the school settings page exposes them, then a mobile toggle |
| Mark lost | `lost_mode` / `lost_message` / `lost_alarm` + `device_cases` category `lost_device`, `lost-device-controls.tsx` | Call the same server function from PrimeFind, through the offline outbox |
| Find by PrimeID / QR | The PrimeBook already shows its PrimeID as a QR (`PrimeIdQr.kt`) | Scanner + offline directory + `app_sync_find` RPC |
| OCR of a label | none | ML Kit text recognition on the phone. Matches the words it reads against PrimeIDs and serials in the offline copy (no format guessing) |
| RoboKorda admin on mobile | Dashboard | The same PrimeAdmin app, school switcher shown for `super_admin` |

PrimeFind also logs every lookup (who, when, which device) for accountability. It shows only name, class, school, status and last location; no parent ID numbers.

## 7. Done in this branch: parent-enrolment activity feed

The dashboard Overview now has a **Parent enrolments** feed:

> PrimeBook **BH0300…** was registered for **Tendai Moyo**, Form 2B, Rusununguko ZIMFEP High School, by **Mary Moyo** (mother)
> +263 77 …

- RoboKorda admins see every school; school admins see their own school; teachers do not see it (RLS: `can_manage_school`).
- It reads the existing `guardian_enrolments` table: **no migration**.
- Files: `dashboard/src/components/parent-enrolment-feed.tsx`, `dashboard/src/app/(app)/overview/page.tsx`.

## 8. Order of work

**Progress (22 December 2026):** PrimeFind v1 is built in `apps/prime_find` on the shared `apps/prime_core` package (see `apps/README.md`).
- **Done:** offline encrypted copy, search, QR, label OCR, last location, Locate now, mark lost/found through the offline queue, and the phone-lock gate.
- **Needs no migration.**
- **Done 22 Dec:** release signing key (`%USERPROFILE%\.prime-apps`, in the secure backup) and download links on our server (`apps/publish-android.ps1`, bucket `primesecure-apps`; see `apps/README.md`).
- **Open:** a lookup audit log (needs a migration) and an in-app update check (reads `<App>.json` next to the APK).

**PrimeAdmin v1** is built in `apps/prime_admin` on the same `prime_core` (shared directory sync, staff actions and screens moved there from PrimeFind).
- **Done:** one app for both roles (school switcher for RoboKorda admins); Overview (PrimeBooks, online, lost, low battery, 7-day screen time, most active students, top apps); PrimeBooks (search, filters, lock/unlock/suspend, message, Locate now, lost/found, per-device usage); Apps (App Store on/off, block/unblock from installed apps or by package name); Settings (the 13 dashboard device controls incl. USB, plus wallpaper upload). Everything works offline through the outbox.
- **Needs no migration.**
- **Open:** usage by time of day and Wi-Fi networks (agent update, phase 4); tagging actions as "via PrimeAdmin/PrimeFind" in the audit trail (migration). Today the server records lost/found and command requests with the staff ID, exactly as for the dashboard; lock/suspend and app rules are not in `device_control_audit` from either the dashboard or the apps.

| Phase | What | Needs |
|---|---|---|
| 0 | Decisions (section 9); Firebase project; app signing key (not the debug keystore); download domain | You |
| 1 | **PrimeFind**: offline directory, search, QR, OCR, mark lost | Sync RPC (migration), app |
| 2 | **PrimeAdmin**: read screens (usage, devices, apps, cases), then actions (lock, suspend, app rules, wallpapers, USB) | Mostly existing RPCs; outbox |
| 3 | **PrimeParent** information-only: invite links, child status, activity, last location, notices | Invite + parent tables (migration), app |
| 4 | Agent release: hourly usage + Wi-Fi SSID history | Agent build + OTA, with the fleet release calendar |
| 5 | Parent ↔ child chat with school windows + notifications | Tables, scheduler, student UI release |
| 6 | ERP tab in PrimeParent: assignments, tests, marks, e-reports | ERP integration API |

PrimeFind comes first because it is the smallest, it proves the offline sync design that the other two reuse, and it helps immediately with the January batch of ~2,300 devices.

## 9. Decisions (made 22 December 2026)

1. **Flutter.** Android first; the same code can build for iPhone later.
2. **One PrimeAdmin app** for school admins and RoboKorda admins, with powers by role.
3. **Firebase Cloud Messaging: yes**, for push notifications.
4. **Parent ↔ child chat:** school admins **can read** the messages. Parents and students are told this in the app.
5. **Parent location:** last known location **plus "Locate now"** (limited per day, visible on the PrimeBook).
6. **Distribution:** APKs hosted on our own server for direct download; Google Play as well when the developer account allows it. PrimeFind is built first (`apps/prime_find`).
7. **Updates (OTA, 22 December 2026):** the apps update themselves from `<App>.json` in the public bucket; RoboKorda admins publish from the dashboard (App updates) or `publish-android.ps1`. See apps/README.md.

## 10. Privacy (Zimbabwe Cyber and Data Protection Act 2021)

- Parents get data about **their own linked child only**, enforced in RLS, not in the app.
- Location and chat need a clear notice to parents and students and a line in the school data-processing agreement.
- Offline copies are encrypted and minimal; revoked accounts are wiped on next open.
- Every staff action from a phone (lock, suspend, lost, app rules) should go to the audit trail (`device_control_audit`) with "via PrimeAdmin" or "via PrimeFind". **Not yet:** v1 uses the dashboard's own paths, so lost/found and command requests are recorded with the staff ID, but there is no "via app" tag and lock/suspend/app rules are not audited (from the dashboard either). Needs a migration.
