# Prime mobile apps

Flutter apps for phones. Plan and decisions: [docs/PRIME_APPS_PLAN.md](../docs/PRIME_APPS_PLAN.md).

| Folder | What |
|---|---|
| `prime_core/` | Shared package: encrypted offline copy (`Vault`), offline action queue (`Outbox`), PrimeBook directory sync and search, staff actions (lost/found, Locate now, lock/suspend, message), shared screens (login, PrimeBook cards, queued actions), phone-lock gate, sync banner, theme |
| `prime_find/` | **PrimeFind**: find a PrimeBook by PrimeID, serial, student name, QR or label photo; last location; Locate now; mark lost/found. Works offline |
| `prime_admin/` | **PrimeAdmin**: one app for school admins (their school) and RoboKorda admins (school switcher). Overview (PrimeBooks, online, lost, low battery, 7-day screen time, most active students, top apps), PrimeBooks (search, filters, lock/unlock/suspend, message, Locate now, lost/found, per-device usage), Apps (App Store on/off, block/unblock), Settings (USB, Bluetooth, debugging, factory reset and the other dashboard device controls; wallpaper upload). Works offline |
| `prime_parent/` | **PrimeParent**: for parents, connected with a one-time WhatsApp invite + the last 4 characters of their national ID. Per child: PrimeBook status and battery, last location + Locate now (3 a day; the student is told), 7-day screen time and top apps. No Supabase login: talks to the dashboard's `/api/parent/*` with its own session token. Works offline |
| `build-android.ps1` | Builds a release APK (or `-Aab` for Google Play) into `apps/dist/` with its SHA-256 |
| `publish-android.ps1` | Publishes the signed APKs to our server (fixed download links) |

PrimeParent uses the `primesecure.parent_*` tables and functions (migration `20261222150000_prime_parent.sql`, applied 22 December 2026; see `docs/PRIME_APPS_PLAN.md` section 4).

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

## Release signing key (created 22 December 2026)

One key signs all the phone apps:

| Item | Value |
|---|---|
| Key | `%USERPROFILE%\.prime-apps\prime-apps-upload.jks` (PKCS12, RSA 4096, valid until 2054, alias `prime-apps`) |
| Password | `%USERPROFILE%\.prime-apps\prime-apps-upload.password.txt` (random; the folder is readable only by this Windows account) |
| Certificate SHA-256 | `38:EC:3F:2A:13:D0:56:9F:FF:1A:40:7A:7F:F7:8D:16:F1:3B:9E:9F:62:24:88:28:D3:77:0B:06:64:48:7C:1C` |

Each app reads it through `android/key.properties` (git-ignored; holds the path and the password). Without that file a build is debug-signed and named `-TEST`. A phone with a `-TEST` build must uninstall it before it can install a signed one.

`tools/maintenance/make-secure-backup.ps1` includes the `.prime-apps` folder. **Run it after creating or changing the key: if the key is lost, installed apps can never be updated.**

Building on another PC: copy the `.prime-apps` folder there (from the encrypted backup) and create `apps/<app>/android/key.properties`:
```properties
storeFile=C:/Users/<you>/.prime-apps/prime-apps-upload.jks
storePassword=<contents of the password file>
keyAlias=prime-apps
keyPassword=<same>
```

Check a build's signer: `java -jar <build-tools>\lib\apksigner.jar verify --print-certs <apk>` must show the SHA-256 above.

## Distribution

**Our server (now).** Build, then publish:
```powershell
.\apps\build-android.ps1 -App prime_admin
.\apps\publish-android.ps1 -App prime_admin
```
`publish-android.ps1` uploads over SSH to the public Storage bucket `primesecure-apps` (APK and JSON only) and checks every file through its public link. The links never change, so they can go on WhatsApp:

| App | Most phones (arm64) | Older phones (arm32) |
|---|---|---|
| PrimeAdmin | https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps/PrimeAdmin.apk | https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps/PrimeAdmin-older-phones.apk |
| PrimeFind | https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps/PrimeFind.apk | https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps/PrimeFind-older-phones.apk |
| PrimeParent | https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps/PrimeParent.apk | https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps/PrimeParent-older-phones.apk |

Versioned copies (`PrimeAdmin-1.0.0-b1-arm64.apk` ...) stay next to them, and `PrimeAdmin.json` / `PrimeFind.json` give the current version, SHA-256 and links (for an in-app update check later). Publishing a new build replaces the fixed links; phones may see the old file for up to 5 minutes. Phones ask once to allow "Install unknown apps" for WhatsApp or the browser. If the first link says "App not installed", the phone is an older 32-bit one: use the second link.


## Updates (OTA) and branding

**Updates.** From 1.0.1 each app checks `<App>.json` in the public bucket when it opens, on resume (at most every 6 hours) and from its menu ("Check for updates"). A newer **build number** (the number after the `+` in pubspec) shows a green banner with *Update* / *Later*; the APK is downloaded from the immutable `versioned_url`, its SHA-256 is checked, and Android asks to install it over the old one (data stays; same signing key required). Offline, nothing shows. Apps older than 1.0.1 have no updater: give those people the link once.

Publish a new version either way:
- **Dashboard (recommended):** *App updates* in the sidebar (RoboKorda admins only). Pick both APKs from `apps\dist`, the app, version and build fill in from the file name; add a "what's new" line; Publish. The page also lists every version, can **Make current** (point the download links back at an older build) and delete old ones. Uploads go from the browser straight to Storage; the server re-hashes them before it switches the links.
- **Command line:** `.\apps\publish-android.ps1 -App prime_admin -Notes "What changed"` (same files, same manifests).

Rules: bump `version:` in the app's `pubspec.yaml` (`1.0.2+3`: the build number must go up every release or phones will not offer it); build with `build-android.ps1`; never publish a `-TEST` build. Android never installs an older build over a newer one, so "Make current" only changes what new installs get.

**Branding.** `apps/brand/` holds the PrimeBook and RoboKorda logos and `make-icons.ps1`, which regenerates every app's launcher icon source (`assets/icon/`) and the in-app logos (`prime_core/assets/brand/`). After changing a logo or colour, run it, then `dart run flutter_launcher_icons` inside the app.

**Google Play (later).** A *personal* developer account created after 13 November 2023 must run a closed test with at least 12 testers for 14 days in a row before Google allows production. An *organisation* account (RoboKorda, needs a D-U-N-S number) is the usual way round this rule. Upload the `-Aab` build signed with the key above, and enrol in Play App Signing. PrimeFind and PrimeAdmin are staff tools; they can also stay "internal testing" on Play (up to 100 named testers, no review wait).
