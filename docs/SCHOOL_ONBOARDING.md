# School onboarding (Schools page)

**Schools > Open** (RoboKorda admins). One page per school:
- **Logo**: PNG/JPG/WebP up to 800 KB, kept in the public bucket `primesecure-school-logos` (magic-byte checked). Row in `primesecure.school_profile`.
- **People**: school administrators and teachers of that school, with emails. *Add a person* creates the login with a random 12-character
  temporary password (shown once) and a warm welcome message you can **send on WhatsApp** (wa.me link, a 07... number becomes +263...),
  **copy**, or **email now**. *Send a new invite* on any person makes a new temporary password and message.
- **What this school has set**: read-only view of device controls (USB, Bluetooth, Settings lock...), web filter, hidden/allowed apps and the
  apps students can install. To edit, press *Work in this school* and use Settings. RoboKorda-level settings (e.g. the holiday profile) win.
- **Holidays**: the school's holiday mode and a link to the Holiday profile.

Teachers already existed (Staff page: create, tick their classes; Teaching page: notes and videos). Subject-level scoping and
"delete only your own" are a later step.

## Email sender (Settings > Email sender, RoboKorda admins)
A Gmail address plus a Google **app password** (myaccount.google.com/apppasswords, needs 2-step verification). The password is sealed with
AES-256-GCM using `PASSWORD_VAULT_KEY` (Vercel only, same as the device password vault), bound to the purpose `mail-sender`, and never shown again.
Mail goes over SMTP with implicit TLS on port 465 (`dashboard/src/lib/smtp.ts`, no extra dependency). *Send test email* sends to your own address.
Every invite attempt is recorded in `primesecure.staff_invite_log` (no passwords).

## WhatsApp
There is no WhatsApp API; the page prepares the message and opens `wa.me` with it, so you press send from your own phone or WhatsApp Web.

Migration `20261222190000_school_onboarding.sql` (also fixes the holiday profile Save: the API's pg-safeupdate refuses an UPDATE without WHERE).
