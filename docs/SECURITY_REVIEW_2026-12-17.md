# Security and continuity review: 17 December 2026

A candid review at the end of the first production batch: 105 devices registered, V28b loading (81 today, 350 by Friday), and ~2,300 devices expected in January. Findings are ranked by what would hurt most. Each finding says how it was verified: **checked** means it was measured on 17 Dec; **design** means it was reasoned from the code.

## Fix this week

### 1. Server ports open to the internet past the firewall (checked)
UFW is active with default DROP, but Docker publishes container ports through its own iptables chain, so UFW does not filter them (`DOCKER-USER` is empty). Reachable from the internet on 17 Dec:

| Port | Service | Risk |
|---|---|---|
| 5432, 6543 | Supabase pooler (Postgres) | Direct database login attempts; one weak or leaked password = the whole fleet database |
| 9000 | Portainer | Full Docker control = root on the host |
| 8000, 8443 | Kong (raw Supabase API, and Studio behind basic auth) | Bypasses the HTTPS front; Studio is an admin console |
| 3001 | Uptime Kuma | Monitoring admin |
| 6432 | Luckstar DB gateway (another project) | Same host, same blast radius |

**Fix (needs a short maintenance window and a check that the other projects on the box do not rely on these ports):**
- Add `DOCKER-USER` rules that drop new inbound connections to 5432, 6543, 6432, 8000, 8443, 9000 and 3001 from anywhere except `127.0.0.1` and the Docker networks.
- Keep 22, 80 and 443 (plus the TURN ports for FamilyView).
- Reach Portainer, Studio and Kuma over an SSH tunnel (`ssh -L 9000:localhost:9000 root@…`) or a VPN.
- Then re-run the external port probe from this review.

### 2. SSH accepts root password logins (checked)
`/etc/ssh/sshd_config.d/50-cloud-init.conf` sets `PasswordAuthentication yes`. sshd uses the first value it reads, so the `no` in `60-cloudimg-settings.conf` is ignored, and `PermitRootLogin yes` is set.

**Fix:**
1. Set `PasswordAuthentication no` in 50-cloud-init.conf and `PermitRootLogin prohibit-password`.
2. Install fail2ban.
3. Confirm key login still works from a second session before closing the first.

### 3. One laptop holds every key to the kingdom (checked)
This PC holds:
- the fleet signing key;
- the UI signing key;
- the root SSH key (no passphrase);
- a plaintext copy of the production Vercel environment (`.vercel/.env.production.local`).

It previously had a malware infection (Expiro, noted in an earlier project).

**Fix:**
- Run `tools/maintenance/make-secure-backup.ps1` now and keep three copies.
- Enable BitLocker.
- Put a passphrase on the SSH key (`ssh-keygen -p -f …`).
- Delete the pulled `.env.production.local` files when not needed.
- In January, move signing to a clean, dedicated build machine.

### 4. The fleet signing key is Android's debug keystore (checked)
The agent on every PrimeBook is signed by `%USERPROFILE%\.android\debug.keystore` (default password `android`).

- **Lost:** no update can ever install on the fleet again without reflashing each device.
- **Stolen:** together with control of the update channel (server or DNS), someone could ship their own Device Owner agent.

**Fix:**
- Back it up now (item 3).
- Before the January batch, **rotate to a real release key** with APK Signature Scheme v3 key rotation (`apksigner rotate`). The PrimeBooks run Android 11, and v3.1 rotation lets installed devices accept the new key through a signed lineage.
- Keep the new key offline with two custodians.
- The January batch's firmware should embed an agent signed with the new key.

## Fix before the January batch (2,300 devices)

### 5. The API hostname is a free DuckDNS name (design)
Devices find the server at `api.robokorda.duckdns.org`. Whoever controls that DNS name can get a valid HTTPS certificate and impersonate the server. They would not be able to push an agent (it needs the fleet signature) or a UI (it needs the UI signature), but they could send policy and commands.

**Fix:**
- Move to a company-owned domain (part of the rebrand) with registrar lock and 2FA.
- Ship an agent that knows both names, then retire the old one.
- Consider pinning the server's public key (with a backup pin).

### 6. Backups were missing; off-site is still manual (checked, partly fixed)
Until 17 Dec there was no database backup at all, only a weekly copy of storage files on the same disk. **Now:** a nightly verified `pg_dump` (14 daily + 8 weekly), plus an encrypted copy taken off the server by `make-secure-backup.ps1`.

**Still to do:**
- Automatic daily off-site copies (encrypted object storage: Backblaze B2 or Hetzner Storage Box with restic).
- Storage files (APKs, resources) off-site too.
- A monthly restore drill into a scratch database.

### 7. Shared VPS, single box (checked)
PrimeSecure shares a 6-core, 11 GB VPS with FamilyView, Luckstar, Move, SRD and monitoring. A compromise of any of them is a compromise of the fleet, and one disk failure takes everything down.

**Fix:** a dedicated PrimeSecure server (or managed Supabase) for the January scale, plus a warm standby restored from the nightly dumps.

### 8. Staff accounts without MFA (design)
Dashboard staff log in with email and password. A school admin's password is enough to lock or retire devices and read student data.

**Fix:** enable Supabase Auth MFA (TOTP) for super admins first, then school admins. Add login rate limits and alerts for super-admin actions.

### 9. Offline technician skip secret is inside the APK (design)
The skip check uses a salted, iterated hash of `SETUP_SKIP_SECRET`, compiled into the agent. Anyone with the APK can try guesses offline.

**Fix:** use a long random secret (20+ characters) and rotate it with each agent release that changes setup. Prefer per-batch codes issued by the server where Wi-Fi exists.

### 10. Password vault key (checked earlier)
The vault depends on `PASSWORD_VAULT_KEY` in Vercel (a 32-byte base64 key). It had to be re-added. Confirm it is set and backed up: without it, stored passwords cannot be revealed.

## Known product gaps (not vulnerabilities, but students will find them)

- **Factory reset from stock recovery** is still possible on hardware: the recovery-menu guard needs the OEM recovery key. After a recovery wipe the device returns to the first-boot setup (PrimeSecure is in system, so it re-enrols), but the student's local files are gone.
- **The bootloader-unlock procedure is not documented** (see the handoff doc). Treat any unit with an Orange State warning as tampered.
- **Play Store / Google apps** are absent by design. Students will ask; the App Store and requests flow is the answer.
- The licence hold and Device Owner policies depend on the agent being present. The system-app placement and the factory-reset block make removal hard, not impossible, for a determined attacker with a cable and an unlocked bootloader.

## What is already strong

- Row-level security on every table, with pglite database tests for each security-sensitive function.
- Hash pinning end to end:
  - the image builders check input hashes;
  - the owner bootstrap pins the embedded APK;
  - agent releases carry a SHA-256;
  - UI releases are RSA-signed and verified on the device.
- Guarded migrations with automatic backups, and no `db push`.
- Remote capture requires visible user action (no silent camera or screen capture).
- A Device Owner agent in system: it survives a Settings reset, re-enrols, and blocks the Settings factory reset.
- Production changes need explicit approval each time; every feature ships through a PR with tests.
