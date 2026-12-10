# PrimeBook setup support and security events

Implementation date: **29 November 2026**. Source release target: PrimeSecure Android `0.9.49-setup-support-alerts`, version code `81`.

## Current deployment status

- Database migration and the updated `device-setup` Edge Function are live. The guarded server bundle is `/root/primesecure-deployments/device-setup-20261129T090705Z`; its pre-change backup is `/root/primesecure-backups/device-setup-20261129T090719Z`.
- The admin dashboard is live at `https://primesecure-beta.vercel.app/setup-activity` behind login. Vercel deployment `dpl_2mTnm8WNpkV74fU73b5FdPScdvP8` reached `READY` and was promoted to production.
- The uploadable fleet-signed Android artifact is `C:\Users\XO\Desktop\primesecure\artifacts\releases\primesecure-0.9.49-setup-support-alerts-81.apk`, SHA-256 `84b4c63879a95621649e9972885a968501b3cc1b329afd92465bb8a63367c7ef`.
- The APK has the existing fleet signer, is not `testOnly`, and passed release build, lint and unit tests. It has not yet been uploaded through Agent updates or verified on a physical PrimeBook.

## Student setup experience

On **Verify your PrimeBook**, the student enters the existing six-digit school setup code. The screen now also provides:

- a visible privacy/security notice describing the setup fields sent to RoboKorda;
- **Call RoboKorda support**, which opens the phone dialer for Tafadzwa W. Sedze (`0787 209 882`) or Rodney Mavura (`0775 009 390`);
- **Request setup help (SOS)**, which raises an urgent dashboard event and optionally accepts a Zimbabwe callback number;
- a clear statement that SOS is a setup-support alert, not an emergency-services call.

`ACTION_DIAL` is used so the student sees and confirms the telephone call. PrimeSecure does not silently place calls.

## Data reported

The page event and verification events may contain:

- Prime ID, hardware identifier and serial reported by the device;
- model and agent version;
- known/new device classification and repeat visit number;
- event/outcome and timestamp;
- the public source IP observed by the server from the trusted proxy header;
- current Wi-Fi SSID when Android makes it available;
- callback phone only when the user submits SOS.

The feature does not send the six-digit setup code to the event table, saved Wi-Fi passwords, BSSID/MAC as a separate tracking field, or precise location. IP and identity values are personal/security data; access is restricted to the applicable school admin and RoboKorda super admins.

## Server and database

The Edge Function accepts `setup_event` with `page_view` or `support_requested`. It hashes the per-setup request secret, deduplicates page views for two minutes, rate-limits each setup request to 20 events per 15 minutes, looks up an existing device, and records server-observed IP rather than accepting a client-supplied IP.

Verification records `code_failed` for invalid/expired, in-use and wrong-school outcomes, and `code_verified` for known/new devices. The six-digit code itself is never inserted into the event table.

New data is stored in `primesecure.setup_security_events`, not the legacy `public` schema. The table has RLS, minimum grants, 90-day expiry metadata, school-scoped staff reads and a guarded status RPC. A cleanup job for expired rows should be added to the server maintenance schedule before production volume grows.

## Dashboard

School/RoboKorda admins get **Setup activity** in the sidebar. It shows new/known, first/repeat, verification failures, SOS, Prime ID/serial, model, server-observed IP, Wi-Fi name, optional callback and outcome. Events can be acknowledged or resolved.

Repeat visits, failed verification and SOS events enter the notification bell. Realtime refresh uses the `primesecure` schema and remains subject to RLS.

## Deployment order

1. Run local Android, Edge Function source and dashboard checks.
2. Review and hash `20261129090000_setup_security_events.sql`.
3. Follow `supabase/SHARED_DB_RULES.md`: live read-only preflight, backup, advisory lock, transactional apply and representative cross-project verification.
4. Deploy the updated `device-setup` Edge Function.
5. Build/deploy the dashboard and verify RLS with a school admin and super admin.
6. Build a fleet-signed Android release and verify version, signer, `testOnly=false` and backend configuration.
7. Install on one pilot device. Test page visit, repeat visit, invalid code, valid code, SOS with/without phone, dialer actions, acknowledgement and resolution.
8. Only then offer the update to the fleet.

Database migration, dashboard deployment and APK build are separate proof points. None alone proves the physical PrimeBook flow.
