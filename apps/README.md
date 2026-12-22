# Prime mobile apps

Flutter apps for phones. Plan and decisions: [docs/PRIME_APPS_PLAN.md](../docs/PRIME_APPS_PLAN.md).

| Folder | What |
|---|---|
| `prime_core/` | Shared package: encrypted offline copy (`Vault`), offline action queue (`Outbox`), PrimeBook directory sync and search, staff actions (lost/found, Locate now, lock/suspend, message), shared screens (login, PrimeBook cards, queued actions), phone-lock gate, sync banner, theme |
| `prime_find/` | **PrimeFind**: find a PrimeBook by PrimeID, serial, student name, QR or label photo; last location; Locate now; mark lost/found. Works offline |
| `prime_admin/` | **PrimeAdmin**: one app for school admins (their school) and RoboKorda admins (school switcher). Overview (PrimeBooks, online, lost, low battery, 7-day screen time, most active students, top apps), PrimeBooks (search, filters, lock/unlock/suspend, message, Locate now, lost/found, per-device usage), Apps (App Store on/off, block/unblock), Settings (USB, Bluetooth, debugging, factory reset and the other dashboard device controls; wallpaper upload). Works offline |
| `build-android.ps1` | Builds a release APK (or `-Aab` for Google Play) into `apps/dist/` with its SHA-256 |

PrimeParent will be added next to these and reuse `prime_core`.

## How the offline behaviour works

- Screens read **only** from the encrypted copy on the phone (AES-256-GCM, key in the Android Keystore). Opening the app never waits for the network.
- With a connection, the app first sends queued actions. It then downloads the PrimeBooks changed since the last sync: `devices.updated_at > cursor`, with a 2-minute overlap. A full download runs every 24 h, which drops PrimeBooks that were deleted or moved away. New locations come from `locations.created_at > cursor`.
- Actions (mark lost/found, Locate now, lock, app rules, settings, wallpapers) go into the outbox first and show on screen at once. They show *waiting → sending → sent*. A network error leaves them queued. A permission error marks them failed with a reason.
- Signing out or losing the admin role on the server wipes the copy and its key.
- The app asks for the phone's fingerprint, PIN or pattern when it opens and after 2 minutes in the background.

PrimeFind v1 uses only existing tables and functions (`profiles`, `schools`, `devices`, `locations`, `staff_set_lost`, `commands` type `locate`), all under the existing RLS. **It needs no migration.**

PrimeAdmin v1 also uses only what the dashboard already uses, under the same RLS (`can_manage_school`): `devices.status`, `commands` (`locate`, `message`), `hub_settings`, `hub_items` / `hub_access` and the `primesecure-hub` bucket, `primesecure.app_removals` with `staff_add_app_removals` / `staff_delete_app_removal` / `staff_seen_apps`, and `device_usage_daily` / `device_app_usage_daily`. **No migration.** Usage by time of day and Wi-Fi networks need an agent update first (PrimeBooks do not report them yet).

A sync asked for while one is running is not dropped: it runs again straight after (`SyncRunner`), so coming back online always sends what is waiting.

## Build

Requirements: Flutter (`C:\tools\flutter`), Android SDK, JDK 17.

```powershell
.\apps\build-android.ps1 -App prime_find          # APK for direct download
.\apps\build-android.ps1 -App prime_find -Aab     # bundle for Google Play
.\apps\build-android.ps1 -App prime_admin         # PrimeAdmin
```

The server URL and the public anon key are read like the agent build reads them (`PRIMESECURE_URL` / `PRIMESECURE_ANON_KEY`, then `~/.gradle/gradle.properties`) and passed in at build time. The anon key is public by design; nothing secret is compiled in.

Tests: `flutter test` in `prime_core/`, `prime_find/` and `prime_admin/`.

## Release signing key (do this once, before handing the app out)

Until `prime_find/android/key.properties` exists, builds are signed with the debug key and named `-TEST`. A phone that installed a `-TEST` build must uninstall it before it can install a properly signed one, so only give `-TEST` builds to testers.

1. Create the key. Run this yourself and choose the password; keep the file off GitHub:
   ```powershell
   & "C:\Program Files\Eclipse Adoptium\jdk-17.0.19.10-hotspot\bin\keytool.exe" -genkeypair -v -keystore C:\Users\XO\Desktop\PrimeOS-RoboKorda\keys\prime-apps-upload.jks -alias prime-apps -keyalg RSA -keysize 4096 -validity 10000
   ```
2. Create `apps/prime_find/android/key.properties` and the same file in `apps/prime_admin/android/` (both git-ignored):
   ```properties
   storeFile=C:\\Users\\XO\\Desktop\\PrimeOS-RoboKorda\\keys\\prime-apps-upload.jks
   storePassword=...
   keyAlias=prime-apps
   keyPassword=...
   ```
3. Back up the `.jks` and its password with the fleet keys (`make-secure-backup.ps1`). **If this key is lost, installed apps can never be updated.**

One key can sign all three apps.

## Distribution

- **Our server (direct download):** host the signed APK at a fixed link, share it on WhatsApp, and publish the SHA-256 next to it. Phones ask once to allow "Install unknown apps" for WhatsApp or the browser. In-app update checks come in a later version.
- **Google Play:** a *personal* developer account created after 13 November 2023 must run a closed test with at least 12 testers for 14 days in a row before Google allows production. An *organisation* account (RoboKorda, needs a D-U-N-S number) is the usual way round this rule. Upload the `-Aab` build signed with the key above, and enrol in Play App Signing.
- PrimeFind and PrimeAdmin are staff tools; they can also stay "internal testing" on Play (up to 100 named testers, no review wait).
