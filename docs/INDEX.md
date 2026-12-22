# PrimeSecure documentation index

## Start here (17 December 2026)

| Doc | For |
|---|---|
| [ARCHITECTURE_AND_FEATURES.md](ARCHITECTURE_AND_FEATURES.md) | How the whole system fits together and how each feature is built |
| [OPERATIONS_BACKUP_AND_RECOVERY.md](OPERATIONS_BACKUP_AND_RECOVERY.md) | Backups, restore, disaster scenarios, custodians, weekly routine |
- [SERVER_OPS_DASHBOARD.md](SERVER_OPS_DASHBOARD.md) — private browser dashboard for the VPS (Tailscale, Cockpit, Ops page), automatic updates/reboots, Docker port firewall
| [SECURITY_REVIEW_2026-12-17.md](SECURITY_REVIEW_2026-12-17.md) | Ranked loopholes and fixes (open server ports, keys, domain, MFA) |
| [ROADMAP_AND_SCALING_2027.md](ROADMAP_AND_SCALING_2027.md) | 2,300-device January plan, product goals, rebrand checklist |
| [PRIME_APPS_PLAN.md](PRIME_APPS_PLAN.md) | Mobile apps plan (22 Dec): PrimeParent, PrimeAdmin, PrimeFind, offline-first design, parent chat windows |
| [SETUP.md](SETUP.md) | Developer setup |

Firmware (PrimeOS image, flashing, rebuilding): `C:\Users\XO\Desktop\PrimeOS-RoboKorda\docs\README.md`, especially `V28B_PRODUCTION_BUILD.md`, `REPLICATION_GUIDE.md` and `PROJECT_HISTORY_AND_WAYS_OF_WORKING.md`.

## Feature notes

- Student workspace: [STUDENT_HUB.md](STUDENT_HUB.md), [OFFLINE_WORKSPACE.md](OFFLINE_WORKSPACE.md), [CAMPUS_WORKSPACE.md](CAMPUS_WORKSPACE.md), [student-interface-updates.md](student-interface-updates.md)
- Content: [learning-library.md](learning-library.md), [school-app-library.md](school-app-library.md), [prime-media.md](prime-media.md), [controlled-downloads.md](controlled-downloads.md), [WALLPAPER_UPLOAD_DELETE.md](WALLPAPER_UPLOAD_DELETE.md), [DEVICE_MEDIA_ORIGINALS.md](DEVICE_MEDIA_ORIGINALS.md)
- Control: [management-0.6.md](management-0.6.md), [native-school-controls-0.7.0.md](native-school-controls-0.7.0.md), [approved-web-apps.md](approved-web-apps.md), [VISIBLE_REMOTE_CONTROLS.md](VISIBLE_REMOTE_CONTROLS.md), [youtube-apk-safety.md](youtube-apk-safety.md)
- Setup and enrolment: [enrollment-0.6.4.md](enrollment-0.6.4.md), [primebook-provisioning-integration.md](primebook-provisioning-integration.md), [SETUP_SUPPORT_AND_SECURITY_EVENTS.md](SETUP_SUPPORT_AND_SECURITY_EVENTS.md), [login-recovery-0.6.2.md](login-recovery-0.6.2.md), [reinstall-after-reset-0.6.3.md](reinstall-after-reset-0.6.3.md), [primebook-reset-integration-request.md](primebook-reset-integration-request.md)
- Communication: [communications.md](communications.md)
- Reliability: [agent-update-0.6.1.md](agent-update-0.6.1.md), [diagnostics-0.6.5.md](diagnostics-0.6.5.md), [boot-diagnostics-0.6.6.md](boot-diagnostics-0.6.6.md), [workmanager-0.6.7.md](workmanager-0.6.7.md), [immediate-sync-0.6.8.md](immediate-sync-0.6.8.md), [APK_SPLIT_RECOVERY_2026-10-19.md](APK_SPLIT_RECOVERY_2026-10-19.md)
- Releases and pilots: [RELEASE_0.9.6_FIRMWARE_PILOT.md](RELEASE_0.9.6_FIRMWARE_PILOT.md), [RELEASE_2026-10-19_SPLIT_APKS_AND_SYNC.md](RELEASE_2026-10-19_SPLIT_APKS_AND_SYNC.md), [LIBRARY_SETUP_RELEASE_2026-10-19.md](LIBRARY_SETUP_RELEASE_2026-10-19.md), [PILOT_READINESS_2026-10-18.md](PILOT_READINESS_2026-10-18.md), [PILOT_FINDINGS_2026-10-27.md](PILOT_FINDINGS_2026-10-27.md)
- Incidents: [INCIDENT_2026-10-18_LOGIN.md](INCIDENT_2026-10-18_LOGIN.md)

## Maintenance tools (`tools/maintenance/`)

| Tool | Does |
|---|---|
| `deploy-migration.py` | The only way to change the production database (backup → apply → verify) |
| `build-reviewed-agent.py` | Builds and fleet-signs the agent; refuses a wrong signer |
| `publish-agent-release.py` | Publishes an agent release (OTA) |
| `publish-hub-app.py` | Publishes an APK into the App Store |
| `primesecure-db-backup.sh` | Nightly database backup (installed on the VPS) |
| `make-secure-backup.ps1` | Encrypted archive of keys + latest database dump (run weekly) |
